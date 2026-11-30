"""Photos worker: vision answers for uploaded photos, and requests the wearable never answered.

`PUT /photos/{id}/image` pushes the photo id onto `queue:photos`; each one is analysed
(app/services/device/photos.py) with retries, each attempt in its own DB session. A photo the
model keeps failing on is reported in the chat. Requests still waiting for the wearable
after PHOTO_REQUEST_TIMEOUT_S fail, and the user is told.
"""

import asyncio
import logging
import time
import uuid

from sqlalchemy.ext.asyncio import AsyncSession

from app.actions.agent import NO_APPS, run_action_agent
from app.actions.saved_tools import SavedContext
from app.core.database import async_session
from app.core.logging import new_correlation_id, restore_correlation_for
from app.models.photo import Photo
from app.services.ai.embedding_openai import get_embedding_service
from app.services.ai.llm_openai import (
    get_llm_analysis_service,
    get_llm_query_service,
    get_llm_vision_service,
)
from app.services.device.device_commands import tell_phone_to_check
from app.services.device.photos import (
    PHOTO_QUEUE,
    analyse_photo,
    expire_photo_requests,
    fail_analysis,
)
from app.workers.queue import done, take
from app.workers.retry import RetryExhaustedError, retry_with_backoff

logger = logging.getLogger(__name__)

EXPIRE_EVERY_S = 10
# The vision model alone has taken 40 s on a photo: 60 s (the default) left too little
ANALYSIS_TIMEOUT_S = 90
POP_TIMEOUT_S = 2


async def save_photo_request(
    db: AsyncSession, photo: Photo, llm=None, embedding_service=None, redis_client=None
) -> tuple[str, dict]:
    """"Echo, save this" once the photo is described: the agent saves it (or adds it to
    a thing already saved, such as the car) knowing what the photo shows. The answer and
    the thread message's extra keys. `redis_client` reaches the phone for its place (where
    the user parked): without it the place was refused at once as "the phone did not
    answer"."""
    outcome = await run_action_agent(
        db,
        photo.user_id,
        photo.question or "",
        [],
        session_id=photo.chat_session_id,
        source="voice",
        provider=NO_APPS,
        llm=llm or get_llm_query_service(),
        saved=SavedContext(
            chat_session_id=photo.chat_session_id,
            conversation_id=photo.conversation_id,
            photo_id=photo.id,
            photo_text=photo.description,
            embedding_service=embedding_service or get_embedding_service(),
            redis_client=redis_client,
            said_at=photo.created_at,
        ),
    )
    return outcome.answer, ({"saved": outcome.saved} if outcome.saved else {})


async def _analyse_once(photo_id: uuid.UUID, session_factory, redis_client=None) -> bool:
    async with session_factory() as db:
        return await analyse_photo(
            db,
            photo_id,
            get_llm_vision_service(),
            get_embedding_service(),
            analysis_llm=get_llm_analysis_service(),
            # Questions about what the web knows (a statue, a monument): searched
            search_llm=get_llm_query_service(),
            save_with=lambda db, photo: save_photo_request(db, photo, redis_client=redis_client),
            answered=(
                None if redis_client is None
                else lambda user_id: tell_phone_to_check(redis_client, user_id)
            ),
        )


async def handle_photo(raw, session_factory=async_session, redis_client=None) -> None:
    """Analyse one queued photo. Never raises (except cancellation).

    With `redis_client`, the work logs under the upload's correlation ID."""
    try:
        photo_id = uuid.UUID(raw.decode() if isinstance(raw, bytes) else str(raw))
    except (UnicodeDecodeError, ValueError):
        logger.warning(f"[Photos] Dropping invalid queue item {raw!r}")
        return
    if redis_client is not None:
        await restore_correlation_for(redis_client, "photo", photo_id)
    else:
        new_correlation_id()
    try:
        await retry_with_backoff(
            _analyse_once,
            photo_id,
            session_factory,
            redis_client,
            timeout=ANALYSIS_TIMEOUT_S,
            operation_name=f"Photo analysis {photo_id}",
        )
        logger.info(f"[Photos] Analysed photo {photo_id}")
    except asyncio.CancelledError:
        raise
    except RetryExhaustedError as exc:
        logger.error(f"[Photos] Analysis of {photo_id} failed: {exc.last_error}")
        await _report_analysis_failure(photo_id, session_factory)
    except Exception:
        logger.exception(f"[Photos] Analysis of {photo_id} failed")
        await _report_analysis_failure(photo_id, session_factory)


async def _report_analysis_failure(photo_id: uuid.UUID, session_factory) -> None:
    try:
        async with session_factory() as db:
            await fail_analysis(db, photo_id)
    except Exception:
        logger.exception(f"[Photos] Could not report the failure of {photo_id}")


async def _expire(session_factory) -> None:
    try:
        async with session_factory() as db:
            expired = await expire_photo_requests(db)
        if expired:
            logger.info(f"[Photos] {expired} photo request(s) timed out")
    except Exception:
        logger.exception("[Photos] Expiring photo requests failed")


async def process_photos(
    redis_client, shutdown_event: asyncio.Event, session_factory=async_session
) -> None:
    """Consume `queue:photos` until shutdown, expiring stale requests on the way."""
    last_expire = 0.0
    while not shutdown_event.is_set():
        if time.monotonic() - last_expire >= EXPIRE_EVERY_S:
            last_expire = time.monotonic()
            await _expire(session_factory)
        try:
            raw = await take(redis_client, PHOTO_QUEUE, POP_TIMEOUT_S)
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("[Photos] Queue poll failed")
            await asyncio.sleep(POP_TIMEOUT_S)
            continue
        if raw is not None:
            try:
                await handle_photo(raw, session_factory, redis_client)
            finally:
                await done(redis_client, PHOTO_QUEUE, raw)

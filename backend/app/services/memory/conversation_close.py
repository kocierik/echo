"""What a conversation gets once it is closed and read whole: its title, summary, emoji
and topics, then what the user said about themselves, what goes on their checklists and
the saved people's facts.

One place, for the summaries loop and for a conversation analysed again (a correction, the
transcription of the whole): a reanalysed conversation used to get its summary only, never
its topics or its facts.
"""

import logging
import re
import uuid
from datetime import datetime

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.conversation import Conversation
from app.models.entity import Entity
from app.models.entity_mention import EntityMention
from app.models.photo import Photo
from app.models.segment import Segment
from app.models.transcription import Transcription
from app.models.voice_profile import VoiceProfile
from app.services.ai.llm_base import LLMService
from app.services.memory.analysis_pipeline import generate_conversation_summary
from app.services.memory.fact_suggestions import suggest_facts
from app.services.memory.folder_mentions import add_mentioned
from app.services.memory.person_facts import extract_person_facts
from app.services.memory.topics import normalize_topics
from app.services.transcription.transcription_enhancer import text_by_turn
from app.workers.retry import retry_with_backoff

logger = logging.getLogger(__name__)


async def spoken_lines(
    db: AsyncSession, conversation: Conversation
) -> list[tuple[uuid.UUID, datetime, str]]:
    """The conversation as the model reads it: (transcription id, when, text) of each line
    with words, in order, each part tagged with who said it. A voice only suggested
    ("Marco?") is no name yet."""
    names = {
        str(profile_id): name
        for profile_id, name in (await db.execute(
            select(VoiceProfile.id, VoiceProfile.name)
            .where(VoiceProfile.user_id == conversation.user_id, ~VoiceProfile.is_self)
        )).all()
    }
    rows = (await db.execute(
        select(
            Transcription.id, Segment.recorded_at, Transcription.text, Transcription.turns,
            Segment.voice_profile_id, Segment.voice_match,
        )
        .join(Segment, Segment.id == Transcription.segment_id)
        .where(Segment.conversation_id == conversation.id)
        .order_by(Segment.recorded_at)
    )).all()
    return [
        (transcription_id, at, text_by_turn(
            text.strip(), turns, names,
            str(voice) if voice and match in ("auto", "confirmed") else None,
        ))
        for transcription_id, at, text, turns, voice, match in rows
        if text and text.strip()
    ]


async def with_photos(
    db: AsyncSession, conversation_id, lines: list[tuple[datetime, str]]
) -> str:
    """The transcript's lines with what the conversation's photos showed, each where it was
    taken: a whiteboard or a slide photographed during a meeting reaches its summary."""
    photos = (
        await db.execute(
            select(Photo.captured_at, Photo.created_at, Photo.description)
            .where(Photo.conversation_id == conversation_id)
            .where(Photo.description.isnot(None))
        )
    ).all()
    items = list(lines) + [
        (row.captured_at or row.created_at, f"[Photo the user took: {row.description.strip()}]")
        for row in photos
        if row.description.strip()
    ]
    items.sort(key=lambda item: item[0])
    return " ".join(text for _, text in items)


_TAGS = re.compile(r"\[[^\]]*\]\s*")
TITLE_WORDS = 7


def words_as_title(full_text: str) -> str | None:
    """A conversation too short to summarize, titled with what was said in it ("Ok, a
    dopo."), never "Untitled conversation"; None when nothing was."""
    words = _TAGS.sub("", full_text).split()
    if not words:
        return None
    return " ".join(words[:TITLE_WORDS]) + ("…" if len(words) > TITLE_WORDS else "")


async def write_summary(
    db: AsyncSession, llm: LLMService, conversation: Conversation, full_text: str
) -> None:
    """Summarize `conversation` from `full_text` (no commit). The summary's failure is the
    caller's (RetryExhaustedError); the facts are best effort and never cost the summary."""
    result = await retry_with_backoff(
        generate_conversation_summary,
        llm,
        full_text,
        operation_name=f"Summary conversation {conversation.id}",
    )
    conversation.title = result.title
    conversation.summary = result.summary
    conversation.emoji = result.emoji
    person_names = (
        await db.execute(
            select(Entity.name)
            .join(EntityMention, EntityMention.entity_id == Entity.id)
            .where(EntityMention.conversation_id == conversation.id)
            .where(Entity.user_id == conversation.user_id)
            .where(Entity.entity_type == "person")
        )
    ).scalars().all()
    conversation.topics = normalize_topics(result.topics, person_names) or None
    # What the user said about themselves: suggestions for About you
    try:
        async with db.begin_nested():
            await suggest_facts(db, llm, conversation)
    except Exception:
        logger.warning("[Summaries] No fact suggestions for %s", conversation.id, exc_info=True)
    # What was said to buy, pack or do: on the checklists that take it
    try:
        async with db.begin_nested():
            await add_mentioned(db, llm, conversation, full_text)
    except Exception:
        logger.warning("[Summaries] No folder mentions for %s", conversation.id, exc_info=True)
    try:
        async with db.begin_nested():
            await extract_person_facts(db, llm, conversation)
    except Exception as exc:
        logger.warning(
            "[Summaries] No person facts for %s (%s)", conversation.id, type(exc).__name__
        )

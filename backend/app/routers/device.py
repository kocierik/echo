"""The phone's side of Echo: commands to run, their results, and the iPhone's apps.

- `GET /device/commands`: long poll for TAKE_PHOTO (relayed to the wearable) and
  `phone_action` (run on the iPhone), see services/device/device_commands.py;
- `POST /device/commands/{id}/result`: what a `phone_action` did, or the place a
  `get_location` read;
- `PUT /device/phone-apps`: which of the iPhone's Reminders and Calendar Echo may use
  (actions/phone_provider.py);
- `PUT /device/buffer`: how full the wearable's memory and microSD got (DeviceBufferDay).
"""

import re
import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response, status
from pydantic import BaseModel, Field
from sqlalchemy import func
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from app.actions.phone_provider import record_phone_result, set_phone_apps
from app.core.auth import get_current_user_id
from app.core.database import get_db
from app.core.timezone import to_user_local_date
from app.models.device_buffer_day import DeviceBufferDay
from app.services.device.device_commands import take_device_commands

router = APIRouter(prefix="/device", tags=["device"])

MAX_WAIT_S = 25
COMMAND_ID = re.compile(r"^[0-9a-f]{32}$")


@router.get("/commands")
async def device_commands(
    request: Request,
    wait: int = Query(default=0, ge=0, le=MAX_WAIT_S),
    user_id: uuid.UUID = Depends(get_current_user_id),
):
    """Commands for the phone and the wearable, waiting up to `wait` seconds for one.

    Each is handed out once: the app relays a TAKE_PHOTO to the wearable (then uploads the
    photo or reports the failure) and runs a `phone_action` (then posts its result).
    """
    commands = await take_device_commands(request.app.state.redis, user_id, wait)
    return {"commands": commands}


class PhoneActionResult(BaseModel):
    ok: bool
    data: dict | list | str | None = None
    error: str | None = Field(default=None, max_length=500)


@router.post("/commands/{command_id}/result", status_code=status.HTTP_204_NO_CONTENT)
async def phone_action_result(
    command_id: str,
    body: PhoneActionResult,
    request: Request,
    user_id: uuid.UUID = Depends(get_current_user_id),
):
    """What the iPhone did for a `phone_action`; the waiting request reads it."""
    if not COMMAND_ID.match(command_id) or not await record_phone_result(
        request.app.state.redis, user_id, command_id, body.model_dump()
    ):
        raise HTTPException(status_code=404, detail="Unknown or expired command")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


class PhoneApps(BaseModel):
    reminders: bool = False
    calendar: bool = False


@router.put("/phone-apps", response_model=PhoneApps)
async def put_phone_apps(
    body: PhoneApps,
    request: Request,
    user_id: uuid.UUID = Depends(get_current_user_id),
):
    """The app says which of the iPhone's apps are on (on every wake, and on a change)."""
    apps = [
        slug
        for slug, on in (("applereminders", body.reminders), ("applecalendar", body.calendar))
        if on
    ]
    await set_phone_apps(request.app.state.redis, user_id, apps)
    return body


# Ample for any card or counter: an int column, and nothing negative
_COUNT = Field(ge=0, le=2_000_000_000)


class CardState(BaseModel):
    total_mb: int = _COUNT
    free_mb: int = _COUNT
    pending_kb: int = _COUNT


class BufferState(BaseModel):
    memory_kb: int = _COUNT
    dropped: int = _COUNT
    card: CardState | None = None


@router.put("/buffer", status_code=status.HTTP_204_NO_CONTENT)
async def put_buffer(
    body: BufferState,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """The phone reports the wearable's buffers at their fullest since its last report;
    the day keeps the peaks."""
    now = datetime.now(timezone.utc)
    card = body.card
    values = {
        "max_memory_kb": body.memory_kb,
        "max_dropped": body.dropped,
        "card_total_mb": card.total_mb if card else None,
        "min_card_free_mb": card.free_mb if card else None,
        "max_card_pending_kb": card.pending_kb if card else None,
    }
    statement = insert(DeviceBufferDay).values(
        user_id=user_id, day=to_user_local_date(now), reports=1, updated_at=now, **values
    )
    table, new = DeviceBufferDay, statement.excluded
    statement = statement.on_conflict_do_update(
        index_elements=[table.user_id, table.day],
        set_={
            # GREATEST and LEAST skip nulls: a report without the card keeps its numbers
            "max_memory_kb": func.greatest(table.max_memory_kb, new.max_memory_kb),
            "max_dropped": func.greatest(table.max_dropped, new.max_dropped),
            "card_total_mb": func.coalesce(new.card_total_mb, table.card_total_mb),
            "min_card_free_mb": func.least(table.min_card_free_mb, new.min_card_free_mb),
            "max_card_pending_kb": func.greatest(
                table.max_card_pending_kb, new.max_card_pending_kb
            ),
            "reports": table.reports + 1,
            "updated_at": new.updated_at,
        },
    )
    await db.execute(statement)
    return Response(status_code=status.HTTP_204_NO_CONTENT)

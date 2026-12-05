"""Routines API: the user's routines, to make, see, change, pause, resume and remove.

They are made in the app (what, when, how it tells you), by asking Echo (the action
agent's routine tools), or installed with an app (routers/apps.py).
"""

import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.auth import get_current_user_id
from app.core.database import get_db
from app.models.assistant import Assistant
from app.models.routine import Routine
from app.services.agents.routine_results import MODES
from app.services.agents.routines import (
    add_routine,
    describe_schedule,
    next_run,
    validate_schedule,
)

router = APIRouter(prefix="/routines", tags=["routines"])


class RoutineOut(BaseModel):
    id: uuid.UUID
    instruction: str
    # Its short name; none for routines made before it had one
    title: str | None = None
    schedule: dict
    schedule_text: str
    # "always" | "only_if" | "only_new"
    mode: str
    timezone: str
    active: bool
    next_run_at: datetime
    last_run_at: datetime | None
    last_status: str | None
    last_answer: str | None
    source: str
    created_at: datetime
    # The assistant it runs as (made in its chat); none: plain Echo
    assistant_id: uuid.UUID | None = None
    assistant_name: str | None = None
    assistant_emoji: str | None = None
    # The catalog entry it was added from; none when asked for in words
    catalog_key: str | None = None


class RoutineCreate(BaseModel):
    instruction: str
    # {"kind": daily|weekdays|weekly|monthly|after_conversation, "time": "HH:MM", ...}
    schedule: dict
    mode: str = "always"


class RoutineUpdate(BaseModel):
    active: bool | None = None
    schedule: dict | None = None
    mode: str | None = None


def _out(routine: Routine, assistant: Assistant | None = None) -> RoutineOut:
    return RoutineOut(
        id=routine.id,
        instruction=routine.instruction,
        title=routine.title,
        schedule=routine.schedule,
        schedule_text=describe_schedule(routine.schedule),
        mode=routine.mode,
        timezone=routine.timezone,
        active=routine.active,
        next_run_at=routine.next_run_at,
        last_run_at=routine.last_run_at,
        last_status=routine.last_status,
        last_answer=routine.last_answer,
        source=routine.source,
        created_at=routine.created_at,
        assistant_id=assistant.id if assistant else None,
        assistant_name=assistant.name if assistant else None,
        assistant_emoji=assistant.emoji if assistant else None,
        catalog_key=routine.catalog_key,
    )


async def _assistant_of(db: AsyncSession, routine: Routine) -> Assistant | None:
    return await db.get(Assistant, routine.assistant_id) if routine.assistant_id else None


async def _own(db: AsyncSession, user_id: uuid.UUID, routine_id: uuid.UUID) -> Routine:
    routine = await db.get(Routine, routine_id)
    if routine is None or routine.user_id != user_id:
        raise HTTPException(status_code=404, detail="Routine not found")
    return routine


@router.get("", response_model=list[RoutineOut])
async def list_routines(
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    routines = await db.scalars(
        select(Routine).where(Routine.user_id == user_id).order_by(Routine.created_at.desc())
    )
    routines = list(routines)
    ids = {r.assistant_id for r in routines if r.assistant_id is not None}
    assistants = (
        {a.id: a for a in await db.scalars(select(Assistant).where(Assistant.id.in_(ids)))}
        if ids
        else {}
    )
    return [_out(routine, assistants.get(routine.assistant_id)) for routine in routines]


@router.post("", response_model=RoutineOut, status_code=201)
async def create_routine(
    body: RoutineCreate,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """A routine made in the app: what Echo does, when, and how it tells you."""
    try:
        routine = await add_routine(
            db, user_id, instruction=body.instruction, schedule=body.schedule,
            mode=body.mode, source="app",
        )
    except ValueError as exc:  # a wrong time or mode, no instruction, the plan's limit
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    await db.commit()
    return _out(routine)


@router.patch("/{routine_id}", response_model=RoutineOut)
async def update_routine(
    routine_id: uuid.UUID,
    body: RoutineUpdate,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    routine = await _own(db, user_id, routine_id)
    if body.mode is not None:
        if body.mode not in MODES:
            raise HTTPException(status_code=422, detail="mode must be always, only_if or only_new")
        routine.mode = body.mode
    resumed = body.active is True and not routine.active
    if body.schedule is not None:
        try:
            routine.schedule = validate_schedule(body.schedule)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc
    if resumed or body.schedule is not None:
        # From now: the days it was paused are not run late
        routine.next_run_at = next_run(
            routine.schedule, routine.timezone, datetime.now(timezone.utc)
        )
    if body.active is not None:
        routine.active = body.active
    await db.commit()
    return _out(routine, await _assistant_of(db, routine))


@router.delete("/{routine_id}", status_code=204)
async def delete_routine(
    routine_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    routine = await _own(db, user_id, routine_id)
    await db.delete(routine)
    await db.commit()
    return Response(status_code=204)

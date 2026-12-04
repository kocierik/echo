"""Apps: an assistant (how it chats) with the routines that run as it (after each
conversation, or at a time), installed from the catalog (services/agents/app_catalog.py)
or made in the app, where "Write it" drafts one from a sentence.

Every assistant is an app: one without routines only chats. Removing an app removes its
routines too.
"""

import uuid
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.auth import get_current_user_id
from app.core.database import get_db
from app.core.rate_limit import limiter
from app.models.assistant import Assistant
from app.models.routine import Routine
from app.routers.assistants import builder_llm
from app.routers.routines import RoutineOut
from app.routers.routines import _out as routine_out
from app.services.agents import assistant_builder, assistants
from app.services.agents.app_catalog import BY_KEY, CATALOG, CATEGORIES
from app.services.agents.assistants import AssistantError
from app.services.agents.routine_results import MODES
from app.services.agents.routines import (
    add_routine,
    describe_schedule,
    next_run,
    validate_schedule,
)
from app.services.ai.language import account_languages
from app.services.ai.usage import usage_owner

router = APIRouter(prefix="/apps", tags=["apps"])


class AppPartOut(BaseModel):
    # "after_conversation" | "scheduled" | "chat"
    kind: str
    # When, in words: "After each conversation", "Every day at 18:00"; none for chat
    when: str | None = None
    text: str


class CatalogAppOut(BaseModel):
    key: str
    name: str
    emoji: str
    category: str
    summary: str
    description: str
    parts: list[AppPartOut]
    needs: list[str]
    example: list[str]
    featured: bool
    # Installed: that app (the assistant's id)
    app_id: uuid.UUID | None = None


class CatalogOut(BaseModel):
    categories: list[str]
    apps: list[CatalogAppOut]


class AppOut(BaseModel):
    id: uuid.UUID
    name: str
    emoji: str
    summary: str
    instructions: str
    catalog_key: str | None
    routines: list[RoutineOut]


class AppRoutineIn(BaseModel):
    # An existing routine of this app is changed; none: a new one
    id: uuid.UUID | None = None
    instruction: str = Field(max_length=2000)
    schedule: dict
    mode: str = "always"
    active: bool = True


class AppIn(BaseModel):
    name: str | None = Field(default=None, max_length=200)
    emoji: str | None = Field(default=None, max_length=16)
    summary: str | None = Field(default=None, max_length=300)
    instructions: str | None = Field(default=None, max_length=10_000)
    # The app's routines, all of them: the ones left out are removed; none: unchanged
    routines: list[AppRoutineIn] | None = None


class DraftIn(BaseModel):
    description: str = Field(max_length=2000)


class DraftPartOut(BaseModel):
    instruction: str
    schedule: dict | None = None


class DraftOut(BaseModel):
    name: str
    emoji: str
    summary: str
    instructions: str
    after_conversation: DraftPartOut | None
    scheduled: DraftPartOut | None


def _refused(exc: Exception, code: int = 422) -> HTTPException:
    return HTTPException(status_code=getattr(exc, "status", code), detail=str(exc))


async def _routines_of(db: AsyncSession, app: Assistant) -> list[Routine]:
    return list(await db.scalars(
        select(Routine).where(Routine.assistant_id == app.id).order_by(Routine.created_at)
    ))


async def _app_out(db: AsyncSession, app: Assistant) -> AppOut:
    return AppOut(
        id=app.id, name=app.name, emoji=app.emoji, summary=app.summary,
        instructions=app.instructions, catalog_key=app.catalog_key,
        routines=[routine_out(r, app) for r in await _routines_of(db, app)],
    )


def _kind(schedule: dict) -> str:
    return "after_conversation" if schedule["kind"] == "after_conversation" else "scheduled"


def _summary(text: str | None) -> str:
    return " ".join((text or "").split())[:120]


async def _set_routines(
    db: AsyncSession, user_id: uuid.UUID, app: Assistant, wanted: list[AppRoutineIn]
) -> None:
    """The app's routines become `wanted`: changed, added, the others removed."""
    have = {r.id: r for r in await _routines_of(db, app)}
    keep: set[uuid.UUID] = set()
    for part in wanted:
        if part.mode not in MODES:
            raise ValueError("mode must be always, only_if or only_new")
        routine = have.get(part.id) if part.id else None
        if routine is None:
            await add_routine(
                db, user_id, instruction=part.instruction, schedule=part.schedule,
                mode=part.mode, source="app", assistant_id=app.id,
            )
            continue
        keep.add(routine.id)
        instruction = part.instruction.strip()
        if not instruction:
            raise ValueError("instruction is required")
        routine.instruction = instruction
        routine.mode = part.mode
        schedule = validate_schedule(part.schedule)
        if schedule != routine.schedule or (part.active and not routine.active):
            # From now: a new time, or the days it was off, are not run late
            routine.schedule = schedule
            routine.next_run_at = next_run(schedule, routine.timezone, datetime.now(timezone.utc))
        routine.active = part.active
    for routine_id, routine in have.items():
        if routine_id not in keep:
            await db.delete(routine)


@router.get("/catalog", response_model=CatalogOut)
async def list_catalog(
    user_id: uuid.UUID = Depends(get_current_user_id), db: AsyncSession = Depends(get_db)
):
    """The ready-made apps, their parts in the user's language, the ones installed."""
    language, _ = await account_languages(db, user_id)
    installed = {
        a.catalog_key: a.id
        for a in await db.scalars(
            select(Assistant)
            .where(Assistant.user_id == user_id, Assistant.catalog_key.isnot(None))
        )
    }
    apps = []
    for entry in CATALOG:
        instructions, parts = entry.text(language)
        apps.append(CatalogAppOut(
            key=entry.key, name=entry.name, emoji=entry.emoji, category=entry.category,
            summary=entry.summary, description=entry.description,
            parts=[
                *(AppPartOut(
                    kind=_kind(schedule), when=describe_schedule(schedule), text=text,
                ) for schedule, text, _ in parts),
                AppPartOut(kind="chat", text=instructions),
            ],
            needs=list(entry.needs), example=list(entry.example), featured=entry.featured,
            app_id=installed.get(entry.key),
        ))
    return CatalogOut(categories=list(CATEGORIES), apps=apps)


@router.post("/catalog/{key}", response_model=AppOut, status_code=status.HTTP_201_CREATED)
async def install(
    key: str,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """Installs a catalog app: its assistant and its routines (once: again, the same)."""
    entry = BY_KEY.get(key)
    if entry is None:
        raise HTTPException(status_code=404, detail="Not in the catalog")
    existing = (await db.scalars(
        select(Assistant).where(Assistant.user_id == user_id, Assistant.catalog_key == key)
    )).first()
    if existing is not None:
        return await _app_out(db, existing)
    language, _ = await account_languages(db, user_id)
    instructions, parts = entry.text(language)
    try:
        await assistants.room_for_one(db, user_id)
        app = Assistant(
            id=uuid.uuid4(), user_id=user_id, name=entry.name, emoji=entry.emoji,
            instructions=instructions, notes="", document_ids=[], summary=entry.summary,
            catalog_key=key,
        )
        db.add(app)
        await db.flush()
        for schedule, text, mode in parts:
            await add_routine(
                db, user_id, instruction=text, schedule=dict(schedule), mode=mode,
                source="app", assistant_id=app.id,
            )
    except (AssistantError, ValueError) as exc:
        await db.rollback()
        raise _refused(exc) from exc
    await db.commit()
    return await _app_out(db, app)


@router.get("", response_model=list[AppOut])
async def list_apps(
    user_id: uuid.UUID = Depends(get_current_user_id), db: AsyncSession = Depends(get_db)
):
    rows = await db.scalars(
        select(Assistant).where(Assistant.user_id == user_id).order_by(Assistant.created_at)
    )
    return [await _app_out(db, app) for app in rows]


@router.post("/draft", response_model=DraftOut)
@limiter.limit("20/minute")
async def draft(
    request: Request,
    body: DraftIn,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
    llm=Depends(builder_llm),
):
    """"Write it": an app from one sentence, to change before saving."""
    usage_owner.set(user_id)
    language, _ = await account_languages(db, user_id)
    try:
        drafted = await assistant_builder.draft_app(llm, language, description=body.description)
        return DraftOut(**drafted)
    except AssistantError as exc:
        raise _refused(exc) from exc


@router.post("", response_model=AppOut, status_code=status.HTTP_201_CREATED)
async def make_app(
    body: AppIn,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    try:
        await assistants.room_for_one(db, user_id)
        app = Assistant(
            id=uuid.uuid4(), user_id=user_id, name=assistants.check_name(body.name or ""),
            emoji=(body.emoji or "").strip() or assistants.DEFAULT_EMOJI,
            instructions=assistants.check_text(
                body.instructions or "", assistants.MAX_INSTRUCTIONS, "Instructions"
            ),
            notes="", document_ids=[], summary=_summary(body.summary),
        )
        db.add(app)
        await db.flush()
        await _set_routines(db, user_id, app, body.routines or [])
    except (AssistantError, ValueError) as exc:
        await db.rollback()
        raise _refused(exc) from exc
    await db.commit()
    return await _app_out(db, app)


@router.patch("/{app_id}", response_model=AppOut)
async def edit_app(
    app_id: uuid.UUID,
    body: AppIn,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    try:
        app = await assistants.owned(db, user_id, app_id)
        if body.name is not None:
            app.name = assistants.check_name(body.name)
        if body.emoji is not None:
            app.emoji = body.emoji.strip() or assistants.DEFAULT_EMOJI
        if body.summary is not None:
            app.summary = _summary(body.summary)
        if body.instructions is not None:
            app.instructions = assistants.check_text(
                body.instructions, assistants.MAX_INSTRUCTIONS, "Instructions"
            )
        if body.routines is not None:
            await _set_routines(db, user_id, app, body.routines)
    except (AssistantError, ValueError) as exc:
        await db.rollback()
        raise _refused(exc) from exc
    await db.commit()
    await db.refresh(app)
    return await _app_out(db, app)


@router.delete("/{app_id}", status_code=status.HTTP_204_NO_CONTENT)
async def remove_app(
    app_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """The app and its routines; its chats stay, with plain Echo."""
    try:
        app = await assistants.owned(db, user_id, app_id)
    except AssistantError as exc:
        raise _refused(exc) from exc
    for routine in await _routines_of(db, app):
        await db.delete(routine)
    await db.delete(app)
    await db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)

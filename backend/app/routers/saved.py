"""Saved API: the app's Saved page (Today → Saved), a list, a thing and its moment.

Things are saved by asking Echo (the agent's Saved tools); the app moves and removes them
("Found it", "Remove from Saved"), and sends the place the phone could not read while in
the background (`PUT /saved/items/{id}/place`).

Folders (Library → Folders) are the same lists, made and changed here too: notes or a
checklist, things added by hand and ticked off, documents filed in them.
"""

import uuid
from datetime import datetime, time, timedelta

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.auth import get_current_user_id
from app.core.database import get_db
from app.core.timezone import user_zone
from app.models.conversation import Conversation
from app.models.document import Document
from app.models.photo import Photo
from app.models.saved import SavedItem, SavedList
from app.models.segment import Segment
from app.services.memory import saved
from app.services.phone.phone_location import valid_place

router = APIRouter(prefix="/saved", tags=["saved"])

# Things shown under each list on the Saved page ("All N" opens the rest)
SHOWN_PER_LIST = 6
SEARCH_LIMIT = 30


class SavedItemOut(BaseModel):
    id: uuid.UUID
    list_id: uuid.UUID
    list: str
    latest_only: bool
    keep_days: int | None
    title: str
    details: str | None
    fields: dict
    photo_id: uuid.UUID | None
    place: dict | None
    people: list[dict]
    source: str
    saved_at: datetime
    updated_at: datetime
    done_at: datetime | None = None


class WeekSum(BaseModel):
    count: int
    totals: dict[str, float]


class SavedListOut(BaseModel):
    id: uuid.UUID
    name: str
    latest_only: bool
    keep_days: int | None
    count: int
    updated_at: datetime
    items: list[SavedItemOut] = []
    # This week's total of the list's amounts, when it has any
    week_sum: WeekSum | None = None


class SavedOverview(BaseModel):
    total: int
    latest_list: str | None
    # "Only the latest" things with a place (the car): cards first
    places: list[SavedItemOut]
    lists: list[SavedListOut]


class SavedSearch(BaseModel):
    results: list[SavedItemOut]


class ListChoice(BaseModel):
    id: uuid.UUID
    name: str
    count: int
    latest_only: bool
    keep_days: int | None
    kind: str = "notes"
    color: str | None = None
    auto_add: bool = False


class FolderDocument(BaseModel):
    id: uuid.UUID
    title: str
    kind: str
    status: str
    pages: int | None
    created_at: datetime


class SavedListDetail(BaseModel):
    list: ListChoice
    items: list[SavedItemOut]
    documents: list[FolderDocument] = []


class FolderOut(BaseModel):
    id: uuid.UUID
    name: str
    kind: str
    color: str | None
    auto_add: bool
    latest_only: bool
    keep_days: int | None
    count: int
    # A checklist's things still to do
    open: int
    documents: int
    # Its newest thing's title ("Level -2, row B" for the car)
    latest: str | None
    updated_at: datetime


class FoldersOut(BaseModel):
    folders: list[FolderOut]
    # Documents in no folder
    unfiled_documents: int


class FolderIn(BaseModel):
    name: str = Field(min_length=1, max_length=saved.MAX_LIST_NAME)
    kind: str = "notes"
    color: str | None = None
    auto_add: bool = False
    latest_only: bool = False
    keep_days: int | None = None


class FolderPatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=saved.MAX_LIST_NAME)
    kind: str | None = None
    color: str | None = None
    auto_add: bool | None = None
    latest_only: bool | None = None
    keep_days: int | None = None


class ItemIn(BaseModel):
    title: str = Field(min_length=1, max_length=300)
    details: str | None = Field(default=None, max_length=2000)


class MomentConversation(BaseModel):
    id: uuid.UUID
    title: str | None
    started_at: datetime
    duration_s: int


class Moment(BaseModel):
    at: datetime
    people: list[dict]
    # The request as said ("its line")
    request: str | None
    conversation: MomentConversation | None


class SavedItemDetail(SavedItemOut):
    # What Echo read on the photo
    photo_text: str | None
    moment: Moment


class ItemPatch(BaseModel):
    """Move to another list (started when new), tick off or back, rename."""

    list: str | None = Field(default=None, min_length=1, max_length=saved.MAX_LIST_NAME)
    done: bool | None = None
    title: str | None = Field(default=None, min_length=1, max_length=300)


class PlaceBody(BaseModel):
    latitude: float
    longitude: float
    accuracy_m: float | None = None
    address: str | None = Field(default=None, max_length=500)


def _out(item: SavedItem) -> SavedItemOut:
    return SavedItemOut(
        id=item.id,
        list_id=item.list_id,
        list=item.list.name,
        latest_only=item.list.latest_only,
        keep_days=item.list.keep_days,
        title=item.title,
        details=item.details,
        fields=item.fields or {},
        photo_id=item.photo_id,
        place=item.place,
        people=item.people or [],
        source=item.source,
        saved_at=item.created_at,
        updated_at=item.updated_at,
        done_at=item.done_at,
    )


def _choice(lst: SavedList, count: int) -> ListChoice:
    return ListChoice(
        id=lst.id, name=lst.name, count=count, latest_only=lst.latest_only,
        keep_days=lst.keep_days, kind=lst.kind, color=lst.color, auto_add=lst.auto_add,
    )


def _week_start() -> datetime:
    today = datetime.now(user_zone()).date()
    monday = today - timedelta(days=today.weekday())
    return datetime.combine(monday, time.min, tzinfo=user_zone())


async def _own_item(db: AsyncSession, user_id: uuid.UUID, item_id: uuid.UUID) -> SavedItem:
    item = await db.get(SavedItem, item_id)
    if item is None or item.user_id != user_id:
        raise HTTPException(status_code=404, detail="Saved thing not found")
    return item


async def _own_list(db: AsyncSession, user_id: uuid.UUID, list_id: uuid.UUID) -> SavedList:
    lst = await db.get(SavedList, list_id)
    if lst is None or lst.user_id != user_id:
        raise HTTPException(status_code=404, detail="Folder not found")
    return lst


async def _counts(db: AsyncSession, user_id: uuid.UUID) -> list[tuple[SavedList, int]]:
    rows = await db.execute(
        select(SavedList, func.count(SavedItem.id))
        .outerjoin(SavedItem, SavedItem.list_id == SavedList.id)
        .where(SavedList.user_id == user_id)
        .group_by(SavedList.id)
        .order_by(SavedList.updated_at.desc())
    )
    return list(rows.all())


@router.get("", response_model=SavedOverview | SavedSearch)
async def saved_overview(
    q: str | None = Query(default=None, max_length=200),
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """The Saved page; with `q`, the things matching its words instead."""
    if q is not None and q.strip():
        found = await saved.find_items(db, user_id, query=q, limit=SEARCH_LIMIT)
        return SavedSearch(results=[_out(item) for item in found])

    items = list(
        (
            await db.scalars(
                select(SavedItem)
                .where(SavedItem.user_id == user_id)
                .order_by(SavedItem.created_at.desc())
            )
        ).unique()
    )
    places = [i for i in items if i.list.latest_only and i.place]
    shown_as_cards = {i.id for i in places}
    lists = []
    week = _week_start()
    for lst, count in await _counts(db, user_id):
        own = [i for i in items if i.list_id == lst.id]
        if not own or all(i.id in shown_as_cards for i in own):
            continue
        week_sum = None
        if any(saved.parse_amount((i.fields or {}).get("amount"))[0] is not None for i in own):
            total = await saved.sum_items(db, user_id, list_name=lst.name, date_from=week)
            if total["count"]:
                week_sum = WeekSum(count=total["count"], totals=total["totals"])
        lists.append(SavedListOut(
            id=lst.id,
            name=lst.name,
            latest_only=lst.latest_only,
            keep_days=lst.keep_days,
            count=count,
            updated_at=lst.updated_at,
            items=[_out(i) for i in own[:SHOWN_PER_LIST]],
            week_sum=week_sum,
        ))
    latest = max(
        (i.list for i in items), key=lambda lst: lst.updated_at, default=None
    )
    return SavedOverview(
        total=len(items),
        latest_list=latest.name if latest else None,
        places=[_out(i) for i in places],
        lists=lists,
    )


@router.get("/lists", response_model=list[ListChoice])
async def saved_lists(
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """Every list (empty ones too), for "Move to…"."""
    return [_choice(lst, count) for lst, count in await _counts(db, user_id)]


@router.get("/lists/{list_id}", response_model=SavedListDetail)
async def saved_list(
    list_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    lst = await _own_list(db, user_id, list_id)
    items = list(
        (
            await db.scalars(
                select(SavedItem)
                .where(SavedItem.list_id == lst.id)
                .order_by(SavedItem.created_at.desc())
            )
        ).unique()
    )
    documents = await db.execute(
        select(Document.id, Document.title, Document.kind, Document.status, Document.pages,
               Document.created_at)
        .where(Document.user_id == user_id, Document.list_id == lst.id)
        .order_by(Document.created_at.desc())
    )
    return SavedListDetail(
        list=_choice(lst, len(items)),
        items=[_out(i) for i in items],
        documents=[FolderDocument(**row._mapping) for row in documents],
    )


async def _moment_conversation(db: AsyncSession, item: SavedItem) -> MomentConversation | None:
    conversation_id = item.conversation_id
    if conversation_id is None and item.segment_id is not None:
        # A voice request's segment, grouped into its conversation after the save
        conversation_id = await db.scalar(
            select(Segment.conversation_id).where(Segment.id == item.segment_id)
        )
    if conversation_id is None:
        return None
    conversation = await db.get(Conversation, conversation_id)
    if conversation is None:
        return None
    end = conversation.ended_at or conversation.started_at
    return MomentConversation(
        id=conversation.id,
        title=conversation.title,
        started_at=conversation.started_at,
        duration_s=int((end - conversation.started_at).total_seconds()),
    )


async def _detail(db: AsyncSession, item: SavedItem) -> SavedItemDetail:
    photo_text = None
    if item.photo_id is not None:
        photo_text = await db.scalar(select(Photo.description).where(Photo.id == item.photo_id))
    return SavedItemDetail(
        **_out(item).model_dump(),
        photo_text=photo_text,
        moment=Moment(
            at=item.created_at,
            people=item.people or [],
            request=item.request_text,
            conversation=await _moment_conversation(db, item),
        ),
    )


@router.get("/items/{item_id}", response_model=SavedItemDetail)
async def saved_item(
    item_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    return await _detail(db, await _own_item(db, user_id, item_id))


@router.patch("/items/{item_id}", response_model=SavedItemOut)
async def change_saved_item(
    item_id: uuid.UUID,
    body: ItemPatch,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """"Move to…" (to another list, started when new), a checklist's tick, a new title."""
    item = await _own_item(db, user_id, item_id)
    await saved.update_item(
        db, item, list_name=body.list, done=body.done, title=body.title
    )
    await db.commit()
    return _out(item)


@router.put("/items/{item_id}/place", response_model=SavedItemOut)
async def put_saved_place(
    item_id: uuid.UUID,
    body: PlaceBody,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """The place the phone read once opened (it was in the background when asked)."""
    item = await _own_item(db, user_id, item_id)
    place = valid_place(body.model_dump())
    if place is None:
        raise HTTPException(status_code=422, detail="Not a place on Earth")
    await saved.update_item(db, item, place=place)
    await db.commit()
    return _out(item)


@router.delete("/items/{item_id}", status_code=204)
async def delete_saved_item(
    item_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """"Found it" and "Remove from Saved": the thing only, never its photo."""
    item = await _own_item(db, user_id, item_id)
    await saved.remove_item(db, item)
    await db.commit()
    return Response(status_code=204)


# --- Folders --------------------------------------------------------------------------------


def _folder_error(exc: saved.FolderError) -> HTTPException:
    return HTTPException(status_code=exc.status, detail=str(exc))


async def _folder_out(db: AsyncSession, lst: SavedList) -> FolderOut:
    items = list(await db.scalars(
        select(SavedItem).where(SavedItem.list_id == lst.id).order_by(SavedItem.created_at.desc())
    ))
    documents = await db.scalar(
        select(func.count(Document.id)).where(Document.list_id == lst.id)
    )
    return FolderOut(
        id=lst.id, name=lst.name, kind=lst.kind, color=lst.color, auto_add=lst.auto_add,
        latest_only=lst.latest_only, keep_days=lst.keep_days, count=len(items),
        open=sum(1 for i in items if i.done_at is None), documents=documents or 0,
        latest=items[0].title if items else None, updated_at=lst.updated_at,
    )


@router.get("/folders", response_model=FoldersOut)
async def folders(
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """Every folder, empty ones too, the latest changed first."""
    lists = list(await db.scalars(
        select(SavedList).where(SavedList.user_id == user_id).order_by(SavedList.updated_at.desc())
    ))
    unfiled = await db.scalar(
        select(func.count(Document.id))
        .where(Document.user_id == user_id, Document.list_id.is_(None))
    )
    return FoldersOut(
        folders=[await _folder_out(db, lst) for lst in lists],
        unfiled_documents=unfiled or 0,
    )


@router.post("/folders", response_model=FolderOut, status_code=status.HTTP_201_CREATED)
async def create_folder(
    body: FolderIn,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    try:
        lst = await saved.create_folder(db, user_id, **body.model_dump())
    except saved.FolderError as exc:
        raise _folder_error(exc) from exc
    await db.commit()
    return await _folder_out(db, lst)


@router.patch("/folders/{list_id}", response_model=FolderOut)
async def change_folder(
    list_id: uuid.UUID,
    body: FolderPatch,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    lst = await _own_list(db, user_id, list_id)
    try:
        await saved.update_folder(db, lst, body.model_dump(exclude_unset=True))
    except saved.FolderError as exc:
        raise _folder_error(exc) from exc
    await db.commit()
    return await _folder_out(db, lst)


@router.delete("/folders/{list_id}", status_code=204)
async def delete_folder(
    list_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """The folder and its things; its documents stay, in no folder."""
    await db.delete(await _own_list(db, user_id, list_id))
    await db.commit()
    return Response(status_code=204)


@router.post(
    "/folders/{list_id}/items", response_model=SavedItemOut, status_code=status.HTTP_201_CREATED
)
async def add_to_folder(
    list_id: uuid.UUID,
    body: ItemIn,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """A thing added by hand (the same title again: that one, to do again)."""
    lst = await _own_list(db, user_id, list_id)
    title = " ".join(body.title.split())
    if not title:
        raise HTTPException(status_code=422, detail="Write what to add.")
    # shortcut: no embedding for a thing added by hand (found by its words); embed it here
    # if memory answers miss them.
    item, _ = await saved.save_item(
        db, user_id, list_name=lst.name, title=title, details=body.details,
        moment=saved.Moment(source="app"),
    )
    await db.commit()
    return _out(item)


@router.post("/folders/{list_id}/clear-done")
async def clear_done(
    list_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    lst = await _own_list(db, user_id, list_id)
    removed = await saved.clear_done(db, lst)
    await db.commit()
    return {"removed": removed}

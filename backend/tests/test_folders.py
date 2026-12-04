"""Folders: made and changed in the app, checklists ticked off and cleared, documents filed,
what a conversation mentions added, and the agent's checklists."""

import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.models.conversation import Conversation
from app.models.saved import SavedItem, SavedList
from app.services.memory import saved
from app.services.memory.folder_mentions import add_mentioned
from tests.conftest import TEST_USER_ID
from tests.test_routines_agent import _call, _ScriptedLLM, _text
from tests.test_saved_tools import _items, _run


async def _folder(client, auth_headers, **body):
    return await client.post("/api/saved/folders", headers=auth_headers, json=body)


async def test_a_folder_is_made_listed_empty_and_named_once(client, auth_headers):
    made = await _folder(
        client, auth_headers, name="Shopping", kind="checklist", color="yellow", auto_add=True,
        keep_days=7,
    )
    again = await _folder(client, auth_headers, name=" shopping ")
    wrong = await _folder(client, auth_headers, name="X", kind="board")

    assert made.status_code == 201
    assert made.json()["kind"] == "checklist" and made.json()["auto_add"] is True
    assert again.status_code == 409
    assert wrong.status_code == 422
    body = (await client.get("/api/saved/folders", headers=auth_headers)).json()
    [folder] = body["folders"]
    assert (folder["name"], folder["count"], folder["open"]) == ("Shopping", 0, 0)
    assert body["unfiled_documents"] == 0


async def test_a_checklist_is_added_to_ticked_and_cleared(client, auth_headers):
    folder = (await _folder(client, auth_headers, name="Shopping", kind="checklist")).json()
    add = f"/api/saved/folders/{folder['id']}/items"
    milk = (await client.post(add, headers=auth_headers, json={"title": "Milk"})).json()
    await client.post(add, headers=auth_headers, json={"title": "Eggs, 6"})

    ticked = await client.patch(
        f"/api/saved/items/{milk['id']}", headers=auth_headers, json={"done": True}
    )
    listed = (await client.get("/api/saved/folders", headers=auth_headers)).json()["folders"][0]
    detail = (await client.get(f"/api/saved/lists/{folder['id']}", headers=auth_headers)).json()

    assert milk["source"] == "app"
    assert ticked.json()["done_at"] is not None
    assert (listed["count"], listed["open"]) == (2, 1)
    assert detail["list"]["kind"] == "checklist"
    assert {i["title"]: i["done_at"] is not None for i in detail["items"]} == {
        "Milk": True, "Eggs, 6": False,
    }

    # Added again: to buy again
    again = (await client.post(add, headers=auth_headers, json={"title": "milk"})).json()
    assert again["id"] == milk["id"] and again["done_at"] is None

    await client.patch(f"/api/saved/items/{milk['id']}", headers=auth_headers, json={"done": True})
    cleared = await client.post(
        f"/api/saved/folders/{folder['id']}/clear-done", headers=auth_headers
    )
    assert cleared.json() == {"removed": 1}
    detail = (await client.get(f"/api/saved/lists/{folder['id']}", headers=auth_headers)).json()
    assert [i["title"] for i in detail["items"]] == ["Eggs, 6"]


async def test_a_folder_is_changed_and_deleted_with_its_things(client, auth_headers, db_session):
    folder = (await _folder(client, auth_headers, name="Vini")).json()
    await _folder(client, auth_headers, name="Libri")
    await client.post(
        f"/api/saved/folders/{folder['id']}/items", headers=auth_headers, json={"title": "Barolo"}
    )

    taken = await client.patch(
        f"/api/saved/folders/{folder['id']}", headers=auth_headers, json={"name": "Libri"}
    )
    changed = await client.patch(
        f"/api/saved/folders/{folder['id']}", headers=auth_headers,
        json={"name": "Wines", "color": "pink", "keep_days": None},
    )
    other = await client.patch(
        f"/api/saved/folders/{folder['id']}",
        headers={"Authorization": "Bearer nobody"}, json={"name": "x"},
    )

    assert taken.status_code == 409
    assert (changed.json()["name"], changed.json()["color"]) == ("Wines", "pink")
    assert other.status_code in (401, 403)
    deleted = await client.delete(f"/api/saved/folders/{folder['id']}", headers=auth_headers)
    assert deleted.status_code == 204
    assert await _items(db_session) == []


async def test_a_document_is_filed_and_stays_when_its_folder_goes(client, auth_headers):
    folder = (await _folder(client, auth_headers, name="House")).json()
    uploaded = await client.post(
        f"/api/documents?list_id={folder['id']}", headers=auth_headers,
        files={"file": ("lease.txt", b"The lease of the house.", "text/plain")},
    )
    loose = await client.post(
        "/api/documents", headers=auth_headers,
        files={"file": ("notes.txt", b"Some notes.", "text/plain")},
    )
    nowhere = await client.post(
        f"/api/documents?list_id={uuid.uuid4()}", headers=auth_headers,
        files={"file": ("x.txt", b"x", "text/plain")},
    )

    assert uploaded.json()["list_id"] == folder["id"]
    assert nowhere.status_code == 404
    detail = (await client.get(f"/api/saved/lists/{folder['id']}", headers=auth_headers)).json()
    assert [d["title"] for d in detail["documents"]] == [uploaded.json()["title"]]

    filed = await client.patch(
        f"/api/documents/{loose.json()['id']}", headers=auth_headers,
        json={"list_id": folder["id"]},
    )
    assert filed.json()["list_id"] == folder["id"]
    await client.delete(f"/api/saved/folders/{folder['id']}", headers=auth_headers)
    body = (await client.get("/api/saved/folders", headers=auth_headers)).json()
    assert body["unfiled_documents"] == 2


async def test_a_checklist_keeps_what_is_to_do_and_drops_what_was_done_long_ago(db_session):
    lst = await saved.create_folder(
        db_session, TEST_USER_ID, name="Errands", kind="checklist", keep_days=7
    )
    now = datetime.now(timezone.utc)
    for title, created, done in (
        ("Old, still to do", now - timedelta(days=30), None),
        ("Done long ago", now - timedelta(days=30), now - timedelta(days=8)),
        ("Done yesterday", now - timedelta(days=30), now - timedelta(days=1)),
    ):
        item, _ = await saved.save_item(
            db_session, TEST_USER_ID, list_name=lst.name, title=title,
            moment=saved.Moment(source="app"),
        )
        item.created_at, item.done_at = created, done
    await db_session.commit()

    assert await saved.expire_items(db_session, now) == 1
    assert sorted(i.title for i in await _items(db_session)) == [
        "Done yesterday", "Old, still to do",
    ]


class _MentionsLLM:
    def __init__(self, answer):
        self.answer = answer
        self.calls = []

    async def complete_json(self, messages, temperature=0.1):
        self.calls.append(messages)
        return self.answer


async def _conversation(db) -> Conversation:
    conversation = Conversation(
        id=uuid.uuid4(), user_id=TEST_USER_ID, started_at=datetime.now(timezone.utc)
    )
    db.add(conversation)
    await db.flush()
    return conversation


async def test_a_conversation_puts_what_it_mentions_on_the_checklists_that_take_it(db_session):
    shopping = await saved.create_folder(
        db_session, TEST_USER_ID, name="Shopping", kind="checklist", auto_add=True
    )
    await saved.create_folder(db_session, TEST_USER_ID, name="Trip", kind="checklist")
    await saved.save_item(
        db_session, TEST_USER_ID, list_name="Shopping", title="Milk",
        moment=saved.Moment(source="app"),
    )
    conversation = await _conversation(db_session)
    llm = _MentionsLLM({"add": [
        {"list": "shopping", "title": "Coffee beans"},
        {"list": "Shopping", "title": "milk"},
        {"list": "Trip", "title": "Charger"},
        {"list": "Nowhere", "title": "x"},
        "junk",
    ]})

    added = await add_mentioned(
        db_session, llm, conversation, "Sara: we're out of coffee, and of milk"
    )

    assert [i.title for i in added] == ["Coffee beans"]
    assert (added[0].source, added[0].conversation_id) == ("heard", conversation.id)
    assert added[0].list_id == shopping.id
    # Only the checklist that takes what is said was shown, with what is on it
    prompt = llm.calls[0][1].content
    assert '"Shopping": milk' in prompt and "Trip" not in prompt


async def test_without_a_checklist_that_takes_mentions_nothing_is_asked(db_session):
    await saved.create_folder(db_session, TEST_USER_ID, name="Wines")
    llm = _MentionsLLM({"add": [{"list": "Wines", "title": "x"}]})

    assert await add_mentioned(db_session, llm, await _conversation(db_session), "words") == []
    assert llm.calls == []


async def test_the_agent_makes_a_checklist_and_ticks_a_thing_off(db_session):
    made = _ScriptedLLM([
        _call("ECHO_SAVE_ITEM", list="Lisbon trip", title="Passport", checklist=True),
        _text("Done."),
    ])
    await _run(db_session, "make a list for the Lisbon trip: passport", made)
    await db_session.commit()
    [passport] = await _items(db_session)
    assert passport.list.kind == "checklist"

    ticked = _ScriptedLLM([
        _call("ECHO_UPDATE_ITEM", item_id=str(passport.id), done=True),
        _text("Ticked off."),
    ])
    await _run(db_session, "I've packed the passport", ticked)
    await db_session.commit()

    item = await db_session.scalar(select(SavedItem).where(SavedItem.id == passport.id))
    assert item.done_at is not None
    lst = await db_session.get(SavedList, passport.list_id)
    assert lst.kind == "checklist"

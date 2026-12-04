"""/api/apps: an assistant with the routines that run as it, from the catalog or made in
the app ("Write it" drafts one); what they found shows in the conversation."""

import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.main import app
from app.models.assistant import Assistant
from app.models.conversation import Conversation
from app.models.routine import Routine
from app.models.routine_run import RoutineRun
from app.routers import assistants as assistants_router
from tests.conftest import TEST_USER_ID, test_session


async def _routines(app_id) -> list[Routine]:
    async with test_session() as db:
        return list(await db.scalars(
            select(Routine)
            .where(Routine.assistant_id == uuid.UUID(app_id))
            .order_by(Routine.created_at)
        ))


async def test_the_catalog_says_what_each_app_does_and_which_are_installed(client, auth_headers):
    response = await client.get("/api/apps/catalog", headers=auth_headers)

    assert response.status_code == 200
    body = response.json()
    assert body["categories"] == ["Work", "Memory", "Health", "Learn"]
    notes = next(a for a in body["apps"] if a["key"] == "meeting_notes")
    assert notes["featured"] is True and notes["app_id"] is None
    assert [p["kind"] for p in notes["parts"]] == ["after_conversation", "scheduled", "chat"]
    assert notes["parts"][1]["when"] == "Every Friday at 17:00"

    installed = await client.post("/api/apps/catalog/meeting_notes", headers=auth_headers)
    again = await client.get("/api/apps/catalog", headers=auth_headers)
    notes = next(a for a in again.json()["apps"] if a["key"] == "meeting_notes")
    assert notes["app_id"] == installed.json()["id"]


async def test_installing_makes_the_assistant_and_its_routines_once(client, auth_headers):
    first = await client.post("/api/apps/catalog/promises", headers=auth_headers)
    second = await client.post("/api/apps/catalog/promises", headers=auth_headers)

    assert first.status_code == 201
    body = first.json()
    assert second.json()["id"] == body["id"]
    assert body["name"] == "Promises" and body["catalog_key"] == "promises"
    assert [r["schedule"]["kind"] for r in body["routines"]] == ["after_conversation", "daily"]
    routines = await _routines(body["id"])
    assert len(routines) == 2 and {r.source for r in routines} == {"app"}
    assert (await client.post("/api/apps/catalog/nope", headers=auth_headers)).status_code == 404


async def test_an_app_made_by_hand_is_changed_in_place(client, auth_headers):
    made = await client.post("/api/apps", headers=auth_headers, json={
        "name": "Workout log", "emoji": "🏋️", "summary": "Your training",
        "instructions": "You keep my workout log.",
        "routines": [
            {"instruction": "Note my workouts. If nothing, say nothing.",
             "schedule": {"kind": "after_conversation"}, "mode": "only_if"},
            {"instruction": "Sum up my week.",
             "schedule": {"kind": "weekly", "time": "19:00", "days": [7]}},
        ],
    })
    assert made.status_code == 201
    app_id = made.json()["id"]
    after, weekly = made.json()["routines"]

    changed = await client.patch(f"/api/apps/{app_id}", headers=auth_headers, json={
        "name": "Training",
        "routines": [{"id": weekly["id"], "instruction": "Sum up my week, briefly.",
                      "schedule": {"kind": "daily", "time": "20:00"}, "active": False}],
    })

    assert changed.status_code == 200
    body = changed.json()
    assert body["name"] == "Training" and body["summary"] == "Your training"
    [routine] = body["routines"]
    assert routine["id"] == weekly["id"] and routine["schedule_text"] == "Every day at 20:00"
    assert routine["instruction"] == "Sum up my week, briefly." and routine["active"] is False
    assert [r.id for r in await _routines(app_id)] == [uuid.UUID(weekly["id"])]
    assert after["id"] not in {r["id"] for r in body["routines"]}

    bad = await client.patch(f"/api/apps/{app_id}", headers=auth_headers, json={
        "routines": [{"instruction": "x", "schedule": {"kind": "daily", "time": "25:00"}}],
    })
    assert bad.status_code == 422


async def test_removing_an_app_removes_its_routines(client, auth_headers):
    app_id = (await client.post("/api/apps/catalog/promises", headers=auth_headers)).json()["id"]

    response = await client.delete(f"/api/apps/{app_id}", headers=auth_headers)

    assert response.status_code == 204
    assert await _routines(app_id) == []
    assert (await client.get("/api/apps", headers=auth_headers)).json() == []


class _Llm:
    def __init__(self, answer):
        self.answer = answer

    async def complete_json(self, messages, temperature=0.1):
        return self.answer


async def test_write_it_drafts_an_app_from_a_sentence(client, auth_headers):
    app.dependency_overrides[assistants_router.builder_llm] = lambda: _Llm({
        "name": "Workout log", "emoji": "🏋️", "summary": "Your training from what you say",
        "instructions": "You are a calm coach.",
        "after_conversation": {"instruction": "Note my workouts. If nothing, say nothing."},
        "scheduled": {"instruction": "Sum up my week.", "kind": "weekly", "time": "7pm",
                      "days": [7, 9]},
    })
    try:
        response = await client.post("/api/apps/draft", headers=auth_headers, json={
            "description": "Track my workouts and sum up my week on Sundays",
        })
    finally:
        app.dependency_overrides.pop(assistants_router.builder_llm, None)

    assert response.status_code == 200
    body = response.json()
    assert body["name"] == "Workout log"
    assert body["after_conversation"] == {
        "instruction": "Note my workouts. If nothing, say nothing.", "schedule": None,
    }
    # A time it cannot read becomes 18:00; days out of 1-7 are dropped
    assert body["scheduled"]["schedule"] == {"kind": "weekly", "time": "18:00", "days": [7]}


async def test_a_conversation_shows_what_its_apps_found(client, auth_headers):
    now = datetime.now(timezone.utc)
    app_id = (await client.post("/api/apps/catalog/promises", headers=auth_headers)).json()["id"]
    [after, _] = await _routines(app_id)
    conversation = Conversation(
        id=uuid.uuid4(), user_id=TEST_USER_ID, started_at=now - timedelta(minutes=20),
        ended_at=now - timedelta(minutes=5), title="Coffee with Marco", summary="Quote.",
        analysis_status="completed",
    )
    async with test_session() as db:
        db.add(conversation)
        await db.flush()
        db.add_all([
            RoutineRun(routine_id=after.id, user_id=TEST_USER_ID, ran_at=now, status="reported",
                       text="You promised the quote by Friday.", conversation_id=conversation.id),
            RoutineRun(routine_id=after.id, user_id=TEST_USER_ID, ran_at=now, status="nothing",
                       conversation_id=conversation.id),
        ])
        await db.commit()

    response = await client.get(f"/api/conversations/{conversation.id}", headers=auth_headers)

    assert response.status_code == 200
    [found] = response.json()["app_results"]
    assert found["app_id"] == app_id and found["app_name"] == "Promises"
    assert found["text"] == "You promised the quote by Friday."
    async with test_session() as db:
        assert (await db.get(Assistant, uuid.UUID(app_id))) is not None

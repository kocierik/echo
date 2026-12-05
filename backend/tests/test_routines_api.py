"""/api/routines: the user's routines, made in the app (or by asking Echo), changed,
paused, resumed or removed."""

import uuid
from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.models.routine import Routine
from tests.conftest import TEST_USER_ID, test_session


async def _routine(user_id=TEST_USER_ID, **values) -> Routine:
    routine = Routine(
        id=uuid.uuid4(),
        user_id=user_id,
        instruction=values.get("instruction", "dimmi che tempo fa a Milano"),
        schedule=values.get("schedule", {"kind": "daily", "time": "07:00"}),
        timezone="Europe/Rome",
        active=values.get("active", True),
        next_run_at=values.get("next_run_at", datetime.now(timezone.utc) + timedelta(hours=3)),
        source="voice",
        created_at=values.get("created_at", datetime.now(timezone.utc)),
        mode=values.get("mode", "always"),
        title=values.get("title"),
    )
    async with test_session() as db:
        db.add(routine)
        await db.commit()
    return routine


async def test_the_list_is_the_users_own_newest_first(client, auth_headers):
    old = await _routine(created_at=datetime.now(timezone.utc) - timedelta(days=2))
    new = await _routine(
        instruction="riassumi le email", schedule={"kind": "weekdays", "time": "08:30"},
        title="Email del mattino",
    )
    await _routine(user_id=uuid.uuid4())

    response = await client.get("/api/routines", headers=auth_headers)

    assert response.status_code == 200
    body = response.json()
    assert [r["id"] for r in body] == [str(new.id), str(old.id)]
    assert body[0]["schedule_text"] == "Weekdays at 08:30"
    assert body[0]["instruction"] == "riassumi le email"
    assert body[0]["title"] == "Email del mattino" and body[1]["title"] is None
    assert body[0]["active"] is True and body[0]["last_status"] is None


async def test_pausing_and_resuming_recompute_the_next_run(client, auth_headers):
    stale = datetime.now(timezone.utc) - timedelta(days=3)
    routine = await _routine(next_run_at=stale)

    paused = await client.patch(
        f"/api/routines/{routine.id}", headers=auth_headers, json={"active": False}
    )
    assert paused.status_code == 200
    assert paused.json()["active"] is False

    resumed = await client.patch(
        f"/api/routines/{routine.id}", headers=auth_headers, json={"active": True}
    )
    next_run = datetime.fromisoformat(resumed.json()["next_run_at"])
    # From now, not the stale time: it does not run at once for the days it was paused
    assert datetime.now(timezone.utc) < next_run <= datetime.now(timezone.utc) + timedelta(days=1)


async def test_delete(client, auth_headers):
    routine = await _routine()

    response = await client.delete(f"/api/routines/{routine.id}", headers=auth_headers)

    assert response.status_code == 204
    async with test_session() as db:
        assert (await db.scalars(select(Routine))).all() == []


async def test_another_users_routine_is_not_found(client, auth_headers):
    routine = await _routine(user_id=uuid.uuid4())

    patch = await client.patch(
        f"/api/routines/{routine.id}", headers=auth_headers, json={"active": False}
    )
    delete = await client.delete(f"/api/routines/{routine.id}", headers=auth_headers)

    assert patch.status_code == 404 and delete.status_code == 404


async def test_the_routines_list_has_each_mode(client, auth_headers):
    await _routine(mode="only_new")

    response = await client.get("/api/routines", headers=auth_headers)

    assert response.json()[0]["mode"] == "only_new"


async def test_a_routine_is_made_in_three_choices(client, auth_headers):
    response = await client.post("/api/routines", headers=auth_headers, json={
        "instruction": "  Tell me the weather in Milan ",
        "schedule": {"kind": "weekdays", "time": "7:00"},
        "mode": "only_if",
    })

    assert response.status_code == 201
    body = response.json()
    assert body["instruction"] == "Tell me the weather in Milan"
    assert body["schedule"] == {"kind": "weekdays", "time": "07:00"}
    assert body["schedule_text"] == "Weekdays at 07:00"
    assert body["mode"] == "only_if" and body["active"] is True and body["source"] == "app"
    listed = await client.get("/api/routines", headers=auth_headers)
    assert [r["id"] for r in listed.json()] == [body["id"]]


async def test_a_routine_that_cannot_be_made_says_why(client, auth_headers):
    for bad, words in [
        ({"instruction": " ", "schedule": {"kind": "daily", "time": "07:00"}}, "instruction"),
        ({"instruction": "x", "schedule": {"kind": "daily", "time": "25:00"}}, "HH:MM"),
        ({"instruction": "x", "schedule": {"kind": "daily", "time": "07:00"}, "mode": "loud"},
         "mode"),
    ]:
        response = await client.post("/api/routines", headers=auth_headers, json=bad)
        assert response.status_code == 422
        assert words in str(response.json()["detail"])


async def test_its_time_and_how_it_tells_you_can_change(client, auth_headers):
    routine = await _routine()

    response = await client.patch(f"/api/routines/{routine.id}", headers=auth_headers, json={
        "schedule": {"kind": "after_conversation"}, "mode": "only_new",
    })

    assert response.status_code == 200
    body = response.json()
    assert body["schedule_text"] == "After each conversation"
    assert body["mode"] == "only_new" and body["active"] is True
    bad = await client.patch(
        f"/api/routines/{routine.id}", headers=auth_headers, json={"mode": "loud"}
    )
    assert bad.status_code == 422

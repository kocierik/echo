"""PUT /device/buffer: the phone reports the wearable's buffers; each day keeps how full
its memory and microSD got, to learn whether the card is ever needed."""

from sqlalchemy import select

from app.models.device_buffer_day import DeviceBufferDay
from tests.conftest import test_session


async def _day():
    async with test_session() as db:
        return (await db.scalars(select(DeviceBufferDay))).one()


async def test_a_day_keeps_the_fullest_buffers(client, auth_headers):
    card = {"total_mb": 30000, "free_mb": 29000, "pending_kb": 900}
    first = {"memory_kb": 5000, "dropped": 2, "card": card}
    response = await client.put("/api/device/buffer", headers=auth_headers, json=first)
    assert response.status_code == 204

    # Emptier later: the peaks stay
    later = {"memory_kb": 10, "dropped": 0, "card": {**card, "free_mb": 29500, "pending_kb": 0}}
    await client.put("/api/device/buffer", headers=auth_headers, json=later)

    day = await _day()
    assert (day.max_memory_kb, day.max_dropped, day.reports) == (5000, 2, 2)
    assert (day.card_total_mb, day.min_card_free_mb, day.max_card_pending_kb) == (
        30000,
        29000,
        900,
    )


async def test_without_a_card_its_columns_stay_empty(client, auth_headers):
    body = {"memory_kb": 1, "dropped": 0}
    await client.put("/api/device/buffer", headers=auth_headers, json=body)

    day = await _day()
    assert (day.card_total_mb, day.min_card_free_mb, day.max_card_pending_kb) == (None, None, None)


async def test_numbers_out_of_range_are_refused(client, auth_headers):
    response = await client.put(
        "/api/device/buffer", headers=auth_headers, json={"memory_kb": -1, "dropped": 0}
    )
    assert response.status_code == 422

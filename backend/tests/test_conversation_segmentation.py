"""Unit tests: when a segment opens a new conversation."""

import uuid
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

from app.core.config import settings
from app.services.memory import analysis_pipeline
from app.services.memory.analysis_pipeline import assign_to_conversation, starts_new_conversation

START = datetime(2026, 10, 13, 9, 0, tzinfo=timezone.utc)
TIMEOUT = timedelta(milliseconds=settings.silence_timeout_ms)


def _conversation(started_at=START, ended_at=None):
    return SimpleNamespace(id=uuid.uuid4(), started_at=started_at, ended_at=ended_at)


def _segment(recorded_at, silence_before_ms=0, duration_ms=6000):
    return SimpleNamespace(
        user_id=uuid.uuid4(),
        recorded_at=recorded_at,
        silence_before_ms=silence_before_ms,
        duration_ms=duration_ms,
        conversation_id=None,
    )


def test_first_segment_opens_a_conversation():
    assert starts_new_conversation(None, _segment(START))


def test_close_segment_extends_the_conversation():
    latest = _conversation(ended_at=START + timedelta(seconds=30))

    assert not starts_new_conversation(latest, _segment(START + timedelta(seconds=40)))


def test_device_silence_opens_a_new_conversation():
    latest = _conversation(ended_at=START + timedelta(seconds=30))
    segment = _segment(START + timedelta(seconds=40), silence_before_ms=settings.silence_timeout_ms)

    assert starts_new_conversation(latest, segment)


def test_wall_clock_gap_opens_a_new_conversation_even_without_device_silence():
    # Background noise kept the VAD busy, so the device reports no silence
    latest = _conversation(ended_at=START + timedelta(minutes=1))
    segment = _segment(START + timedelta(minutes=1) + TIMEOUT, silence_before_ms=0)

    assert starts_new_conversation(latest, segment)


def test_conversation_is_split_after_the_maximum_duration():
    max_duration = timedelta(milliseconds=settings.max_conversation_duration_ms)
    latest = _conversation(ended_at=START + max_duration - timedelta(seconds=5))

    assert starts_new_conversation(latest, _segment(START + max_duration))


class _Result:
    def __init__(self, value):
        self.value = value

    def scalar_one_or_none(self):
        return self.value


class _FakeDb:
    def __init__(self, latest):
        self.latest = latest
        self.added = []

    async def execute(self, _query):
        return _Result(self.latest)

    def add(self, obj):
        obj.id = uuid.uuid4()
        self.added.append(obj)

    async def flush(self):
        pass


@pytest.mark.asyncio
async def test_new_conversation_records_the_segment_end():
    segment = _segment(START, duration_ms=6000)

    conversation = await assign_to_conversation(_FakeDb(None), segment)

    assert conversation.started_at == START
    assert conversation.ended_at == START + timedelta(seconds=6)
    assert segment.conversation_id == conversation.id


@pytest.mark.asyncio
async def test_late_out_of_order_segment_does_not_shrink_the_conversation():
    latest = _conversation(ended_at=START + timedelta(minutes=1))
    segment = _segment(START + timedelta(seconds=10), duration_ms=6000)

    conversation = await assign_to_conversation(_FakeDb(latest), segment)

    assert conversation is latest
    assert latest.ended_at == START + timedelta(minutes=1)


@pytest.mark.asyncio
async def test_extending_moves_the_end_forward():
    latest = _conversation(ended_at=START + timedelta(seconds=30))
    segment = _segment(START + timedelta(seconds=40), duration_ms=5000)

    await assign_to_conversation(_FakeDb(latest), segment)

    assert latest.ended_at == START + timedelta(seconds=45)


async def test_late_speech_joins_the_conversation_of_its_time(db_session):
    """Speech transcribed late (deferred by the plan's budget) goes where it was said."""
    from app.models.conversation import Conversation
    from tests.conftest import TEST_USER_ID

    morning = Conversation(
        user_id=TEST_USER_ID, started_at=START, ended_at=START + timedelta(minutes=30),
        analysis_status="completed",
    )
    afternoon = Conversation(
        user_id=TEST_USER_ID, started_at=START + timedelta(hours=6),
        ended_at=START + timedelta(hours=6, minutes=10), analysis_status="pending",
    )
    db_session.add_all([morning, afternoon])
    await db_session.commit()

    def said_at(offset):
        segment = _segment(START + offset)
        segment.user_id = TEST_USER_ID
        return segment

    assert await assign_to_conversation(db_session, said_at(timedelta(minutes=20))) is morning
    noon = await assign_to_conversation(db_session, said_at(timedelta(hours=3)))
    assert noon not in (morning, afternoon)
    assert noon.started_at == START + timedelta(hours=3)
    assert await assign_to_conversation(
        db_session, said_at(timedelta(hours=6, minutes=5))
    ) is afternoon


def test_segment_end_tolerates_missing_duration():
    assert analysis_pipeline._segment_end(_segment(START, duration_ms=None)) == START


@pytest.mark.asyncio
async def test_a_segment_without_words_never_opens_a_conversation():
    # 3 Dec: Echo on, nobody talking: noise opened four "Untitled conversation"s
    db = _FakeDb(None)
    segment = _segment(START)

    assert await assign_to_conversation(db, segment, said=False) is None
    assert segment.conversation_id is None and db.added == []

    # Inside a conversation already going, it stays part of it
    latest = _conversation(ended_at=START + timedelta(seconds=30))
    inside = _segment(START + timedelta(seconds=40), duration_ms=5000)
    assert await assign_to_conversation(_FakeDb(latest), inside, said=False) is latest
    assert inside.conversation_id == latest.id

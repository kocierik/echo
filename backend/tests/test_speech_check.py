"""A segment with no speech at all is not sent to the speech-to-text."""

import asyncio
import uuid
from types import SimpleNamespace

from app.models.transcription import Transcription
from app.services.transcription import speech_check
from app.services.transcription.transcription_enhancer import STTContext
from app.workers import stt as stt_worker
from tests.test_user_language import _SttLoopRedis


async def test_without_the_model_every_segment_is_transcribed():
    assert await speech_check.has_speech(b"\0" * 32000) is True


async def test_no_speech_is_not_paid_to_transcribe(monkeypatch):
    segment_id = uuid.uuid4()
    segment = SimpleNamespace(
        id=segment_id, user_id=uuid.uuid4(), audio_energy=10, speaker=None,
        transcription_status="processing",
    )
    added, asked = [], []

    class _Db:
        def add(self, obj):
            added.append(obj)

        async def commit(self):
            pass

    class _Factory:
        async def __aenter__(self):
            return _Db()

        async def __aexit__(self, *exc):
            return False

    async def claim(_db, _redis, _segment_id, **_):
        return segment, b""

    async def context(_db, _user_id):
        return STTContext(prompt="", keyterms=[])

    async def retry(*args, **kwargs):
        asked.append(kwargs)

    async def quiet(_pcm):
        return False

    async def classify(_db, _user_id, _energy):
        return "other"

    async def language_of(_db, _user_id):
        return "it", []

    monkeypatch.setattr(
        stt_worker, "get_stt_service",
        lambda: SimpleNamespace(transcribe=None, provider="deepgram", model="nova-3"),
    )
    monkeypatch.setattr(stt_worker, "async_session", lambda: _Factory())
    monkeypatch.setattr(stt_worker, "_claim_stt_audio", claim)
    monkeypatch.setattr(stt_worker, "segment_to_wav", lambda data: data)
    monkeypatch.setattr(stt_worker, "build_stt_context", context)
    monkeypatch.setattr(stt_worker, "retry_with_backoff", retry)
    monkeypatch.setattr(stt_worker, "has_speech", quiet)
    monkeypatch.setattr(stt_worker, "classify_segment", classify)
    monkeypatch.setattr(stt_worker, "account_languages", language_of)

    shutdown = asyncio.Event()
    await asyncio.wait_for(
        stt_worker.process_stt(_SttLoopRedis(segment_id, shutdown), shutdown), timeout=2
    )

    assert asked == []
    transcription = next(a for a in added if isinstance(a, Transcription))
    assert transcription.text.strip() in ("", "[Others]")

"""The STT comparison keeps what each service heard, clip by clip."""

import json

from app.services.transcription.stt_base import STTResult
from evals import stt


class _Heard:
    async def transcribe(self, audio, **kwargs):
        return STTResult(text="ciao a tutti", language="it")


async def test_a_run_keeps_what_each_service_heard(tmp_path, monkeypatch):
    clips = tmp_path / "clips"
    clips.mkdir()
    (clips / "a.wav").write_bytes(b"wav")
    (clips / "a.ref.txt").write_text("ciao a tutti voi", encoding="utf-8")
    (clips / "a.json").write_text(json.dumps({"user_id": None, "duration_ms": 1000,
                                              "verified": True}))
    monkeypatch.setattr(stt, "RUNS", tmp_path / "runs")
    monkeypatch.setattr(stt, "_service", lambda spec: _Heard())

    await stt.run(["fake:one"], hints=False, data=clips)

    [line] = (tmp_path / "runs").glob("*.jsonl")
    row = json.loads(line.read_text(encoding="utf-8"))
    assert row == {"service": "fake:one", "clip": "a.wav", "wer": 0.25,
                   "reference": "ciao a tutti voi", "heard": "Ciao a tutti"}


async def test_collect_corrected_takes_only_lines_corrected_in_the_app(tmp_path, monkeypatch):
    """However old: their references are already right, the rest would need correcting."""
    from datetime import datetime, timedelta, timezone

    from app.models import Segment, TranscriptionEdit
    from tests.conftest import TEST_USER_ID, test_session
    from tests.factories import make_conversation

    async with test_session() as db:
        _, (old, recent) = await make_conversation(
            db, started_at=datetime.now(timezone.utc) - timedelta(days=200),
            texts=("[You] Siems five years.", "[You] Ciao."),
        )
        for transcription in (old, recent):
            segment = await db.get(Segment, transcription.segment_id)
            segment.audio_path = str(tmp_path / f"{segment.id}.adpcm")
            (tmp_path / f"{segment.id}.adpcm").write_bytes(b"\x11" * 8000)
        db.add(TranscriptionEdit(
            transcription_id=old.id, user_id=TEST_USER_ID,
            old_text="[You] Siems five years.", new_text="[You] Since five years.",
        ))
        await db.commit()
    monkeypatch.setattr(stt, "DATA", tmp_path / "clips")
    monkeypatch.setattr(stt, "async_session", test_session)

    await stt.collect(10, corrected=True)

    [reference] = (tmp_path / "clips").glob("*.ref.txt")
    assert reference.stem == f"{old.segment_id}.ref"
    assert reference.read_text(encoding="utf-8") == "Since five years.\n"
    assert json.loads(reference.with_name(f"{old.segment_id}.json").read_text())["verified"]

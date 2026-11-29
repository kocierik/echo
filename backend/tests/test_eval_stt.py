"""The STT comparison keeps what each service heard, clip by clip."""

import json

from app.services.stt_base import STTResult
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

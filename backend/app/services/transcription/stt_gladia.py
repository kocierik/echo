"""Gladia (Paris) STT provider: upload, a job, then its result; words with their times.

Requires: GLADIA_API_KEY. A candidate to Deepgram, compared with `make eval-stt`.
Speakers come per utterance; each word takes its utterance's.
"""

import asyncio
import time

import httpx

from app.core.config import settings
from app.services.ai.usage import record_usage, wav_seconds
from app.services.transcription.stt_base import STTResult, STTService, Word, heard_language

API = "https://api.gladia.io/v2"
POLL_SECONDS = 1.0


class GladiaSTTService(STTService):
    provider = "gladia"

    def __init__(self, transport: httpx.AsyncBaseTransport | None = None):
        self.model = settings.gladia_stt_model
        self._transport = transport  # tests only

    async def transcribe(
        self,
        audio_data: bytes,
        language: str = "it",
        prompt: str | None = None,
        keyterms: list[str] | None = None,
        also: list[str] | None = None,
        diarize: bool = False,
    ) -> STTResult:
        headers = {"x-gladia-key": settings.gladia_api_key}
        body: dict = {
            "model": self.model,
            "language_config": {"languages": [language, *(also or [])],
                                "code_switching": bool(also)},
            "diarization": diarize,
        }
        if keyterms:
            body["custom_vocabulary"] = True
            body["custom_vocabulary_config"] = {"vocabulary": list(keyterms)[:100]}
        async with httpx.AsyncClient(timeout=120.0, transport=self._transport) as client:
            upload = await client.post(
                f"{API}/upload", headers=headers,
                files={"audio": ("audio.wav", audio_data, "audio/wav")},
            )
            upload.raise_for_status()
            body["audio_url"] = upload.json()["audio_url"]
            job = await client.post(f"{API}/pre-recorded", headers=headers, json=body)
            job.raise_for_status()
            job_id = job.json()["id"]
            deadline = time.monotonic() + 300
            while True:
                got = await client.get(f"{API}/pre-recorded/{job_id}", headers=headers)
                got.raise_for_status()
                data = got.json()
                if data["status"] == "done":
                    break
                if data["status"] == "error" or time.monotonic() > deadline:
                    raise RuntimeError(f"Gladia job {job_id}: {data['status']}")
                await asyncio.sleep(POLL_SECONDS)
        await record_usage("stt", self.model, input_units=wav_seconds(audio_data))
        transcription = (data.get("result") or {}).get("transcription") or {}
        words = [
            Word(w["word"].strip(), float(w["start"]), float(w["end"]), u.get("speaker"))
            for u in transcription.get("utterances") or []
            for w in u.get("words") or []
            if w.get("word", "").strip()
        ]
        languages = transcription.get("languages") or []
        return STTResult(
            text=(transcription.get("full_transcript") or "").strip(),
            language=heard_language(languages[0] if languages else None, language, also),
            words=words,
        )

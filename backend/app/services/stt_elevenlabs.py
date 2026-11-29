"""ElevenLabs Scribe STT provider: words with their times and speakers, keyterms.

Requires: ELEVENLABS_API_KEY. A candidate to Deepgram, compared with `make eval-stt`.
"""

import httpx

from app.core.config import settings
from app.services.stt_base import STTResult, STTService, Word, heard_language
from app.services.usage import record_usage, wav_seconds

API_URL = "https://api.elevenlabs.io/v1/speech-to-text"
# Scribe takes up to 1000; each at most 5 words and 50 characters
MAX_KEYTERMS = 100


class ElevenLabsSTTService(STTService):
    provider = "elevenlabs"

    def __init__(self, transport: httpx.AsyncBaseTransport | None = None):
        self.model = settings.elevenlabs_stt_model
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
        data: dict = {
            "model_id": self.model,
            "timestamps_granularity": "word",
            "tag_audio_events": "false",
            "diarize": "true" if diarize else "false",
        }
        if not also:
            data["language_code"] = language  # else Scribe detects it
        terms = [
            t for t in (keyterms or [])
            if len(t) <= 50 and len(t.split()) <= 5 and not set(t) & set("<>{}[]\\")
        ][:MAX_KEYTERMS]
        if terms:
            data["keyterms"] = terms
        async with httpx.AsyncClient(timeout=120.0, transport=self._transport) as client:
            response = await client.post(
                API_URL,
                headers={"xi-api-key": settings.elevenlabs_api_key},
                data=data,
                files={"file": ("audio.wav", audio_data, "audio/wav")},
            )
            response.raise_for_status()
        await record_usage("stt", self.model, input_units=wav_seconds(audio_data))
        body = response.json()
        speakers: dict[str, int] = {}
        words = []
        for w in body.get("words") or []:
            if w.get("type") != "word" or "start" not in w or "end" not in w:
                continue
            speaker = w.get("speaker_id")
            if speaker is not None:
                speaker = speakers.setdefault(speaker, len(speakers))
            words.append(Word(w["text"], float(w["start"]), float(w["end"]), speaker))
        return STTResult(
            text=(body.get("text") or "").strip(),
            language=heard_language(body.get("language_code"), language, also),
            confidence=body.get("language_probability"),
            words=words,
        )

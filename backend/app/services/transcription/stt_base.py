from abc import ABC, abstractmethod
from dataclasses import dataclass, field


@dataclass(frozen=True)
class Word:
    """A word heard, with when it was said (seconds from the start of the audio)."""

    text: str
    start: float
    end: float
    # Who said it (0, 1, ...), when asked to tell the voices apart (Deepgram diarize)
    speaker: int | None = None


@dataclass
class STTResult:
    text: str
    # The language heard: one of the languages asked for, else the main one
    language: str
    confidence: float | None = None
    # Each word with its time, when the service gives them (Deepgram): a conversation
    # transcribed whole is split back into its segments by them
    words: list[Word] = field(default_factory=list)


def heard_language(detected: str | None, language: str, also: list[str] | None) -> str:
    """A detected language as its base code ("en-US" -> "en") when it is one of the
    account's; otherwise the main [language]."""
    code = (detected or "").split("-")[0].split("_")[0].lower()
    return code if code in [language, *(also or [])] else language


class STTService(ABC):
    """Abstract interface for Speech-to-Text services."""

    # What a transcription records as its origin: the service that actually ran
    provider: str
    model: str

    @abstractmethod
    async def transcribe(
        self,
        audio_data: bytes,
        language: str = "it",
        prompt: str | None = None,
        keyterms: list[str] | None = None,
        also: list[str] | None = None,
        diarize: bool = False,
    ) -> STTResult:
        """Transcribe audio data to text.

        Args:
            audio_data: WAV audio bytes (16kHz, 16bit, mono).
            language: ISO 639-1 language code.
            prompt: Optional conditioning prompt to improve accuracy
                    (e.g., frequently used names, jargon).
            keyterms: Names and terms to recognize, for providers that take a list
                    rather than a prompt. A provider uses what it supports.
            also: Other languages the user hears; with any, the provider recognises
                    which of [language, *also] is spoken where it can.
            diarize: Tell the voices apart: each word with its speaker, where the
                    provider can (Deepgram).

        Returns:
            STTResult with transcribed text.
        """
        ...


def get_stt_service() -> STTService:
    """The speech-to-text service `STT_PROVIDER` names; each imported only when chosen."""
    from app.core.config import settings

    if settings.stt_provider == "openai":
        from app.services.transcription.stt_openai import OpenAISTTService

        return OpenAISTTService()
    if settings.stt_provider == "deepgram":
        from app.services.transcription.stt_deepgram import DeepgramSTTService

        return DeepgramSTTService()
    if settings.stt_provider == "elevenlabs":
        from app.services.transcription.stt_elevenlabs import ElevenLabsSTTService

        return ElevenLabsSTTService()
    if settings.stt_provider == "gladia":
        from app.services.transcription.stt_gladia import GladiaSTTService

        return GladiaSTTService()
    raise ValueError(f"Unknown STT provider: {settings.stt_provider}")

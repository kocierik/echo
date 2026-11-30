"""ElevenLabs Scribe and Gladia as speech-to-text: what is sent, and words read back."""

import json

import httpx

from app.core.config import settings
from app.services.transcription import stt_gladia
from app.services.transcription.stt_elevenlabs import ElevenLabsSTTService
from app.services.transcription.stt_gladia import GladiaSTTService


async def test_scribe_sends_the_language_and_keyterms_and_keeps_only_words(monkeypatch):
    monkeypatch.setattr(settings, "elevenlabs_api_key", "k")
    seen = []

    def answer(request: httpx.Request) -> httpx.Response:
        seen.append(request)
        return httpx.Response(200, json={
            "text": "Ciao Marco.", "language_code": "ita", "language_probability": 0.98,
            "words": [
                {"text": "Ciao", "type": "word", "start": 0.1, "end": 0.4,
                 "speaker_id": "speaker_1"},
                {"text": " ", "type": "spacing", "start": 0.4, "end": 0.45},
                {"text": "Marco.", "type": "word", "start": 0.45, "end": 0.9,
                 "speaker_id": "speaker_0"},
            ],
        })

    result = await ElevenLabsSTTService(transport=httpx.MockTransport(answer)).transcribe(
        b"wav", language="it", keyterms=["Marco", "x" * 60], diarize=True
    )

    body = seen[0].content.decode("latin-1")
    assert seen[0].headers["xi-api-key"] == "k"
    assert 'name="language_code"\r\n\r\nit' in body and 'name="diarize"\r\n\r\ntrue' in body
    assert "Marco" in body and "x" * 60 not in body
    assert result.text == "Ciao Marco."
    assert [(w.text, w.speaker) for w in result.words] == [("Ciao", 0), ("Marco.", 1)]


async def test_scribe_tries_again_without_keyterms_it_refuses(monkeypatch):
    monkeypatch.setattr(settings, "elevenlabs_api_key", "k")
    bodies = []

    def answer(request: httpx.Request) -> httpx.Response:
        bodies.append(request.content.decode("latin-1"))
        if 'name="keyterms"' in bodies[-1]:
            return httpx.Response(400, json={"detail": "invalid keyterm"})
        return httpx.Response(200, json={"text": "Ciao.", "words": []})

    result = await ElevenLabsSTTService(transport=httpx.MockTransport(answer)).transcribe(
        b"wav", language="it", keyterms=["Marco"]
    )

    assert len(bodies) == 2 and result.text == "Ciao."


async def test_scribe_detects_among_the_account_languages_in_two_letters(monkeypatch):
    monkeypatch.setattr(settings, "elevenlabs_api_key", "k")

    def answer(request: httpx.Request) -> httpx.Response:
        assert 'name="language_code"' not in request.content.decode("latin-1")
        return httpx.Response(200, json={"text": "Hi.", "language_code": "eng", "words": []})

    result = await ElevenLabsSTTService(transport=httpx.MockTransport(answer)).transcribe(
        b"wav", language="it", also=["en"]
    )

    assert result.language == "en"


async def test_gladia_uploads_runs_and_reads_words_with_their_utterance_speaker(monkeypatch):
    monkeypatch.setattr(settings, "gladia_api_key", "k")
    monkeypatch.setattr(stt_gladia, "POLL_SECONDS", 0)
    sent = {}
    polls = iter(["processing", "done"])

    def answer(request: httpx.Request) -> httpx.Response:
        assert request.headers["x-gladia-key"] == "k"
        if request.url.path == "/v2/upload":
            return httpx.Response(200, json={"audio_url": "https://api.gladia.io/file/1"})
        if request.method == "POST":
            sent.update(json.loads(request.content))
            return httpx.Response(201, json={"id": "j1", "result_url": "x"})
        status = next(polls)
        return httpx.Response(200, json={"status": status, "result": None if status != "done" else {
            "transcription": {
                "full_transcript": "Ciao Marco. Sì.",
                "languages": ["it"],
                "utterances": [
                    {"speaker": 0, "words": [{"word": " Ciao", "start": 0.1, "end": 0.4},
                                             {"word": " Marco.", "start": 0.4, "end": 0.9}]},
                    {"speaker": 1, "words": [{"word": " Sì.", "start": 1.2, "end": 1.4}]},
                ],
            },
        }})

    result = await GladiaSTTService(transport=httpx.MockTransport(answer)).transcribe(
        b"wav", language="it", keyterms=["Marco"], diarize=True
    )

    assert sent["audio_url"] == "https://api.gladia.io/file/1"
    assert sent["language_config"] == {"languages": ["it"], "code_switching": False}
    assert sent["custom_vocabulary_config"] == {"vocabulary": ["Marco"]}
    assert result.text == "Ciao Marco. Sì." and result.language == "it"
    assert [(w.text, w.speaker) for w in result.words] == [
        ("Ciao", 0), ("Marco.", 0), ("Sì.", 1),
    ]

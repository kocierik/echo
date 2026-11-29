"""make reembed-voices: new fingerprints from the kept audio, profiles rebuilt from them."""

from datetime import datetime, timezone

from sqlalchemy import select

from app.cli import reembed_voices
from app.models.segment import Segment
from app.models.voice_profile import VoiceProfile
from tests.conftest import TEST_USER_ID, test_session

DIM = 512


def _axis(i):
    v = [0.0] * DIM
    v[i] = 1.0
    return v


async def test_segments_with_audio_are_fingerprinted_and_profiles_rebuilt(tmp_path, monkeypatch):
    audio = tmp_path / "a.opus"
    audio.write_bytes(b"x")
    monkeypatch.setattr(reembed_voices, "get_voice_embedder", lambda: object())
    monkeypatch.setattr(reembed_voices, "decode_segment", lambda data: b"\0" * 32000)

    async def embed(_wav):
        return _axis(1)

    monkeypatch.setattr(reembed_voices, "embed_voice", embed)
    now = datetime.now(timezone.utc)
    async with test_session() as db:
        marco = VoiceProfile(user_id=TEST_USER_ID, name="Marco", embedding=None, sample_count=0)
        ada = VoiceProfile(user_id=TEST_USER_ID, name="Ada", embedding=None, sample_count=0)
        db.add_all([marco, ada])
        await db.flush()
        db.add_all([
            Segment(user_id=TEST_USER_ID, received_at=now, recorded_at=now, duration_ms=3000,
                    transcription_status="completed", audio_path=str(audio),
                    voice_profile_id=marco.id, voice_match="confirmed"),
            Segment(user_id=TEST_USER_ID, received_at=now, recorded_at=now, duration_ms=3000,
                    transcription_status="completed", audio_path=str(tmp_path / "gone.opus")),
        ])
        await db.commit()

    assert await reembed_voices.reembed(test_session) == (1, 1, 1)

    async with test_session() as db:
        rebuilt = (await db.scalars(select(VoiceProfile).order_by(VoiceProfile.name))).all()
    ada, marco = rebuilt
    assert ada.embedding is None
    assert marco.sample_count == 1 and float(marco.embedding[1]) == 1.0

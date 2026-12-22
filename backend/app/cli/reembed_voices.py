"""New voice fingerprints after the voice model changed (migration 049): `make reembed-voices`.

Every segment whose audio is still kept gets a fingerprint from the current model, the
way the STT worker makes one; then each voice profile is rebuilt from its confirmed
segments. A profile with none (its audio already deleted) keeps its name and waits for
the voice to be named again in a transcript. Safe to run again.
"""

import asyncio
from pathlib import Path

from sqlalchemy import select

from app.core.database import async_session
from app.models.segment import Segment
from app.models.transcription import Transcription
from app.models.voice_profile import VoiceProfile
from app.services.transcription.segment_audio import decode_segment, pcm_to_wav
from app.services.voices.voice_embedding import (
    embed_voice,
    get_voice_embedder,
    loudest_frames,
    normalize,
)


async def reembed(session_factory=async_session) -> tuple[int, int, int]:
    """(segments fingerprinted, profiles rebuilt, profiles waiting for a name)."""
    if get_voice_embedder() is None:
        raise SystemExit("No voice model: fingerprints are off")
    done = 0
    async with session_factory() as db:
        segments = (await db.scalars(
            select(Segment)
            .where(Segment.audio_path.is_not(None))
            .where(Segment.transcription_status == "completed")
        )).all()
        for segment in segments:
            path = Path(segment.audio_path)
            if not path.exists():
                continue
            pcm = decode_segment(path.read_bytes())
            embedding = await embed_voice(pcm_to_wav(loudest_frames(pcm)))
            if embedding is not None:
                segment.voice_embedding = embedding
                done += 1
        await db.flush()

        rebuilt = waiting = 0
        for profile in (await db.scalars(select(VoiceProfile))).all():
            samples = (await db.scalars(
                select(Segment.voice_embedding)
                .outerjoin(Transcription, Transcription.segment_id == Segment.id)
                # A line several spoke in teaches no one's voice
                .where(Transcription.turns.isnot(None).is_(False))
                .where(Segment.voice_profile_id == profile.id)
                .where(Segment.voice_match == "confirmed")
                .where(Segment.voice_embedding.is_not(None))
            )).all()
            if not samples:
                waiting += profile.embedding is None
                continue
            profile.embedding = normalize([sum(column) for column in zip(*samples)])
            profile.sample_count = len(samples)
            rebuilt += 1
        await db.commit()
    return done, rebuilt, waiting


def main() -> None:
    done, rebuilt, waiting = asyncio.run(reembed())
    print(f"{done} segments fingerprinted; {rebuilt} voices rebuilt from confirmed segments; "
          f"{waiting} waiting to be named again in a transcript")


if __name__ == "__main__":
    main()

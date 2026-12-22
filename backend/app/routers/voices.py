"""Known voices: the user's own (recorded for it) and people named in transcripts.

See app/services/voices/voice_profiles.py. Voice fingerprints are biometric data: profiles are
made only by the user and can be deleted here.
"""

import asyncio
import uuid
from datetime import datetime
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.auth import get_current_user_id
from app.core.database import get_db
from app.models.segment import Segment
from app.models.voice_profile import VoiceProfile
from app.services.transcription.adpcm_decoder import SAMPLE_RATE, SAMPLE_WIDTH
from app.services.transcription.segment_audio import decode_segment, pcm_to_wav
from app.services.voices.voice_embedding import get_voice_embedder
from app.services.voices.voice_profiles import (
    assign_voice,
    delete_profile,
    enroll_self,
    list_profiles,
    reject_suggestion,
)

router = APIRouter(tags=["voices"])
# Enough of a voice to tell whose it is
SAMPLE_SECONDS = 8


class VoiceProfileOut(BaseModel):
    id: uuid.UUID
    name: str
    is_self: bool
    person_id: uuid.UUID | None
    sample_count: int
    updated_at: datetime

    model_config = {"from_attributes": True}


class VoiceProfilesOut(BaseModel):
    # False when the server has no voice model: names cannot be recognised
    fingerprints_enabled: bool
    items: list[VoiceProfileOut]


class EnrollRequest(BaseModel):
    started_at: datetime
    ended_at: datetime


class EnrollOut(BaseModel):
    status: str  # "done", "waiting" or "no_speech"
    segments: int
    profile: VoiceProfileOut | None


class VoiceAssignment(BaseModel):
    is_self: bool = False
    name: str | None = Field(default=None, max_length=200)
    person_id: uuid.UUID | None = None
    # Whose voice one turn of the segment is (several spoke in it); None: the segment's
    turn: int | None = Field(default=None, ge=0)
    # Every line of the conversation that has this one's name, not this one alone
    whole_voice: bool = False


class VoiceAssignmentOut(BaseModel):
    profile: VoiceProfileOut
    relabelled: int
    learned: bool


@router.get("/voice-profiles", response_model=VoiceProfilesOut)
async def get_voice_profiles(
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    profiles = await list_profiles(db, user_id)
    return VoiceProfilesOut(
        fingerprints_enabled=get_voice_embedder() is not None,
        items=[VoiceProfileOut.model_validate(p) for p in profiles],
    )


@router.post("/voice-profiles/self/enroll", response_model=EnrollOut)
async def enroll_own_voice(
    body: EnrollRequest,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """The user read a text aloud wearing Echo between the two times: that is their voice.

    "waiting" while those segments are still being transcribed: call again.
    """
    if body.ended_at <= body.started_at:
        raise HTTPException(status_code=422, detail="ended_at must follow started_at")
    result = await enroll_self(db, user_id, body.started_at, body.ended_at)
    return EnrollOut(
        status=result.status,
        segments=result.segments,
        profile=VoiceProfileOut.model_validate(result.profile) if result.profile else None,
    )


@router.delete("/voice-profiles/{profile_id}", status_code=status.HTTP_204_NO_CONTENT)
async def remove_voice_profile(
    profile_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    profile = await db.get(VoiceProfile, profile_id)
    if profile is None or profile.user_id != user_id:
        raise HTTPException(status_code=404, detail="Voice not found")
    await delete_profile(db, profile)


async def _own_segment(db: AsyncSession, segment_id: uuid.UUID, user_id: uuid.UUID) -> Segment:
    segment = (
        await db.execute(
            select(Segment).where(Segment.id == segment_id, Segment.user_id == user_id)
        )
    ).scalar_one_or_none()
    if segment is None:
        raise HTTPException(status_code=404, detail="Segment not found")
    return segment


@router.post("/segments/{segment_id}/voice", response_model=VoiceAssignmentOut)
async def name_segment_voice(
    segment_id: uuid.UUID,
    body: VoiceAssignment,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """Whose voice this is: the user's, one of their people, or a new name. The other
    segments of the conversation with the same voice are labelled too."""
    segment = await _own_segment(db, segment_id, user_id)
    try:
        result = await assign_voice(
            db, segment, is_self=body.is_self, name=body.name, person_id=body.person_id,
            turn=body.turn, whole_voice=body.whole_voice,
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    return VoiceAssignmentOut(
        profile=VoiceProfileOut.model_validate(result.profile),
        relabelled=result.relabelled,
        learned=result.learned,
    )


@router.get("/segments/{segment_id}/voice-sample")
async def hear_segment_voice(
    segment_id: uuid.UUID,
    turn: int | None = Query(default=None, ge=0),
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """A few seconds of the segment, or of one turn of it, as WAV: to tell whose voice it
    is. 404 when its audio is no longer kept."""
    segment = await _own_segment(db, segment_id, user_id)
    path = Path(segment.audio_path) if segment.audio_path else None
    if path is None or not path.exists():
        raise HTTPException(status_code=404, detail="Audio no longer kept")
    start, end = 0.0, float(SAMPLE_SECONDS)
    if turn is not None:
        turns = (segment.transcription.turns if segment.transcription else None) or []
        # Turns written before 22/12/2026 do not say where they are
        if turn >= len(turns) or "start" not in turns[turn]:
            raise HTTPException(status_code=404, detail="Turn not found")
        start = turns[turn]["start"]
        end = min(turns[turn]["end"], start + SAMPLE_SECONDS)
    pcm = await asyncio.to_thread(lambda: decode_segment(path.read_bytes()))
    first, last = (int(at * SAMPLE_RATE) * SAMPLE_WIDTH for at in (start, end))
    return Response(
        content=pcm_to_wav(pcm[first:last]),
        media_type="audio/wav",
        headers={"Cache-Control": "private, no-store"},
    )


@router.post("/segments/{segment_id}/voice/reject", status_code=status.HTTP_204_NO_CONTENT)
async def reject_segment_voice(
    segment_id: uuid.UUID,
    user_id: uuid.UUID = Depends(get_current_user_id),
    db: AsyncSession = Depends(get_db),
):
    """Not the suggested person."""
    await reject_suggestion(db, await _own_segment(db, segment_id, user_id))

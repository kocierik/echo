"""A closed conversation transcribed again whole, its words split back into its segments.

Each segment (a sentence or two, cut by the wearable at a pause) is transcribed alone as
it arrives, so that "Ehi Echo" is answered at once. Alone, a segment has no sentences
around it: the speech-to-text guesses words and even the language ("Siems five years"
was "since five years"). Once the conversation is closed (quiet for the silence timeout)
its segments' audio goes once more as one recording, with a short silence between them,
and each word goes back to the segment it was said in. When a text changed, the
conversation is analysed again (people, promises, title and summary) as after a
correction by hand.

Asked with each word's speaker, it also tells apart the voices of a segment (up to 25 s,
several people can speak in it): each voice is recognised from its own audio, and a
segment where more than one spoke keeps its turns, who said what. Who spoke when comes
from pyannoteAI when it answers (services/transcription/diarization.py), else from Deepgram.
"""

import json
import logging
import re
import uuid
from datetime import datetime, timedelta
from pathlib import Path

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.core.config import settings
from app.models.conversation import Conversation
from app.models.segment import Segment
from app.services.ai.language import account_languages
from app.services.transcription.adpcm_decoder import CHANNELS, SAMPLE_RATE, SAMPLE_WIDTH
from app.services.transcription.diarization import diarize, with_speakers
from app.services.transcription.segment_audio import decode_segment, pcm_to_wav
from app.services.transcription.stt_base import STTService, Word
from app.services.transcription.transcription_enhancer import (
    build_stt_context,
    clean_transcription,
    speaker_prefix,
)
from app.services.voices.voice_embedding import cosine, embed_voice
from app.services.voices.voice_profiles import (
    has_voice,
    label_speaker,
    list_profiles,
    number_unknown_voices,
    rebuild_profile,
)

logger = logging.getLogger(__name__)

# Between two segments in the joined recording: a pause, so words do not run together
GAP_SECONDS = 0.5
# A conversation of one segment shorter than this is left as it is: one voice, most likely
LONE_SEGMENT_MS = 10_000
# A line named by the user is one voice's when that voice said this much of it (Omi's share)
DOMINANT_SHARE = 0.7
# Speech enough for a sure fingerprint. All of it, an hour of one voice in a two-hour
# conversation, took many minutes of CPU and over 2 GB (22/12)
VOICE_SECONDS = 60
BYTES_PER_SECOND = SAMPLE_RATE * SAMPLE_WIDTH * CHANNELS


def assign_words(words: list[Word], spans: list[tuple[float, float]]) -> list[list[Word]]:
    """The words of each span (start, end in seconds, in order): every word goes to the
    span its middle falls in, else to the nearest one (a word said across a cut)."""
    parts: list[list[Word]] = [[] for _ in spans]
    for word in words:
        middle = (word.start + word.end) / 2
        nearest = min(
            range(len(spans)),
            key=lambda i: 0 if spans[i][0] <= middle < spans[i][1]
            else min(abs(middle - spans[i][0]), abs(middle - spans[i][1])),
        )
        parts[nearest].append(word)
    return parts


def split_words(words: list[Word], spans: list[tuple[float, float]]) -> list[str]:
    """The text of each span, as `assign_words` splits the words."""
    return [" ".join(w.text for w in part) for part in assign_words(words, spans)]


def _joined(pcms: list[bytes]) -> tuple[bytes, list[tuple[float, float]]]:
    """The segments' audio with a pause between them, and where each one is."""
    gap = b"\0" * int(GAP_SECONDS * BYTES_PER_SECOND)
    joined = bytearray()
    spans: list[tuple[float, float]] = []
    for pcm in pcms:
        if joined:
            joined += gap
        start = len(joined) / BYTES_PER_SECOND
        joined += pcm
        spans.append((start, len(joined) / BYTES_PER_SECOND))
    return bytes(joined), spans


def _at(seconds: float) -> int:
    """The byte of the joined audio at `seconds` (on a sample)."""
    return int(seconds * SAMPLE_RATE) * SAMPLE_WIDTH * CHANNELS


def _clearest(parts: list[list[Word]], speaker) -> list[Word]:
    """What the speaker said in the segments where they spoke most, up to VOICE_SECONDS."""
    said = [[w for w in part if w.speaker == speaker] for part in parts]
    said.sort(key=lambda words: -sum(w.end - w.start for w in words))
    chosen: list[Word] = []
    seconds = 0.0
    for word in (w for words in said for w in words):
        if seconds >= VOICE_SECONDS:
            break
        chosen.append(word)
        seconds += word.end - word.start
    return chosen


async def _embeddings(parts: list[list[Word]], pcm: bytes) -> dict:
    """Each speaker's fingerprint, in the order they spoke."""
    return {
        speaker: await embed_voice(pcm_to_wav(b"".join(
            pcm[_at(w.start):_at(w.end)] for w in _clearest(parts, speaker)
        )))
        for speaker in dict.fromkeys(w.speaker for part in parts for w in part)
    }


def _named_by_user(segments, parts, embeddings) -> tuple[dict, set]:
    """What the user already said while the conversation was open, on the voices told
    apart now: ({speaker: profile id}, {(segment id, speaker)} the names came from).
    A line named when several spoke in it says nothing unless one of them said most of
    it: "gian" was once learned from three such mixes, and sounded like everyone."""
    votes: dict = {}
    sources = set()

    def vote(segment, speaker, profile_id, seconds):
        by_profile = votes.setdefault(speaker, {})
        by_profile[profile_id] = by_profile.get(profile_id, 0.0) + seconds
        sources.add((segment.id, speaker, profile_id))

    for segment, part in zip(segments, parts):
        seconds: dict = {}
        for word in part:
            seconds[word.speaker] = seconds.get(word.speaker, 0.0) + word.end - word.start
        if not seconds:
            continue
        named = [t for t in segment.transcription.turns or []
                 if t.get("confirmed") and t.get("profile_id") and t.get("embedding")]
        heard = [s for s in seconds if embeddings[s] is not None]
        for turn in named if heard else []:
            speaker = max(heard, key=lambda s: cosine(embeddings[s], turn["embedding"]))
            vote(segment, speaker, turn["profile_id"], seconds[speaker])
        if not named and segment.voice_match == "confirmed" and segment.voice_profile_id:
            speaker = max(seconds, key=seconds.__getitem__)
            if seconds[speaker] >= DOMINANT_SHARE * sum(seconds.values()):
                vote(segment, speaker, str(segment.voice_profile_id), seconds[speaker])
    pins = {speaker: max(v, key=v.__getitem__) for speaker, v in votes.items()}
    return pins, {(sid, speaker) for sid, speaker, pid in sources if pins[speaker] == pid}


async def _relearn(db, conversation, segments, pins, embeddings) -> None:
    """The voices named in this conversation learned again, from the voice told apart
    instead of from the line that was tapped."""
    named = {str(s.voice_profile_id) for s in segments
             if s.voice_match == "confirmed" and s.voice_profile_id}
    named |= {t["profile_id"] for s in segments for t in s.transcription.turns or []
              if t.get("confirmed") and t.get("profile_id")}
    for profile in await list_profiles(db, conversation.user_id):
        if str(profile.id) in named:
            await rebuild_profile(
                db, profile, closing=conversation.id,
                heard=[embeddings[s] for s, pid in pins.items()
                       if pid == str(profile.id) and embeddings[s] is not None],
            )


async def _voices(db, user_id, segments, parts, embeddings, match_from, pins=None) -> dict:
    """Who each speaker is, recognised from all they said:
    {speaker: {"speaker": "self"|"other", "profile_id": str|None, "group": int|None,
    "embedding": [...]|None}}. The fingerprint stays with the turns: the user can then
    say whose voice one turn is (voice_profiles.assign_voice). `pins`: who the user said
    a speaker is, {speaker: profile id}."""
    everyone = await list_profiles(db, user_id)
    has_self = any(p.is_self and has_voice(p) for p in everyone)
    margin = settings.voice_match_margin
    speakers = list(embeddings)
    by_id = {str(p.id): p for p in everyone}
    matched: dict = {
        index: by_id[pins[speaker]]
        for index, speaker in enumerate(speakers)
        if pins and pins.get(speaker) in by_id
    }
    profiles = [p for p in everyone if has_voice(p) and p not in matched.values()]
    # Each profile goes to one voice only, the closest first
    pairs = sorted(
        (
            (cosine(profile.embedding, embedding), index, profile)
            for index, embedding in enumerate(embeddings.values())
            if embedding is not None and index not in matched
            for profile in profiles
        ),
        key=lambda pair: -pair[0],
    )
    # A voice too close to two profiles is neither's (Omi's margin)
    ranked: dict = {}
    for similarity, index, _ in pairs:
        ranked.setdefault(index, []).append(similarity)
    ambiguous = {
        index for index, sims in ranked.items()
        if len(sims) > 1 and sims[0] - sims[1] < margin
    }
    for similarity, index, profile in pairs:
        if similarity < match_from:
            break
        if index not in ambiguous and index not in matched and profile not in matched.values():
            matched[index] = profile

    voices: dict = {}
    unknown: list = []
    for index, speaker in enumerate(speakers):
        profile = matched.get(index)
        embedding = embeddings[speaker]
        voice = {
            "speaker": "other", "profile_id": None, "group": None,
            "embedding": None if embedding is None else [round(float(x), 5) for x in embedding],
        }
        if profile is not None:
            voice["speaker"] = "self" if profile.is_self else "other"
            voice["profile_id"] = str(profile.id)
        elif not has_self and _mostly_self(speaker, segments, parts):
            voice["speaker"] = "self"  # no own voice yet: as the loudness rule said
        else:
            unknown.append(speaker)
        voices[speaker] = voice
    # Numbered even alone: naming one of its lines names them all (the transcript says
    # "Person 2" only when there are two or more)
    for number, speaker in enumerate(unknown, start=2):
        voices[speaker]["group"] = number
    return voices


def _mostly_self(speaker, segments, parts) -> bool:
    """Most of the speaker's words are in segments the loudness rule said were the user's."""
    said = [s.speaker for s, part in zip(segments, parts) for w in part if w.speaker == speaker]
    return said.count("self") * 2 > len(said)


def _turns(words: list[Word], voices: dict, offset: float = 0.0) -> list[tuple]:
    """The words one voice said in a row as one turn: [(speaker, turn)], those with
    nothing said left out. "start" and "end" are seconds from `offset`, the segment's
    start: where the voice can be heard."""
    turns: list[tuple] = []
    for word in words:
        voice = voices[word.speaker]
        if turns and all(turns[-1][1][k] == v for k, v in voice.items()):
            turns[-1][1]["text"] += f" {word.text}"
        else:
            turns.append((word.speaker, {
                **voice, "text": word.text, "start": round(max(0.0, word.start - offset), 2),
            }))
        turns[-1][1]["end"] = round(max(0.0, word.end - offset), 2)
    for _, turn in turns:
        turn["text"] = clean_transcription(turn["text"])
    return [(speaker, turn) for speaker, turn in turns if turn["text"]]


async def segment_turns(db: AsyncSession, segment: Segment, words: list[Word], pcm: bytes):
    """A segment where several spoke, split into its turns as soon as it is transcribed:
    each voice recognised from what it said in this segment. None with one voice.

    Unknown voices are told apart but not numbered: "Person 2" is the same person only
    across a whole conversation, which is read again when it closes (`retranscribe`).
    """
    if any(w.speaker is None for w in words) or len({w.speaker for w in words}) < 2:
        return None
    voices = await _voices(
        db, segment.user_id, [segment], [words], await _embeddings([words], pcm),
        settings.voice_match_threshold,
    )
    turns = [turn for _, turn in _turns(words, voices)]
    if len(turns) < 2:
        return None
    for turn in turns:
        turn["group"] = None
    return turns


async def retranscribe(db: AsyncSession, conversation: Conversation, stt: STTService) -> bool:
    """The conversation's segments transcribed again as one recording; True when a
    segment's text changed. Its unknown voices are then told apart: by each word's
    speaker when the service gives it, else by the segments' fingerprints."""
    changed, told_apart = await _transcribe_again(db, conversation, stt)
    if not told_apart:
        await number_unknown_voices(db, conversation.id)
    return changed


def _said(text: str | None) -> bool:
    """Words were heard: not "" nor a speaker's mark alone ("[Others] ")."""
    return bool(re.sub(r"^\[[^\]]*\]\s*", "", text or "").strip())


async def _transcribe_again(db, conversation, stt) -> tuple[bool, bool]:
    """(a text changed, the voices were told apart by speaker). A conversation of one
    short segment, or whose audio is gone, stays as it is. Segments where nothing was
    heard are left out: noise was 58% of the minutes read again (November 2026), paid for
    a second time, and pyannoteAI too, for nothing."""
    segments = list(await db.scalars(
        select(Segment)
        .options(selectinload(Segment.transcription))
        .where(Segment.conversation_id == conversation.id)
        .where(Segment.transcription_status == "completed")
        .order_by(Segment.recorded_at)
    ))
    segments = [
        s for s in segments
        if s.transcription is not None and _said(s.transcription.text)
        and s.audio_path and Path(s.audio_path).exists()
    ]
    if not segments or (len(segments) == 1 and segments[0].duration_ms < LONE_SEGMENT_MS):
        return False, False

    pcm, spans = _joined([decode_segment(Path(s.audio_path).read_bytes()) for s in segments])
    stt_context = await build_stt_context(db, conversation.user_id)
    language, others = await account_languages(db, conversation.user_id)
    result = await stt.transcribe(
        pcm_to_wav(pcm),
        language=language,
        also=others or None,
        prompt=stt_context.prompt or None,
        keyterms=stt_context.keyterms,
        diarize=True,
    )
    if not result.words:
        return False, False  # a service without word times (OpenAI): the segments stay

    # Who spoke when: pyannoteAI when it answers (far fewer words to the wrong person),
    # else Deepgram's own speakers
    turns = await diarize(pcm_to_wav(pcm))
    words = with_speakers(result.words, turns) if turns else result.words
    parts = assign_words(words, spans)
    changed = False
    for segment, part in zip(segments, parts):
        text = clean_transcription(" ".join(w.text for w in part))
        if not text:
            continue  # nothing heard here this time: what was heard before stays
        new = f"{speaker_prefix(segment.speaker)}{text}"
        if new != segment.transcription.text:
            segment.transcription.text = new
            segment.transcription.language = result.language
            changed = True

    if any(w.speaker is None for w in words):
        return changed, False
    embeddings = await _embeddings(parts, pcm)
    pins, sources = _named_by_user(segments, parts, embeddings)
    await _relearn(db, conversation, segments, pins, embeddings)
    voices = await _voices(
        db, conversation.user_id, segments, parts, embeddings,
        settings.voice_whole_match_threshold, pins,
    )
    for segment, part, (start, _) in zip(segments, parts, spans):
        turns = _turns(part, voices, start)
        if len(turns) >= 2:
            for speaker, turn in turns:
                if (segment.id, speaker) in sources:
                    turn["confirmed"] = True
            segment.transcription.turns = [turn for _, turn in turns]
            # Its turns say who spoke: the mix of their voices is no one's
            segment.voice_profile_id = segment.voice_match = None
            segment.voice_similarity = segment.voice_group = segment.voice_embedding = None
            continue
        segment.transcription.turns = None
        if not turns:
            continue
        speaker, voice = turns[0]
        confirmed = segment.voice_match == "confirmed" and segment.voice_profile_id is not None
        if confirmed and str(segment.voice_profile_id) != voice["profile_id"]:
            continue  # the user said who it is
        # One voice: recognised from all it said, surer than from this segment alone
        if embeddings[speaker] is not None:
            segment.voice_embedding = embeddings[speaker]
        if confirmed:
            continue
        segment.voice_profile_id = uuid.UUID(voice["profile_id"]) if voice["profile_id"] else None
        segment.voice_match = "auto" if voice["profile_id"] else None
        segment.voice_similarity = None
        segment.voice_group = voice["group"]
        if segment.speaker != voice["speaker"]:
            label_speaker(segment, voice["speaker"])
            changed = True
    return changed, True


def closed_before(now: datetime) -> datetime:
    """A conversation quiet since before this is closed (as for its summary)."""
    return now - timedelta(milliseconds=settings.silence_timeout_ms)


async def conversations_to_retranscribe(db: AsyncSession, now: datetime, limit: int):
    """Closed, analysed, not yet read whole; the oldest first. Not while its speech is
    still arriving (the card's backlog comes late, a segment at a time) or waiting to be
    transcribed: it would be read with half of it missing."""
    arriving = (
        select(Segment.id)
        .where(Segment.conversation_id == Conversation.id)
        .where(or_(
            Segment.received_at >= closed_before(now),
            Segment.transcription_status.in_(("pending", "processing")),
        ))
        .exists()
    )
    return list(await db.scalars(
        select(Conversation)
        .where(Conversation.retranscribed_at.is_(None))
        .where(Conversation.analysis_status == "completed")
        .where(func.coalesce(Conversation.ended_at, Conversation.started_at) < closed_before(now))
        .where(~arriving)
        .order_by(Conversation.started_at.asc())
        .limit(limit)
        .with_for_update(skip_locked=True)
    ))


async def mark_reanalysis(redis_client, conversation_id: uuid.UUID, now: datetime) -> None:
    """Queues the conversation's analysis again, as a correction by hand does."""
    requested_at = now.isoformat()
    await redis_client.set(f"reanalysis:latest:{conversation_id}", requested_at)
    await redis_client.lpush(
        "queue:reanalysis",
        json.dumps({"conversation_id": str(conversation_id), "requested_at": requested_at}),
    )

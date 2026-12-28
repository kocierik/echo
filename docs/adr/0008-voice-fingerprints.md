# Voice fingerprints on the server to tell speakers apart

Echo used to call a segment "You" or "Others" from its loudness (the wearer is closest to the
microphone), which often failed. Every segment now gets a voice fingerprint (a 256-number
speaker embedding) while its audio exists, and the user can teach Echo their own voice and the
voices of the people around them.

## Decision

- **Model**: WeSpeaker ResNet34 trained on VoxCeleb (multilingual), run on the CPU through
  sherpa-onnx (~43 MB library, ~26 MB model, ~2 s for a 5 s segment beside the transcription).
  The model is downloaded into the Docker image and checked against its SHA-256; without it
  fingerprints are off and the energy rule stays.
- **Own voice**: recorded in Settings → Voices (the user reads a text aloud wearing Echo; the
  segments recorded meanwhile become the profile) and refined by every transcript correction
  to "You".
- **Other voices**: named in a transcript ("Who is speaking?": me, one of the People, or a new
  name). The profile is created or refined from that segment and the conversation's other
  segments with the same voice are labelled too.
- **Recognition**: cosine similarity to the profiles. From `VOICE_MATCH_THRESHOLD` (0.6) the
  voice is that profile's; from `VOICE_SUGGEST_THRESHOLD` (0.45) the transcript asks "Marco?"
  with ✓/✗. With the user's own profile, anything else is "Others"; without it, the energy
  rule decides.
- **Text format unchanged**: transcripts keep the `[You]`/`[Others]` tags (the voice-command
  parser and the app rely on them); names live in `segments.voice_profile_id` and are returned
  as `speaker_name` by the conversation endpoint.

## Considered Options

- **OpenAI `gpt-4o-transcribe-diarize`** with reference clips: at most 4 known people per
  request, no prompt with known names, and the reference voices sent with every request.
- **Deepgram diarization**: speakers separated within a request only, no persistent voices.
- **PyTorch models (SpeechBrain ECAPA)**: same idea, but hundreds of MB more in the image.

## Consequences

- Fingerprints are biometric data (a special category under GDPR) of people who did not
  consent. They stay on the user's server, profiles exist only when the user records or names
  a voice, and every profile can be deleted from the app; segment fingerprints go with their
  conversation.
- Thresholds were set on synthetic voices; they must be calibrated on real recordings.
- A segment (up to 6 s) can hold more than one voice; it gets the voice that dominates it.

## Update (2026-11-22)

Real recordings showed that through the pendant's one microphone every voice scores about
0.75–0.8 against every other: the newest profile won whole days of segments. Since then:

- **The pendant's sound is taken away.** Fingerprints are compared after subtracting the mean
  of the user's last 300 segment fingerprints (`voice_context`); the user's and another voice
  went from 0.75 to −0.20. Thresholds for centered fingerprints: `voice_centered_*` in
  `core/config.py`.
- **Loudness.** A segment among the user's loudest 15% is never given automatically to someone
  else; with no sure voice, it is the user's.
- **No mass renaming.** Naming one segment renames the others of the conversation only when
  they sound clearly more like that voice than any other.
- **Two voices in one segment** (segments now last up to 25 s). Deepgram's diarization splits
  a segment into turns when it can; when it hears one voice, a segment with at least three
  4 s windows is split in two when its windows fall into two groups whose average voices are
  less alike than `voice_split_below` (−0.10). Measured on real audio: 11 of 15 joined pairs of
  two people split, 7 of 55 long one-voice segments. Each turn can be named.

Thresholds are still set on few corrections and two voices; corrections by hand on
conversations with more people are what will tune them.

## Update (2026-11-28)

The fingerprint split of 22/11 is gone: on two AMI meetings with known speakers (single
distant microphone, four people) it made the error worse or left it unchanged. Measured as
words given to the wrong person: Deepgram's diarization 9-17%, pyannoteAI precision-2
0.9-2.2% (precision-3 about the same), segment fingerprints grouped by Echo 37-52%.
So when a conversation closes its audio goes to pyannoteAI once
(`services/transcription/diarization.py`), each word takes the speaker speaking while it was said, and
each speaker is then recognised from all it said against the user's own fingerprints, which
stay on Echo's server. Without `PYANNOTE_API_KEY`, or when pyannoteAI fails, Deepgram's
speakers are used as before. The conversation's audio is uploaded to pyannoteAI (France)
and kept there 24-48 hours.

## Update (2026-11-28, later): a better model, and no centering

Eight sherpa-onnx models compared on AMI turns of one speaker (2-8 s, the loudest frames
as Echo uses them) and on the pendant's audio of 28/11 (labels from pyannoteAI): equal error
rate, WeSpeaker ResNet34 (used until now) 39% on AMI and 36% through the pendant;
3D-Speaker CAM++ 9.7% and 14%, at half the CPU. CAM++ (512 numbers) replaces it; migration
049 drops the old fingerprints, which cannot be compared with the new ones, keeps the
profiles' names, and `make reembed-voices` rebuilds what the kept audio allows.

Removing the mean of the recent fingerprints (22/11) made every model worse (36% to 46%
for ResNet34, 14% to 39% for CAM++): the mean is mostly the most frequent voice, so taking
it away took that voice's identity away. Fingerprints are compared raw again, with
thresholds measured through the pendant: one voice scored a median 0.45, two voices 0.16
(95% under 0.32); match 0.40, suggest 0.28, margin 0.08.

## Update (2026-12-22): names are learned from a voice, not from a line

A day of real use (20-21/12, up to five people) showed pyannoteAI telling the voices apart
well and Echo naming them wrong. The user's voice was "Giulia", "luca" and "Person 2",
never "You". The cause: a name given to a live line taught the whole line. "luca" was learned
from three 25 s lines where two or three people spoke, so the profiles sounded like each
other (0.68-0.77) and 373 lines were only a suggestion. One clean sample of the user's voice
from 28/11 finds it in the seven later conversations it is in (0.68-0.96, the next voice at
most 0.75).

- **A fingerprint takes a minute of a voice** (`VOICE_SECONDS`), where it speaks most: an hour
  of it took many minutes of CPU and over 2 GB.
- **When a conversation closes**, a line the user named names the voice that said at least
  70% of it (`DOMINANT_SHARE`); a mix names no one. The profile is learned again
  (`rebuild_profile`) from the whole voice, once per conversation.
- **A voice has one name in a closed conversation.** Naming a line no longer looks for alike
  lines there: the voices were told apart from all they said.
- **A voice of a whole conversation** needs 0.60 to be recognised
  (`voice_whole_match_threshold`), a single live line still 0.40.
- **A wrong name is corrected for the whole voice** ("Change" in "Who was there?",
  `whole_voice`), and the wrong profile forgets it. A few seconds of each voice can be heard
  (`GET /segments/{id}/voice-sample`), while the audio is kept.
- **The model reads the names** (`spoken_lines`): "[Marco] " instead of "[Others] " in the
  summary, the extraction and the search passages, only for a voice recognised or confirmed.
  A summary is written again when a voice in it gets another name. It also reads up to
  120,000 characters: with 3,000, two hours were summarized from their first minutes.
- **Only voices that matter are asked about** (`judge_conversation`): in 61 conversations there
  were 37 unknown voices, and five worth a name. What a voice said never names it by itself:
  "Marco, look" is said by someone else, and a wrong name spoils a profile.

Omi (BasedHardware/omi, read 22/12) does the same where it matters: samples only where one
speaker says 70% of the words, a margin between the two closest voices, a clip to ask who it
is. Not taken: profiles made for voices nobody named, which would keep fingerprints of
strangers.

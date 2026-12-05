# ElevenLabs Scribe for transcription

**Update 05/12:** production is back on Deepgram Nova-3 (`STT_PROVIDER=deepgram`). The account was on
ElevenLabs' free plan: its 10,000 credits ran out on 04/12, every request came back 401
`quota_exceeded`, and 309 segments failed until they were retried on Deepgram. Scribe stays the
choice on quality; going back needs a paid plan, then the one `.env` line.

Echo transcribed with Deepgram Nova-3 since October: fast, with word times and speakers, and
known names as keyterms. On 28/11 its multilingual mode wrote Italian as Croatian and Persian,
and the providers had never been compared on Italian.

## Decision

- **ElevenLabs Scribe v2** (`STT_PROVIDER=elevenlabs`, `services/transcription/stt_elevenlabs.py`) from
  30/11. On Italian with references said word for word it made 11.0% word errors on YODAS and
  9.6% on podcasts, against Deepgram's 17.5% and 11.5%; it is the fastest (~1.2 s a clip) and the
  cheapest (~$0.20 an hour against $0.26). Results in [MODEL-EVALUATION.md](../MODEL-EVALUATION.md).
- One language by default (`language_code`); with other languages on the account Scribe
  detects, and its three-letter code is read as the account's two-letter one, else the main.
- Up to 100 keyterms (Scribe takes at most 5 words and 50 characters each); refused, the
  segment is sent again without them, as with Deepgram.
- Deepgram and Gladia stay behind the same interface ([0004](0004-provider-abstraction-layer.md)):
  going back is one line in `.env`. Not Gladia: it translates English speech into Italian.
- Who speaks when, in a closed conversation, stays with pyannoteAI ([0008](0008-voice-fingerprints.md)).

## Consequences

- The pendant's speech goes to ElevenLabs (USA) instead of Deepgram (USA): its data-use setting
  must be off on the account. Gladia (Paris) would keep it in Europe at the cost above.
- Not yet measured on the pendant's audio, noisier than every test set: lines corrected in the
  app make that comparison (`make eval-stt-collect`, then `make eval-stt`).
- `make usage` prices Scribe from a third-party list price; ElevenLabs bills in plan credits.

# Model evaluation

How Echo's models are chosen, and the latest results. Run the evaluations again before
changing a model in `.env`: they call the real APIs (a few cents per run).

```bash
make eval-llm MODEL=gpt-6-luna EFFORT=low SUITE=all              # every suite, chat completions
make eval-llm MODEL=gpt-6-luna EFFORT=low API=responses SUITE=tools
make eval-stt-collect                                          # save recent clips (audio lives COMPLETED_AUDIO_RETENTION_HOURS: a year while testing)
make eval-stt-collect CORRECTED=1                              # only the lines corrected in the app, however old
make eval-stt PROVIDERS=elevenlabs:scribe_v2,deepgram:nova-3,gladia:solaria-1
# a public set instead of your clips (wav + .ref.txt + .json per clip), without your names as hints:
docker compose run --rm -v /path/to/clips:/clips:ro dev python -m evals.stt run --data /clips --no-hints --providers ...
```

- **compat**: the four calls Echo makes (completion with a temperature, JSON mode, tools,
  streaming). A model that fails one cannot replace the current one without code changes.
- **extraction**: entities from Italian sentences, `backend/evals/cases/extraction.json`
  (dates resolved from Wednesday 2026-10-14, vague wishes and "Echo, …" commands left out,
  known people kept as people).
- **routing**: the intent check of a chat request (memory, app, or "not connected"),
  `backend/evals/cases/routing.json`.
- **answers**: memory answers streamed from a given context, `backend/evals/cases/answers.json`:
  the answer holds the expected facts, uses the question's language, and says so when the
  memory has nothing. Reports the time to the first piece and to the whole answer.
- **tools**: the agent's first tool call against fake Composio tools plus `search_memory`,
  `backend/evals/cases/tools.json` (nothing is executed).
- **stt**: word error rate of each service on clips saved from your own use, against
  references you correct by hand in `backend/evals/data/stt/*.ref.txt` (git-ignored). A
  correction made in the app becomes a verified reference; `CORRECTED=1` collects only those. Completed audio is deleted after
  `COMPLETED_AUDIO_RETENTION_HOURS`: a year on this server while testing (it applies from 05/12;
  before, docker-compose.yml forced 24 h, so there is no pendant audio from before 04/12). Every run keeps what each
  service heard, clip by clip, in `backend/evals/data/stt-runs/<time>.jsonl`: wrong references show up
  there (every service far off) without paying for the run again.

## Deadlines (OpenAI deprecations page, 2026-10-14)

| Model | Used for | Shut down | Replacement |
|---|---|---|---|
| `gpt-4o`, `gpt-4o-mini` | every LLM call | 2027-01-14 | `gpt-6-luna` |
| `gpt-4o-transcribe` | STT when `STT_PROVIDER=openai` (this server uses Deepgram) | 2027-02-26 | `gpt-transcribe` |

## Results, 2026-10-14

One run per model: directional, not statistical. Extraction has 14 cases, routing 10, answers 6,
tools 6.

| Model | Reasoning · API | compat | extraction | routing | answers | tools |
|---|---|---|---|---|---|---|
| `gpt-4o-mini` (analysis before) | — · chat | 4/4 | 10/14 · 1.1 s | 7/10 | | |
| `gpt-4o` (chat before) | — · chat | | | 9/10 → **10/10** | 6/6 · 1.5 s | 6/6 |
| `gpt-6-luna` | none · chat | 4/4 | 11/14 · 1.4 s | 7/10 → **10/10** · ~1 s | | |
| `gpt-6-luna` | low · chat | tools fail | **13/14** · 2.6 s | 9/10 → **10/10** · 3.0 s | | |
| `gpt-6-luna` | low · responses | 4/4 | | | 6/6 · 1.9 s | 6/6 |
| `gpt-6.1-sol` | low · responses | 4/4 | | | | |
| `gpt-5-nano` | minimal · chat | | | 9/10 · 0.9 s | | |
| `gpt-6-luna`, `gpt-6.1-sol` | (temperature) | 0/4 | | | | |

"→" is the same model after the routing prompt fix below. Answers: average time to the whole
answer; the first case of every run also pays for opening the connection.

Decisions (2026-10-14), now the defaults:
- **Analysis** (extraction, summaries, digest): `gpt-6-luna`, low reasoning, chat completions.
- **Chat answers and the actions agent**: `gpt-6-luna`, low reasoning, Responses API. Same
  results as `gpt-4o`, about 0.4 s slower per answer, at about a twentieth of the token price.
- **Intent check**: `gpt-6-luna` without reasoning (`none`), chat completions: it runs before
  every request, so it must be fast, and it reaches 10/10 at ~1 s.

Findings:
- The gpt-6 models reject any temperature but 1, so they need `LLM_*_REASONING_EFFORT` (no
  temperature is sent then). On chat completions function tools work only with `none`; the
  Responses API runs them with reasoning. `gpt-6.1-sol` has no `none`.
- Moving to the Responses API needed `openai` 2.x: the old `openai==1.51` pin was ours, not
  Composio's (`composio` 0.15–0.22 accept it).
- "Not connected" routing (Slack, Notion) failed with every model: the prompt now says that a
  request for an app that is not connected still names it, and Echo asks to connect it.
- Live latency of the intent check was 6–9 s because every request built a new OpenAI client
  and opened a new connection. The LLM and embedding services are now built once per process:
  a memory answer takes ~1.5 s end to end once warm. The first requests after a restart still
  pay for the connection.
- Vision (2026-10-14, one synthetic sign with text): `gpt-6-luna` reads the text verbatim and
  answers in the language of the question with every setting tried; chat completions take ~2.5 s
  per photo (the Responses API took longer on the first call). Default: low reasoning, chat
  completions. Real photos from the wearable still have to be judged.
- STT: see "Speech to text, 2026-11-28/30" below.

## Speech to text, 2026-11-28/30

Italian only, no names as hints, word error rate (lower is better); the average of the clips.

| Service | YODAS, 34 clips | Podcasts, 32 clips | VoxPopuli, 40 clips | s/clip | $/hour |
|---|---|---|---|---|---|
| `elevenlabs:scribe_v2` | **11.0%** | **9.6%** | 22.3% | **1.2** | **0.20** |
| `gladia:solaria-1` | 16.1% | 10.3% | **21.4%** | 3.0–3.7 | 0.27 |
| `deepgram:nova-3` | 17.5% | 11.5% | 23.7% | 1.4–1.7 | 0.26 |
| `openai:gpt-4o-transcribe` | | 21.1% | 19.5% | 1.3–2.5 | 0.36 |

- **YODAS** (`espnet/yodas`, `it000`: YouTube videos under a CC licence with captions uploaded by
  their authors, CC BY 3.0): ~18 s from each of 39 videos whose captions look written by a person.
  5 clips were dropped after the run, every service far off: a song, a letter shown without speech,
  and two English videos with Italian captions (39 clips: Gladia 24.7%, Deepgram 28.1%, ElevenLabs 29.9%).
- **Podcasts**: 4 Italian YouTube videos with hand-made captions, 30 s clips on caption
  boundaries, captions showing on-screen text left out. Downloaded for this test and deleted after.
- **VoxPopuli** (CC0, European Parliament, 20 speakers): the references are the edited minutes and
  the clips run past them, so every service looks worse than it is.
- Prices are list prices read from third-party comparisons on 2026-11-29, not the providers' pages.

Decision (2026-11-30): **ElevenLabs Scribe v2** transcribes (`STT_PROVIDER=elevenlabs`). It made
the fewest errors on the two sets with references said word for word, is the fastest and the
cheapest. Not yet measured on the pendant's audio: the comparison on corrected pendant lines decides
whether it stays.

Since 2026-12-05 the server is back on **Deepgram Nova-3**: ElevenLabs' free credits ran out
([ADR 0012](adr/0012-elevenlabs-scribe-transcription.md)). The pendant's audio is now kept a year, so
the comparison on corrected pendant lines can run on Scribe, Deepgram and Gladia alike.

Findings:
- **Gladia translates.** Asked for Italian, it wrote English speech as Italian sentences; Scribe
  wrote the English, Deepgram nothing. In Echo that would invent Italian lines from a conversation in
  English nearby. It is also the slowest (upload, job, polling).
- **OpenAI** was the best on VoxPopuli and the worst on the podcasts, probably leaving parts of the
  longer clips out (not checked); it gives no word times, which the speakers and the conversation
  re-reading need, so it cannot replace the others.
- A keyterm Scribe refuses fails the request: Echo then sends it again without keyterms.
- Diarization (who speaks when) is measured apart, on AMI meetings: pyannoteAI precision-2 gives
  1-2% of words to the wrong person, Deepgram 9-17% ([ADR 0008](adr/0008-voice-fingerprints.md)).
  No open Italian set says who speaks when: KIParla's audio is for non-profit research on request.

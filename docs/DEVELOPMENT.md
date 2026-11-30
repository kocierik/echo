# Development Guide

Setup, daily commands and troubleshooting. The [README](../README.md) has the architecture, the
API reference and the configuration table; [PROJECT-STATUS.md](PROJECT-STATUS.md) has what works and
what is left.

## Prerequisites

- Docker & Docker Compose
- An OpenAI API key (optional: Composio for actions; ElevenLabs, Deepgram or Gladia for STT)
- Flutter 3.x (+ Xcode for iOS) for the app, PlatformIO for the firmware

## First run

```bash
cp .env.example .env          # set OPENAI_API_KEY (and COMPOSIO_API_KEY for actions)
docker compose up --build -d
make db-migrate               # Alembic creates extensions, tables and indexes
make create-user EMAIL=you@example.com   # your account: the app signs in with it
curl http://localhost:8000/health
```

The published ports (8000, 5432, 6379) listen on `127.0.0.1` only. To reach the API from the phone,
use Cloudflare Tunnel ([CLOUDFLARE-TUNNEL.md](CLOUDFLARE-TUNNEL.md)).

## After a `git pull`

```bash
make deploy                   # build, start, migrate, restart api + worker, health check
```

Or by hand: `docker compose up --build -d`, `make db-migrate`.
Skipping the migrations leaves the code ahead of the database: see [Troubleshooting](#troubleshooting).

`api` and `worker` run the code built into the image, not the folder: a `git pull` or an edit
changes nothing that runs until `make deploy`, and `docker compose restart api` starts the
same code again. Tests and tools (`make test-all`, `make lint`) run on the folder's code, in
the `dev` service: `docker compose run --rm dev <command>`.

## Make targets

| Target | What it does |
|---|---|
| `make up` / `down` / `build` / `logs` / `logs-api` / `logs-worker` | Docker Compose shortcuts |
| `make deploy` | Idempotent build + migrate + restart ([scripts/deploy.sh](../scripts/deploy.sh)) |
| `make db-migrate` | `alembic upgrade head` on the `echo` database |
| `make db-new-migration MSG="..."` | Autogenerate a migration from the models |
| `make db-reset` | Drop and recreate the schema (**deletes all data**) |
| `make create-user EMAIL=…` | Create an account (asks the password); attaches to the owner's existing data; `NEW=1` for another person |
| `make set-password EMAIL=…` | Set an account's password (asks it, and whether to sign out every device) |
| `make create-key` | Create an API key for scripts; random unless `KEY=...` is given, printed only once |
| `make revoke-example-key` | Delete the README's example key `my-secret-key` |
| `make test-all` | All backend tests in the api container, on `echo_test` |
| `make test` | DB-free backend unit tests |
| `make lint` / `make fmt` | ruff check / format, in the api container |
| `make shell` | Shell in the api container |

## Tests

```bash
make test-all                 # backend: api container, echo_test database, fake service keys
cd mobile && flutter analyze && flutter test
cd firmware && pio test -e native
```

- The backend tests delete conversations, segments and entities, so `conftest.py` refuses any
  database whose name does not end in `_test`. `make test-all` creates and migrates `echo_test`
  and uses Redis db 15.
- They never reach real services: `conftest.py` replaces the `.env` keys with the CI values (fake
  OpenAI key, no Composio/Deepgram key) and the HTTP client gets an in-memory Redis. Tests that need
  a provider stub it (`tests/mocks.py`, `tests/fakes/`).
- To run them outside Docker, point `DATABASE_URL` at a `*_test` database and run
  `alembic upgrade head` on it first.
- CI ([.github/workflows/](../.github/workflows/), one workflow per folder: `backend.yml`, `mobile.yml`,
  `firmware.yml`, `whatsapp.yml`, `simulator.yml`) runs ruff, the migrations on an empty database, the
  backend tests, `flutter analyze` + `flutter test`, the firmware build and native tests. Each workflow
  runs only when its own folder (or its workflow file) changes, to save Actions minutes.

## Evaluating models

`make eval-llm` and `make eval-stt` compare models on Echo's own tasks with real API calls
(cents per run); results and deadlines are in [MODEL-EVALUATION.md](MODEL-EVALUATION.md).

## What Echo costs

Every paid model call is counted per user and day in `llm_usage` (tokens for the language
and embedding models, seconds of audio for transcription), owned by the key's user during a
request and by the row's user in each worker job (`app/services/ai/usage.py`).

```bash
make usage            # the last 7 days; make usage DAYS=30
```

prints, per user, each day's cost, the average day, the cost per kind of work, the cost per
hour of speech and the Composio actions run. Prices are in `backend/app/usage_prices.py`, read
from public aggregators on 16/10 and **not verified** against OpenAI's and Deepgram's pricing
pages (nor ElevenLabs' and Gladia's, added 29/11): check them before setting customer prices. A model without a price shows `?`.

## Connecting an assistant over MCP

Create a key in the app (Settings → Devices → **Connect an assistant**) or with
`POST /api/auth/connected-apps`; it is shown once. Then:

```bash
# Claude Code
claude mcp add --transport http echo https://echo.man.ovh/mcp --header "Authorization: Bearer <key>"
```

```json
// Cursor: ~/.cursor/mcp.json
{"mcpServers": {"echo": {"url": "https://echo.man.ovh/mcp", "headers": {"Authorization": "Bearer <key>"}}}}
```

claude.ai and ChatGPT connectors need OAuth, not built yet. The server is `app/mcp/` (mcp SDK
1.30: 2.x needs Starlette 1.x, which FastAPI 0.115 does not take).

## Database migrations (Alembic)

- An empty database is created by `alembic upgrade head` alone: 001 creates the extensions
  (uuid-ossp, vector) and the baseline tables, 002+ the rest. Every migration skips what already
  exists.
- `docs/schema.sql` is a reference of the schema at the latest migration: never apply it.
- New migration: change the model, `make db-new-migration MSG="add xyz"`, review `upgrade()` and
  `downgrade()` in `backend/alembic/versions/`, commit it.
- Current revision: `docker compose exec api python -m alembic current`.
- Migration 008 drops the `rules` and `integrations` tables (replaced by Composio). Back them up
  first if they hold data you want: `docker compose exec -T postgres pg_dump -U echo -d echo -t rules -t integrations > backup.sql`.

## Backups

The `backup` service dumps the database once a day into `./backups` (kept 14 days,
`BACKUP_KEEP_DAYS`). Each dump is restored into a scratch database and its rows counted
before it is kept: a dump that does not restore is not a backup. `docker compose ps` shows
the service unhealthy when the newest dump is older than 26 hours. `make backup` takes one
now.

Everything the user owns is in the database (transcripts, people, photos); the audio is
deleted after a day and is not backed up. `.env` holds the secrets and is not in the dumps:
keep a copy of it yourself.

`./backups` is on the same disk as the database: it covers a bad migration or a deleted
row, not a broken disk. Copy the folder elsewhere (`rclone`, `rsync`) and set
`BACKUP_PASSPHRASE` in `.env` first: the dumps are then encrypted (gpg, AES-256) and safe
to keep on someone else's storage. Without the passphrase they cannot be read back.

To restore (stop `api` and `worker` first; this replaces the database):

```bash
# an encrypted dump first becomes a plain one
gpg -d backups/echo-<stamp>.dump.gpg > backups/restore.dump
docker compose exec -T postgres dropdb -U echo echo
docker compose exec -T postgres createdb -U echo echo
docker compose exec -T postgres pg_restore -U echo -d echo --no-owner < backups/restore.dump
```

## Mobile app

```bash
cd mobile
cp dart_defines.example.json dart_defines.json   # git-ignored: the server URL
flutter run --dart-define-from-file=dart_defines.json
```

The app signs in to that server (default `https://echo.man.ovh`) with an account made by
`make create-user`, or one created in the app; no key is compiled in. Pairing can be skipped and
done later from Settings → Device details. Details in [mobile/README.md](../mobile/README.md).

## Firmware

```bash
cd firmware
pio run -t upload            # flash the XIAO ESP32-S3 Sense
pio device monitor           # serial output
```

The wearable talks only BLE to the phone ([ADR 0006](adr/0006-ble-relay-through-phone.md)); tunables
such as `VAD_ENERGY_THRESHOLD` are in `src/config.h`.

Updates without the cable ([ADR 0009](adr/0009-firmware-updates-over-ble.md)): raise
`FIRMWARE_VERSION_*` in `src/config.h`, then from the repository root, where the server's
containers run,

```bash
make firmware-release NOTES="what changed"
```

builds the firmware, signs it with the release key and publishes it inside the api container
(`app/cli/firmware.py`). There is no upload endpoint: with registration open, any account could
otherwise push a firmware to every wearable. The release key is made once with
`scripts/firmware-signing-key.sh`: its private half (`firmware/signing/ota_private.pem`, or
`OTA_SIGNING_KEY=path`) is never committed and must be backed up, since from firmware 0.8.0 the
wearable installs only images signed with it (losing it means the cable). The app shows "Update Echo" in
Settings → Device details; the wearable keeps the new firmware only once the app reconnects to it, and
goes back to the previous one otherwise. The first firmware with updates (0.5.0) is flashed with
the cable.

The camera (OV3660 or OV2640 on the Sense board) is optional: without one the firmware runs as
before and tells the app it has none. Photo size and quality are `PHOTO_FRAME_SIZE` and
`PHOTO_JPEG_QUALITY` in `src/config.h`; the serial monitor logs the sensor found at boot and each
photo's size and capture time ([ADR 0007](adr/0007-camera-photos-on-request.md)).

Button: a push button between D1 (GPIO2) and GND (the internal pull-up is on). A short press
takes a photo (the answer arrives in Voice requests with a notification); holding it for 1.5 s
mutes, or resumes listening, and the app follows. It works muted too.

Battery: the XIAO ESP32-S3 has no battery sense of its own. Solder two 200 kΩ resistors in series
between BAT+ and GND, with the middle point on A0 (GPIO1), then set `BATTERY_DIVIDER_FITTED 1` in
`src/config.h` and flash. The firmware averages a reading every 30 s, converts it with a LiPo
discharge curve and sends the percentage in DEVICE_STATUS; the app shows it in the device pill and
in Settings → Device details. Without the divider (the default) the battery is reported as unknown.

## Running the backend outside Docker

With only Postgres and Redis in Docker (`docker-compose-infra.yml`):

```bash
docker compose -f docker-compose-infra.yml up -d
cd backend
pip install -e ".[dev]"      # Python 3.11, as in CI and the image
export DATABASE_URL="postgresql+asyncpg://echo:echo@localhost:5432/echo"
export REDIS_URL="redis://localhost:6379/0"
export AUDIO_STORAGE_PATH="/tmp/echo_audio"
export OPENAI_API_KEY="sk-your-key"
python -m alembic upgrade head
python -m uvicorn app.main:app --reload --port 8000
python -m app.workers.main   # in another terminal
```

## Providers

STT, LLM and embeddings sit behind interfaces (`STTService` in `app/services/transcription/`,
`LLMService` and `EmbeddingService` in `app/services/ai/`;
[ADR 0004](adr/0004-provider-abstraction-layer.md)). To add one, implement the interface next to
the others (`stt_<provider>.py`, `llm_<provider>.py`), select it in the factory
(`get_stt_service()` in `stt_base.py`, and the like) and add its settings to `app/core/config.py`.

STT options:

| `STT_PROVIDER` | Models | Notes |
|---|---|---|
| `openai` (default) | `gpt-4o-transcribe` (until 2027-02-26), `gpt-transcribe` (its replacement), `gpt-4o-mini-transcribe`, `whisper-1` | Prompt conditioning with known names |
| `deepgram` | `DEEPGRAM_MODEL=nova-3`, needs `DEEPGRAM_API_KEY` | Fast; known names sent as keyterms (Nova-3) |
| `elevenlabs` | `ELEVENLABS_STT_MODEL=scribe_v2`, needs `ELEVENLABS_API_KEY` | Fewest errors on Italian (MODEL-EVALUATION.md), word times and speakers, keyterms; this server's choice |
| `gladia` | `GLADIA_STT_MODEL=solaria-1`, needs `GLADIA_API_KEY` | Upload, job, poll (~3 s a clip); translates English heard as Italian |

## Simulator

Emulates the wearable with your microphone and posts Segments over HTTP:

```bash
cd simulator
pip install -r requirements.txt
python simulate_device.py -s http://localhost:8000 -k <api-key>
```

By default it records only speech (VAD, `-t` sets the threshold); `--continuous` records everything
in fixed chunks and skips silence. Other options (`--gain`, `--save-wav`, `--list-devices`,
`--device`) are in [simulator/README.md](../simulator/README.md).

## WhatsApp bridge

`whatsapp/` is a small Node service (Baileys) that links the user's WhatsApp as a read-only
device and keeps private chats in memory for 7 days; api and worker read it over the compose
network (`/api/whatsapp`, and the agent's `WHATSAPP_*` tools). It is unofficial: WhatsApp may
block the number.

It starts with the other services, with a default token (the port is not published). In
`.env`, `WHATSAPP_BRIDGE_TOKEN=$(openssl rand -hex 32)` sets your own and
`WHATSAPP_BRIDGE_URL=` (empty) turns WhatsApp off.

```bash
docker compose up -d --build whatsapp api worker
cd whatsapp && npm ci && npm test   # node --test
```

Then link from the app: Profile → WhatsApp → your number → type the code in WhatsApp → Linked
devices → Link with phone number instead. The keys stay in the `whatsapp_data` volume (so a
restart does not unlink); the messages do not, so a restart starts again from new ones.

## Troubleshooting

| Error | Cause | Fix |
|---|---|---|
| `column ... does not exist`, `relation ... does not exist` | Migrations not applied | `make db-migrate`, then `docker compose restart api worker` |
| Worker restarting in a loop | Code error or database behind | `docker compose logs worker --tail 50` |
| `Can't locate revision` | The database is marked with a revision this code does not know (other branch) | `alembic current`; `alembic stamp head` only if the schema is already at the latest migration |
| `Refusing to run the tests on database 'echo'` | Tests pointed at the dev database | `make test-all` |
| Composio `401 Unauthorized` | `COMPOSIO_API_KEY` is not the project API key | Use the project key (`ak_…`), not the MCP consumer key (`ck_…`); then `docker compose up -d --force-recreate api worker` |
| `.env` change ignored | `docker compose restart` does not reload `env_file` | `docker compose up -d --force-recreate api worker` |

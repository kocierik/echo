# Code Structure — Echo

## Organizzazione del repository

```
echo/
├── backend/                 # Python 3.11, FastAPI + worker (package "app")
│   ├── app/
│   │   ├── main.py          # app FastAPI, middleware, router, /mcp, /health, /metrics
│   │   ├── core/            # config, auth, database, logging, metrics, rate_limit, circuit_breaker,
│   │   │                    # timezone, redaction, request_budget, runs (tracciamento dei run)
│   │   ├── models/          # 33 modelli SQLAlchemy (Base, UUIDPrimaryKey, TimestampMixin)
│   │   ├── schemas/         # pochi schemi Pydantic condivisi (transcription)
│   │   ├── routers/         # 33 router HTTP sotto /api
│   │   ├── services/        # ~70 servizi in 8 sottocartelle (vedi sotto)
│   │   ├── actions/         # agente, policy, provider, pending, audit, voce, tool propri ECHO_*
│   │   ├── mcp/             # server MCP (FastMCP) e i tool di sola lettura
│   │   ├── workers/         # processo worker: loop asyncio, code con "working", retry, DLQ, lifecycle
│   │   ├── cli/             # comandi operatore (users, usage, firmware, runs, reembed_voices, …)
│   │   └── usage_prices.py  # prezzi per modello
│   ├── alembic/versions/    # 54 migrazioni (001_baseline … 054_device_buffer_days)
│   ├── tests/               # ~150 file pytest + fakes/ (InMemoryRedis, ActionProvider finto)
│   ├── evals/               # valutazioni LLM/STT/retrieval con chiamate reali (casi JSON)
│   └── pyproject.toml, uv.lock, Dockerfile, entrypoint.sh, alembic.ini
├── whatsapp/                # Node 22: bridge Baileys in sola lettura (src/, test/)
├── mobile/                  # Flutter: lib/{models,screens,services,widgets,utils,theme}, ios/, android/, test/
├── firmware/                # ESP32-S3: src/*.h + main.ino, test/ (Unity native)
├── simulator/               # simulatore del dispositivo (Python)
├── scripts/                 # deploy.sh, firmware-release.sh, firmware-signing-key.sh
├── docs/                    # adr/ (12), superpowers/specs (30) e plans (26), stato, roadmap, schema.sql
├── docker-compose.yml       # api, worker, dev, postgres, backup, redis, whatsapp, tunnel
├── docker-compose-infra.yml # solo postgres + redis
└── Makefile, .github/workflows/ (6), .pre-commit-config.yaml, README.md, CONTEXT.md
```

### `backend/app/services/`

| Sottocartella | Contenuto |
|---|---|
| `accounts/` | cancellazione account, dati di esempio, accesso con Google, password, piani |
| `agents/` | app (`app_catalog.py`), assistenti e `assistant_builder.py` (Improve, "Make an app"), routine, risultati e run delle routine |
| `ai/` | astrazioni e implementazioni LLM/embedding OpenAI, lingua, sintesi vocale, costi (`usage.py`, `usage_report.py`), immagini, ricerca web |
| `device/` | comandi al telefono, firmware, foto |
| `memory/` | analisi, conversazioni (chiusura, cancellazione, rianalisi), entità, chunk, recupero e risposte, persone e fatti, cartelle (`saved.py`, `folder_mentions.py`), documenti, luoghi, argomenti, grafo, digest settimanale |
| `phone/` | Salute (Comandi rapidi), notifiche e registro di quelle date, posizione, bridge WhatsApp |
| `transcription/` | STT (OpenAI, Deepgram, ElevenLabs, Gladia), Opus/ADPCM, controllo del parlato (Silero), ritrascrizione a conversazione chiusa, diarizzazione (pyannoteAI), correzioni, traduzioni |
| `voices/` | impronte vocali, profili, riconoscimento di chi parla, briefing sulla persona |

## Classificazione dei file (backend)

| Categoria | File / cartelle |
|---|---|
| Configuration | `app/core/config.py` (`Settings`, pydantic-settings, `.env`), `app/core/database.py` (engine async, `get_db`, `get_session_factory`), `app/usage_prices.py`, `alembic.ini`, `pyproject.toml` |
| Middleware / cross-cutting | `app/main.py` (`correlation_id_middleware`, CORS, gestore `RateLimitExceeded`), `app/core/auth.py` (`get_current_api_key`, `get_current_user_id`, `require_operator`, `authenticate_connected_app`), `rate_limit.py`, `logging.py` (correlation ID anche nelle code: `corr:{tipo}:{id}`), `metrics.py`, `circuit_breaker.py`, `redaction.py`, `request_budget.py`, `runs.py` |
| Controller / Handler | `app/routers/*.py` (33), `app/mcp/server.py` (ASGI `_McpApp`), `app/mcp/tools.py` |
| Service / UseCase | `app/services/<area>/*.py`, `app/actions/agent.py`, `availability.py`, `pending.py`, `voice.py` |
| Provider adapter | `services/ai/llm_base.py` + `llm_openai.py`, `embedding_base.py` + `embedding_openai.py`, `services/transcription/stt_base.py` + `stt_openai.py` / `stt_deepgram.py` / `stt_elevenlabs.py` / `stt_gladia.py`, `services/ai/web_search.py`, `services/phone/whatsapp_bridge.py`, `app/actions/provider.py` + `composio_provider.py` / `phone_provider.py` / `whatsapp_provider.py` |
| Tool definitions (agente) | `app/actions/routine_tools.py`, `saved_tools.py`, `todo_tools.py`, `fact_tools.py`, `assistant_tools.py`, `document_tools.py` (schemi OpenAI function + `run_*_tool`) |
| Policy / Security | `app/actions/policy.py` (`ToolTier`, `classify_tool`, `classify_call`, `is_people_key`), `app/actions/audit.py` (`pending_summary`, `AuditRecorder`), `app/core/redaction.py` (cosa degli argomenti si scrive) |
| Model / Entity | `app/models/*.py` (33), `app/schemas/transcription.py`, modelli Pydantic definiti dentro i router |
| Background job | `app/workers/*.py` (`main.py` + 17 task, `queue.py`, `retry.py`, `dead_letter.py`, `lifecycle.py`) |
| Migration | `alembic/versions/001…054` |
| Utility | `services/memory/chunking.py`, `temporal.py`, `topics.py`, `services/ai/language.py`, `services/transcription/adpcm_decoder.py`, `core/timezone.py` |
| CLI | `app/cli/users.py`, `usage.py`, `firmware.py`, `runs.py`, `reembed_voices.py`, `backfill_topics.py`, `export_wake_eval.py` |
| Test | `tests/test_*.py`, `tests/conftest.py`, `tests/factories.py`, `tests/mocks.py`, `tests/fakes/` |

## Pattern ricorrenti

- **Provider abstraction (ADR 0004)**: ABC o `Protocol` + implementazione concreta + factory memoizzata con `functools.cache` (`get_llm_query_service`, `get_llm_analysis_service`, `get_llm_intent_service`, `get_llm_vision_service`, `get_embedding_service`, `get_action_provider`, lo STT scelto da `STT_PROVIDER`). Ogni servizio LLM porta un `kind` usato per i costi.
- **Decoratori di provider**: `WithPhoneApps(composio, phone, toolkits)` e `WithWhatsApp(inner, whatsapp)` compongono più `ActionProvider` in uno; `NO_APPS` è il null object.
- **Tool calling in formato OpenAI function**: tutti gli strumenti (propri `ECHO_*`, Composio, telefono, WhatsApp, `search_memory`) sono dict `{"type": "function", "function": {...}}`; `OpenAIResponsesLLMService` li traduce per la Responses API (`_to_response_tool`).
- **ContextVar per il contesto implicito**: `usage_owner` (costi), `correlation_id` (log), `current_mcp_key` (utente MCP), il run corrente e l'agente al lavoro (`core/runs.py`), il budget della richiesta (`core/request_budget.py`).
- **Sessione DB passata esplicitamente**: le funzioni di servizio ricevono `db: AsyncSession`; "il chiamante fa il commit". `AuditRecorder` e il tracciamento dei run scrivono con una sessione propria, che sopravvive al rollback.
- **Code Redis come liste con lista "working"**: `take` sposta l'elemento in `<coda>:working`, `done` lo toglie; all'avvio `restore_working` rimette in coda quello lasciato da un processo ucciso, una volta sola (`workers/queue.py`). DLQ dopo `RetryExhaustedError`.
- **Claim con SKIP LOCKED**: `workers/routines._claim`, `workers/documents._claim` per evitare doppie esecuzioni.
- **Idempotenza con marker Redis `SET NX`**: `query:req:{user}:{client_request_id}`, `voice:done:{segment_id}`.
- **Testi localizzati in dizionari `TEXTS`/`FAILURE_TEXTS` (en/it)** scelti con `services/ai/language.detect_language`.
- **Prompt costruiti in codice** come costanti stringa (`_SYSTEM_PROMPT`, `INTENT_PROMPT`, `BRIEF` per i risultati delle routine, `rag_system_prompt`), con sezioni aggiunte condizionalmente.
- **Migrazioni idempotenti**: ogni `upgrade` controlla con `sa_inspect` se colonna o tabella esistono già; una migrazione già applicata non si modifica, se ne aggiunge una nuova.
- **Docstring di modulo narrative**: ogni file spiega il perché e rimanda ai moduli collegati; nomi in inglese idiomatico snake_case.

## Punti di ingresso

| Processo | Entry point |
|---|---|
| API | `uvicorn app.main:app` (`backend/Dockerfile` CMD, singolo processo) |
| Worker | `python -m app.workers.main` (`docker-compose.yml`) |
| CLI | `python -m app.cli.users`, `app.cli.usage`, `app.cli.firmware`, `app.cli.runs` (via `Makefile`: `make usage`, `make runs`, …) |
| Migrazioni | `python -m alembic upgrade head` |
| Eval | `python -m evals.llm`, `python -m evals.stt`, `python -m evals.retrieval` |
| Bridge | `node src/main.js` |
| Mobile | `mobile/lib/main.dart` |
| Firmware | `firmware/src/main.ino` |

# Component Inventory — Echo

Ogni componente è un titolo `###`; i nomi sono identificatori stabili usati anche nel blocco Scope of Analysis.

## Componenti di backend

### API Server
- **Percorso**: `backend/app/main.py`, `backend/app/routers/`
- **Responsabilità**: app FastAPI, 33 router sotto `/api`, CORS, middleware correlation ID + metriche HTTP, `/health`, `/api/stats`, `/metrics`, montaggio di `/mcp`; pool Redis condiviso in `app.state.redis` (lifespan) e preload dell'SDK Composio.
- **Dipende da**: Core Infrastructure, Action Agent, Intent Router, Memory and RAG, Chat History, MCP Server, Usage and Plans, Data Model and Migrations.

### Core Infrastructure
- **Percorso**: `backend/app/core/`
- **Responsabilità**: `Settings` (`config.py`), engine/sessioni async (`database.py`), autenticazione a chiavi con scope `full`/`read`/`health` e token operatore (`auth.py`), log JSON con `correlation_id` che passa anche alle code tramite chiavi Redis `corr:{tipo}:{id}` (`logging.py`), metriche in memoria (`metrics.py`), rate limiter slowapi (`rate_limit.py`), `CircuitBreaker` e `openai_breaker` globale (`circuit_breaker.py`), timezone utente (`timezone.py`), redazione degli argomenti dei tool (`redaction.py`), tetto di passi/token/tempo per richiesta (`request_budget.py`), tracciamento dei run (`runs.py`).
- **Dipende da**: PostgreSQL, Redis. Non importa `actions`, `services`, `agents` né `workers` (`tests/test_core_imports.py`).

### Run Tracking
- **Percorso**: `backend/app/core/runs.py`, `core/request_budget.py`, `models/agent_run.py`, `cli/runs.py`
- **Responsabilità**: ogni richiesta in chat, a voce e ogni run di routine apre un run (`run_scope`) i cui passi (chiamate al modello, tool, sintesi) finiscono in `agent_runs`/`agent_steps` con costo stimato; `make runs` mostra gli ultimi. Spento di default (`RUN_TRACKING_ENABLED`); ogni scrittura usa una sessione propria e un errore non ferma il lavoro. `request_budget` definisce il tetto di una richiesta e conta i token dai costi (`services/ai/usage.py`).
- **Dipende da**: Core Infrastructure, `app/usage_prices.py`.

### Action Agent
- **Percorso**: `backend/app/actions/agent.py`, `policy.py`, `pending.py`, `audit.py`
- **Responsabilità**: `run_action_agent` — loop di tool calling (max 6 passi) con `search_memory`, tool propri `ECHO_*` e tool esterni; classificazione `ToolTier` READ/CREATE/CONFIRM (`classify_tool`, `classify_call` con chiavi "persone"); prima chiamata CONFIRM → `PendingAction` (TTL 30 min) e stop; `allow_confirm=False` per le routine; guardia `untrusted` che blocca i tool "duraturi" (`_LASTING_OWN`) dopo aver letto contenuti non scritti dall'utente; audit redatto (`log_action`, `AuditRecorder`, `restore_audit`); risposta finale che dichiara i fallimenti e gli esiti sconosciuti (`_final_answer`).
- **Dipende da**: LLM Provider Layer, Action Providers, Agent Own Tools, Memory and RAG, Apps and Assistants, `services/memory/personal.py`, `services/ai/web_search.py`, Run Tracking.

### Agent Own Tools
- **Percorso**: `backend/app/actions/routine_tools.py`, `todo_tools.py`, `saved_tools.py`, `fact_tools.py`, `assistant_tools.py`, `document_tools.py`
- **Responsabilità**: schemi e handler degli strumenti interni (`ECHO_CREATE_ROUTINE` con `title`, `ECHO_LIST_ROUTINES`, `ECHO_DELETE_ROUTINE`, `ECHO_CREATE_TASK`, `ECHO_SAVE_ITEM` anche in una checklist, `ECHO_UPDATE_ITEM` anche per spuntare, `ECHO_FIND_ITEMS`, `ECHO_SUM_ITEMS`, `ECHO_REMOVE_ITEM`, `ECHO_REMEMBER_ABOUT_USER`, `ECHO_FORGET_ABOUT_USER`, `ECHO_UPDATE_ASSISTANT_NOTES`, `ECHO_READ_DOCUMENT`); `SavedContext` con Redis, sessione chat, segmento, embedding.
- **Dipende da**: Routines Engine, Folders, `services/memory/user_facts.py`, `services/phone/phone_location.py`, Apps and Assistants, Data Model and Migrations.

### Intent Router
- **Percorso**: `backend/app/actions/availability.py`, regex `_TOOL_HINT`/`_WHATSAPP_HINT` in `routers/query.py`
- **Responsabilità**: pre-filtro a parole chiave (`might_need_tools`) e una chiamata `complete_json` (`classify_request`) che decide `Route` `memory`/`notice`/`agent`/`photo` e le app coinvolte; messaggi fissi localizzati per app non collegate o irraggiungibili.
- **Dipende da**: LLM Provider Layer (servizio intent), Action Providers (lista connessi).

### Action Providers
- **Percorso**: `backend/app/actions/provider.py`, `composio_provider.py`, `phone_provider.py`, `whatsapp_provider.py`
- **Responsabilità**: protocollo `ActionProvider`; `ComposioActionProvider` (SDK sincrono in thread, timeout 20 s, cache connessioni 60 s e schemi 600 s, max 100 tool offerti, `ActionOutcomeUnknown` sui timeout di `execute`); `PhoneActionProvider` (comando `phone_action` via Redis, attesa risultato 25 s); `WhatsAppProvider` (2 tool di lettura sul bridge); compositori `WithPhoneApps`, `WithWhatsApp`; null object `NO_APPS`.
- **Dipende da**: Composio (esterno), Device Commands, WhatsApp Bridge, Redis.

### Voice Requests
- **Percorso**: `backend/app/actions/voice.py`, `backend/app/workers/voice_requests.py`
- **Responsabilità**: wake word (`find_wake`), raccolta del comando su più segmenti (`collect_command`), verifica LLM (`is_assistant_request`), instradamento come la chat (con fotocamera), risposta nel thread con Echo; idempotenza `voice:done`, audit ripristinato e messaggio di errore sui fallimenti.
- **Dipende da**: Intent Router, Action Agent, Memory and RAG, Chat History, Background Worker.

### Routines Engine
- **Percorso**: `backend/app/workers/routines.py`, `services/agents/routines.py`, `routine_results.py`, `routine_runs.py`, `models/routine.py`, `models/routine_run.py`, `routers/routines.py`, `routers/routine_runs.py`
- **Responsabilità**: pianificazione (`validate_schedule`, `next_run`) giornaliera, feriale, settimanale, mensile o dopo ogni conversazione; claim ogni 60 s con `FOR UPDATE SKIP LOCKED` (batch 20), esecuzione dell'agente come utente (`owned_by`, timeout 60 s, niente conferme né tool di routine, come l'app a cui appartiene); modi `always`/`only_if`/`only_new` con contratto JSON e regola `BRIEF` (una frase, al massimo 5 punti); registrazione `RoutineRun` (anche la conversazione su cui ha girato), notifica `voice_update`, pulizia dopo 90 giorni. Ogni routine ha un nome breve (`title`, scritto dal modello alla creazione).
- **Dipende da**: Action Agent, Action Providers, Device Commands, Usage and Plans, Apps and Assistants.

### Apps and Assistants
- **Percorso**: `backend/app/services/agents/app_catalog.py`, `assistants.py`, `assistant_builder.py`, `models/assistant.py`, `routers/apps.py`, `routers/assistants.py`, `actions/assistant_tools.py`
- **Responsabilità**: un'**app** è un assistente (chat con istruzioni, note auto-aggiornate e documenti; max 10 per utente) più le routine che girano come lui. Catalogo di app pronte (`app_catalog.py`: nome, emoji, categoria, parti, esempio) installabili una volta; "Make an app" scrive una bozza da una frase (`draft_app`); ✨ Improve riscrive le istruzioni; `assistant_prompt` iniettato nel prompt dell'agente; chat e routine possono appartenere a un'app. Il vecchio catalogo di routine e i template degli assistenti sono stati rimossi il 05/12.
- **Dipende da**: Action Agent, Routines Engine, Memory and RAG (filtro `document_ids`), Data Model and Migrations.

### MCP Server
- **Percorso**: `backend/app/mcp/server.py`, `backend/app/mcp/tools.py`
- **Responsabilità**: server MCP remoto in sola lettura per app collegate; autenticazione chiave `read`, 60 chiamate/min per chiave, ContextVar `current_mcp_key` e `usage_owner`, log `mcp_calls`, tool che riusano le funzioni dei router REST e restituiscono testo umano in `quoted`.
- **Dipende da**: Core Infrastructure, Memory and RAG, router `conversations`, `digest`, `entities`, `people`.

### LLM Provider Layer
- **Percorso**: `backend/app/services/ai/` (`llm_base.py`, `llm_openai.py`, `embedding_base.py`, `embedding_openai.py`, `web_search.py`, `speech.py`, `visuals.py`), `services/transcription/stt_*.py`, `services/voices/voice_embedding.py`
- **Responsabilità**: astrazioni `LLMService`/`EmbeddingService`/`STTService`/`WebSearchProvider`; implementazioni OpenAI Chat Completions e Responses (reasoning effort, tool, hosted web search, immagini, streaming); quattro ruoli LLM configurabili (analysis, query, intent, vision); STT OpenAI, Deepgram (in uso), ElevenLabs Scribe o Gladia; registrazione costi per chiamata; impronte vocali ONNX locali.
- **Dipende da**: OpenAI, Deepgram, ElevenLabs, Gladia, sherpa-onnx, Usage and Plans.

### Transcription Pipeline
- **Percorso**: `backend/app/services/transcription/`, `workers/stt.py`
- **Responsabilità**: decodifica Opus (ADR 0011) o ADPCM, controllo del parlato prima di pagare lo STT (Silero VAD, `speech_check.py`), trascrizione per segmento, ritrascrizione dell'intera conversazione chiusa con le parole riportate ai segmenti (`retranscription.py`), diarizzazione con pyannoteAI (`diarization.py`), correzioni dell'utente e traduzioni delle righe in un'altra lingua.
- **Dipende da**: LLM Provider Layer, Speaker Recognition, Background Worker.

### Speaker Recognition
- **Percorso**: `backend/app/services/voices/` (`voice_embedding.py`, `voice_profiles.py`, `speaker_detector.py`, `person_brief.py`), `routers/voices.py`
- **Responsabilità**: impronte vocali (WeSpeaker su ONNX), profili per persona, assegnazione di chi parla per segmento, briefing quando parla una voce nota.
- **Dipende da**: sherpa-onnx, Data Model and Migrations, Device Commands.

### Memory and RAG
- **Percorso**: `backend/app/services/memory/` (`memory_retrieval.py`, `memory_answers.py`, `temporal.py`, `people.py`, `person_facts.py`, `places.py`, `documents.py`, `user_facts.py`, `personal.py`, `about_echo.py`, `chunking.py`, `topics.py`, `memory_graph.py`, `weekly_digest.py`)
- **Responsabilità**: recupero senza LLM (embedding della domanda, ricerca ibrida vettoriale e testuale su chunk, priorità alle persone nominate, re-ranking con feedback, entità, riassunti, cartelle, luoghi, documenti), prompt RAG e risposta (anche streaming), contesto personale (nome, istruzioni, fatti, Salute), argomenti e grafo della memoria.
- **Dipende da**: LLM Provider Layer, Data Model and Migrations (pgvector).

### Folders
- **Percorso**: `backend/app/services/memory/saved.py`, `folder_mentions.py`, `models/saved.py`, `routers/saved.py`, `actions/saved_tools.py`, `workers/saved.py`
- **Responsabilità**: cartelle dell'utente (ex Saved) di note o checklist, con colore, documenti (`documents.list_id`) e aggiunta automatica di ciò che si nomina in una conversazione (`auto_add`, una chiamata LLM alla chiusura); cose salvate con luogo e foto, spuntate (`done_at`), scadenza.
- **Dipende da**: LLM Provider Layer, Memory and RAG, Data Model and Migrations.

### Analysis Pipeline
- **Percorso**: `backend/app/services/memory/analysis_pipeline.py`, `deduplication.py`, `entity_consolidation.py`, `entity_mentions.py`, `conversation_reanalysis.py`, `conversation_close.py`, `fact_suggestions.py`, `services/transcription/transcription_enhancer.py`, `services/device/photos.py`
- **Responsabilità**: assegnazione conversazione, estrazione entità con persone note, deduplicazione/consolidamento, chunk incrementali con embedding, rianalisi transazionale; alla chiusura (`conversation_close.py`) titolo, riassunto, emoji, argomenti, fatti su di te, cartelle e fatti sulle persone salvate, sia per il loop dei riassunti sia per una rianalisi; analisi foto con modello vision.
- **Dipende da**: LLM Provider Layer, `workers/retry.py`, Folders, Data Model and Migrations.

### Background Worker
- **Percorso**: `backend/app/workers/` (`main.py`, `stt.py`, `analysis.py`, `reanalysis.py`, `voice_requests.py`, `photos.py`, `summaries.py`, `digest.py`, `documents.py`, `retention.py`, `saved.py`, `places.py`, `routines.py`, `deferred.py`, `queue.py`, `retry.py`, `dead_letter.py`, `lifecycle.py`)
- **Responsabilità**: 17 task asyncio in un processo (3 STT in parallelo, recupero STT, analisi, rianalisi, voce, foto, riassunti, digest, documenti, retention, cartelle, luoghi, routine, differiti, run interrotti, preload Composio); code con lista "working" che sopravvivono a un processo ucciso; `retry_with_backoff` (3 tentativi, 1/4/16 s, timeout 60 s, breaker); DLQ; shutdown graduale (30 s) con requeue.
- **Dipende da**: Analysis Pipeline, Transcription Pipeline, Voice Requests, Routines Engine, LLM Provider Layer, Usage and Plans, Redis.

### Chat History
- **Percorso**: `backend/app/services/memory/chat_history.py`, `models/chat_session.py`, `routers/chat_sessions.py`
- **Responsabilità**: contesto breve in Redis (`session:{user}:{session}`, 20 messaggi, TTL 30 min) e cronologia completa in `chat_sessions.messages` (JSONB, lock `FOR UPDATE`), thread unico con Echo, chat legate a un'app.
- **Dipende da**: Redis, PostgreSQL.

### Usage and Plans
- **Percorso**: `backend/app/services/ai/usage.py`, `usage_report.py`, `services/accounts/plans.py`, `app/usage_prices.py`, `models/llm_usage.py`, `app/cli/usage.py`, `routers/plan.py`, `workers/deferred.py`
- **Responsabilità**: `usage_owner` ContextVar e `owned_by()`; upsert giornaliero per utente/kind/model (`llm_usage`); costo in USD (`cost`, `make usage`); piani free/plus/unlimited (minuti STT al mese e al giorno, ricerche web al giorno, routine); STT differito oltre il budget.
- **Dipende da**: PostgreSQL, Run Tracking.

### Device Commands
- **Percorso**: `backend/app/services/device/device_commands.py`, `routers/device.py`
- **Responsabilità**: coda per utente di comandi con scadenza (`take_photo`, `phone_action`, `get_location`, `voice_update`, `person_brief`) prelevata dall'app con long poll; marker di consegna per distinguere "mai ricevuto" da "esito sconosciuto"; picchi giornalieri del buffer del ciondolo (`device_buffer_days`).
- **Dipende da**: Redis, Mobile App.

### Phone Integrations
- **Percorso**: `backend/app/services/phone/` (`health.py`, `notifications.py`, `notice_ledger.py`, `phone_location.py`), `routers/health.py`, `routers/notifications.py`, `routers/places.py`
- **Responsabilità**: dati di Salute inviati da Comandi rapidi con una chiave `health`, notifiche calcolate dal server e tenute dal telefono (al massimo 3 al giorno, registro in Redis), posizione del telefono su richiesta, luoghi visitati.
- **Dipende da**: Data Model and Migrations, Redis, Mobile App.

### WhatsApp Bridge
- **Percorso**: `whatsapp/src/` (`main.js`, `server.js`, `sessions.js`, `store.js`, `extract.js`), client `backend/app/services/phone/whatsapp_bridge.py`, `routers/whatsapp.py`
- **Responsabilità**: un dispositivo collegato per utente via Baileys, sola lettura, chat private in RAM 7 giorni, API HTTP interna con token condiviso.
- **Dipende da**: WhatsApp (non ufficiale), volume `whatsapp_data` per le chiavi.

### Data Model and Migrations
- **Percorso**: `backend/app/models/` (33 modelli), `backend/alembic/versions/` (54 migrazioni), `docs/schema.sql`
- **Responsabilità**: schema PostgreSQL con pgvector (`Vector(1536)` su chunk, entità, cose salvate, chunk dei documenti; `Vector(256)` su impronte vocali); tabelle chiave per l'intent: `users`, `api_keys` (scope), `chat_sessions`, `assistants`, `routines`, `routine_runs`, `pending_actions`, `action_log`, `llm_usage`, `mcp_calls`, `agent_runs`/`agent_steps`.
- **Dipende da**: PostgreSQL 16 + pgvector.

## Componenti esterni al backend

### Mobile App
- **Percorso**: `mobile/` (Flutter; `lib/services/{api,app,chat,device,memory,onboarding,phone}`, `lib/screens` con `apps/`, `settings/`, `onboarding/`, `lib/widgets`, `lib/models`)
- **Responsabilità**: relay BLE del wearable, UI a tre schede (Today, Ask, Library: People, Folders, Places, Apps) con il Profilo per le impostazioni, long poll dei comandi, esecuzione di Promemoria/Calendario, notifiche locali e Live Activity, TTS delle risposte, aggiornamento firmware via BLE.
- **Dipende da**: API Server, Wearable Firmware.

### Wearable Firmware
- **Percorso**: `firmware/src/` (header + `main.ino`), `firmware/test/`
- **Responsabilità**: VAD, buffer PSRAM e microSD cifrata, codifica Opus (prima ADPCM), protocollo BLE con ACK (`UPLOAD_OK`), fotocamera, pulsante, OTA firmata ECDSA P-256.
- **Dipende da**: Mobile App (BLE).

### Simulator
- **Percorso**: `simulator/`
- **Responsabilità**: simula il dispositivo inviando segmenti audio all'API.
- **Dipende da**: API Server.

### Evals
- **Percorso**: `backend/evals/` (`llm.py`, `stt.py`, `retrieval.py`, `scoring.py`, `cases/`, `data/`)
- **Responsabilità**: valutazioni con chiamate reali (compatibilità, estrazione anche su conversazione intera, instradamento, risposte, scelta del primo tool, recupero) e confronto STT sull'audio del ciondolo.
- **Dipende da**: Action Agent, Intent Router, LLM Provider Layer, Memory and RAG.

### Deployment Tooling
- **Percorso**: `docker-compose.yml`, `docker-compose-infra.yml`, `Makefile`, `scripts/`, `backend/Dockerfile`, `backend/entrypoint.sh`, `.github/workflows/`
- **Responsabilità**: stack Compose a host singolo (api, worker, dev, postgres, backup, redis, whatsapp, tunnel), deploy idempotente, backup del database, rilascio firmware firmato, CI per area e build iOS non firmata.
- **Dipende da**: tutti i componenti eseguibili.

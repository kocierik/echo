# Reverse Engineering Timestamp

## Run Record

- Date: 2026-12-05 (aggiornamento)
- Commit: be5abf4c9426078cd065bf30e6824588bf873467

Aggiornamento del 05/12/2026 rispetto alla prima scansione: servizi divisi in sottocartelle (`accounts`, `agents`, `ai`, `device`, `memory`, `phone`, `transcription`, `voices`); nuovi componenti Run Tracking, Apps and Assistants (ex Assistants), Transcription Pipeline, Speaker Recognition, Folders, Phone Integrations; conteggi di router, modelli, migrazioni, test, ADR e worker; dipendenze e CI aggiornate. Letti in profondità solo i moduli nuovi o spostati e i punti citati; il resto è stato verificato a livello di struttura e docstring. Restano valide le parti della prima scansione non toccate qui.

### Prima scansione

- Date: 2026-10-30T15:30:37Z
- Commit: 29823da95385ed72ad05bba61d80ccb1e36c3143

Prima scansione (nessuna CodeKB precedente), ampiezza completa sull'intero repository per l'intent `261030-multi-agent-coordinator`. Il backend Python (`backend/app/`) è stato letto in profondità nelle parti su cui costruirà l'architettura multi-agente (agente delle azioni, policy, audit, provider, MCP, layer LLM, worker, memoria/RAG, costi, autenticazione, rate limit, circuit breaker, logging, metriche, code Redis, bridge WhatsApp); app mobile, firmware, simulatore, script e documentazione di design sono stati esaminati a livello di struttura, configurazione e docstring. Lasciati fuori: installazione e workspace AI-DLC, `.env`, cache e output di build, lockfile generati, asset statici.

## Scope of Analysis

```yaml
scope_version: 1
kind: full
intent: 261030-multi-agent-coordinator
fingerprint: d89f0f23a749b4c83584bb91e8eba170abe02036
analyzed:
  paths:
    - ./
  components:
    - API Server
    - Core Infrastructure
    - Action Agent
    - Agent Own Tools
    - Intent Router
    - Action Providers
    - Voice Requests
    - Routines Engine
    - Apps and Assistants
    - Run Tracking
    - Transcription Pipeline
    - Speaker Recognition
    - Folders
    - Phone Integrations
    - MCP Server
    - LLM Provider Layer
    - Memory and RAG
    - Analysis Pipeline
    - Background Worker
    - Chat History
    - Usage and Plans
    - Device Commands
    - WhatsApp Bridge
    - Data Model and Migrations
    - Mobile App
    - Wearable Firmware
    - Simulator
    - Evals
    - Deployment Tooling
shallow:
  paths:
    - mobile/
    - firmware/
    - simulator/
    - scripts/
    - docs/superpowers/
    - backend/alembic/versions/
    - backend/evals/
```

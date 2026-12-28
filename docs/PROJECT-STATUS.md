# Echo — Stato del progetto (22/12/2026)

Analisi della codebase: cosa c'è, cosa funziona, cosa è rotto e cosa manca.

**Aggiornamento 22/12:**
- **I nomi delle voci** ([ADR 0008](adr/0008-voice-fingerprints.md)): il 20–21/12 pyannoteAI separava bene le voci,
  ma i profili erano stati imparati da righe in cui parlavano in più persone e si somigliavano tutti: la voce
  dell'utente non era mai "You". Ora un nome si impara dalla voce intera a conversazione chiusa, mai da una riga
  mista. In "Who was there?" si ascolta ogni voce e si corregge un nome già dato (serve la prossima build iOS).

**Aggiornamento 05/12:**
- **Trascrizione di nuovo con Deepgram Nova-3** (`STT_PROVIDER=deepgram`, 05/12). ElevenLabs era sul piano
  gratuito: i 10.000 crediti sono finiti il 04/12, ogni richiesta tornava 401 `quota_exceeded` e 309 segmenti
  del 03–04/12 sono falliti. Ritrascritti tutti con Deepgram, in italiano. Per tornare a Scribe serve un piano a
  pagamento ([ADR 0012](adr/0012-elevenlabs-scribe-transcription.md)).
- **Il retry dell'admin funziona** (`POST /api/admin/dead-letter/retry`): prima rimetteva in coda i segmenti
  falliti ancora segnati `failed`, e il worker li saltava tutti. Ora tornano `pending` prima.
- **Audio tenuto un anno, davvero:** `docker-compose.yml` imponeva 24 h e 7 giorni sopra il `.env`, quindi
  l'anno deciso il 30/11 non valeva: dell'audio trascritto prima del 04/12 non resta niente. Ora valgono i
  valori del `.env` (8760 h per il trascritto, 365 giorni per il resto).
- **Quanto si riempiono memoria e microSD** (migrazione 054): l'app manda ogni 15 minuti al massimo i picchi del
  buffer del ciondolo a `PUT /api/device/buffer`, e il server ne tiene uno per giorno (`device_buffer_days`).
  Fra qualche settimana dice se la scheda serve: in memoria stanno ~27 minuti di parlato, e l'audio lascia
  il ciondolo solo quando il server l'ha (`UPLOAD_OK`). Parte con la prossima build dell'app.
- **Chi parla, solo quando conta (22/12, migrazione 056):** a conversazione chiusa il modello dice se vale la
  pena ritrovarla (`conversations.relevant`) e di quali voci sconosciute serve il nome (`voice_questions`):
  "Who is this?" sotto il riassunto, "Other moments" per il resto (`judge_conversation`). Promesse accese in
  produzione (`CONVERSATION_PROMISES=true` nel `.env`): sul parlato vero sbagliano ancora spesso (il 20–21/12
  una giusta su quattro). La parte nell'app parte con la prossima build iOS.
- **Revisione della UI e tetto per richiesta (13–14/12, migrazione 055):**
  - `make screenshots` e `make accessibility`: le schermate dei test in formato iPhone e le linee guida di
    accessibilità di Flutter; una revisione con tre agenti in [ux-review-2026-12](ux-review-2026-12/README.md),
    con ~35 correzioni piccole fatte e le scelte più grandi da decidere.
  - **Audio in Privacy:** quanto tenere l'audio trascritto lo sceglie ogni account (1 giorno … 1 anno,
    `users.audio_retention_days`); senza scelta vale `COMPLETED_AUDIO_RETENTION_HOURS`.
  - **Tetto per richiesta** (chat e voce, non le routine): 20 passi, 300k token, 45 s; oltre, nessuna nuova
    chiamata parte e la risposta lo dice (`REQUEST_MAX_STEPS`, `REQUEST_MAX_TOKENS`, `REQUEST_TIMEOUT_SECONDS`).
  - Le esecuzioni `interrupted` tengono token e costo dei loro passi; la pulizia all'avvio si arrende dopo 10 s.
- **App e cartelle (04–05/12, migrazioni 051–053):**
  - Le **Apps** sostituiscono assistenti e catalogo di routine: un'app è una chat (l'assistente) più le sue
    routine. Store in Library → Apps e "Apps for you" su Today; "Make an app" da una frase.
  - Le **cartelle** sostituiscono Saved e Documenti in Library: di note o checklist, con colore, documenti e
    aggiunta automatica di ciò che nomini.
  - **Menu più corto:** Library ha People, Folders, Places e Apps; il Profilo è solo impostazioni, con
    Connections per le app collegate e l'attività.
  - **Risultati brevi** (una frase, al massimo 5 punti) con il nome dell'app; in Ask un solo pulsante sceglie
    chi risponde. Ogni routine ha un nome breve (`routines.title`, 053), scritto dal modello quando la crea.
  - **Tolti dal server** il catalogo di routine (`/routines/catalog`), i template e il compose degli assistenti.
- **Uso:** 62 conversazioni in tutto, ~17 ore negli ultimi 30 giorni, un solo account attivo nelle ultime due
  settimane, 4 conversazioni nella settimana del 30/11; 2 fatti su persone, troppo pochi per il consolidamento
  notturno.

**Aggiornamento 30/11** (lavoro del 28–30/11, tutto su `main`):
- **Trascrizione con ElevenLabs Scribe v2** (`STT_PROVIDER=elevenlabs`, 30/11) al posto di Deepgram Nova-3: su
  34 spezzoni italiani di YODAS con sottotitoli affidabili sbaglia l'11,0% delle parole, contro il 16,1% di
  Gladia e il 17,5% di Deepgram; costa 0,20 $/ora contro 0,26. Gladia traduce in italiano chi parla inglese:
  scartato. Risultati e metodo in [MODEL-EVALUATION.md](MODEL-EVALUATION.md). Un keyterm rifiutato non fa più
  perdere il segmento. Mai provato sull'audio del ciondolo: da guardare i primi giorni.
- **Niente trascrizione del silenzio** (29/11): Silero VAD sul server (soglia 0,3) scarta i segmenti senza
  parlato prima di pagarli; sui dati del 21–28/11 toglie 319 dei 888 segmenti vuoti e perde 4 dei 420 con parole.
- **"Who was there?"** (29/11) in cima al trascritto: ogni voce con le sue righe; nominare una riga di
  "Person 2" nomina tutte le sue righe e i suoi turni nella conversazione (pyannoteAI l'ha già separata per
  intero). Le voci sconosciute sono numerate anche da sole (`voice_group`), il trascritto dice "Other" finché
  ce n'è una.
- **Today** (29/11): una linea del tempo in uno spazio fisso, riquadri To do e Routines sotto, una lista
  "Getting started" per chi comincia (prima era vuota).
- **Foto e voci** (29/11): il luogo di scatto va con la foto (migrazione 050) e nella risposta; un segmento forte
  è "tuo" solo se la voce somiglia almeno un po' alla tua (un video ad alto volume non è più te); "You" sempre
  dello stesso colore.
- **Trascrizione pagata meno** (30/11): la seconda lettura di una conversazione chiusa salta i segmenti dove non
  è stato sentito niente (273 dei 468 minuti riletti nelle due settimane prima, pagati due volte a vuoto, anche a
  pyannoteAI). La seconda lettura resta: su YODAS Scribe sbaglia il 15,9% delle parole su pezzi da ~5 s da soli
  contro il 12,6% sullo spezzone intero, e metà dei segmenti del ciondolo è sotto i 5 s. Tre trascrizioni alla
  volta: l'arretrato che il telefono carica aspettava circa un minuto (le frasi appena dette erano già prima:
  1,8 s a metà, 6,3 s al 95%).
- **Codice** (30/11): `app/services/` diviso per area (`transcription/`, `voices/`, `memory/`, `ai/`, `agents/`,
  `device/`, `phone/`, `accounts/`); `get_stt_service()` in `transcription/stt_base.py`; `today_sections.dart`
  diviso in `your_day_panel.dart` e `today_start_panel.dart`.
- **Prove**: il confronto STT salva cosa ha sentito ogni servizio (`evals/data/stt-runs/`), legge altre
  cartelle (`--data`) e i dataset pubblici VoxPopuli e YODAS; i prezzi di Scribe e Gladia sono in `make usage`.

Test al 30/11: backend 1562 (ruff pulito), app 1086. Migrazioni fino alla 050.

**Aggiornamento 28/11** (lavoro del 17–23/11, tutto su `main`; resoconto per l'utente in [FEATURES.md](FEATURES.md)):
- **App ridisegnata** (17–21/11): tre schede Today · Ask · Library con barra in basso; impostazioni e ciondolo
  dietro l'icona della persona (Account), raggruppate e ridotte; pagine in stile iOS; Ask con "+" (fotocamera e
  galleria del telefono, file, app) e microfono; accesso con Google (API e app, 19–20/11).
- **Firmware 0.10.2 → 0.10.6** (21–23/11): CPU a 160 MHz (a 80 MHz si perdeva il 22% dell'audio); ritorno a
  espressif32 7.0.1 (la 8.0.0 andava in crash all'avvio del BLE); filtro passa-alto e soglia VAD adattiva (meno
  registrazioni di solo rumore); colori della camera; dal 0.10.6 il ciondolo torna visibile da solo se il
  Bluetooth si blocca (`link_watch.h`). 0.10.6 pubblicata via OTA il 23/11. Nell'app "Dimentica" funziona anche
  con il ciondolo irraggiungibile, e non si riavviano più a vicenda i segmenti (fix dell'assemblatore BLE).
- **Voci** (22/11): un segmento forte non va mai da solo a un'altra persona; niente più rinomina in massa di
  una conversazione. Dal 28/11 chi parla quando lo dice pyannoteAI a conversazione chiusa (sotto); la
  divisione con le impronte di finestre di 4 s (22/11) è stata tolta: su riunioni vere peggiorava. Dal 28/11
  le impronte sono di CAM++ (3D-Speaker, 512 numeri, migrazione 049): EER 9,7% contro 39% della ResNet34
  sulle riunioni AMI, 14% contro 36% sull'audio del ciondolo; tolta la media sottratta del 22/11, che toglieva
  l'identità della voce più frequente. Dopo il deploy `make reembed-voices` rifà le impronte dall'audio
  tenuto; le voci senza audio vanno rinominate una volta in un transcript.
- **Routine e catalogo** (22/11): routine dopo ogni conversazione (migrazioni 045 e 046); catalogo di routine e
  assistenti pronti, in Ask → Routines, nel selettore degli assistenti e in Account → Routines.
- **Foto** (21–23/11): niente oggetti indovinati in una foto scura; il ciondolo girato viene detto; le foto entrano
  nel riassunto della conversazione; il parcheggio salva foto e posizione, "salva questo posto" solo la
  posizione; una foto storta viene raddrizzata e guardata di nuovo; le domande su ciò che il web conosce usano
  la ricerca web.
- **Lingue e richieste** (22–23/11): la lingua si sceglie nel primo avvio, prima della voce, e durante la
  registrazione si vede cosa Echo sente; "Echo, …" riconosciuto anche dopo altre frasi nello stesso segmento.
  Italiano e inglese insieme di default (047, 23/11) sono stati tolti il 28/11 (048): la modalità `multi` di
  Deepgram scriveva l'italiano in croato e persiano; ora mai `multi`, rilevamento solo fra le lingue dell'account.
- **Memoria** (21/11): eval di retrieval (`make eval-retrieval`), storie per argomento, fatti su di te con la data.

Test al 23/11: backend 1549 (ruff pulito), app 1091 (`flutter analyze` con 2 info già presenti), firmware 196 in
20 suite native. Migrazioni fino alla 048; il server applica le nuove solo con `make deploy`.

Storia precedente:
Aggiornamento 10/11: il worktree contiene la migrazione 039 per il recovery STT e i relativi fix
di ingest; la migrazione del grafo di memoria nella specifica del 09/11 è stata spostata alla 040
per evitare conflitti. Le modifiche locali non equivalgono a un deploy: revisione Alembic e stato
del server vanno verificati prima del rilascio. In questa sessione sono passati 20 test DB-free
delle migrazioni, Ruff, `py_compile` e `git diff --check`; i test d'integrazione non sono stati
eseguiti (manca `.env` e PostgreSQL locale). Il gate reale di due ore su iPhone resta da eseguire.
Prima analisi su `main` @ `5b235d0`; aggiornato dopo le correzioni del 13/10, le azioni Composio del
13–14/10 e la verifica completa sul nuovo PC del 14/10 (tutte e tre le suite eseguite, Composio provato
dal vivo). Aggiornato il 16/10 dopo la nuova interfaccia, il primo avvio con account e registrazione,
l'aggiornamento del firmware via Bluetooth e Promemoria/Calendario dell'iPhone. Aggiornato il 22/10 dopo la
ricerca web, gli incarichi ricorrenti, le nuove schede Today · Ask · Profile, i to-do solo su richiesta e le
promesse più rigide. Aggiornato il 28/10 dopo gli incarichi che parlano solo quando serve. Aggiornato il 04/11
dopo memoria, documenti, assistenti e WhatsApp (29/10), le correzioni di sicurezza del 29/10, il deploy corretto
(30/10) e il tracciamento delle esecuzioni (31/10). Aggiornato il 05/11 dopo i dati di esempio, la scelta della voce e i
documenti divisi in passaggi più corti. Il dettaglio di quanto resta è in [ROADMAP.md](ROADMAP.md);
il progetto del coordinatore multi-agente in [multi-agent/](multi-agent/README.md).

---

## 1. Cos'è Echo

Wearable "second brain": un pendente ESP32-S3 ascolta, registra solo quando rileva voce, manda l'audio
al telefono via BLE; l'app lo inoltra a un backend self-hosted che trascrive, estrae entità
(persone, task, idee, eventi, note), costruisce una memoria vettoriale e risponde a domande in linguaggio naturale (RAG).
Su richiesta esplicita (chat o "Echo, …" a voce) agisce sulle app collegate tramite Composio.

```
XIAO ESP32-S3 Sense ──BLE (Opus, frame + CRC)───▶ App Flutter (iOS-first) ──HTTP──▶ FastAPI
  VAD + pre-buffer                                 relay, upload, UI                  │ Redis queues
  PSRAM 6 MB + microSD cifrata                                                        ▼
  mute persistente (NVS)                                                    Worker: STT → speaker → analisi
                                                                            → entità → chunk/embedding
                                                                            + richieste vocali "Echo, …"
                                                                            + riassunti, digest, retention
                                                          Azioni: agente → Composio (Gmail, Calendar, Slack…)
                                                                                      ▼
                                                                         PostgreSQL + pgvector
```

| Componente | Tecnologia | Test |
|---|---|---|
| `firmware/` | Arduino (espressif32 7.0.1) + NimBLE 2.3.2, PlatformIO | 20 suite Unity native, 196 test al 23/11 (protocollo, transfer, bond, mute, pulsante, OTA, buffer, foto, audio, collegamento) |
| `mobile/` | Flutter 3.44 (flutter_blue_plus, secure storage, local notifications) | 1091 test al 23/11 (servizi + widget), `flutter analyze` con 2 info |
| `backend/` | FastAPI async, SQLAlchemy, Redis, OpenAI, Deepgram, Composio, Argon2, MCP SDK, sherpa-onnx | 1549 test pytest al 23/11, ruff pulito |
| `simulator/` | Python, simula il device via HTTP | — |

Fase attuale: **Core Beta** ([spec](superpowers/specs/2026-10-01-core-beta-design.md)): un utente, un iPhone,
un wearable, un backend. Le tre tranche (device reliability, memory controls, mobile experience) sono mergiate;
**il gate della beta (test continuo di 2 ore su iPhone) non è ancora stato eseguito**: checklist in
[BETA-GATE-CHECKLIST.md](BETA-GATE-CHECKLIST.md).

---

## 2. Funzionalità implementate

### Firmware
- Cattura PDM 16 kHz con guadagno del microfono regolabile dall'app (1–8, predefinito 3), VAD a soglia di energia
  (250, senza la componente continua), pre-buffer ~500 ms per non perdere l'inizio parola.
- Encoding Opus 32 kbit/s dalla 0.9 ([ADR 0011](adr/0011-opus-audio-encoding.md); fino alla 0.8 IMA-ADPCM); un segmento
  finisce a una pausa di ~1,4 s o al massimo dopo 25 s.
- Buffer PSRAM da 6 MB con politica **drop-oldest** e contatore dei segmenti persi; con una microSD i segmenti che
  non ci stanno passano sulla scheda, cifrati.
- Trasporto BLE a frame: finestre di ACK, restart segmento, `UPLOAD_OK` come unico dequeue, CRC32 ([ADR 0006](adr/0006-ble-relay-through-phone.md)).
- BLE Secure Connections + bonding con un solo peer; `FORGET_BOND`; caratteristiche cifrate.
- `SET_TIME` (ancora temporale dal telefono), `SET_MUTED` persistente in NVS, `DEVICE_STATUS` v2, `DEVICE_INFO`.
- **Fotocamera** (protocollo 3, [ADR 0007](adr/0007-camera-photos-on-request.md)): `TAKE_PHOTO` dall'app, foto JPEG
  (XGA) scattata in un task sul core 0 con il sensore acceso solo per lo scatto, tenuta in RAM fino a `UPLOAD_OK` e
  inviata prima dell'audio; `PHOTO_FAILED` se in muto, occupato, senza fotocamera o se lo scatto fallisce; LED acceso
  durante lo scatto. Provato sull'hardware il 24/10 con Echo (scatto, invio via Bluetooth, risposta in chat).
- **Pulsante fisico** (D1/GPIO2): pressione breve = foto, lunga = muto/riattiva.
- **Aggiornamento via Bluetooth** (protocollo 4, [ADR 0009](adr/0009-firmware-updates-over-ble.md)): l'app scarica
  la versione dal server, la invia a pezzi verificando lo SHA-256; il dispositivo torna alla versione precedente se
  la nuova non si collega all'app entro 5 minuti. Dal 0.8.0 (protocollo 6) solo immagini firmate con la chiave di
  rilascio (`scripts/firmware-signing-key.sh`, chiave privata in `firmware/signing/`, mai nel repo). Firmware
  attuale 0.8.0.
- **microSD** (24/10, 0.6.0): quando la PSRAM è piena i segmenti più vecchi passano su file da 4 MB nella scheda
  (SPI, CS GPIO21: il LED non si usa più), con la posizione di lettura salvata e i record tagliati o con CRC
  sbagliato saltati; il telefono riceve prima quelli della scheda. Senza scheda come prima. Dal 0.7.0 (protocollo
  5) l'audio sulla scheda è cifrato (AES-256-CTR con un IV per record, chiave di 32 byte fatta sul dispositivo
  all'avvio con la radio accesa e tenuta nella NVS; senza chiave la scheda non si usa), i record in chiaro del
  0.6.0 vengono cifrati all'avvio, e DEVICE_STATUS (26 byte) dice se la scheda è in uso, dimensione, spazio
  libero e parlato in attesa: la riga "microSD" in Profile → Echo. Chi ha l'intero dispositivo può leggere la
  chiave dalla flash (cifratura della flash non attiva).

### App mobile
- **Primo avvio** ([design](superpowers/specs/2026-10-16-first-run-and-sign-in-design.md)): schermata di avvio nei
  colori di Echo (chiara e scura), benvenuto animato, accesso con email e password o **creazione dell'account**,
  permessi, abbinamento (rimandabile), privacy, primo risultato con un comando vocale. Il server è fisso nell'app;
  Apple e Google sono mostrati come "in arrivo".
- **Account:** ogni telefono riceve una chiave sua (nel Keychain/Keystore); Settings → Devices elenca telefoni e
  chiavi per gli script, con Sign out e Revoke; una chiave revocata altrove fa uscire il telefono una volta sola e
  lo dice sul benvenuto.
- Tre schede **Today | Ask | Profile** (22/10, [design](superpowers/specs/2026-10-22-app-tabs-redesign-design.md))
  con il pulsante Ask rotondo al centro (tenuto premuto detta la domanda) e la **pillola del dispositivo** (tocco =
  schermata Echo: stato, batteria, muto, riconnessione, firmware, Forget device; pressione lunga = muto). Tasks è una
  pagina di Today. **Profile:** nome, email e lingua; la scheda Echo; "Echo does" (Apps, Routines, On this iPhone,
  Notifications, Activity), "You" (Voices, Language, Privacy, Appearance), What Echo can do, e Devices, server,
  diagnostica, About.
- Interfaccia "A + C": pannelli su un fondo quieto, font Archivo; tema "System" di default, scuro quasi nero.
- **Conversazioni** (in Today, dove è finito Memories): per giorno (emoji, titolo, riassunto, persone, "Live"),
  ricerca sul server, dettaglio con Summary (promesse con la frase d'origine, eventi, idee) e Transcript correggibile.
- **Tasks:** task aperti per scadenza, completamento con Annulla, "Not a task", conversazione d'origine.
- **People** (in Memories): persone per ultima volta viste; la pagina di una persona ha ruolo e note, task ed
  eventi che la nominano, conversazioni in cui compare e "Ask about" (nuova chat con la domanda già inviata).
  Anche una conversazione ha "Ask about this conversation".
- **Today, a modo tuo** (28/10, [design](superpowers/specs/2026-10-28-today-your-way-design.md)): il dispositivo solo
  se c'è un problema, in cima solo le **azioni da confermare** ("+N more"), poi le sezioni nell'ordine scelto
  dall'utente: From your routines, **To do today**, **Coming up today** (gli appuntamenti di oggi ancora da venire dal
  calendario dell'iPhone, con "Last time: …" sotto quello entro l'ora), **Your day** (conversazioni e foto; la
  conversazione in corso con durata, persone, titolo e ultima frase), People, Saved, **Where you've been** (i luoghi
  di oggi se Places visited è acceso; un tocco apre la mappa) ed **Earlier days**. "Edit Today" in fondo nasconde e
  sposta le sezioni (salvato sul telefono); la ricerca in tutta la memoria è un'icona in alto. "Echo is working
  on…" è in Ask, in fondo al thread.
- **Spoken answers** (28/10, Profile): il telefono legge ad alta voce le risposte alle richieste a voce, anche a
  schermo bloccato (`flutter_tts`, modalità audio in background su iOS). Off / solo in cuffia / sempre; Echo va in
  muto mentre il telefono parla (anche in cuffia: un'auto o una cassa Bluetooth sembrano cuffie) e torna ad
  ascoltare dopo (se l'app muore a metà, lo rimette in ascolto alla riconnessione). Testo senza markdown né link,
  tagliato a ~500 caratteri ("Il resto è in Ask."); tenere premuto Ask ferma la voce, e mentre detti non parla.
  **Voice** (05/11): sul piano free la voce del telefono per la lingua, senza scelta. Su plus e unlimited
  (`premium_voice`) le **voci naturali di Echo** (OpenAI gpt-4o-mini-tts, `POST /api/speech`, circa 0,015 $ al
  minuto, nei costi di `make usage`): il server fa l'MP3, il telefono lo suona abbassando la musica
  (just_audio, audio_session); offline o su errore legge la voce del telefono. Oppure una delle voci dell'iPhone
  per la lingua (Premium e Enhanced prima). Scelta salvata sul telefono.
- **Salute** (05/11, Profile → Health, migrazione 034): l'app firmata con un Apple ID gratuito (SideStore) non
  può leggere HealthKit, quindi lo fa un'automazione di **Comandi rapidi** ogni sera: sonno della notte, passi,
  distanza, esercizio e allenamenti, in POST a `/api/health/day` con una chiave che può solo inviare questo
  (scope `health`, creata in Profile → Health, revocabile). Il server legge numeri all'italiana e il sonno in ore,
  minuti o secondi; gli ultimi 14 giorni entrano in ogni risposta (`services/phone/health.py` via `personal.py`), quindi
  anche nei grafici. Guida: [HEALTH-SHORTCUT.md](HEALTH-SHORTCUT.md). I dati di esempio aggiungono una settimana
  di Salute (solo nei giorni senza dati veri).
- **Grafici nelle risposte** (05/11, Ask, come ChatGPT): senza che l'utente lo chieda, quando una risposta in
  chat parla di almeno 4 numeri veri nel tempo o per categoria (memoria, Salute, cose salvate, app, web; per un
  andamento cerca prima abbastanza punti), il modello aggiunge un blocco ```echo-chart: colonne (giorni,
  settimane, mesi), barre (categorie), linea (fino a 3 serie, scala che segue i valori), torta o barra di
  avanzamento; con un obiettivo tratteggiato ("target") e una frase di sintesi ("note"), la colonna più alta
  piena e i valori oltre l'obiettivo in ambra; l'app lo disegna con i suoi colori (`widgets/echo_chart.dart`,
  nessuna libreria). Solo in chat scritta (mai a voce né negli incarichi); un blocco illeggibile si salta, uno a
  metà mentre arriva la risposta dice "Drawing a chart…"; la voce legge solo il testo.
- **Assistenti, 05/11 pomeriggio:** in Ask una riga sempre visibile con Echo e ogni assistente, un tocco
  apre la sua ultima chat (o una nuova): ogni assistente ha la sua storia, ritrovata cambiando. L'agente
  conosce i documenti dell'assistente (o tutti, se nessuno è scelto) e li legge interi con
  `ECHO_READ_DOCUMENT` ("riassumi la busta paga"), non solo i passaggi vicini alla domanda. Le note si
  aggiornano da sole, senza chiederlo, quando l'utente dice qualcosa di durevole sul tema, e la risposta lo dice
  ("Added to its notes: …").
- **To-do solo su richiesta** (05/11): dalle conversazioni non nasce più nessun to-do, nemmeno le promesse; li
  crea solo una richiesta a Echo ("Echo, segnami…"). `CONVERSATION_PROMISES=true` riaccende le promesse.
- **Example data** (05/11, Profile, migrazione 033): un interruttore che riempie Echo con alcuni giorni di
  esempio (6 conversazioni in italiano o inglese secondo la lingua dell'account, 3 fatti, 3 cose salvate, 3
  luoghi). Le conversazioni sono segmenti con la trascrizione, analizzati dal worker come quelli veri (persone,
  task, eventi, ricerca, riassunti). Ogni riga creata è in `demo_items`: spento, cancella solo quelle (persone e
  task citati anche altrove restano; le liste salvate dove hai messo cose tue restano) e riscrive i riassunti dei
  giorni scritti nel frattempo.
- **Altre lingue e traduzione** (28/10, Profile → Language): fino a 4 lingue sentite intorno (en, it, es, fr, de,
  pt). Con almeno una, la trascrizione riconosce in quale lingua è ogni segmento (Deepgram `detect_language`
  ristretto a quelle; se rifiuta le keyterm insieme, riprova senza) e la salva; senza, nulla cambia. Nella
  conversazione le righe in un'altra lingua hanno l'etichetta "EN" e "Translate to Italiano" mostra la traduzione
  sotto l'originale (LLM, una volta per riga, salvata; una riga corretta si ritraduce).
- **Memoria** (29/10, Profile → Memory): **About you**, frasi su di te (60 al massimo) in ogni risposta; Echo ne
  propone fino a 3 per conversazione dalle tue parole (righe [You], dopo il riassunto), mai su salute, politica,
  religione, sessualità, etnia, debiti, e le usa solo se le tieni; "ricordati che…"/"dimentica che…" le aggiungono
  o tolgono a voce (tenuti solo se il tuo messaggio lo chiede; altrimenti restano suggerimenti). **Documents**:
  PDF, Word, testo, Markdown (10 MB, 30 al massimo); il worker legge il file in un thread, con limiti (pagine,
  dimensione aperta, lunghezza del testo), lo butta appena letto e tiene solo il testo, diviso in passaggi corti (~120 parole, 1.200 caratteri al
  massimo; dal 05/11, migrazione 032 che reindicizza quelli già caricati) e indicizzato sotto il nome del documento; uno
  illeggibile (PDF scansionato, password, file binario, zip enorme) finisce "failed" con il motivo. Le risposte di
  memoria usano i 3 passaggi più vicini (similarità ≥ 0,35), nominando il documento; le app collegate via MCP non
  vedono i documenti. Fatti e documenti sono nell'export.
- **Assistenti** (29/10, Profile → Assistants; idee da Khoj agents, Letta e le prompt app di Omi): Echo dedicato a
  una parte della vita, da modello (Lavoro, Dieta, Sonno; dieta e sonno dicono di non essere un medico) o da zero:
  nome, emoji, istruzioni (2.000 caratteri), note (3.000) che l'assistente aggiorna da solo con uno strumento
  (aggiunge o toglie una riga; piene, si buttano le più vecchie), documenti scelti (nessuno: tutti); 10 al massimo.
  In Ask una nuova chat parte con un assistente (chip Echo e uno per assistente); la sua chat passa sempre
  dall'agente con le sue istruzioni e note dopo quelle dell'utente, ricorda l'assistente anche riaperta, e la
  cronologia mostra emoji e nome. Gli incarichi creati nella sua chat girano come lui. Cancellarlo lascia chat e
  incarichi a Echo. **Creazione a voce** (05/11, come Lindy e i Gem di Gemini; sostituisce le domande guidate): una cosa alla
  volta. 1) La domanda "What should it do for you?" e un microfono grande al centro ("Type it instead" e gli
  esempi, cioè i 6 modelli come testi di partenza, piccoli sotto); 2) mentre parli le parole compaiono grandi e
  il microfono pulsa; 3) le parole da correggere, "Create it" e a destra il microfono per aggiungerne; 4) Echo
  scrive nome, emoji, istruzioni e prime note (`services/agents/assistant_builder.py`), nome e istruzioni si cambiano
  lì, poi "Save <nome>"; "Say it again" torna alle parole, "More settings" apre l'editor (emoji, note,
  documenti), dove "✨ Improve with Echo" riscrive le istruzioni da poche parole, con Undo.
- **WhatsApp in lettura** (29/10, Profile → WhatsApp): un servizio Node (`whatsapp/`, Baileys 7) collega il numero
  dell'utente come dispositivo con un codice di abbinamento; mai online, non invia e non segna come letto. Tiene
  le chat private (entrambi i lati, niente gruppi) solo in RAM, 7 giorni e 20.000 messaggi al massimo; le chiavi
  della sessione nel volume `whatsapp_data`. L'agente ha `WHATSAPP_LIST_CHATS` e `WHATSAPP_READ_CHAT` in Ask, nelle
  richieste a voce e nelle routine, solo mentre è collegato. Non ufficiale: WhatsApp può bloccare il numero.
  Acceso di default nel compose (token predefinito finché non se ne mette uno nel `.env`; URL vuoto lo spegne).
- Relay BLE con riassemblaggio pacchetti, riconnessione automatica con backoff, restore state iOS (`bluetooth-central`).
- Policy di rete (Wi-Fi only opzionale), notifiche locali (disconnessione, perdita audio, upload falliti).
- Ask: risposte in streaming mentre vengono scritte, fonti con titolo e giorno della conversazione (aprono la
  conversazione), suggerimenti dalle conversazioni e persone recenti; "Add to calendar" dagli eventi passa
  dall'agente (conferma se ci sono invitati).
- Ask: **un unico thread con Echo** (22/10): domande scritte, richieste a voce ("By voice · 08:02"), foto con la
  risposta e le azioni rapide (Translate it, Ask more, Remind me quando la foto mostra una data), i risultati
  degli incarichi solo quando l'utente li porta con "Ask about this"; New chat apre una chat a parte; fonti web
  cliccabili; storico completo, input vocale, markdown, **schede Confirm/Cancel**.
- **Ask → Routines** (28/10): in cima ad Ask un selettore Chat | Routines; i risultati degli incarichi per giorno,
  con il testo intero e le fonti, filtrabili per incarico; i controlli senza novità in una riga grigia.
- **Today → From your routines** (28/10): i risultati di oggi sopra "To do today"; un tocco apre il testo intero.
- **Profile → Routines:** gli incarichi con orario, modo ("Tells you only if…"), prossima esecuzione e ultimo
  risultato (si apre intero), "See all results"; pausa e cancellazione.
- Settings → Automations: **Integrations** (collega/scollega app tramite Composio, ricerca) e **Activity** (registro azioni).
- Notifiche delle risposte vocali al primo risveglio dell'app (upload di un segmento o ritorno in primo piano) e,
  per gli incarichi, quando arriva il comando `voice_update`; il tocco apre il thread in Ask.
- **Chi hai davanti** (24/10): quando una voce nominata parla (soglia sicura, mai la tua), il server manda il comando
  `person_brief` con quello che c'è da sapere (promesse nei due sensi, ultima conversazione), mostrato subito come
  notifica che apre la persona; al massimo una volta ogni 4 ore per persona, mai entro un'ora da un briefing di
  calendario su di lei, sotto l'interruttore dei briefing, ore di silenzio e tre al giorno in totale (registro in
  Redis, `services/phone/notice_ledger.py`); nessuna chiamata al modello.
- **Foto:** pulsante 📷 in Ask (il testo scritto diventa la domanda), risposta nella chat con la miniatura (tocco =
  schermo intero); i comandi "Echo, cos'è questo?" arrivano con un long poll e vengono inoltrati al dispositivo; le
  foto si caricano anche con "solo Wi-Fi". Protocollo 2 e 3 accettati.
- Tema chiaro/scuro, errori API tipizzati, logout.

### Backend
- **Ricerca web** (22/10, `services/ai/web_search.py`): lo strumento di OpenAI offerto a chat, voce, agente e incarichi
  finché l'utente è sotto `WEB_SEARCHES_PER_DAY` (30); ogni ricerca contata in `llm_usage` (0,010 $, da verificare);
  le pagine citate nella risposta (`web_sources`), mai nella memoria. Il meteo arriva da una fonte di OpenAI senza
  pagina da citare; una ricerca di notizie può impiegare ~12 s.
- **Incarichi ricorrenti** (22/10, `workers/routines.py`): creati dall'agente con i suoi strumenti (anche senza app
  collegate), eseguiti ogni minuto con `FOR UPDATE SKIP LOCKED`, senza strumenti da confermare, ora locale anche
  col cambio dell'ora; se il server era giù da più di 2 h l'esecuzione è saltata. Migrazione 020. Dal 28/10
  (migrazione 026) ogni esecuzione è una riga di `routine_runs` (90 giorni) e ogni incarico ha un modo: `always`,
  `only_if` (risposta JSON, parla solo se vale la condizione) e `only_new` (il server scarta quanto già
  riferito, riconoscendo lo stesso link anche con parametri diversi); una risposta illeggibile è convertita una
  volta, poi riferita com'è. Il telefono è avvisato solo per risultati ed errori.
- **To-do e promesse** (22/10): dalle conversazioni nascono solo le promesse esplicite dell'utente; gli altri to-do
  li chiede l'utente ("Ehi Echo, segnami…"): nella lista di Echo, nell'app che nomina o nei Promemoria per un'ora.
- **Account** (`routers/auth.py`): `POST /api/auth/login` e `/register` danno una chiave per telefono (solo l'hash
  nel DB), `logout`, `devices`, revoca; password Argon2 controllate fuori dal loop; tentativi falliti contati prima
  del controllo, per indirizzo e per email (10 in 15 minuti); al massimo 5 registrazioni l'ora per indirizzo;
  `REGISTRATION_OPEN=false` chiude la registrazione; `make create-user` / `make set-password` dal server.
  Dal 29/10 i limiti sono per account, al massimo 10 telefoni collegati (`MAX_PHONES`). La registrazione dall'app
  chiede almeno 10 caratteri; gli account creati da riga di comando accettano qualsiasi password non vuota.
- **Piani e quote** (24/10, `services/accounts/plans.py`, [design](superpowers/specs/2026-10-24-plans-and-quotas-design.md)):
  free, plus e unlimited, assegnati dall'operatore con `make set-plan` (un account nuovo è free). Ogni piano ha
  minuti di parlato al mese (oltre il limite si trascrivono solo i primi minuti del giorno; il parlato in ritardo
  aspetta), ricerche web al giorno e numero di incarichi: free 300 min, 5 ricerche, 2 incarichi; plus 1500, 30, 10;
  unlimited 9000, 60, 10. I valori si cambiano con `PLANS` nel `.env`; l'app li legge da `GET /api/plan`.
- **Sicurezza dell'agente** (29/10): solo la voce di chi indossa il dispositivo può fare richieste a Echo; quello
  dopo che una richiesta ha letto i dati di un'app, la memoria o una pagina web, l'agente non può più cambiare
  incarichi, note di un assistente, cose salvate o fatti su di te (un fatto da ricordare resta un suggerimento); il
  contesto dei follow-up della chat è tenuto per utente.
- **Tracciamento delle esecuzioni** (31/10, `core/runs.py`, migrazione 031, [U1](multi-agent/u1-run-foundation/)):
  ogni richiesta del coordinatore e ogni esecuzione di un incarico diventa una riga di `agent_runs` con i suoi passi
  (`agent_steps`: modello, token, costo, durata, esito); un tetto per richiesta su passi, token e tempo
  (`core/request_budget.py`); lo stesso correlation ID
  dall'upload ai worker (chiavi Redis `corr:{tipo}:{id}`, 7 giorni). `make runs` mostra le ultime esecuzioni.
  Spento di default (`RUN_TRACKING_ENABLED`). È la prima delle sette unità del coordinatore multi-agente.
- **Costi** (`app/services/ai/usage.py`): ogni chiamata a pagamento (trascrizione, embedding, i quattro ruoli
  dei modelli) è contata per utente e giorno in `llm_usage`; `make usage` stampa il costo di un giorno, per
  tipo di lavoro, e il costo di un'ora di parlato. I prezzi (`app/usage_prices.py`) sono da verificare.
- **App collegate e MCP** (`app/mcp/`): chiavi `read` per Claude, Cursor e simili, solo su `/mcp`; sei
  strumenti di sola lettura sulle memorie; la REST rifiuta quelle chiavi (403).
- **Domande su Echo e fuori tema**: le istruzioni del modello sanno cosa sa fare Echo; domande generali con
  risposta breve "non dalla memoria", nessuna invenzione sul passato né su informazioni in tempo reale.
- **La lingua che parli**: una per account (inglese o italiano), per la trascrizione e la dettatura.
- **Promemoria e Calendario dell'iPhone** ([ADR 0010](adr/0010-iphone-reminders-and-calendar.md)): l'agente li usa
  tramite comandi all'app (EventKit), senza Composio.
- `POST /api/segments`: ingest idempotente (hash audio + `recorded_at`), limite 5 MB, rate limit 60/min.
- Worker: STT (OpenAI `gpt-4o-transcribe` o Deepgram) con prompt contestuale, pulizia testo, filtro trascrizioni banali,
  classificazione speaker per energia, retry esponenziale + circuit breaker + dead letter queue.
- Analisi: conversazioni separate da silenzio del device, **buco di tempo reale** o **durata massima (2 h)**;
  estrazione entità con contesto persone note e **date/orari/durate risolti rispetto al giorno della registrazione**;
  consolidamento + dedup fuzzy/LLM, chunk incrementali con embedding.
- **Titoli e riassunti per conversazione** generati in modo asincrono a conversazione chiusa (`workers/summaries.py`), letti per intero e con i nomi delle voci riconosciute (`spoken_lines`).
- RAG `POST /api/query`: filtro temporale da linguaggio naturale (IT/EN) o esplicito (anche aperto), ricerca vettoriale
  chunk + entità, re-ranking da feedback, follow-up multi-turn; storico completo in Postgres, contesto ricaricato se Redis è scaduto.
- **Azioni via Composio** (`app/actions/`, [design](superpowers/specs/2026-10-13-composio-actions-design.md)):
  - Gmail, Google Calendar, Slack, Telegram (bot), Todoist, Notion + altre app cercabili; WhatsApp/Instagram personali no.
  - Agente OpenAI con tool calling e `search_memory`; dalla chat solo quando la richiesta riguarda un'app
    (pre-controllo a parole chiave + verifica dell'intento), dalla voce con "Echo, …" (anche "Eco", "Hey/Ehi Echo").
  - Lettura e creazione subito; invio ad altri, modifica, cancellazione e creazioni con invitati → azione in attesa
    da confermare (30 min, una volta sola). La scheda mostra tutti gli argomenti; strumenti sconosciuti = conferma.
  - Registro di ogni chiamata eseguita (anche quando la richiesta fallisce a metà); timeout → esito "sconosciuto".
  - Retry sicuri con `client_request_id`; messaggi espliciti se l'app non è collegata o Composio non risponde.
  - Sostituiscono le vecchie integrazioni automatiche, le regole e il client Google Calendar scritto a mano (rimossi).
- **Foto:** l'intento vocale ha l'opzione fotocamera; richieste in `photos`, comandi al dispositivo in Redis
  (`GET /api/device/commands`, long poll), JPEG nel DB, worker che chiede al modello visivo (`gpt-6-luna`) la
  risposta per la chat e la descrizione per la memoria (chunk con `photo_id`, mantenuto dalla rianalisi); richieste
  senza risposta falliscono dopo 90 s con un messaggio. La sessione vocale è bloccata mentre viene riscritta.
- Correzione trascrizione con audit + rianalisi in coda con lock distribuito, senza chiamate esterne.
- Eliminazione conversazione a cascata; retention audio (completati 24 h, incompleti 7 giorni).
- Digest giornaliero automatico (alle 4:00 locali, per il giorno appena finito), CRUD entità/task, merge entità,
  `/health`, `/metrics` Prometheus, admin DLQ (anche per le rianalisi).

---

## 3. Problemi

### Risolti il 13/10/2026 (su `main`)

| # | Problema | Commit |
|---|---|---|
| 1 | La rianalisi (modifica in staging) scatenava integrazioni e regole, duplicando eventi/task | tolta, nessun commit necessario |
| 2 | Storico chat sovrascritto dalla history Redis (scadenza 30 min, max 20 messaggi) | `6eb2c9d` |
| 3 | Progetti nativi iOS/Android ignorati da git | `a591b1e`, versionati il 14/10 in `e9f5ffd` |
| 4 | Eventi "tutto il giorno" rifiutati da Google (fine = inizio) | `6eb2c9d` |
| 5 | Eventi automatici senza orario e con date non ISO | `e231d95` |
| 6 | DLQ: voci di rianalisi mandavano in 500 elenco e retry, e venivano perse | `6eb2c9d` |
| 7 | Il refresh del token Calendar faceva commit a metà dell'analisi | `e231d95` |
| 8 | OAuth Google senza protezione CSRF (`state` = user_id in chiaro); errore riflesso non escapato | `18d963a` |
| 9 | Filtri data espliciti aperti mandavano in crash `/query`; `session_id` non UUID → 500 | `18d963a`, `6eb2c9d` |
| 12 | Conversazioni infinite se il device non misurava mai 2 min di silenzio | `2f7e4d5` |
| 13 | Titoli/riassunti delle conversazioni mai generati | `2f7e4d5` |
| — | Spostare un evento da chat ne azzerava la durata; cambiare solo l'orario non aveva effetto | `e231d95` |
| — | Test `test_analysis_pipeline_preserves_normal_call_order` rotto su `main` | `2f7e4d5` |
| 10 | La condizione `speaker` delle regole non matchava mai | `fb1d8eb` |
| 14 | Calendario e digest con confini del giorno in UTC; digest con un giorno di ritardo | `fd36b64`, `fb1d8eb` |
| 15 | Modifica/cancellazione eventi da chat richiedevano un `event_id` mai visto dal modello | `fd36b64` |
| 16 | Due chiamate a GPT-4o per ogni domanda sulla memoria | `fd36b64` |
| 17 | `/api/stats` e `/metrics` senza autenticazione, conteggi globali | `fb1d8eb` |
| — | CI rossa: 60 errori ruff; `speaker_detector.py` e il suo test incollati due volte (la copia peggiore vinceva) | `0d09920` |
| 11 | Soglia speaker fissa al 70° percentile: ora `SPEAKER_THRESHOLD_PERCENTILE` (la calibrazione resta da fare) | `0fb07c8` |
| 12b | RAG e digest filtravano le conversazioni per inizio: ora per sovrapposizione col periodo | `0a4c248` |
| 18 | Allo shutdown il worker cancellava subito il lavoro in corso | `6c3b603` |
| 19 | Lingua mista: testi fissi in inglese, chat nella lingua della domanda, riassunti/digest in inglese, prefissi `[You]`/`[Others]` | `5633513` |
| 20 | Todoist REST v2 dismessa (410): passata all'API v1; client unificati per integrazioni e regole | `4cb25d7` |
| — | `POST /api/query/feedback` rispondeva sempre 500 (il 👍/👎 non funzionava) | `5633513` |
| — | Installazioni nuove senza la migrazione 006 (`schema.sql` + `stamp head`); `deploy.sh` nascondeva le migrazioni fallite | `3fbb621` |

### Risolti il 13–14/10/2026 nel lavoro sulle azioni Composio

Revisione per ogni task + revisione finale dell'intero lavoro e due giri successivi. Correzioni principali: richieste chat
oltre il timeout dell'app con retry che ripeteva l'azione; eventi con invitati creati senza conferma; scheda di conferma
che nascondeva destinatari (cc/bcc), testo e fuso orario; toolkit cercati mai usati; troppi strumenti offerti al modello;
risposte silenziose dalla memoria con Composio irraggiungibile; timeout riportati come "non fatto"; telemetria SDK
non davvero spenta; registro azioni perso quando una richiesta chat falliva. Dettagli e decisioni nel registro del
lavoro (`.superpowers/sdd/2026-10-13-composio-actions/`, fuori da git) e nei messaggi di commit.

### Risolti il 14/10/2026 (debito tecnico)

| Problema | Commit |
|---|---|
| Due verifiche d'intento in serie e richieste per un'app non collegata finite su un'altra app: ora una sola verifica (chat e voce) che dice quali app servono; app non collegata o non riconosciuta → "{App} non è collegata", nessuna app collegata → invito a collegarne una | `c941d1b` + fix |
| Database creato da `docs/schema.sql` + `stamp 001`: ora la migrazione 001 crea lo schema base e un'installazione nuova è solo `alembic upgrade head` (CI, `deploy.sh`, `make db-reset`, README); `schema.sql` resta come riferimento; 003 non più duplicata | `bbadc78` |
| Rate limit per IP (dietro Cloudflare Tunnel tutti condividevano lo stesso limite): ora per API key (hash), IP solo senza chiave | `2a83625` |
| Tentativi con API key sbagliata mai limitati: dopo 10 errori in 15 minuti lo stesso client riceve 429 (anche con la chiave giusta, così la risposta non rivela nulla); se Redis non risponde l'autenticazione continua a funzionare | vedi `git log` |

### Risolti il 14/10/2026 (verifica sul nuovo PC)

| Problema | Commit |
|---|---|
| `make test-all` girava sul DB di sviluppo e ne cancellava i dati dopo ogni test: ora i test rifiutano un DB che non finisce in `_test`, `make test-all` usa `echo_test` (creato e migrato da solo) nel container api | `ff887a9` |
| I test usavano le chiavi vere del `.env`: tre chiamavano OpenAI a ogni esecuzione e, con la chiave Composio valida, una query passava da Composio; ora valori finti come in CI e servizi simulati | `31b287e` |
| 13 test backend rotti (Redis mancante nel client di test, embedding finti con NaN, SQL non valido, oggetti scaduti letti dopo un rollback) | `1ee44e2` |
| "Connect" di un'app su Composio falliva con `TypeError` quando non esisteva ancora l'auth config (firma del wrapper SDK sbagliata) | `3bc3888` |
| 24 test Flutter rotti con Flutter 3.44; overflow a 320 pt con testo 1,3 in Today e onboarding; righe dei transcript lette due volte dagli screen reader | `e4b9a75`, `09538c6` |
| Progetti nativi `ios/`, `android/` e `pubspec.lock` non versionati; application id Android `com.example` | `e9f5ffd`, `450edd0` |
| 12 avvisi di `flutter analyze`; test firmware con la vecchia soglia VAD | `99c8b0b`, `c0de03f` |
| Server URL e API key da riscrivere a ogni installazione; pairing obbligatorio | `4a326d8`, `cf39a6e` |
| `make deploy` creava la chiave di esempio pubblica `my-secret-key`; porte 8000/5432/6379 aperte sulla LAN; codice morto e documentazione superata | vedi `git log` |

### Ancora aperti

Aperti dal lavoro del 17–23/11:
- **Bluetooth bloccato il 22/11:** il ciondolo registrava ma per 30 minuti non si faceva trovare, fino al reset;
  la causa non è nota (nessun log del seriale). Dal 0.10.6 torna visibile da solo, ma è provato solo nei test.
- **Voci:** soglie (`voice_centered_*`) tarate su poche correzioni e due voci. Il 28/11 una prova su due
  riunioni AMI (microfono da tavolo, 4 persone, parole alla persona sbagliata): Deepgram 9-17%, pyannoteAI
  precision-2 0,9-2,2%, il nostro raggruppamento per impronte 37-52%. Da qui pyannoteAI a conversazione chiusa
  (`services/transcription/diarization.py`); da rimisurare su conversazioni vere col ciondolo e nomi confermati. L'audio va
  a pyannoteAI (Francia), che lo tiene 24-48 ore.
- **Segmenti con testo vuoto:** dal 21/11 il 64-74% delle registrazioni torna da Deepgram senza testo (59% dei
  minuti). Dal 29/11 Silero VAD sul server (soglia 0,3) scarta prima della trascrizione le registrazioni senza
  parlato: sul 28/11 319 delle 888 vuote, perdendo 4 delle 420 con testo (1-5 parole). La causa nel firmware
  (perché la VAD del ciondolo scatta sul rumore) non è indagata.
- **Più lingue:** con un'altra lingua scelta, Deepgram rileva la lingua di ogni segmento fra quelle
  dell'account; il 28/11 su 8 segmenti un'italiana è uscita vuota (presa per inglese). Una frase che cambia
  lingua a metà resta nella lingua rilevata.
- **Dati fuori dall'UE:** trascrizione e modelli passano da Deepgram e OpenAI (USA); il server e le impronte
  vocali restano sul nostro server.
- **Ricerca web sulle foto:** conosce solo il fuso orario, non la posizione; ogni foto storta costa una seconda
  chiamata al modello.

- **Trascrizione:** dal 05/12 questo server usa Deepgram Nova-3, finiti i crediti gratuiti di ElevenLabs. Dal 30/11 al 04/12 ha usato ElevenLabs Scribe v2 (`STT_PROVIDER=elevenlabs`): sull'italiano
  sbaglia meno di Deepgram Nova-3 (11,0% contro 17,5% su YODAS, 9,6% contro 11,5% su podcast, 22,3% contro 23,7%
  su VoxPopuli) e costa meno (0,20 contro 0,26 $/ora). Gladia Solaria-1 traduce l'inglese; OpenAI non dà
  l'orario delle parole. Mai provato sull'audio del ciondolo: da riguardare i primi giorni. Non toccato dalle deprecazioni OpenAI. Solo con `STT_PROVIDER=openai` conta lo spegnimento di `gpt-4o-transcribe` (26/2/2027,
  sostituto `gpt-transcribe`); il confronto (`make eval-stt`) resta utile per scegliere il migliore, non urgente.
  Analisi, chat, agente e instradamento sono già passati a `gpt-6-luna` ([MODEL-EVALUATION.md](MODEL-EVALUATION.md)).

- **Chiave di esempio:** risolto. Il 04/11 `my-secret-key` non è più nel DB del server, e `make deploy` non la crea
  più dal 14/10.
- **Registrazione aperta, per scelta:** chiunque trovi il server può crearsi un account e usare la chiave OpenAI
  del server, entro le quote del piano free (300 minuti al mese, 5 ricerche web al giorno, 2 incarichi) e 5
  registrazioni l'ora per indirizzo. `REGISTRATION_OPEN=false` la chiude.
- **PDF da LaTeX senza spazi:** il testo di un CV fatto con LaTeX esce con le parole attaccate
  ("Developsandoperatesproduction…"): pypdf non vede gli spazi stretti del testo giustificato. La ricerca lo trova
  comunque con i passaggi corti, ma peggio; pdfminer.six regge spazi un po' più stretti, da provare sul file vero.
- **Assistenti, "New assistant":** l'app leggeva i modelli come oggetto invece che come lista ("invalid
  response"); corretto il 05/11, serve una nuova build.
- **Tracciamento delle esecuzioni (U1):** acceso in compose; i tre difetti noti sono chiusi (il test del p95
  salta sotto copertura, la pulizia all'avvio ha un limite di 10 s, le `interrupted` sommano i loro passi).
- **Speaker (#11):** con il profilo vocale registrato decidono le impronte (CAM++) e la regola del volume;
  senza, la soglia di energia.
- **Entità nella lingua parlata:** nomi e contenuti di task/eventi restano nella lingua della trascrizione
  (di solito italiano), quindi in Today possono comparire task in italiano dentro un'app in inglese. Scelta voluta
  (tradurre perderebbe fedeltà e confonderebbe la deduplicazione).
- **MCP solo con chiave:** claude.ai e ChatGPT vogliono OAuth, da fare; Claude Desktop non è verificato.
- **Account:** il server ha il suo account (creato con `make create-user`); la registrazione dall'app è provata
  solo dai test. Google c'è dal 20/11; mancano conferma dell'email, recupero password via email e Apple.
- **Android compila, mai avviato:** il 14/12 `flutter build apk --debug` è riuscito in Docker sul server (24 min la
  prima volta, ~8 GB di cache poi cancellati). Non verificati su un telefono: schermata di avvio Android 12+, canale
  `echo/device` in `MainActivity.kt`, tutto il resto. Promemoria/Calendario e Live Activity sono solo iOS.
- **Nuova interfaccia vista solo nei test:** da guardare sul telefono (spaziature, tema quasi nero).
- **Il server gira su una sola macchina (serverman, Linux):** se è spenta o senza rete, Echo non funziona.
- **Composio provato solo in parte:** il collegamento di Google Calendar funziona; restano da provare una richiesta
  in chat e una a voce, le conferme, Telegram e Todoist, e i tempi reali di una richiesta.
- **`composio==0.22.0`:** dalla 0.24 dipende da `composio-client` 2.0 (release candidate), che si carica in ~50 s
  invece di ~20 s: da riprovare quando il client 2.0 sarà stabile. L'SDK si carica all'avvio di api e worker.
- **Instradamento:** dipende da una sola risposta del modello; 10/10 sui casi di `make eval-llm SUITE=routing`.
- **Minori:** se Redis non salva la risposta dopo il commit, i retry ricevono 409 per 10 minuti; schede e risposte
  possono essere lunghe con molti destinatari; il rilevamento della lingua per le risposte fisse è euristico
  (frasi brevi o miste cadono sull'inglese).

### Ambiente di sviluppo e CI
- Tutto gira in Docker: `make test-all`, `make test`, `make lint`, `make fmt` usano il container api (l'immagine
  installa le dipendenze dev). Guida: [DEVELOPMENT.md](DEVELOPMENT.md).
- La CI usa `echo_test` e chiavi finte; dopo le correzioni del 14/10 le tre suite passano in locale: l'esito della CI
  va controllato su GitHub Actions.
- Build Android non verificata su questo PC (manca l'SDK Android): vedi sopra.

---

## 4. Cosa manca

### Rispetto alla spec Core Beta
| Requisito | Stato |
|---|---|
| Test continuo di 2 h su iPhone (foreground/background/locked) | ❌ da eseguire: [checklist](BETA-GATE-CHECKLIST.md) |
| Test batteria 12 h | ⏸ rimandato finché non arriva l'hardware |
| Today: task aperti + riassunto giornaliero | ✅ |
| Storico chat completo e riprendibile | ✅ |
| Rianalisi senza side effect | ✅ |
| Build iOS release riproducibile | ⚠️ progetti nativi versionati; build release da provare |
| Diagnostica del limite di consolidamento cross-conversazione | ❓ non trovata in UI |

### Dalla roadmap (ancora aperti)
- **Hardware reale:** calibrazione VAD (soglia fissa a 250, nessuna adattiva), misura consumi, range BLE.
- **Memoria:** raggruppamento conversazioni per argomento. Impronte vocali fatte ([ADR 0008](adr/0008-voice-fingerprints.md)):
  soglie da calibrare su registrazioni reali; un segmento con più voci prende quella prevalente.
- **Query:** filtro per tipo di entità nel RAG (la ricerca per persona c'è: prima le conversazioni in cui compare).
- **Firmware:** la lettura della batteria
  c'è (A0, partitore 1:2) ma va attivata con `BATTERY_DIVIDER_FITTED 1` dopo aver montato le resistenze.
- **Provider alternativi:** solo OpenAI (LLM/embedding) e OpenAI/Deepgram (STT); niente modelli locali né Anthropic/Gemini.
- **Multi-utente:** account, registrazione, dati separati, piani con quote e costi per utente ci sono; mancano
  conferma dell'email, recupero password, Apple/Google, più dispositivi Echo per account, e un tetto di spesa
  giornaliero per utente (unità U7 del [coordinatore multi-agente](multi-agent/README.md)).
- **Coordinatore multi-agente:** progettato in [multi-agent/](multi-agent/README.md); costruita solo U1
  (tracciamento). Restano, nell'ordine: U3 registro e agente Azioni, U4 chat come coordinatore, U2 resilienza dei
  modelli, U5 voce, U6 assistenti come agenti, U7 budget giornaliero. Prima di U4 misurare con il tracciamento
  acceso quante richieste reali sono composte.
- **Android in background:** non è un gate della beta.

---

## 5. Debito tecnico

- **Struttura del backend:** fatto il 30/11: `app/services/` (70 moduli allo stesso livello) diviso in otto aree,
  come `lib/services/` del mobile. Le migrazioni citano ancora i vecchi percorsi nei commenti: non si toccano.
- **Struttura del mobile:** fatto il 15/10: `lib/services/` è divisa per area (`api/`, `app/`, `chat/`, `device/`,
  `memory/`, `onboarding/`), i test seguono la stessa struttura.
- **`backend/app/routers/query.py`:** alleggerito il 15/10 (storico chat in `services/memory/chat_history.py`, prompt e
  testi delle risposte in `services/memory/memory_answers.py`); restano endpoint, idempotenza e instradamento.
- Fatto il 14/10: codice morto rimosso (`get_redis`, factory Deepgram inutilizzata, `embedding_dimensions`, gauge delle
  metriche, runner duplicato dei test speaker, riesportazione dell'onboarding), target `make` tutti nel container,
  porte solo su `127.0.0.1`, `make deploy` senza chiave di esempio, documentazione allineata.

---

## 6. Prossimi passi consigliati

**Per te** (al 05/12):

1. **`make deploy`** per `PUT /api/device/buffer` (la migrazione 054 è già sul database), poi **una build
   iOS**: senza il deploy, l'app nuova riceve 404 a ogni invio.
2. **Deepgram o ElevenLabs a pagamento:** Deepgram costa ~$0,26 l'ora a consumo; Scribe sbaglia meno
   sull'italiano ma serve un piano. La chiave Deepgram non legge il credito rimasto: controllarlo dalla console.
3. **Fra 2–3 settimane, `device_buffer_days`:** se la scheda non si riempie mai, toglierla (torna il LED).
4. **Correggere 20–30 righe nell'app:** ora l'audio resta un anno e il confronto STT sull'audio del ciondolo si
   può fare.

**Per te** (al 30/11):

1. **`make deploy`** per ElevenLabs Scribe (già nel `.env`), "Who was there?" e i prezzi in `make usage`; poi
   guardare le trascrizioni del ciondolo per un giorno (si torna indietro con `STT_PROVIDER=deepgram`).
2. **ElevenLabs:** spegnere l'uso dei dati per l'addestramento nel profilo, ora che riceve l'audio vero.
3. **Una build iOS** per il nuovo Today, "Who was there?", l'ordine del trascritto e il luogo delle foto.
4. **Correggere 20–30 righe sbagliate nell'app**: il confronto STT sull'audio del ciondolo è l'unico che manca.
5. **Audio tenuto un anno** (`COMPLETED_AUDIO_RETENTION_HOURS=8760` nel `.env` dal 30/11, tutti gli account) per
   provare trascrizione e voci sull'audio vero: circa 2 GB l'anno, non è nei backup (solo il database). Per il
   prodotto dovrà diventare una scelta di ogni utente, con un default breve.
6. KIParla (conversazioni italiane con chi parla quando): l'audio solo su richiesta e solo per ricerca senza fini
   di lucro; chiederlo ai coordinatori spiegando l'uso, o farne a meno.

**Per te** (al 28/11, in parte fatti):

1. **`make deploy`** per le migrazioni fino alla 047 e il lavoro del 22–23/11 (voci, foto, lingue, "Echo, …").
2. **Una build iOS** per l'app ridisegnata, il catalogo, la scelta della lingua e il "Dimentica" corretto.
3. **Aggiornare il ciondolo alla 0.10.6** dall'app (Account → Echo), tenendo l'app aperta finché la conferma.
4. **Correggere a mano una decina di nomi di voce sbagliati**, per misurare e ritoccare le soglie delle voci.
5. Se il Bluetooth si blocca di nuovo e non torna da solo entro un minuto: log del seriale prima del reset.

Elenco precedente (al 04/11), in parte superato:

1. **`make deploy`** per applicare le migrazioni 031 (tracciamento, spento), 032 (documenti reindicizzati) e
   033 (dati di esempio); poi una nuova build dell'app (workflow iOS + SideStore).
2. **Il tuo piano:** fatto, sei su unlimited, e i nuovi account partono unlimited (`NEW_ACCOUNT_PLAN`).
3. **Firmware 0.8.0 via cavo** (o via Bluetooth dal 0.7.0; conserva una copia di `firmware/signing/ota_private.pem`), reinstallare l'app, registrare la voce, provare Promemoria e Calendario.
4. **Guardare la nuova interfaccia sul telefono** e dire cosa cambiare (anche il tema quasi nero); provare
   memoria, documenti, assistenti e WhatsApp, visti finora solo nei test.
5. **Provare le azioni Composio** dal vivo: una richiesta in chat, una che chiede conferma, una a voce.
6. **Test di 2 ore della beta** con la [checklist](BETA-GATE-CHECKLIST.md); test batteria di 12 ore.
7. **Calibrare** soglia VAD (`firmware/src/config.h`, oggi 250) e `SPEAKER_THRESHOLD_PERCENTILE` con registrazioni reali.
8. **Provare la fotocamera** (OV3660): monitor seriale `[Camera] sensor PID`, tempo e peso della foto, poi 📷 in
   Ask e "Echo, cos'è questo?"; misurare consumo e calore.
9. **Android:** installare l'SDK (o una CI) e provare la build.
10. Più avanti: spostare il server su un VPS in Europa con backup notturni; account sviluppatore Apple per
   "Accedi con Apple" e la pubblicazione.

**Per me**, se vuoi: equivalenti Android di Promemoria/Calendario, il deploy su VPS (Compose di produzione,
backup), recupero password via email quando ci sarà un servizio di invio, traduzione delle entità estratte.

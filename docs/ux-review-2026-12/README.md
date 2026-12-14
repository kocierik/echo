# Revisione della UI (13–14/12/2026)

**Come è stata fatta**
- `make screenshots`: i test disegnano 50 schermate in formato iPhone, con il carattere vero, in chiaro e con il testo al 160% (in scuro solo dove il test lo permette). Le immagini, 97 in tutto, finiscono in `mobile/build/screenshots/`.
- `make accessibility`: le linee guida di Flutter sulle stesse schermate (tocchi da almeno 44 pt, etichette per VoiceOver, contrasto).
- Tre agenti hanno guardato immagini e codice, ognuno su un'area, e hanno verificato nel codice ogni problema che riportano:
  - [core.md](core.md): Today, Ask, conversazione, trascritto, ciondolo, benvenuto;
  - [library.md](library.md): Library, persone, cartelle, cose da fare, luoghi, salute;
  - [apps-settings.md](apps-settings.md): app, routine, Connections, foglio Account e impostazioni.

  I numeri tra parentesi più sotto rimandano ai problemi di questi file.

## Corretto in questo giro

**Today, Ask e ciondolo**
- Today, "Needs you": il pulsante si chiama **Confirm**, come in Ask. Prima si chiamava "Done" ma eseguiva l'azione, per esempio mandava l'email (core F1).
- Benvenuto: niente "Continue with Apple" finché l'accesso con Apple non esiste, perché apriva solo un "coming soon" (F2).
- Errori: "Request failed with HTTP 400" e simili diventano frasi chiare ("No connection…", "Echo is taking too long…") oppure il messaggio della schermata (F5).
- La pillola del ciondolo dice **Listening** (con la batteria), non "On" (F7).
- I blocchi della giornata dicono "1 task" a parole, non solo con il colore (F8).
- Correggere una riga del trascritto: tornare indietro con modifiche non salvate chiede conferma. Gli stati sono a parole ("Saved. Updating what Echo learned…") (F10).
- Ask:
  - una matita per la nuova chat (il "+" del compositore resta per aggiungere);
  - un sole per la scheda Today (era un orologio, come la cronologia);
  - la scelta di chi risponde è alta 44 pt e ha il titolo "Who answers" (F12).
- Ciondolo:
  - niente doppio "Pair" nei primi giorni (F13);
  - "Waiting to upload: 3 recordings" al posto dei byte;
  - "Lost recordings" compare solo quando ce ne sono (F14).

**Library**
- Le righe dei gruppi occupano tutta la larghezza, quindi si toccano ovunque e non solo sul titolo. Le note salvate e "Needs you" non stanno più centrate a metà (library 3, core F15).
- "Found it" sull'auto sparisce subito ma si cancella solo quando scade **Undo** (library 4).
- A testo grande non si tagliano più:
  - Retry, le intestazioni e i pulsanti degli stati vuoti;
  - l'orario ("09:0 / 0");
  - i nomi sulla mappa (library 7, core F6).
- Una cosa salvata ha come titolo il suo nome, con "In Wines" sotto; prima il titolo era la cartella (library 5).
- Toccare il testo di un compito apre la sua conversazione (library 11).
- "New folder…" al posto di "New list…" (library 12).
- In About you, la riga interna si chiama "Facts about you" (library 8).
- Health: "8421 steps", e VoiceOver legge "Sleep 6 h 50" e "32 min of exercise". Niente più rimando a un file del repository (library 10).
- VoiceOver:
  - le voci delle liste di controllo dicono se sono spuntate;
  - cartelle e persone espongono il tocco (library 14).

**App e impostazioni**
- I testi d'aiuto sono grigi; il verde resta solo per le conferme vere (apps 7).
- Notifiche: il testo di Briefings sta nelle sue quattro righe. Nessun testo rimanda più a "Profile →", che non esiste (apps 8).
- Il nome di una routine è lo stesso nella lista e nella sua pagina, con l'istruzione sotto (apps 10).
- Le lingue non hanno la freccia, perché sono una scelta e non una pagina (apps 11). "Headphones" non va più a capo a metà parola (apps 12).
- Interruttori:
  - in stile iPhone ovunque;
  - VoiceOver dice di cosa sono, nelle righe delle impostazioni, delle app e delle routine (apps 13, core F15).
- Negozio:
  - "All apps" al posto di "Essentials" (apps 14);
  - il pulsante "Get" ha contrasto 7:1, prima era 4,3:1.
- Your apps:
  - "Apps · you chat with them, and they work on their own";
  - "Routines · one thing Echo does when you choose" (era "Made by voice") (apps 2).
- Nel compositore di Ask, "Apps" si chiama "Connections", come nel foglio Account (apps 1, solo il nome).
- Privacy: per quanto tempo si tiene l'audio trascritto lo sceglie l'utente (1 giorno, 1 settimana, 1 mese, 1 anno). Il server applica la scelta (migrazione 055); senza scelta vale il `.env`.

## Da decidere tu

Per ogni punto, il mio consiglio in grassetto.

1. **L'ordine del trascritto** (core F3). Il 28/11 è diventato "dalla riga più recente", quindi in una conversazione finita le risposte stanno sopra le domande. **Consiglio: dalla più vecchia quando la conversazione è finita, dalla più recente solo dal vivo.**
2. **To do in Library** (library 2). Oggi i compiti stanno dentro Folders, e "to do" indica anche le voci delle liste di controllo. **Consiglio: una casella To do in Library e "2 left" nelle liste.**
3. **Le quattro "app"** (apps 1). "App" indica:
   - le app di Echo;
   - Gmail e gli altri servizi;
   - le app dell'iPhone;
   - gli assistenti AI collegati.

   **Consiglio: "app" solo per le app di Echo; "Connected accounts" per Gmail e simili; "AI assistants" per Claude e ChatGPT.**
4. **Il foglio Account riordinato** (apps 9):
   1. il ciondolo, con la freccia;
   2. YOU;
   3. CONNECTED (servizi, iPhone, WhatsApp, Health, assistenti AI);
   4. PRIVACY;
   5. ACCOUNT (Plan, Devices, Sign out, About).

   **Consiglio: sì.**
5. **Il titolo di Today**: "Wednesday 14 October" va su due righe. Si può usare "Today" con la data sotto, oppure "Wed 14 Oct".

## Lavori medi (mezza giornata ciascuno, circa)
- **"Ask about this conversation"**: non deve chiudere le pagine di tutte le schede, e la domanda deve finire nel compositore, modificabile, invece di partire subito (core F4).
- **"Your day"**: senza la lista che scorre dentro la pagina; le ultime 4 conversazioni più "N earlier today" (F9).
- **"Who was there?"**: un **Undo** dopo aver dato un nome a una voce, e "You" al posto di "Me" (F11).
- **Ricerca in Library** (library 1):
  - ogni parola cercata per conto suo;
  - anche le cose salvate;
  - "Ask Echo" quando non trova niente.
- **Un'app collegata**: una sua pagina con cosa fa Echo con lei e le ultime azioni. Activity a parole, raggruppata per giorno, con l'ora a 24 h (apps 5 e 6).
- **"Needs: Calendar"** porta a collegare il calendario; l'app installata dice cosa le manca (apps 3). Sotto i due calendari, una frase su quale scegliere (apps 4).
- **Una routine**: poter cambiare il testo, che richiede anche il server (apps 10).
- **Una persona** (library 6):
  - le cose salvate con lei;
  - "Not true" visibile;
  - rinomina.
- **Places**: le visite si aprono e il cestino resta solo in modifica (library 9).
- **Undo** anche per "Not a task" e per i fatti in About you (library 4).

## Cosa non va preso per un problema
- Nelle immagini delle schermate:
  - le emoji appaiono come quadrati vuoti;
  - Roboto sostituisce San Francisco;
  - la freccia indietro è quella di Android, perché i test girano come Android.
- `make accessibility` segnala il pulsante indietro di `CupertinoSliverNavigationBar` come "senza etichetta". L'etichetta "Back" c'è, ma su un nodo figlio: è un comportamento di Flutter, non un problema nostro.
- Le caselle di ricerca sono alte 36 pt, quanto quelle di iOS, e la linea guida dei 44 pt le segnala. Le ho lasciate come iOS.

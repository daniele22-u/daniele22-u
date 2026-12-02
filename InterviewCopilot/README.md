# Interview Copilot per macOS

Assistente AI per colloqui di lavoro online. Ascolta in tempo reale la videochiamata (Teams, Meet, Zoom o qualsiasi altra app), trascrive la conversazione, riconosce le domande dell'intervistatore e mostra sullo schermo una risposta suggerita in prima persona, coerente con il tuo profilo e senza inventare esperienze.

App nativa **Swift + SwiftUI**, audio di sistema con **ScreenCaptureKit**, microfono con **AVFoundation**, trascrizione in streaming (**Apple Speech on-device** oppure **Deepgram**), risposte da un **LLM configurabile** (Anthropic, OpenAI, Groq, OpenRouter, oppure modelli locali con **Ollama** o **LM Studio**). Le API key sono nel **Keychain** di macOS.

---

## Indice

1. [Analisi di fattibilità e limiti di macOS](#1-analisi-di-fattibilità-e-limiti-di-macos)
2. [Cosa è implementato (e cosa no)](#2-cosa-è-implementato-e-cosa-no)
3. [Architettura](#3-architettura)
4. [Requisiti](#4-requisiti)
5. [Installazione e avvio](#5-installazione-e-avvio)
6. [Permessi macOS](#6-permessi-macos)
7. [Configurazione](#7-configurazione)
8. [Uso durante il colloquio](#8-uso-durante-il-colloquio)
9. [Build installabile (.app e .dmg)](#9-build-installabile-app-e-dmg)
10. [Privacy e sicurezza](#10-privacy-e-sicurezza)
11. [Test](#11-test)
12. [Risoluzione dei problemi](#12-risoluzione-dei-problemi)
13. [Roadmap](#13-roadmap)

---

## 1. Analisi di fattibilità e limiti di macOS

| Componente | Tecnologia | Fattibilità | Limiti da conoscere |
|---|---|---|---|
| Audio di sistema (intervistatore) | ScreenCaptureKit (`SCStream`, `capturesAudio`) | Funziona da macOS 13 senza driver virtuali (niente BlackHole/Loopback) | Richiede il permesso **Registrazione schermo e audio di sistema**. ScreenCaptureKit crea comunque un flusso video: l'app lo richiede a 2x2 pixel e 1 fps e lo scarta. Cattura l'audio di **tutto il sistema** (non solo dell'app della call): notifiche o musica finiscono nella trascrizione. Su macOS 15 e successivi il sistema mostra periodicamente un avviso che ricorda che l'app sta registrando: è un comportamento di macOS e non va aggirato. |
| Microfono (tu) | AVAudioEngine | Funziona | Se non usi le cuffie, il microfono capta anche la voce dell'intervistatore: l'app la filtra (deduplicazione testuale e, opzionale, cancellazione dell'eco di macOS). **Consigliate le cuffie.** |
| Distinzione dei parlanti | Due canali separati | Affidabile | Intervistatore = audio di sistema, utente = microfono. Più intervistatori nella stessa call compaiono tutti come "Intervistatore" (niente diarizzazione per voce). |
| Speech-to-Text locale | Speech framework (`SFSpeechRecognizer`, on-device) | Funziona, gratis, privato | Una lingua per volta (it-IT **oppure** en-US, commutabile al volo dall'header). Nessun rilevamento automatico della lingua. Il modello on-device va installato (Dettatura). Le richieste vengono segmentate sulle pause e riavviate periodicamente. |
| Speech-to-Text cloud | Deepgram Nova-3 via WebSocket | Funziona | Richiede API key e invia l'audio al servizio. Supporta `language=multi`: **riconoscimento automatico** e passaggio italiano/inglese nella stessa conversazione. |
| LLM | HTTP + streaming SSE | Funziona con qualsiasi provider supportato | Latenza dipendente da provider, modello e rete. Con modelli locali serve un Mac con abbastanza RAM (8B parametri: ~8 GB). |
| Occultamento della finestra nella condivisione schermo | Non implementato **per scelta** | | L'app non offre funzioni per nascondersi o aggirare le protezioni delle piattaforme. La finestra è sempre visibile normalmente. |

**Nota su macOS 26 (SpeechAnalyzer).** macOS 26 introduce `SpeechAnalyzer`/`SpeechTranscriber`, un motore on-device più moderno per trascrizioni lunghe. L'app usa `SFSpeechRecognizer` per compatibilità con macOS 13-15; l'architettura (protocollo `StreamingTranscriber`) permette di aggiungerlo come terzo motore.

**Latenza attesa.** Fine domanda rilevata dopo ~0,9 s di silenzio (configurabile) + primo token del modello. Con un modello cloud veloce e prompt caching la prima parola arriva tipicamente in 1-3 s; la risposta completa (50-120 parole) in 2-5 s. Con Deepgram la trascrizione aggiunge circa 0,3-0,5 s.

---

## 2. Cosa è implementato (e cosa no)

### Fase 1: MVP (implementata)
- App macOS avviabile, interfaccia completa, dark mode, modalità compatta ed espansa.
- Acquisizione **audio di sistema** (ScreenCaptureKit) e **microfono** (AVFoundation) in contemporanea, con indicatori di livello e stato "Audio attivo".
- **Trascrizione in streaming** con due motori: Apple on-device e Deepgram (lingua automatica).
- **Rilevamento delle domande** in due stadi:
  1. euristica locale istantanea (italiano e inglese: punto interrogativo, parole interrogative, richieste come "parlami di", "walk me through", follow-up brevi come "Perché?") + rilevamento della fine del turno tramite pause;
  2. classificazione finale da parte del modello nella **stessa richiesta** che genera la risposta (nessuna latenza aggiuntiva): domanda diretta, tecnica, comportamentale, approfondimento, commento, small talk, incompleta. Per commenti, small talk e domande incomplete il modello risponde `SKIP` e non viene mostrata alcuna risposta.
- **Generazione delle risposte in streaming**, prima persona, 50-120 parole (configurabile), parole chiave evidenziate, tempo alla prima parola e tempo totale, copia negli appunti.
- Controlli: Start / Pause / Resume / Stop Session / Clear Conversation / Regenerate Answer / **Rispondi ora** (forza la risposta) / Più breve / Più tecnica.
- Configurazione provider, modello, URL, API key nel Keychain, test di connessione.

### Fase 2: Personalizzazione (implementata)
- Knowledge base modificabile, precompilata con il tuo profilo (formazione, tesi HyperSTNet, progetti, competenze, lingue). Ogni sezione si può disattivare.
- Upload **CV in PDF**, **job description**, informazioni sull'azienda, documenti di preparazione (PDF/TXT/MD, estrazione locale con PDFKit).
- Memoria contestuale: ultime battute (finestra limitata), ultime 5 domande/risposte complete e elenco sintetico degli argomenti già trattati, senza reinviare l'intera conversazione.
- Gestione degli approfondimenti ("Perché hai scelto proprio le hypergraph?" viene trattato come follow-up della risposta precedente).
- Aggiornamento automatico della risposta se l'intervistatore aggiunge contesto alla stessa domanda.

### Fase 3: Ottimizzazione (parzialmente implementata)
- Implementato: streaming end-to-end, prompt caching (Anthropic), effort basso per default, finestra di contesto limitata, soglie di pausa regolabili, deduplicazione dell'eco, riconnessione automatica di Deepgram, segmentazione delle richieste Apple Speech.
- **Non implementato / da fare:** test sistematici su Teams, Meet e Zoom (vanno eseguiti su un Mac reale, vedi [§11](#11-test)); diarizzazione di più intervistatori; motore `SpeechAnalyzer` di macOS 26; aggiornamento automatico all'app.

### Limiti dichiarati
- **Il codice è stato scritto in un ambiente Linux senza toolchain Apple: non è stato compilato né eseguito su macOS.** La logica pura (modulo `CopilotCore`) ha test unitari pronti (`swift test`). Alla prima compilazione con Xcode potrebbero servire piccoli aggiustamenti: segnala gli errori del compilatore e verranno corretti.
- Con Apple Speech non c'è riconoscimento automatico della lingua (vedi sopra).
- I PDF scansionati (solo immagini) non contengono testo estraibile: serve un PDF con testo selezionabile.
- La confidenza della trascrizione è mostrata quando il motore la fornisce (Deepgram sempre; Apple solo sui segmenti finali).

---

## 3. Architettura

```
InterviewCopilot/
├── Package.swift                  Swift Package (macOS 13+)
├── Sources/
│   ├── CopilotCore/               Logica pura, solo Foundation, testabile
│   │   ├── Models.swift            Segmenti, domande, categorie, Q&A
│   │   ├── KnowledgeBase.swift     Profilo, documenti, contesto posizione (+ profilo iniziale)
│   │   ├── AppSettings.swift       Impostazioni e provider (decodifica tollerante)
│   │   ├── QuestionDetector.swift  Euristica IT/EN per riconoscere le domande
│   │   ├── TurnEngine.swift        Fine turno, trigger, follow-up, aggiornamenti di contesto
│   │   ├── EchoDeduplicator.swift  Scarta l'eco degli altoparlanti nel microfono
│   │   ├── PromptBuilder.swift     Prompt di sistema (cacheabile) + contesto limitato
│   │   ├── AnswerStreamParser.swift Intestazione [[TYPE=…; GROUNDED=…]] / SKIP in streaming
│   │   ├── StreamDecoders.swift    SSE, OpenAI, Anthropic, Deepgram
│   │   └── TextUtilities.swift     Normalizzazione, lingua, similarità
│   └── InterviewCopilot/          App macOS
│       ├── App/                    Entry point SwiftUI, SessionController (orchestratore)
│       ├── Audio/                  ScreenCaptureKit, AVAudioEngine, dispositivi CoreAudio
│       ├── STT/                    Apple Speech on-device, Deepgram WebSocket
│       ├── LLM/                    Anthropic, client compatibile OpenAI (OpenAI/Groq/OpenRouter/Ollama/LM Studio)
│       ├── Services/               Keychain, permessi, persistenza, import PDF
│       └── Views/                  Header, trascrizione, risposta, controlli, impostazioni, profilo, test audio
├── Tests/CopilotCoreTests/        Test unitari della logica
├── Resources/                     Info.plist, entitlements
├── scripts/                       build_app.sh, make_dmg.sh
└── config/                        Impostazioni di esempio
```

### Flusso dei dati

```
Audio di sistema (SCStream) ──► STT canale "Intervistatore" ──┐
                                                               ├─► SessionController ──► TurnEngine ──► (pausa + domanda?)
Microfono (AVAudioEngine) ───► STT canale "Tu" ──► filtro eco ─┘                                            │
                                                                                                            ▼
                         UI (stream di token) ◄── AnswerStreamParser ◄── LLMClient ◄── PromptBuilder (profilo + documenti + contesto)
```

- **Non si genera una risposta per ogni frase.** `TurnEngine` attende una pausa: domanda chiara + 0,9 s di silenzio genera subito; battuta ambigua + 2 s di silenzio viene sottoposta al modello, che può rispondere `SKIP`; battute troppo corte o vaghe restano in attesa di altro contesto. Quando inizi a parlare tu, il turno dell'intervistatore si chiude.
- **Provider intercambiabili.** `LLMClient` e `StreamingTranscriber` sono protocolli: aggiungere un provider significa aggiungere una classe.
- **Nessun blocco della UI.** Audio su thread dedicati, STT su code seriali, rete con `async/await` e streaming.

---

## 4. Requisiti

- macOS **13 Ventura** o successivo (consigliato macOS 14+).
- **Xcode 15** o successivo (Swift 5.9+). Basta anche solo il toolchain con `xcode-select --install`, ma per sviluppare è comodo Xcode.
- Almeno uno tra:
  - API key di un provider cloud (Anthropic, OpenAI, Groq, OpenRouter), oppure
  - **Ollama** o **LM Studio** installati per usare un modello locale.
- Facoltativo: API key **Deepgram** per la trascrizione cloud con lingua automatica.
- Consigliate: **cuffie** durante il colloquio.

Nessuna dipendenza esterna da Swift Package Manager: solo framework di sistema.

---

## 5. Installazione e avvio

```bash
git clone <questo repository>
cd InterviewCopilot

# Avvio rapido in sviluppo
swift run InterviewCopilot
# oppure
make run
```

Con Xcode: `File > Open…` e scegli la cartella `InterviewCopilot` (Xcode apre il `Package.swift`), seleziona lo schema **InterviewCopilot** e premi Run.

> Per un uso reale conviene creare il bundle `.app` (vedi [§9](#9-build-installabile-app-e-dmg)): i permessi di macOS sono più stabili quando l'app ha un bundle firmato. Con `swift run` i permessi vengono attribuiti al Terminale (o a Xcode).

Primo avvio:
1. Apri **Impostazioni** (⌘,) > **AI**: scegli provider e modello, incolla l'API key, premi **Salva** e poi **Prova connessione**.
2. **Trascrizione**: scegli Apple on-device (locale) o Deepgram (cloud, lingua automatica).
3. **Audio**: concedi i permessi, scegli il microfono, poi **Apri test audio…** e verifica che entrambe le barre si muovano.
4. Apri **Profilo e documenti** (icona persona nell'header): controlla il profilo, carica CV e job description.

---

## 6. Permessi macOS

L'app chiede i permessi al primo utilizzo. Se li neghi, puoi concederli in **Impostazioni di Sistema > Privacy e sicurezza**:

| Permesso | Dove | Necessario per |
|---|---|---|
| **Microfono** | Privacy e sicurezza > Microfono | Trascrivere la tua voce |
| **Registrazione schermo e audio di sistema** | Privacy e sicurezza > Registrazione schermo e audio di sistema (su macOS 13-14: "Registrazione schermo") | Acquisire la voce dell'intervistatore con ScreenCaptureKit |
| **Riconoscimento vocale** | Privacy e sicurezza > Riconoscimento vocale | Solo con il motore Apple Speech |

Procedura:
1. Avvia l'app e premi **Start Listening**: macOS mostra le richieste.
2. Per la Registrazione schermo macOS chiede quasi sempre di **riavviare l'app** dopo aver attivato l'interruttore: chiudila e riaprila.
3. Per Apple Speech on-device installa la lingua: **Impostazioni di Sistema > Tastiera > Dettatura**, attivala e aggiungi Italiano e/o Inglese (il download del modello avviene in background).
4. In **Impostazioni > Audio** dell'app trovi lo stato di ogni permesso con i pulsanti **Richiedi** e **Impostazioni** che aprono il pannello giusto.

### Il permesso è attivo ma l'app dice che manca

Succede quasi sempre per uno di questi due motivi:

1. **L'app non è stata riavviata.** macOS applica la Registrazione schermo solo al riavvio: usa **Impostazioni > Audio > Riavvia l'app**.
2. **Firma ad-hoc + ricompilazione.** Con la firma ad-hoc ogni build è, per macOS, un'app diversa: l'interruttore acceso in Impostazioni di Sistema appartiene alla build precedente. Soluzione definitiva, una sola volta:

```bash
./scripts/create_signing_identity.sh   # crea il certificato locale "Interview Copilot Dev" (chiede la password del Mac)
tccutil reset ScreenCapture com.interviewcopilot.app
tccutil reset Microphone com.interviewcopilot.app
tccutil reset SpeechRecognition com.interviewcopilot.app
./scripts/build_app.sh                 # ora firma con il certificato stabile
open "build/Interview Copilot.app"
```

Poi concedi i permessi un'ultima volta e riavvia l'app: da quel momento restano validi anche dopo le ricompilazioni.

---

## 7. Configurazione

Tutto si configura dall'interfaccia. Le impostazioni sono salvate in:

```
~/Library/Application Support/InterviewCopilot/settings.json
~/Library/Application Support/InterviewCopilot/knowledge-base.json
~/Library/Application Support/InterviewCopilot/History/   (solo se abiliti il salvataggio)
```

Esempi pronti in `config/` (copiali come `settings.json` con l'app chiusa):

| File | Scenario |
|---|---|
| `example-settings.json` | Anthropic + Apple Speech on-device (predefinito) |
| `example-settings-ollama.json` | Tutto locale: Ollama + Apple Speech, nessun dato esce dal Mac |
| `example-settings-deepgram-openai.json` | OpenAI + Deepgram con lingua automatica |

```bash
cp config/example-settings-ollama.json ~/Library/Application\ Support/InterviewCopilot/settings.json
```

I campi mancanti assumono il valore predefinito. **Le API key non vanno mai nei file**: si inseriscono nell'app e finiscono nel Keychain (servizio `com.interviewcopilot.app`).

### Provider AI

| Provider | URL base predefinito | Note |
|---|---|---|
| Anthropic | `https://api.anthropic.com/v1` | Predefinito `claude-opus-5-5` con effort basso. Per la latenza minima: `claude-haiku-5-5`. Prompt caching attivo. La temperatura non è inviata (non più accettata dall'API). |
| Google Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | Chiave gratuita da Google AI Studio (aistudio.google.com). Il piano gratuito ha limiti di richieste e i dati inviati possono essere usati da Google per migliorare i suoi prodotti: valuta se inviare CV e documenti. Modelli consigliati: `gemini-3.8-flash` (qualità, ma solo 20 richieste al giorno nel piano gratuito) e `gemini-3.5-flash-lite` (500 al giorno). Elenco completo: `curl -s "https://generativelanguage.googleapis.com/v1beta/openai/models" -H "Authorization: Bearer LA_TUA_CHIAVE"`. |
| OpenAI | `https://api.openai.com/v1` | Qualsiasi modello Chat Completions con streaming. I nomi suggeriti sono esempi: verifica quelli disponibili sul tuo account. |
| Groq | `https://api.groq.com/openai/v1` | Molto veloce. |
| OpenRouter | `https://openrouter.ai/api/v1` | Accesso a molti modelli con una sola chiave. |
| Ollama | `http://localhost:11434/v1` | Locale. `ollama pull llama3.1:8b` poi `ollama serve`. |
| LM Studio | `http://localhost:1234/v1` | Locale. Avvia il server dalla scheda Developer. |
| Compatibile OpenAI | personalizzabile | Qualsiasi server che espone `/v1/chat/completions` (vLLM, llama.cpp server…). |

### Impostazioni principali

| Impostazione | Effetto |
|---|---|
| Lunghezza preferita | Breve 35-60, Media 50-120, Estesa 110-180 parole |
| Livello di ragionamento (Anthropic) | Basso = più veloce |
| Temperatura (altri provider) | 0,3-0,5 consigliata |
| Pausa per domanda chiara | Default 0,9 s. Più bassa = più veloce ma rischio di domande troncate |
| Pausa per battuta ambigua | Default 2 s |
| Risposta automatica | Se disattivata, si risponde solo con "Rispondi ora" (⌘↩) |
| Cancellazione eco | Voice processing di macOS sul microfono |
| Cronologia | Solo sessione (default) oppure salvataggio locale con eliminazione dopo N giorni |

---

## 8. Uso durante il colloquio

1. Indossa le cuffie e avvia la videochiamata.
2. Premi **Start Listening** (⌘L) e conferma l'informativa sul consenso.
3. L'indicatore **Audio attivo** (rosso) conferma che l'acquisizione è in corso. **Pause** sospende davvero l'acquisizione.
4. Quando l'intervistatore fa una domanda e si ferma, la risposta appare a destra in streaming. Le parole chiave sono evidenziate in giallo.
5. Badge utili:
   - **Domanda incerta**: la battuta non era chiaramente una domanda.
   - **Aggiornata con nuovo contesto**: l'intervistatore ha aggiunto dettagli e la risposta è stata rigenerata.
   - Avviso arancione: il profilo non contiene informazioni sufficienti, la risposta è prudente.
6. Scorciatoie: ⌘↩ Rispondi ora, ⌘R Rigenera, ⇧⌘C Copia, ⇧⌘P Pausa/Riprendi, ⌘. Stop, ⌘K Pulisci.
7. **Stop Session** chiude la sessione; al successivo avvio l'informativa viene mostrata di nuovo.

Modalità **compatta** (icona frecce nell'header): mostra solo la risposta, utile accanto alla finestra della call.

---

## 9. Build installabile (.app e .dmg)

```bash
# Bundle .app (release, firma ad-hoc)
./scripts/build_app.sh
open "build/Interview Copilot.app"

# Binario universale Apple Silicon + Intel
UNIVERSAL=1 ./scripts/build_app.sh

# Firma con il tuo certificato (consigliato: i permessi restano stabili tra le build)
security find-identity -v -p codesigning
SIGN_IDENTITY="Apple Development: Nome Cognome (XXXXXXXXXX)" ./scripts/build_app.sh

# Immagine disco installabile
./scripts/make_dmg.sh      # crea build/InterviewCopilot.dmg
```

Installazione: apri il `.dmg` e trascina **Interview Copilot** in **Applicazioni**. Con firma ad-hoc, al primo avvio usa clic destro > **Apri** (Gatekeeper).

Distribuzione ad altri Mac (richiede Apple Developer Program):

```bash
SIGN_IDENTITY="Developer ID Application: Nome (TEAMID)" ./scripts/build_app.sh
./scripts/make_dmg.sh
xcrun notarytool submit build/InterviewCopilot.dmg --keychain-profile "notary" --wait
xcrun stapler staple build/InterviewCopilot.dmg
```

Icona: aggiungi `Resources/AppIcon.icns` e lo script la includerà automaticamente.

---

## 10. Privacy e sicurezza

- **Audio mai salvato**: i buffer audio restano in memoria e vengono scartati dopo la trascrizione.
- **Cosa resta in locale e cosa viene inviato** è mostrato nell'informativa iniziale e in **Impostazioni > Privacy**:
  - Apple Speech: trascrizione locale. Deepgram: audio inviato a Deepgram.
  - Ollama/LM Studio: risposte locali. Provider cloud: domanda, ultime battute, profilo e documenti abilitati inviati al provider scelto.
- **Nessun servizio non configurato** riceve dati: l'app contatta solo gli URL impostati da te.
- **API key nel Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), mai su file o nei log.
- **Cronologia**: per default solo in memoria; il salvataggio locale è opzionale, con eliminazione automatica dopo N giorni e pulsante "Elimina tutta la cronologia".
- **Consenso**: prima di ogni sessione l'app chiede di confermare di aver informato i partecipanti e verificato le regole della piattaforma e dell'organizzazione. Registrare o trascrivere una conversazione può richiedere il consenso di tutti i partecipanti secondo la legge applicabile.
- **Nessun occultamento**: l'app non implementa funzioni per nascondersi dalla condivisione schermo o aggirare protezioni delle piattaforme. L'opzione "in primo piano" cambia solo il livello della finestra.
- Il modello ha istruzioni esplicite di **non inventare** esperienze, numeri, risultati o competenze non presenti nel profilo e di segnalarlo (`GROUNDED=no`) quando le informazioni mancano.

---

## 11. Test

### Test unitari (logica pura)

```bash
swift test
```

Coprono: rilevamento domande IT/EN, fine turno e follow-up, aggiornamento con nuovo contesto, parser dell'intestazione e `SKIP`, decoder SSE OpenAI/Anthropic (incluso `refusal`), assemblaggio enunciati Deepgram, deduplicazione dell'eco, rilevamento lingua, costruzione del prompt, decodifica tollerante delle impostazioni.

### Checklist manuale con le piattaforme

Da eseguire su un Mac reale con un secondo dispositivo che fa da intervistatore:

| Verifica | Teams | Meet (browser) | Zoom |
|---|---|---|---|
| La barra "Interlocutore" si muove quando parla l'altro | ☐ | ☐ | ☐ |
| La tua voce compare solo come "Tu" (con cuffie) | ☐ | ☐ | ☐ |
| Senza cuffie l'eco viene scartata | ☐ | ☐ | ☐ |
| Domanda in italiano: risposta in italiano in < 5 s | ☐ | ☐ | ☐ |
| Domanda in inglese: risposta in inglese | ☐ | ☐ | ☐ |
| Commento dell'intervistatore: nessuna risposta | ☐ | ☐ | ☐ |
| Follow-up ("Perché proprio…?") collegato alla risposta precedente | ☐ | ☐ | ☐ |
| Pausa: l'indicatore diventa arancione e l'audio non viene elaborato | ☐ | ☐ | ☐ |

Domande di prova suggerite: "Puoi spiegarmi come funziona la tua architettura di deep learning?", poi "Perché hai scelto proprio le hypergraph?", poi "Tell me about a time you faced a difficult technical problem."

---

## 12. Risoluzione dei problemi

| Problema | Soluzione |
|---|---|
| "Permesso di registrazione schermo/audio di sistema mancante" | Concedilo in Privacy e sicurezza e **riavvia l'app**. Se l'app compare già abilitata ma non funziona, rimuovila dall'elenco con "−" e riprova. |
| La barra "Interlocutore" non si muove | Verifica che l'audio della call esca dal Mac (non da un altro dispositivo Bluetooth collegato al telefono). Prova con un video di YouTube nel test audio. |
| "Il riconoscimento on-device per it-IT non è installato" | Attiva la Dettatura per la lingua in Impostazioni di Sistema > Tastiera, attendi il download, oppure usa Deepgram. |
| Le risposte arrivano a domande non finite | Aumenta "Pausa per domanda chiara" a 1,2-1,5 s, oppure disattiva la risposta automatica e usa ⌘↩. |
| Le risposte arrivano troppo tardi | Riduci la pausa, usa effort basso, un modello più piccolo (`claude-haiku-5-5`, Groq) o la lunghezza "Breve". |
| Errore 401/403 | API key errata o scaduta: reinseriscila in Impostazioni > AI. |
| Errore 404 | Nome del modello non valido per quel provider. |
| Ollama non risponde | `ollama serve` in esecuzione? Modello scaricato con `ollama pull`? URL `http://localhost:11434/v1`. |
| La mia voce compare come intervistatore | Stai usando gli altoparlanti e un'app che rimanda la tua voce: usa le cuffie. |
| Permessi richiesti a ogni build, o "permesso mancante" anche se attivo | `./scripts/create_signing_identity.sh` una sola volta, poi ricompila (vedi §6). |

---

## 13. Roadmap

- Motore `SpeechAnalyzer` (macOS 26) come alternativa on-device più accurata.
- Rilevamento automatico della lingua anche con Apple Speech (doppio riconoscitore it/en con arbitraggio).
- Diarizzazione di più intervistatori.
- Integrazione Whisper locale (whisper.cpp) per trascrizione offline multilingue.
- Sintesi della sessione a fine colloquio con punti di miglioramento.

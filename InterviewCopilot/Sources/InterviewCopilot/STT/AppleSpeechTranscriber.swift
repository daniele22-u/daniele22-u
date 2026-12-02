import AVFoundation
import Speech
import CopilotCore

/// Trascrizione in streaming con il framework Speech di Apple, **on-device**:
/// l'audio non lascia il Mac.
///
/// Limiti (dichiarati anche nell'interfaccia):
/// - una sola lingua per istanza (it-IT oppure en-US): niente rilevamento automatico
///   della lingua parlata. Per l'auto-rilevamento usare Deepgram;
/// - il modello on-device della lingua deve essere installato
///   (Impostazioni di Sistema > Tastiera > Dettatura);
/// - le richieste vengono segmentate sulle pause e riavviate periodicamente,
///   perche' il riconoscimento non e' pensato per flussi infiniti.
final class AppleSpeechTranscriber: StreamingTranscriber {

    enum AppleSpeechError: LocalizedError {
        case notAuthorized
        case unavailable(String)
        case onDeviceUnsupported(String)

        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Permesso di riconoscimento vocale non concesso (Impostazioni di Sistema > Privacy e sicurezza > Riconoscimento vocale)."
            case .unavailable(let locale):
                return "Riconoscimento vocale Apple non disponibile per \(locale)."
            case .onDeviceUnsupported(let locale):
                return "Il riconoscimento on-device per \(locale) non è installato. Attiva la Dettatura per questa lingua in Impostazioni di Sistema > Tastiera, oppure usa Deepgram."
            }
        }
    }

    var onUpdate: ((TranscriptionUpdate) -> Void)?
    var onStatus: ((TranscriberStatus) -> Void)?

    private let language: SpokenLanguage
    private let label: String
    private let recognizer: SFSpeechRecognizer?

    /// Pausa che chiude un enunciato.
    private let pauseThreshold: TimeInterval = 0.8
    /// Durata massima di una singola richiesta prima del riavvio forzato.
    private let maxRequestDuration: TimeInterval = 50

    private let queue = DispatchQueue(label: "interviewcopilot.applespeech")
    private let lock = NSLock()

    // Stato protetto da `lock` (accesso dal thread audio).
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?

    // Stato confinato su `queue`.
    private var activeTask: SFSpeechRecognitionTask?
    private var generation = 0
    private var requestStartedAt = Date()
    private var lastText = ""
    private var lastConfidence: Double?
    private var lastChangeAt = Date()
    private var finalizing: (generation: Int, text: String, deadline: Date, task: SFSpeechRecognitionTask?)?
    private var heldPartial: TranscriptionUpdate?
    private var timer: DispatchSourceTimer?
    private var stopped = true
    private var consecutiveErrors = 0
    private var lastErrorReportAt = Date.distantPast

    init(language: SpokenLanguage, label: String) {
        self.language = language
        self.label = label
        self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeIdentifier))
    }

    func start() async throws {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw AppleSpeechError.notAuthorized }
        guard let recognizer, recognizer.isAvailable else { throw AppleSpeechError.unavailable(language.localeIdentifier) }
        guard recognizer.supportsOnDeviceRecognition else { throw AppleSpeechError.onDeviceUnsupported(language.localeIdentifier) }

        queue.sync {
            stopped = false
            beginRequest()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.2, repeating: 0.2)
            t.setEventHandler { [weak self] in self?.onTimer() }
            t.resume()
            timer = t
        }
        onStatus?(.running)
    }

    /// Il riconoscitore riceve sempre PCM Float32 16 kHz mono: l'audio di ScreenCaptureKit
    /// (48 kHz, a volte stereo) passato cosi' com'e' puo' non produrre alcun risultato.
    private let converter = PCMConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!)

    // Diagnostica (protetta da `lock`).
    private var statBuffersIn = 0
    private var statBuffersSent = 0
    private var statInputFormat = "-"
    // Diagnostica (su `queue`).
    private var statResults = 0
    private var lastStatsLogAt = Date()

    func append(_ buffer: AVAudioPCMBuffer) {
        let converted = converter.convert(buffer)
        lock.lock()
        let request = activeRequest
        statBuffersIn += 1
        statInputFormat = "\(Int(buffer.format.sampleRate)) Hz, \(buffer.format.channelCount) ch, \(buffer.format.commonFormat.rawValue)"
        if converted != nil && request != nil { statBuffersSent += 1 }
        lock.unlock()
        if let converted { request?.append(converted) }
    }

    private func logStatsIfNeeded() {
        guard Date().timeIntervalSince(lastStatsLogAt) >= 5 else { return }
        lastStatsLogAt = Date()
        lock.lock()
        let line = "InterviewCopilot[\(label)] Apple Speech: buffer ricevuti \(statBuffersIn), inviati \(statBuffersSent), formato \(statInputFormat), risultati \(statResults), lingua \(language.localeIdentifier)"
        statBuffersIn = 0
        statBuffersSent = 0
        lock.unlock()
        statResults = 0
        NSLog("%@", line)
    }

    func stop() {
        queue.sync {
            stopped = true
            timer?.cancel()
            timer = nil
            if !lastText.isEmpty {
                emit(TranscriptionUpdate(text: lastText, isFinal: true, confidence: lastConfidence, language: language))
            }
            lastText = ""
            setActiveRequest(nil)?.endAudio()
            activeTask?.cancel()
            activeTask = nil
            finalizing?.task?.cancel()
            finalizing = nil
        }
        onStatus?(.idle)
    }

    // MARK: - Gestione richieste (su `queue`)

    private func beginRequest() {
        guard let recognizer, !stopped else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }
        generation += 1
        let gen = generation
        requestStartedAt = Date()
        lastText = ""
        lastConfidence = nil
        lastChangeAt = Date()

        activeTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            self.queue.async { self.handle(result: result, error: error, generation: gen) }
        }
        setActiveRequest(request)
    }

    @discardableResult
    private func setActiveRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        let old = activeRequest
        activeRequest = request
        lock.unlock()
        return old
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?, generation gen: Int) {
        guard !stopped else { return }

        // Risultato della richiesta in chiusura: emettiamo il finale.
        if let fin = finalizing, fin.generation == gen {
            if let result, result.isFinal {
                let text = result.bestTranscription.formattedString
                completeFinalization(text: text.isEmpty ? fin.text : text, confidence: Self.confidence(of: result))
            } else if error != nil {
                completeFinalization(text: fin.text, confidence: nil)
            }
            return
        }

        guard gen == generation else { return }

        if let error {
            // Errori tipici: nessun parlato rilevato o richiesta scaduta. Si riparte.
            let nsError = error as NSError
            NSLog("InterviewCopilot[\(label)] Speech: \(nsError.domain) \(nsError.code) \(nsError.localizedDescription)")
            if !lastText.isEmpty {
                emit(TranscriptionUpdate(text: lastText, isFinal: true, confidence: lastConfidence, language: language))
            }
            // "Nessun parlato rilevato" e annullamenti sono normali; gli altri errori
            // vengono mostrati all'utente (al massimo ogni 10 s) invece di restare nascosti.
            let benign = nsError.domain == "kAFAssistantErrorDomain" && [203, 216, 301, 1110].contains(nsError.code)
            consecutiveErrors += 1
            if !benign && Date().timeIntervalSince(lastErrorReportAt) > 10 {
                lastErrorReportAt = Date()
                let channel = label == "interviewer" ? "intervistatore" : (label == "user" ? "microfono" : label)
                onStatus?(.failed("Trascrizione \(channel) (Apple Speech): \(nsError.localizedDescription) [\(nsError.domain) \(nsError.code)]"))
            }
            activeTask = nil
            setActiveRequest(nil)
            // Riavvio con attesa crescente: evita un ciclo continuo se l'errore si ripete subito.
            let delay = min(Double(consecutiveErrors) * 0.3, 3)
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !self.stopped, self.activeTask == nil else { return }
                self.beginRequest()
            }
            return
        }

        guard let result else { return }
        statResults += 1
        let text = result.bestTranscription.formattedString
        if result.isFinal {
            if !text.isEmpty {
                emit(TranscriptionUpdate(text: text, isFinal: true, confidence: Self.confidence(of: result), language: language))
            }
            lastText = ""
            activeTask = nil
            setActiveRequest(nil)
            beginRequest()
            return
        }

        if text != lastText {
            consecutiveErrors = 0
            lastText = text
            lastChangeAt = Date()
            emitPartial(TranscriptionUpdate(text: text, isFinal: false, confidence: nil, language: language))
        }
    }

    private func onTimer() {
        guard !stopped else { return }
        logStatsIfNeeded()
        let now = Date()

        if let fin = finalizing, now >= fin.deadline {
            // Il finale non e' arrivato in tempo: usiamo l'ultimo parziale.
            fin.task?.cancel()
            completeFinalization(text: fin.text, confidence: nil)
        }

        let pause = now.timeIntervalSince(lastChangeAt)
        let age = now.timeIntervalSince(requestStartedAt)
        let shouldSegment = !lastText.isEmpty && pause >= pauseThreshold && finalizing == nil
        let shouldRecycle = age >= maxRequestDuration && finalizing == nil && (lastText.isEmpty || pause >= 0.3)

        if shouldSegment || shouldRecycle {
            let oldTask = activeTask
            let text = lastText
            if let old = setActiveRequest(nil) { old.endAudio() }
            if text.isEmpty {
                oldTask?.cancel()
            } else {
                finalizing = (generation, text, now.addingTimeInterval(1.5), oldTask)
            }
            activeTask = nil
            beginRequest()
        }
    }

    private func completeFinalization(text: String, confidence: Double?) {
        finalizing = nil
        if !text.isEmpty {
            emit(TranscriptionUpdate(text: text, isFinal: true, confidence: confidence, language: language))
        }
        if let held = heldPartial {
            heldPartial = nil
            emit(held)
        }
    }

    private func emitPartial(_ update: TranscriptionUpdate) {
        if finalizing != nil {
            heldPartial = update // attende il finale dell'enunciato precedente
        } else {
            emit(update)
        }
    }

    private func emit(_ update: TranscriptionUpdate) {
        onUpdate?(update)
    }

    private static func confidence(of result: SFSpeechRecognitionResult) -> Double? {
        let segments = result.bestTranscription.segments
        guard !segments.isEmpty else { return nil }
        let values = segments.map { Double($0.confidence) }.filter { $0 > 0 }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

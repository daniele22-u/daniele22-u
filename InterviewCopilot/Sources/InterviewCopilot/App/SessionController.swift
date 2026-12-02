import AppKit
import AVFoundation
import Combine
import CopilotCore
import Foundation

/// Stato dell'ascolto.
enum ListeningState: Equatable {
    case idle
    case starting
    case listening
    case paused
}

/// Stato del provider AI mostrato nell'header.
enum AIStatus: Equatable {
    case notConfigured(String)
    case ready
    case generating
    case error(String)

    var label: String {
        switch self {
        case .notConfigured: return "AI non configurata"
        case .ready: return "AI pronta"
        case .generating: return "Generazione…"
        case .error: return "Errore AI"
        }
    }
}

/// Limita la frequenza degli aggiornamenti dei VU meter verso la UI.
final class RateLimiter {
    private let lock = NSLock()
    private var last = Date.distantPast
    private let interval: TimeInterval
    init(interval: TimeInterval) { self.interval = interval }
    func allow() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        guard now.timeIntervalSince(last) >= interval else { return false }
        last = now
        return true
    }
}

/// Orchestratore della sessione di colloquio:
/// audio -> trascrizione -> rilevamento domande -> generazione risposta -> UI.
@MainActor
final class SessionController: ObservableObject {

    // MARK: Stato pubblicato

    @Published var settings: AppSettings {
        didSet {
            turnEngine.config = settings.turnEngineConfig
            refreshAIStatus()
        }
    }
    /// Salvata su disco con un piccolo ritardo (evita scritture a ogni tasto premuto).
    @Published var knowledgeBase: KnowledgeBase

    @Published private(set) var listeningState: ListeningState = .idle
    @Published private(set) var segments: [TranscriptSegment] = []
    @Published private(set) var history: [QAEntry] = []
    @Published var selectedEntryID: UUID?
    @Published private(set) var aiStatus: AIStatus = .ready
    @Published private(set) var detectedLanguage: SpokenLanguage = .unknown
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var systemLevel: Float = 0
    @Published private(set) var interviewerSTTStatus: TranscriberStatus = .idle
    @Published private(set) var userSTTStatus: TranscriberStatus = .idle
    @Published var errorMessage: String?
    @Published private(set) var lastSkipNote: String?
    @Published var showConsentSheet = false
    @Published private(set) var sessionStartedAt: Date?

    let permissions = PermissionsManager()

    // MARK: Componenti

    private let systemCapture = SystemAudioCapture()
    private let micCapture = MicrophoneCapture()
    private var interviewerTranscriber: StreamingTranscriber?
    private var userTranscriber: StreamingTranscriber?
    private let turnEngine: TurnEngine
    private let echoFilter = EchoDeduplicator()
    private let promptBuilder = PromptBuilder()
    private var livePartial: [Speaker: UUID] = [:]
    private var tickTimer: Timer?
    private var generationTask: Task<Void, Never>?
    private var generatingEntryID: UUID?
    private var consentAcceptedForSession = false
    private let micLevelLimiter = RateLimiter(interval: 0.08)
    private let systemLevelLimiter = RateLimiter(interval: 0.08)
    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = Persistence.loadSettings()
        self.settings = settings
        self.knowledgeBase = Persistence.loadKnowledgeBase()
        self.turnEngine = TurnEngine(config: settings.turnEngineConfig)
        if settings.historyRetention == .saveLocally {
            Persistence.pruneHistory(olderThan: settings.historyRetentionDays)
        }
        permissions.refresh()
        refreshAIStatus()

        $settings
            .dropFirst()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { Persistence.save($0) }
            .store(in: &cancellables)
        $knowledgeBase
            .dropFirst()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { Persistence.save($0) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in
                // Notifica consegnata sul main thread: salvataggio immediato prima della chiusura.
                guard let self else { return }
                Persistence.save(self.settings)
                Persistence.save(self.knowledgeBase)
            }
            .store(in: &cancellables)
    }

    // MARK: Valori derivati

    /// Risposta da mostrare: quella selezionata in cronologia o l'ultima utile.
    var displayedEntry: QAEntry? {
        if let id = selectedEntryID, let e = history.first(where: { $0.id == id }) { return e }
        return history.last(where: { $0.status != .skipped && $0.status != .cancelled })
    }

    var isCapturingAudio: Bool { listeningState == .listening }

    /// Riepilogo di cosa resta in locale e cosa viene inviato all'esterno.
    var dataFlowSummary: [(String, Bool)] {
        var rows: [(String, Bool)] = []
        rows.append(("Audio di sistema e microfono: acquisiti in memoria, mai salvati su disco", true))
        if settings.sttProvider.isLocal {
            rows.append(("Trascrizione: Apple Speech on-device (locale)", true))
        } else {
            rows.append(("Trascrizione: audio inviato a Deepgram (cloud)", false))
        }
        if settings.llmProvider.isLocal {
            rows.append(("Risposte: modello locale \(settings.llmProvider.displayName)", true))
        } else {
            rows.append(("Risposte: trascrizione, profilo e documenti inviati a \(settings.llmProvider.displayName)", false))
        }
        rows.append(("API key: Keychain di macOS", true))
        rows.append((settings.historyRetention == .saveLocally ? "Cronologia D/R: salvata in locale (\(settings.historyRetentionDays) giorni)" : "Cronologia D/R: solo in memoria durante la sessione", true))
        return rows
    }

    func refreshAIStatus() {
        if case .generating = aiStatus { return }
        if settings.llmProvider.requiresAPIKey && !KeychainStore.hasValue(account: settings.llmProvider.keychainAccount) {
            aiStatus = .notConfigured("Manca l'API key per \(settings.llmProvider.displayName)")
        } else if settings.llmModel.trimmingCharacters(in: .whitespaces).isEmpty {
            aiStatus = .notConfigured("Nessun modello selezionato")
        } else {
            aiStatus = .ready
        }
    }

    // MARK: - Controlli sessione

    /// "Start Listening": mostra prima l'informativa sul consenso.
    func requestStart() {
        guard listeningState == .idle else { return }
        if consentAcceptedForSession {
            Task { await startListening() }
        } else {
            showConsentSheet = true
        }
    }

    func consentAccepted() {
        consentAcceptedForSession = true
        showConsentSheet = false
        Task { await startListening() }
    }

    func startListening() async {
        guard listeningState == .idle else { return }
        errorMessage = nil
        listeningState = .starting

        guard settings.captureSystemAudio || settings.transcribeMicrophone else {
            fail("Abilita almeno una sorgente audio (audio di sistema o microfono) nelle impostazioni.")
            return
        }

        // Permessi
        if settings.transcribeMicrophone && permissions.microphone != .granted {
            guard await permissions.requestMicrophone() else {
                fail("Permesso microfono negato. Abilitalo in Impostazioni di Sistema > Privacy e sicurezza > Microfono.")
                return
            }
        }
        if settings.sttProvider == .appleOnDevice && permissions.speech != .granted {
            guard await permissions.requestSpeech() else {
                fail("Permesso di riconoscimento vocale negato. Abilitalo in Impostazioni di Sistema > Privacy e sicurezza > Riconoscimento vocale.")
                return
            }
        }
        // Registrazione schermo: niente controllo preventivo (lo stato di macOS puo' essere
        // vecchio). Si prova direttamente ad avviare ScreenCaptureKit.
        do {
            try await startPipelines()
            if settings.captureSystemAudio { permissions.markScreenCaptureGranted() }
        } catch {
            await stopPipelines()
            if case SystemAudioCapture.CaptureError.permissionDenied = error {
                permissions.requestScreenCapture()
                fail("macOS non ha ancora concesso la registrazione schermo e audio di sistema a questa versione dell'app. Attiva Interview Copilot in Impostazioni di Sistema > Privacy e sicurezza > Registrazione schermo e audio di sistema, poi usa Impostazioni > Audio > \"Riavvia l'app\". Se è già attiva, rimuovila con \"−\" e aggiungila di nuovo (succede dopo ogni ricompilazione con firma ad-hoc, vedi README).")
            } else {
                fail(error.localizedDescription)
            }
            return
        }

        if sessionStartedAt == nil { sessionStartedAt = Date() }
        listeningState = .listening
        startTickTimer()
    }

    func pause() {
        guard listeningState == .listening else { return }
        listeningState = .paused
        // In pausa l'audio NON viene acquisito: le catture vengono fermate davvero.
        micCapture.stop()
        Task { await systemCapture.stop() }
        micLevel = 0
        systemLevel = 0
    }

    func resume() {
        guard listeningState == .paused else { return }
        Task {
            do {
                try await startCaptures()
                listeningState = .listening
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// "Stop Session": ferma tutto, salva la cronologia se richiesto, richiede di nuovo il consenso alla prossima sessione.
    func stopSession() {
        tickTimer?.invalidate()
        tickTimer = nil
        cancelGeneration()
        Task { await stopPipelines() }
        finalizeLivePartials()
        if settings.historyRetention == .saveLocally, let start = sessionStartedAt {
            Persistence.saveSession(.init(startedAt: start, endedAt: Date(), entries: history.filter { $0.status == .completed }))
        }
        listeningState = .idle
        consentAcceptedForSession = false
        sessionStartedAt = nil
        micLevel = 0
        systemLevel = 0
    }

    /// "Clear Conversation": svuota trascrizione e risposte della sessione corrente.
    func clearConversation() {
        cancelGeneration()
        segments.removeAll()
        history.removeAll()
        livePartial.removeAll()
        selectedEntryID = nil
        lastSkipNote = nil
        turnEngine.reset()
        echoFilter.reset()
    }

    /// "Rispondi ora": forza la risposta sull'ultima battuta dell'intervistatore.
    func answerNow() {
        var action = turnEngine.forceTrigger()
        if action == .none, let last = segments.last(where: { $0.speaker == .interviewer && !$0.text.isEmpty }) {
            let assessment = QuestionDetector().assess(last.text, hasPreviousAnswer: turnEngine.hasPreviousAnswer)
            action = .generate(question: last.text, reason: .manual, assessment: assessment)
        }
        if case let .generate(q, reason, assessment) = action {
            generate(question: q, reason: reason, assessment: assessment, style: .standard)
        } else {
            errorMessage = "Nessuna battuta dell'intervistatore da usare come domanda."
        }
    }

    /// "Regenerate Answer" (anche in versione piu' breve o piu' tecnica).
    func regenerate(style: AnswerStyle = .standard) {
        guard let entry = displayedEntry else { return }
        let assessment = QuestionDetector().assess(entry.question, hasPreviousAnswer: turnEngine.hasPreviousAnswer)
        generate(question: entry.question, reason: .regenerate, assessment: assessment, style: style, replacing: nil, previousCategory: entry.category)
    }

    func copyAnswer() {
        guard let entry = displayedEntry, !entry.answer.isEmpty else { return }
        let plain = entry.answer.replacingOccurrences(of: "**", with: "")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(plain, forType: .string)
    }

    /// Cambio rapido della lingua (utile con Apple Speech, che non rileva la lingua da solo).
    func setPreferredLanguage(_ language: SpokenLanguage) {
        guard settings.preferredLanguage != language else { return }
        settings.preferredLanguage = language
        if listeningState == .listening || listeningState == .paused {
            Task { await restartTranscribers() }
        }
    }

    func deleteAllSavedHistory() {
        Persistence.deleteAllHistory()
    }

    // MARK: - Test connessione AI

    func testAIConnection() async -> String {
        do {
            let client = try LLMClientFactory.make(settings: settings)
            let prompt = AnswerPrompt(system: "Rispondi soltanto con la parola OK.", messages: [ChatMessage(role: .user, content: "Test di connessione.")], maxOutputTokens: 20)
            let start = Date()
            var text = ""
            for try await chunk in client.streamAnswer(prompt: prompt, parameters: callParameters(maxTokens: 20)) {
                text += chunk
            }
            let model = (client as? FallbackLLMClient)?.lastModelUsed ?? settings.llmModel
            let elapsed = Date().timeIntervalSince(start)
            refreshAIStatus()
            return text.isEmpty
                ? "Connessione riuscita ma risposta vuota (\(String(format: "%.1f", elapsed)) s)."
                : "OK: \(client.descriptionForUI) / \(model) ha risposto in \(String(format: "%.1f", elapsed)) s."
        } catch {
            aiStatus = .error(error.localizedDescription)
            return "Errore: \(error.localizedDescription)"
        }
    }

    // MARK: - Pipeline audio/STT

    private func startPipelines() async throws {
        try await createAndStartTranscribers()
        try await startCaptures()
    }

    private func createAndStartTranscribers() async throws {
        if settings.captureSystemAudio {
            let t = try TranscriberFactory.make(settings: settings, label: "interviewer")
            wire(t, speaker: .interviewer)
            try await t.start()
            interviewerTranscriber = t
        }
        if settings.transcribeMicrophone {
            let t = try TranscriberFactory.make(settings: settings, label: "user")
            wire(t, speaker: .user)
            try await t.start()
            userTranscriber = t
        }
    }

    private func restartTranscribers() async {
        interviewerTranscriber?.stop()
        userTranscriber?.stop()
        interviewerTranscriber = nil
        userTranscriber = nil
        finalizeLivePartials()
        do {
            try await createAndStartTranscribers()
            if listeningState == .listening { try await startCaptures() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startCaptures() async throws {
        if settings.captureSystemAudio, let transcriber = interviewerTranscriber {
            let limiter = systemLevelLimiter
            systemCapture.onBuffer = { [weak transcriber] buffer in transcriber?.append(buffer) }
            systemCapture.onLevel = { [weak self] level in
                guard limiter.allow() else { return }
                Task { @MainActor in self?.systemLevel = level }
            }
            systemCapture.onStop = { [weak self] error in
                Task { @MainActor in
                    guard let self, self.listeningState == .listening else { return }
                    self.errorMessage = "Acquisizione audio di sistema interrotta: \(error?.localizedDescription ?? "motivo sconosciuto"). Premi Pausa e poi Riprendi per riavviarla."
                    self.interviewerSTTStatus = .failed("audio di sistema interrotto")
                }
            }
            try await systemCapture.start()
        }
        if settings.transcribeMicrophone, let transcriber = userTranscriber {
            let limiter = micLevelLimiter
            micCapture.onBuffer = { [weak transcriber] buffer in transcriber?.append(buffer) }
            micCapture.onLevel = { [weak self] level in
                guard limiter.allow() else { return }
                Task { @MainActor in self?.micLevel = level }
            }
            try micCapture.start(deviceUID: settings.inputDeviceUID, echoCancellation: settings.echoCancellation)
        }
    }

    private func stopPipelines() async {
        micCapture.stop()
        await systemCapture.stop()
        interviewerTranscriber?.stop()
        userTranscriber?.stop()
        interviewerTranscriber = nil
        userTranscriber = nil
        interviewerSTTStatus = .idle
        userSTTStatus = .idle
    }

    private func wire(_ transcriber: StreamingTranscriber, speaker: Speaker) {
        transcriber.onUpdate = { [weak self] update in
            Task { @MainActor in self?.handle(update, from: speaker) }
        }
        transcriber.onStatus = { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                if speaker == .interviewer { self.interviewerSTTStatus = status } else { self.userSTTStatus = status }
                if case .failed(let message) = status { self.errorMessage = message }
            }
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        listeningState = .idle
    }

    // MARK: - Trascrizione

    private func handle(_ update: TranscriptionUpdate, from speaker: Speaker) {
        guard listeningState == .listening || listeningState == .paused else { return }
        let now = Date()
        let text = update.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if speaker == .user {
            // Eco degli altoparlanti captata dal microfono: la scartiamo.
            if !settings.practiceMode && echoFilter.isEcho(micText: text, at: now) {
                if let id = livePartial[.user] {
                    segments.removeAll { $0.id == id }
                    livePartial[.user] = nil
                }
                return
            }
        } else {
            echoFilter.recordSystem(text, at: now)
        }

        var language = update.language
        if language == .unknown, settings.sttProvider.supportsAutomaticLanguage {
            language = TextUtilities.detectLanguage(text)
        }
        if speaker == .interviewer, language != .unknown {
            detectedLanguage = language
        }

        if text.isEmpty {
            if update.isFinal, let id = livePartial[speaker] {
                segments.removeAll { $0.id == id }
                livePartial[speaker] = nil
            }
            return
        }

        if let id = livePartial[speaker], let index = segments.firstIndex(where: { $0.id == id }) {
            segments[index].text = text
            segments[index].isFinal = update.isFinal
            segments[index].confidence = update.confidence ?? segments[index].confidence
            segments[index].language = language
            segments[index].updatedAt = now
        } else {
            segments.append(TranscriptSegment(speaker: speaker, text: text, isFinal: update.isFinal, confidence: update.confidence, language: language, startedAt: now, updatedAt: now))
            if !update.isFinal { livePartial[speaker] = segments.last?.id }
        }
        if update.isFinal { livePartial[speaker] = nil }

        // Limite di memoria: la trascrizione visibile tiene le ultime 400 battute.
        if segments.count > 400 { segments.removeFirst(segments.count - 400) }

        switch speaker {
        case .interviewer:
            turnEngine.interviewerUpdate(text: text, isFinal: update.isFinal, at: now)
        case .user where settings.practiceMode:
            // Modalita' prova: chi parla al microfono fa le domande.
            turnEngine.interviewerUpdate(text: text, isFinal: update.isFinal, at: now)
        case .user:
            turnEngine.userUpdate(text: text, isFinal: update.isFinal, at: now)
        }
    }

    private func finalizeLivePartials() {
        for (_, id) in livePartial {
            if let i = segments.firstIndex(where: { $0.id == id }) { segments[i].isFinal = true }
        }
        livePartial.removeAll()
    }

    private func startTickTimer() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard listeningState == .listening, settings.autoAnswer else { return }
        if case let .generate(question, reason, assessment) = turnEngine.tick(now: Date()) {
            generate(question: question, reason: reason, assessment: assessment, style: .standard)
        }
    }

    // MARK: - Generazione risposte

    private func callParameters(maxTokens: Int) -> LLMCallParameters {
        LLMCallParameters(model: settings.llmModel.trimmingCharacters(in: .whitespaces), temperature: settings.temperature, maxOutputTokens: maxTokens, effort: settings.reasoningEffort)
    }

    private func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        if let id = generatingEntryID, let i = history.firstIndex(where: { $0.id == id }), history[i].status == .generating {
            history[i].status = .cancelled
        }
        generatingEntryID = nil
        if case .generating = aiStatus { aiStatus = .ready }
    }

    private func generate(
        question: String,
        reason: TriggerReason,
        assessment: QuestionAssessment,
        style: AnswerStyle,
        replacing: UUID? = nil,
        previousCategory: QuestionCategory? = nil
    ) {
        let client: LLMClient
        do {
            client = try LLMClientFactory.make(settings: settings)
        } catch {
            aiStatus = .error(error.localizedDescription)
            errorMessage = error.localizedDescription
            return
        }

        // Con un aggiornamento di contesto la risposta in corso viene sostituita, non duplicata.
        var replaceID = replacing
        if reason == .contextUpdate, let current = generatingEntryID ?? history.last(where: { $0.status != .skipped })?.id {
            replaceID = current
        }
        cancelGeneration()

        var language = TextUtilities.detectLanguage(question)
        if language == .unknown { language = detectedLanguage }
        let request = AnswerRequest(
            question: question,
            language: language,
            trigger: reason,
            hintedCategory: assessment.hintedCategory ?? previousCategory,
            looksLikeFollowUp: assessment.looksLikeFollowUp,
            length: settings.answerLength,
            style: style,
            fallbackLanguage: settings.preferredLanguage
        )
        // La domanda corrente viene esclusa dalla cronologia passata al modello.
        let pastHistory = history.filter { $0.id != replaceID }
        let prompt = promptBuilder.makePrompt(knowledgeBase: knowledgeBase, request: request, transcript: segments, history: pastHistory)

        let entry = QAEntry(
            id: replaceID ?? UUID(),
            question: question,
            category: nil,
            language: language == .unknown ? settings.preferredLanguage : language,
            trigger: reason,
            style: style,
            status: .generating,
            providerDescription: "\(client.descriptionForUI) · \(settings.llmModel)"
        )
        if let id = replaceID, let i = history.firstIndex(where: { $0.id == id }) {
            history[i] = entry
        } else {
            history.append(entry)
        }
        selectedEntryID = nil
        lastSkipNote = nil
        markQuestionSegments(question)
        generatingEntryID = entry.id
        aiStatus = .generating

        let entryID = entry.id
        let providerName = client.descriptionForUI
        (client as? FallbackLLMClient)?.onModelChosen = { [weak self] model in
            Task { @MainActor in
                guard let self, let i = self.history.firstIndex(where: { $0.id == entryID }) else { return }
                self.history[i].providerDescription = "\(providerName) · \(model)"
            }
        }
        let startedAt = Date()
        let parameters = callParameters(maxTokens: prompt.maxOutputTokens)

        generationTask = Task { [weak self] in
            var parser = AnswerStreamParser()
            do {
                for try await chunk in client.streamAnswer(prompt: prompt, parameters: parameters) {
                    if Task.isCancelled { return }
                    let visible = parser.append(chunk)
                    self?.applyProgress(entryID: entryID, parser: parser, newText: visible, startedAt: startedAt)
                }
                if Task.isCancelled { return }
                let rest = parser.finish()
                self?.applyProgress(entryID: entryID, parser: parser, newText: rest, startedAt: startedAt)
                self?.complete(entryID: entryID, parser: parser, startedAt: startedAt, question: question, reason: reason)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
                self?.failGeneration(entryID: entryID, error: error)
            }
        }
    }

    private func applyProgress(entryID: UUID, parser: AnswerStreamParser, newText: String, startedAt: Date) {
        guard let i = history.firstIndex(where: { $0.id == entryID }), history[i].status == .generating else { return }
        if let c = parser.category { history[i].category = c }
        history[i].grounding = parser.grounding
        if !newText.isEmpty {
            if history[i].firstTokenLatency == nil {
                history[i].firstTokenLatency = Date().timeIntervalSince(startedAt)
            }
            history[i].answer = parser.answer
        }
    }

    private func complete(entryID: UUID, parser: AnswerStreamParser, startedAt: Date, question: String, reason: TriggerReason) {
        guard let i = history.firstIndex(where: { $0.id == entryID }) else { return }
        history[i].totalLatency = Date().timeIntervalSince(startedAt)
        history[i].category = parser.category ?? history[i].category
        if parser.isSkip {
            history[i].status = .skipped
            let kind = parser.category?.displayName ?? "battuta non interrogativa"
            lastSkipNote = "Ultima battuta classificata come \(kind.lowercased()): nessuna risposta generata."
            if reason != .manual && reason != .regenerate {
                turnEngine.modelSkipped(text: question)
            }
        } else if parser.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            history[i].status = .failed
            history[i].errorMessage = LLMError.emptyResponse.localizedDescription
        } else {
            history[i].answer = parser.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            history[i].status = .completed
            turnEngine.markAnswered()
        }
        if generatingEntryID == entryID { generatingEntryID = nil }
        generationTask = nil
        aiStatus = .ready
    }

    private func failGeneration(entryID: UUID, error: Error) {
        if let i = history.firstIndex(where: { $0.id == entryID }) {
            history[i].status = .failed
            history[i].errorMessage = error.localizedDescription
        }
        if generatingEntryID == entryID { generatingEntryID = nil }
        generationTask = nil
        aiStatus = .error(error.localizedDescription)
    }

    /// Evidenzia nella trascrizione i segmenti che compongono la domanda riconosciuta.
    private func markQuestionSegments(_ question: String) {
        let normalizedQuestion = TextUtilities.normalize(question)
        for i in segments.indices.reversed() {
            guard segments[i].speaker == .interviewer || settings.practiceMode else {
                if segments[i].isFinal { break } else { continue }
            }
            let segNorm = TextUtilities.normalize(segments[i].text)
            if !segNorm.isEmpty && normalizedQuestion.contains(segNorm) {
                segments[i].isQuestion = true
            }
        }
    }
}

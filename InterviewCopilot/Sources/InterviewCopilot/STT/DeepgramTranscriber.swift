import AVFoundation
import Foundation
import CopilotCore

/// Trascrizione in streaming via Deepgram (WebSocket `wss://api.deepgram.com/v1/listen`).
///
/// - Modello `nova-3` con `language=multi`: rilevamento automatico e code-switching
///   italiano/inglese.
/// - L'audio viene convertito in PCM 16 bit 16 kHz mono e inviato al servizio:
///   e' un'elaborazione CLOUD (dichiarata nel pannello Privacy).
/// - Riconnessione automatica con backoff in caso di errori di rete.
final class DeepgramTranscriber: NSObject, StreamingTranscriber, URLSessionWebSocketDelegate {

    var onUpdate: ((TranscriptionUpdate) -> Void)?
    var onStatus: ((TranscriberStatus) -> Void)?

    private let apiKey: String
    private let fixedLanguage: SpokenLanguage?
    private let label: String

    private let queue = DispatchQueue(label: "interviewcopilot.deepgram")
    private let converter = PCMConverter.linear16Mono16k()
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var assembler = DeepgramUtteranceAssembler()
    private var keepAliveTimer: DispatchSourceTimer?
    private var lastAudioSentAt = Date.distantPast
    private var stopped = true
    private var reconnectAttempts = 0
    private var pendingAudio = Data()

    init(apiKey: String, fixedLanguage: SpokenLanguage?, label: String) {
        self.apiKey = apiKey
        self.fixedLanguage = fixedLanguage
        self.label = label
    }

    private var endpoint: URL {
        var c = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        let lang = fixedLanguage.map { $0 == .english ? "en" : "it" } ?? "multi"
        c.queryItems = [
            URLQueryItem(name: "model", value: "nova-3"),
            URLQueryItem(name: "language", value: lang),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "channels", value: "1"),
            URLQueryItem(name: "interim_results", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "endpointing", value: "400"),
            URLQueryItem(name: "utterance_end_ms", value: "1200"),
            URLQueryItem(name: "vad_events", value: "true")
        ]
        return c.url!
    }

    func start() async throws {
        queue.sync {
            stopped = false
            reconnectAttempts = 0
            connect()
            startKeepAlive()
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        // La conversione avviene sulla coda dedicata per non bloccare il thread audio.
        queue.async { [weak self] in
            guard let self, !self.stopped,
                  let converted = self.converter.convert(buffer),
                  let data = PCMConverter.data(fromInt16: converted) else { return }
            self.pendingAudio.append(data)
            // Invia blocchi da ~100 ms (3200 byte a 16 kHz/16 bit) per ridurre l'overhead.
            if self.pendingAudio.count >= 3_200 {
                let chunk = self.pendingAudio
                self.pendingAudio = Data()
                self.send(.data(chunk))
                self.lastAudioSentAt = Date()
            }
        }
    }

    func stop() {
        queue.sync {
            stopped = true
            keepAliveTimer?.cancel()
            keepAliveTimer = nil
            if let task {
                task.send(.string(#"{"type":"CloseStream"}"#)) { _ in }
                task.cancel(with: .normalClosure, reason: nil)
            }
            task = nil
            session?.invalidateAndCancel()
            session = nil
            pendingAudio = Data()
        }
        onStatus?(.idle)
    }

    // MARK: - Connessione (su `queue`)

    private func connect() {
        guard !stopped else { return }
        var request = URLRequest(url: endpoint)
        request.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.webSocketTask(with: request)
        self.session = session
        self.task = task
        assembler = DeepgramUtteranceAssembler()
        task.resume()
        receive(on: task)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard task === self.task, !self.stopped else { return }
                switch result {
                case .success(let message):
                    self.reconnectAttempts = 0
                    switch message {
                    case .string(let text): self.handle(text)
                    case .data(let data): self.handle(String(decoding: data, as: UTF8.self))
                    @unknown default: break
                    }
                    self.receive(on: task)
                case .failure(let error):
                    self.handleDisconnect(error: error)
                }
            }
        }
    }

    private func handle(_ text: String) {
        let parsed = DeepgramMessageParser.parse(text)
        if case .error(let message) = parsed.kind {
            onStatus?(.failed("Deepgram: \(message)"))
            return
        }
        if let update = assembler.consume(parsed) {
            let lang = update.language == .unknown ? (fixedLanguage ?? .unknown) : update.language
            onUpdate?(TranscriptionUpdate(text: update.text, isFinal: update.isFinal, confidence: update.confidence, language: lang))
        }
    }

    private func handleDisconnect(error: Error) {
        guard !stopped else { return }
        task = nil
        session?.invalidateAndCancel()
        session = nil
        reconnectAttempts += 1
        if reconnectAttempts > 6 {
            onStatus?(.failed("Connessione a Deepgram persa: \(error.localizedDescription)"))
            return
        }
        onStatus?(.reconnecting)
        let delay = min(pow(2.0, Double(reconnectAttempts - 1)) * 0.5, 8)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.stopped else { return }
            self.connect()
        }
    }

    private func send(_ message: URLSessionWebSocketTask.Message) {
        guard let task else { return }
        task.send(message) { [weak self] error in
            guard let self, let error else { return }
            self.queue.async {
                guard task === self.task else { return }
                self.handleDisconnect(error: error)
            }
        }
    }

    /// Deepgram chiude la connessione dopo ~10 s senza audio: inviamo KeepAlive
    /// (es. quando l'ascolto e' in pausa).
    private func startKeepAlive() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 4, repeating: 4)
        t.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            if Date().timeIntervalSince(self.lastAudioSentAt) > 3 {
                self.send(.string(#"{"type":"KeepAlive"}"#))
            }
        }
        t.resume()
        keepAliveTimer = t
    }

    // MARK: URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        onStatus?(.running)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let message = reason.map { String(decoding: $0, as: UTF8.self) } ?? ""
        queue.async { [weak self] in
            guard let self, webSocketTask === self.task, !self.stopped else { return }
            self.handleDisconnect(error: NSError(domain: "Deepgram", code: closeCode.rawValue, userInfo: [NSLocalizedDescriptionKey: "Connessione chiusa (\(closeCode.rawValue)) \(message)"]))
        }
    }
}

import Foundation
import CopilotCore

/// Errori dei provider LLM, con messaggi comprensibili per l'utente.
enum LLMError: LocalizedError {
    case missingAPIKey(String)
    case invalidBaseURL(String)
    case http(status: Int, message: String)
    case provider(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider): return "API key mancante per \(provider). Inseriscila in Impostazioni > AI."
        case .invalidBaseURL(let url): return "URL del provider non valido: \(url)"
        case .http(let status, let message):
            switch status {
            case 401, 403: return "Autenticazione rifiutata (\(status)): controlla l'API key. \(message)"
            case 404: return "Modello o endpoint non trovato (404): controlla il nome del modello. \(message)"
            case 429: return "Limite di richieste raggiunto (429). Riprova tra poco. \(message)"
            case 500...599: return "Il provider ha un problema temporaneo (\(status)). \(message)"
            default: return "Errore HTTP \(status): \(message)"
            }
        case .provider(let message): return message
        case .emptyResponse: return "Il provider non ha restituito testo."
        }
    }
}

/// Parametri di una chiamata in streaming.
struct LLMCallParameters {
    var model: String
    var temperature: Double
    var maxOutputTokens: Int
    var effort: ReasoningEffort
}

/// Interfaccia comune: ogni provider restituisce uno stream di frammenti di testo.
protocol LLMClient {
    var descriptionForUI: String { get }
    func streamAnswer(prompt: AnswerPrompt, parameters: LLMCallParameters) -> AsyncThrowingStream<String, Error>
}

enum LLMClientFactory {
    static func make(settings: AppSettings) throws -> LLMClient {
        let base = settings.llmBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseURL = URL(string: base.isEmpty ? settings.llmProvider.defaultBaseURL : base),
              baseURL.scheme == "https" || baseURL.scheme == "http" else {
            throw LLMError.invalidBaseURL(base)
        }
        let key = KeychainStore.read(account: settings.llmProvider.keychainAccount)
        if settings.llmProvider.requiresAPIKey && (key ?? "").isEmpty {
            throw LLMError.missingAPIKey(settings.llmProvider.displayName)
        }
        let inner: LLMClient
        switch settings.llmProvider {
        case .anthropic:
            inner = AnthropicClient(baseURL: baseURL, apiKey: key ?? "")
        default:
            inner = OpenAICompatibleClient(baseURL: baseURL, apiKey: key, providerName: settings.llmProvider.displayName, providerKind: settings.llmProvider)
        }
        // Sempre tramite la cascata: con un solo modello si comporta come una chiamata normale.
        let models = ModelChain.resolve(provider: settings.llmProvider, modelField: settings.llmModel, preferSpeed: settings.preferSpeed)
        return FallbackLLMClient(inner: inner, models: models)
    }
}

/// Utility condivise per le richieste HTTP in streaming.
enum HTTPStreaming {

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        // Le risposte non devono finire nella cache su disco.
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// Esegue la richiesta e decodifica gli eventi SSE con `decode`.
    static func stream(
        request: URLRequest,
        decode: @escaping (SSEEvent) -> LLMStreamEvent
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw LLMError.provider("Risposta non valida dal provider.")
                    }
                    if !(200...299).contains(http.statusCode) {
                        var body = ""
                        for try await line in bytes.lines {
                            body += line
                            if body.count > 2_000 { break }
                        }
                        var message = extractErrorMessage(body)
                        if http.statusCode == 429 && body.contains("PerDay") {
                            message += " (quota giornaliera esaurita)"
                        }
                        throw LLMError.http(status: http.statusCode, message: message)
                    }
                    // Nei provider supportati ogni riga `data:` e' un evento completo;
                    // `event:` (Anthropic) la precede. Le righe vuote possono non arrivare.
                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        if let event = parser.feed(line: line) {
                            try handle(event, decode: decode, continuation: continuation)
                        }
                        if line.hasPrefix("data:"), let event = parser.flush() {
                            try handle(event, decode: decode, continuation: continuation)
                        }
                    }
                    if let event = parser.flush() {
                        try handle(event, decode: decode, continuation: continuation)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func handle(
        _ event: SSEEvent,
        decode: (SSEEvent) -> LLMStreamEvent,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) throws {
        switch decode(event) {
        case .text(let t):
            continuation.yield(t)
        case .error(let message):
            throw LLMError.provider(message)
        case .done, .ignored:
            break // si attende comunque la chiusura dello stream
        }
    }

    static func extractErrorMessage(_ body: String) -> String {
        guard let data = body.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return String(body.prefix(300))
        }
        // Alcuni provider (es. Gemini) restituiscono un array con un solo oggetto errore.
        guard let json = (parsed as? [String: Any]) ?? (parsed as? [[String: Any]])?.first else {
            return String(body.prefix(300))
        }
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String { return msg }
        if let msg = json["error"] as? String { return msg }
        if let msg = json["message"] as? String { return msg }
        return String(body.prefix(300))
    }
}

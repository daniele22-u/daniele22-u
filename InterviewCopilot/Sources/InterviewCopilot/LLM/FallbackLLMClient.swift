import Foundation
import CopilotCore

/// Prova i modelli della cascata uno dopo l'altro finche' uno risponde.
///
/// Si passa al modello successivo solo se l'errore arriva PRIMA del primo token
/// (sovraccarico 503, quota 429, modello inesistente 404, timeout): una risposta
/// gia' iniziata non viene mai mescolata con quella di un altro modello.
final class FallbackLLMClient: LLMClient {
    let inner: LLMClient
    let models: [String]

    /// Chiamato (da un thread in background) con il modello che sta rispondendo.
    var onModelChosen: ((String) -> Void)?

    private let lock = NSLock()
    private var _lastModelUsed: String?
    var lastModelUsed: String? {
        lock.lock(); defer { lock.unlock() }
        return _lastModelUsed
    }

    init(inner: LLMClient, models: [String]) {
        self.inner = inner
        self.models = models
    }

    var descriptionForUI: String { inner.descriptionForUI }

    func streamAnswer(prompt: AnswerPrompt, parameters: LLMCallParameters) -> AsyncThrowingStream<String, Error> {
        let candidates = ModelCooldown.shared.order(models)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var lastError: Error = LLMError.provider("Nessun modello configurato.")
                for model in candidates {
                    if Task.isCancelled { break }
                    var p = parameters
                    p.model = model
                    var emitted = false
                    do {
                        for try await chunk in self.inner.streamAnswer(prompt: prompt, parameters: p) {
                            if !emitted {
                                emitted = true
                                self.chose(model)
                            }
                            continuation.yield(chunk)
                        }
                        if !emitted { self.chose(model) }
                        ModelCooldown.shared.clear(model)
                        continuation.finish()
                        return
                    } catch {
                        if emitted || Task.isCancelled || !Self.isRetryable(error) {
                            continuation.finish(throwing: error)
                            return
                        }
                        NSLog("InterviewCopilot: \(model) non disponibile, provo il successivo (\(error.localizedDescription))")
                        ModelCooldown.shared.penalize(model, for: Self.cooldown(for: error))
                        lastError = error
                    }
                }
                continuation.finish(throwing: Self.allFailedError(lastError, tried: candidates.count))
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func chose(_ model: String) {
        lock.lock()
        _lastModelUsed = model
        lock.unlock()
        onModelChosen?(model)
    }

    // MARK: Politica

    static func isRetryable(_ error: Error) -> Bool {
        if let e = error as? LLMError {
            switch e {
            case .http(let status, _):
                return status == 404 || status == 408 || status == 429 || (500...599).contains(status)
            case .provider(let message):
                let m = message.lowercased()
                return m.contains("overload") || m.contains("unavailable") || m.contains("high demand") || m.contains("quota") || m.contains("rate limit")
            default:
                return false
            }
        }
        if let u = error as? URLError {
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(u.code)
        }
        return false
    }

    static func cooldown(for error: Error) -> TimeInterval {
        if case let LLMError.http(status, message) = error {
            switch status {
            case 404: return 6 * 3600            // modello inesistente per questa chiave
            case 429:
                return message.contains("giornaliera") ? 6 * 3600 : 10 * 60
            default: return 60                   // sovraccarico temporaneo
            }
        }
        return 60
    }

    static func allFailedError(_ last: Error, tried: Int) -> Error {
        guard tried > 1 else { return last }
        return LLMError.provider("Nessuno dei \(tried) modelli ha risposto. Ultimo errore: \(last.localizedDescription)")
    }
}

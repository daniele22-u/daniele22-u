import Foundation
import CopilotCore

/// Client per API compatibili con OpenAI Chat Completions in streaming:
/// OpenAI, Groq, OpenRouter, e modelli locali con Ollama o LM Studio.
struct OpenAICompatibleClient: LLMClient {
    let baseURL: URL
    let apiKey: String?
    let providerName: String
    var providerKind: LLMProviderKind = .customOpenAICompatible

    var descriptionForUI: String { providerName }

    func streamAnswer(prompt: AnswerPrompt, parameters: LLMCallParameters) -> AsyncThrowingStream<String, Error> {
        guard providerKind == .gemini else {
            return send(prompt: prompt, parameters: parameters, reasoningEffort: nil)
        }
        // Gemini: ragionamento "minimal" per la latenza piu' bassa. Se un modello non
        // accetta quel valore (errore 400 prima di qualsiasi testo) si riprova con "low".
        return AsyncThrowingStream { continuation in
            let task = Task {
                for effort in ["minimal", "low"] {
                    var emitted = false
                    do {
                        for try await chunk in self.send(prompt: prompt, parameters: parameters, reasoningEffort: effort) {
                            emitted = true
                            continuation.yield(chunk)
                        }
                        continuation.finish()
                        return
                    } catch {
                        if !emitted, effort == "minimal", case let LLMError.http(400, message) = error,
                           message.lowercased().contains("reasoning") || message.lowercased().contains("thinking") || message.lowercased().contains("effort") {
                            continue
                        }
                        continuation.finish(throwing: error)
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func send(prompt: AnswerPrompt, parameters: LLMCallParameters, reasoningEffort: String?) -> AsyncThrowingStream<String, Error> {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        // Se il server resta in silenzio troppo a lungo si passa al modello successivo
        // della cascata invece di far aspettare l'utente.
        // (I modelli locali possono impiegare di piu' a caricarsi la prima volta.)
        request.timeoutInterval = providerKind.isLocal ? 120 : 10

        var messages: [[String: String]] = [["role": "system", "content": prompt.system]]
        messages += prompt.messages.map { ["role": $0.role.rawValue, "content": $0.content] }

        var body: [String: Any] = [
            "model": parameters.model,
            "messages": messages,
            "stream": true,
            "temperature": parameters.temperature,
            "max_tokens": parameters.maxOutputTokens
        ]
        if let reasoningEffort {
            // I token di ragionamento contano nel limite: serve margine o la risposta si tronca.
            body["max_tokens"] = max(parameters.maxOutputTokens, 4_096)
            body["reasoning_effort"] = reasoningEffort
        }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return HTTPStreaming.stream(request: request, decode: OpenAIStreamDecoder.decode)
    }
}

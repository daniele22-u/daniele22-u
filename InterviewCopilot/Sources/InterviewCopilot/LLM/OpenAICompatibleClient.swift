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
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        var messages: [[String: String]] = [["role": "system", "content": prompt.system]]
        messages += prompt.messages.map { ["role": $0.role.rawValue, "content": $0.content] }

        var body: [String: Any] = [
            "model": parameters.model,
            "messages": messages,
            "stream": true,
            "temperature": parameters.temperature,
            "max_tokens": parameters.maxOutputTokens
        ]
        if providerKind == .gemini {
            // I modelli Gemini recenti ragionano prima di rispondere e quei token contano
            // nel limite: senza margine la risposta verrebbe troncata. Ragionamento basso
            // per tenere bassa la latenza.
            body["max_tokens"] = max(parameters.maxOutputTokens, 4_096)
            body["reasoning_effort"] = "low"
        }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return HTTPStreaming.stream(request: request, decode: OpenAIStreamDecoder.decode)
    }
}

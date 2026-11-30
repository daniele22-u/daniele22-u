import Foundation
import CopilotCore

/// Client per la Messages API di Anthropic (Claude), via HTTP con streaming SSE.
///
/// Scelte per la latenza:
/// - streaming dei token (`stream: true`), il testo appare mentre viene generato;
/// - prompt caching sul prompt di sistema (profilo + documenti), stabile per tutta la sessione;
/// - `output_config.effort` basso per default: la risposta deve arrivare in pochi secondi.
///
/// Note API (versione `2026-10-21`): i parametri di campionamento come `temperature`
/// non sono accettati, quindi la temperatura impostata nell'app vale solo per i provider
/// compatibili OpenAI. Sui modelli recenti il ragionamento e' sempre attivo: i token
/// di ragionamento contano in `max_tokens`, per questo il limite viene alzato.
struct AnthropicClient: LLMClient {
    let baseURL: URL
    let apiKey: String

    var descriptionForUI: String { "Anthropic" }

    /// Modelli che supportano il fallback lato server in caso di rifiuto (`stop_reason: refusal`).
    private static let fallbackCapableModels: Set<String> = [
        "claude-opus-5-5", "claude-sonnet-5-5", "claude-opus-5", "claude-fable-5-1", "claude-fable-5-2"
    ]

    func streamAnswer(prompt: AnswerPrompt, parameters: LLMCallParameters) -> AsyncThrowingStream<String, Error> {
        var request = URLRequest(url: baseURL.appendingPathComponent("messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")

        var body: [String: Any] = [
            "model": parameters.model,
            // Spazio per il ragionamento interno + la risposta (che resta breve per istruzione).
            "max_tokens": max(parameters.maxOutputTokens, 4_096),
            "stream": true,
            "system": [
                [
                    "type": "text",
                    "text": prompt.system,
                    "cache_control": ["type": "ephemeral"]
                ]
            ],
            "messages": prompt.messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            "output_config": ["effort": parameters.effort.rawValue]
        ]

        if Self.fallbackCapableModels.contains(parameters.model) {
            // Se il modello rifiuta, l'API ripete la richiesta su un modello di fallback.
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
        return HTTPStreaming.stream(request: request, decode: AnthropicStreamDecoder.decode)
    }
}

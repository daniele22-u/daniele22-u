import Foundation

// MARK: - Server-Sent Events

/// Evento SSE completo.
public struct SSEEvent: Equatable, Sendable {
    public var event: String?
    public var data: String
}

/// Parser SSE riga per riga (formato `event:` / `data:` separati da riga vuota).
public struct SSEParser: Sendable {
    private var eventName: String?
    private var dataLines: [String] = []

    public init() {}

    /// Passa una riga (senza terminatore). Ritorna un evento quando e' completo.
    public mutating func feed(line rawLine: String) -> SSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty {
            return flush()
        }
        if line.hasPrefix(":") { return nil } // commento / keep-alive
        let (field, value) = Self.split(line)
        switch field {
        case "event": eventName = value
        case "data": dataLines.append(value)
        default: break
        }
        return nil
    }

    /// Emette l'evento pendente (da chiamare anche a fine stream).
    public mutating func flush() -> SSEEvent? {
        defer { eventName = nil; dataLines = [] }
        guard !dataLines.isEmpty else { return nil }
        return SSEEvent(event: eventName, data: dataLines.joined(separator: "\n"))
    }

    private static func split(_ line: String) -> (String, String) {
        guard let colon = line.firstIndex(of: ":") else { return (line, "") }
        let field = String(line[..<colon])
        var value = String(line[line.index(after: colon)...])
        if value.hasPrefix(" ") { value.removeFirst() }
        return (field, value)
    }
}

// MARK: - Eventi LLM normalizzati

public enum LLMStreamEvent: Equatable, Sendable {
    case text(String)
    case done(stopReason: String?)
    case error(String)
    case ignored
}

/// Decodifica gli eventi delle API compatibili OpenAI (`/v1/chat/completions`,
/// usate anche da Ollama, LM Studio, Groq, OpenRouter...).
public enum OpenAIStreamDecoder {
    public static func decode(_ event: SSEEvent) -> LLMStreamEvent {
        let data = event.data.trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" { return .done(stopReason: nil) }
        guard let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any] else {
            return .ignored
        }
        if let error = json["error"] as? [String: Any] {
            return .error((error["message"] as? String) ?? "Errore del provider")
        }
        guard let choices = json["choices"] as? [[String: Any]], let first = choices.first else {
            return .ignored
        }
        if let delta = first["delta"] as? [String: Any], let content = delta["content"] as? String, !content.isEmpty {
            return .text(content)
        }
        if let reason = first["finish_reason"] as? String {
            return .done(stopReason: reason)
        }
        return .ignored
    }
}

/// Decodifica gli eventi della Messages API di Anthropic.
/// Considera solo il testo visibile (`text_delta`); i blocchi di thinking sono ignorati.
public enum AnthropicStreamDecoder {
    public static func decode(_ event: SSEEvent) -> LLMStreamEvent {
        guard let json = try? JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any],
              let type = json["type"] as? String else {
            return .ignored
        }
        switch type {
        case "content_block_delta":
            if let delta = json["delta"] as? [String: Any],
               (delta["type"] as? String) == "text_delta",
               let text = delta["text"] as? String {
                return .text(text)
            }
            return .ignored
        case "message_delta":
            if let delta = json["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String {
                if reason == "refusal" {
                    return .error("Il modello ha rifiutato la richiesta (stop_reason: refusal).")
                }
                return .done(stopReason: reason)
            }
            return .ignored
        case "message_stop":
            return .done(stopReason: nil)
        case "error":
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "Errore del provider"
            return .error(message)
        default:
            return .ignored
        }
    }
}

// MARK: - Deepgram (Speech-to-Text in streaming)

/// Risultato normalizzato di un messaggio Deepgram `/v1/listen`.
public struct DeepgramResult: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Trascrizione (intermedia o finale) di una porzione di audio.
        case transcript(text: String, isFinal: Bool, speechFinal: Bool, confidence: Double?, language: SpokenLanguage)
        /// Fine dell'enunciato rilevata (silenzio).
        case utteranceEnd
        case speechStarted
        case metadata
        case error(String)
        case ignored
    }
    public var kind: Kind
}

public enum DeepgramMessageParser {
    public static func parse(_ text: String) -> DeepgramResult {
        guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            return DeepgramResult(kind: .ignored)
        }
        let type = (json["type"] as? String) ?? ""
        switch type {
        case "Results":
            let isFinal = (json["is_final"] as? Bool) ?? false
            let speechFinal = (json["speech_final"] as? Bool) ?? false
            let channel = json["channel"] as? [String: Any]
            let alternatives = channel?["alternatives"] as? [[String: Any]]
            let best = alternatives?.first
            let transcript = (best?["transcript"] as? String) ?? ""
            let confidence = best?["confidence"] as? Double
            var language = SpokenLanguage.unknown
            if let langs = best?["languages"] as? [String], let firstLang = langs.first {
                language = SpokenLanguage(code: firstLang)
            } else if let detected = channel?["detected_language"] as? String {
                language = SpokenLanguage(code: detected)
            }
            return DeepgramResult(kind: .transcript(text: transcript, isFinal: isFinal, speechFinal: speechFinal, confidence: confidence, language: language))
        case "UtteranceEnd":
            return DeepgramResult(kind: .utteranceEnd)
        case "SpeechStarted":
            return DeepgramResult(kind: .speechStarted)
        case "Metadata":
            return DeepgramResult(kind: .metadata)
        case "Error":
            let message = (json["description"] as? String) ?? (json["message"] as? String) ?? "Errore Deepgram"
            return DeepgramResult(kind: .error(message))
        default:
            if let err = json["err_msg"] as? String { return DeepgramResult(kind: .error(err)) }
            return DeepgramResult(kind: .ignored)
        }
    }
}

/// Accumula i risultati Deepgram in enunciati completi.
///
/// Deepgram invia per ogni porzione di audio risultati intermedi (`is_final=false`)
/// e poi uno finale (`is_final=true`); l'enunciato termina con `speech_final=true`
/// oppure con un messaggio `UtteranceEnd`.
public struct DeepgramUtteranceAssembler: Sendable {
    private var committed: [String] = []
    private var interim: String = ""
    private var confidences: [Double] = []
    public private(set) var language: SpokenLanguage = .unknown

    public init() {}

    public struct Update: Equatable, Sendable {
        public var text: String
        public var isFinal: Bool
        public var confidence: Double?
        public var language: SpokenLanguage
    }

    public mutating func consume(_ result: DeepgramResult) -> Update? {
        switch result.kind {
        case let .transcript(text, isFinal, speechFinal, confidence, lang):
            if lang != .unknown { language = lang }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if isFinal {
                if !clean.isEmpty {
                    committed.append(clean)
                    if let c = confidence { confidences.append(c) }
                }
                interim = ""
                if speechFinal { return closeUtterance() }
            } else {
                interim = clean
            }
            let current = currentText
            guard !current.isEmpty else { return nil }
            return Update(text: current, isFinal: false, confidence: averageConfidence ?? confidence, language: language)
        case .utteranceEnd:
            return closeUtterance()
        default:
            return nil
        }
    }

    private var currentText: String {
        (committed + (interim.isEmpty ? [] : [interim])).joined(separator: " ")
    }

    private var averageConfidence: Double? {
        confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count)
    }

    private mutating func closeUtterance() -> Update? {
        // Se resta solo testo intermedio non confermato, lo includiamo comunque.
        let text = currentText
        let update = text.isEmpty ? nil : Update(text: text, isFinal: true, confidence: averageConfidence, language: language)
        committed = []
        interim = ""
        confidences = []
        return update
    }
}

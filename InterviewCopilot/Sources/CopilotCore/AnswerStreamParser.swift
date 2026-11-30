import Foundation

/// Interpreta in streaming l'output del modello nel formato:
///
///     [[TYPE=technical; GROUNDED=yes]]
///     testo della risposta...
///
/// oppure `[[TYPE=comment; SKIP]]`. E' tollerante: se il modello non
/// produce l'intestazione, tutto il testo viene trattato come risposta.
public struct AnswerStreamParser: Sendable {

    public enum State: Equatable, Sendable {
        case awaitingHeader
        case answering
        case skipped
    }

    public private(set) var state: State = .awaitingHeader
    public private(set) var category: QuestionCategory?
    public private(set) var grounding: Grounding = .unknown
    public private(set) var answer: String = ""
    private var buffer: String = ""

    /// Numero massimo di caratteri attesi prima di rinunciare all'intestazione.
    private let headerLimit = 160

    public init() {}

    /// Aggiunge un frammento. Ritorna il testo di risposta *nuovo* da mostrare (puo' essere vuoto).
    @discardableResult
    public mutating func append(_ chunk: String) -> String {
        switch state {
        case .skipped:
            return ""
        case .answering:
            answer += chunk
            return chunk
        case .awaitingHeader:
            buffer += chunk
            let trimmedLeading = buffer.drop(while: { $0.isWhitespace })
            // Nessuna intestazione: il modello ha iniziato direttamente a rispondere.
            if !trimmedLeading.isEmpty && !trimmedLeading.hasPrefix("[") {
                return beginAnswer(with: String(trimmedLeading))
            }
            if let close = buffer.range(of: "]]") {
                let headerStart = buffer.range(of: "[[")?.upperBound ?? buffer.startIndex
                let header = headerStart <= close.lowerBound ? String(buffer[headerStart..<close.lowerBound]) : ""
                parseHeader(header)
                let rest = String(buffer[close.upperBound...])
                buffer = ""
                if state == .skipped { return "" }
                let restTrimmed = String(rest.drop(while: { $0.isWhitespace }))
                return beginAnswer(with: restTrimmed)
            }
            if buffer.count > headerLimit {
                // Intestazione malformata: mostriamo comunque il testo.
                return beginAnswer(with: String(trimmedLeading))
            }
            return ""
        }
    }

    /// Da chiamare a fine stream: svuota l'eventuale buffer residuo.
    public mutating func finish() -> String {
        guard state == .awaitingHeader else { return "" }
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        if rest.isEmpty { return "" }
        if rest.hasPrefix("[[") {
            // Solo intestazione incompleta: trattiamola come SKIP se lo dichiara.
            if rest.uppercased().contains("SKIP") { state = .skipped; return "" }
        }
        return beginAnswer(with: rest)
    }

    /// true se il modello ha deciso di non rispondere.
    public var isSkip: Bool { state == .skipped }

    private mutating func beginAnswer(with text: String) -> String {
        state = .answering
        buffer = ""
        answer += text
        return text
    }

    private mutating func parseHeader(_ header: String) {
        var skip = false
        for rawPart in header.split(separator: ";") {
            let part = rawPart.trimmingCharacters(in: .whitespaces)
            if part.uppercased() == "SKIP" { skip = true; continue }
            let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            switch kv[0].uppercased() {
            case "TYPE": category = QuestionCategory(token: kv[1])
            case "GROUNDED": grounding = Grounding(token: kv[1])
            default: break
            }
        }
        if skip || (category.map { !$0.isAnswerable } ?? false) {
            state = .skipped
        } else {
            state = .answering
        }
    }
}

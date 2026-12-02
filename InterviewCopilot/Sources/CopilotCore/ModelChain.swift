import Foundation

/// Cascata di modelli: se il primo non risponde (sovraccarico, quota esaurita,
/// modello inesistente) si passa automaticamente al successivo.
public enum ModelChain {

    /// Valore speciale del campo "Modello": usa la cascata consigliata del provider.
    public static let autoKeyword = "auto"

    /// Converte il campo "Modello" in un elenco ordinato di modelli da provare.
    /// - `auto` (o campo vuoto): cascata consigliata del provider;
    /// - `modello-a, modello-b`: cascata personalizzata, nell'ordine scritto;
    /// - `modello`: un solo modello.
    public static func resolve(provider: LLMProviderKind, modelField: String, preferSpeed: Bool = false) -> [String] {
        let field = modelField.trimmingCharacters(in: .whitespacesAndNewlines)
        if field.isEmpty || field.lowercased() == autoKeyword {
            return preferSpeed ? provider.fastModelChain : provider.autoModelChain
        }
        var seen = Set<String>()
        var models = field
            .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ">" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        // Gemini gratuito e' spesso sovraccarico: un modello scelto a mano resta il primo,
        // ma ha comunque la cascata automatica come riserva.
        if provider == .gemini && models.count == 1 {
            models += provider.autoModelChain.filter { !seen.contains($0) }
        }
        return models
    }
}

extension LLMProviderKind {
    /// Cascata "velocita'": prima i modelli piu' rapidi, poi quelli piu' capaci.
    public var fastModelChain: [String] {
        switch self {
        case .gemini:
            return [
                "gemini-3.5-flash-lite",
                "gemini-3.1-flash-lite",
                "gemini-3.8-flash",
                "gemini-3.6-flash",
                "gemini-flash-lite-latest"
            ]
        case .anthropic:
            return ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"]
        default:
            return autoModelChain
        }
    }

    /// Cascata usata con il modello `auto`: dal piu' capace al piu' disponibile.
    public var autoModelChain: [String] {
        switch self {
        case .gemini:
            return [
                "gemini-3.8-flash",
                "gemini-3.6-flash",
                "gemini-3.5-flash",
                "gemini-3.5-flash-lite",
                "gemini-3.1-flash-lite",
                "gemini-flash-lite-latest"
            ]
        case .anthropic:
            return ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
        default:
            return suggestedModels.filter { $0 != ModelChain.autoKeyword }
        }
    }
}

/// Ricorda per quanto tempo evitare un modello che ha appena fallito,
/// cosi' le domande successive non perdono tempo a riprovarlo subito.
public final class ModelCooldown: @unchecked Sendable {

    public static let shared = ModelCooldown()

    private let lock = NSLock()
    private var until: [String: Date] = [:]

    public init() {}

    public func penalize(_ model: String, for seconds: TimeInterval, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        until[model] = now.addingTimeInterval(seconds)
    }

    public func clear(_ model: String) {
        lock.lock(); defer { lock.unlock() }
        until[model] = nil
    }

    /// Modelli disponibili per primi (nell'ordine dato), poi quelli in pausa
    /// ordinati per scadenza: restano comunque come ultima risorsa.
    public func order(_ models: [String], now: Date = Date()) -> [String] {
        lock.lock(); defer { lock.unlock() }
        let available = models.filter { (until[$0] ?? .distantPast) <= now }
        let cooling = models.filter { (until[$0] ?? .distantPast) > now }
            .sorted { (until[$0] ?? now) < (until[$1] ?? now) }
        return available + cooling
    }
}

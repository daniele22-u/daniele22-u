import Foundation

/// Riduce le duplicazioni dovute alla cattura audio.
///
/// Se l'utente non usa le cuffie, il microfono capta anche la voce
/// dell'intervistatore dagli altoparlanti: lo stesso testo compare quindi
/// sia nel canale "sistema" sia nel canale "microfono". Questo filtro scarta
/// i segmenti del microfono che sono quasi interamente contenuti nel testo
/// recente dell'audio di sistema.
public final class EchoDeduplicator {

    public var window: TimeInterval
    public var containmentThreshold: Double
    public var minimumTokens: Int

    private var recentSystem: [(text: String, at: Date)] = []

    public init(window: TimeInterval = 12, containmentThreshold: Double = 0.7, minimumTokens: Int = 3) {
        self.window = window
        self.containmentThreshold = containmentThreshold
        self.minimumTokens = minimumTokens
    }

    /// Registra testo (anche parziale) proveniente dall'audio di sistema.
    public func recordSystem(_ text: String, at now: Date) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        recentSystem.append((t, now))
        prune(now: now)
    }

    /// true se il testo del microfono e' con buona probabilita' un'eco dell'audio di sistema.
    public func isEcho(micText: String, at now: Date) -> Bool {
        prune(now: now)
        let tokens = TextUtilities.tokens(micText)
        guard tokens.count >= minimumTokens, !recentSystem.isEmpty else { return false }
        let reference = recentSystem.map { $0.text }.joined(separator: " ")
        return TextUtilities.containment(of: micText, in: reference) >= containmentThreshold
    }

    public func reset() {
        recentSystem.removeAll()
    }

    private func prune(now: Date) {
        recentSystem.removeAll { now.timeIntervalSince($0.at) > window }
        if recentSystem.count > 200 { recentSystem.removeFirst(recentSystem.count - 200) }
    }
}

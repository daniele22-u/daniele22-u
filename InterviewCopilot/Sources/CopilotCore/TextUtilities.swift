import Foundation

/// Utility testuali condivise (normalizzazione, tokenizzazione, lingua).
public enum TextUtilities {

    /// Normalizza: minuscolo, senza accenti, solo lettere/cifre/spazi.
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var out = String.UnicodeScalarView()
        var lastWasSpace = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }

    public static func tokens(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    // MARK: Lingua

    private static let italianMarkers: Set<String> = [
        "il", "lo", "la", "gli", "le", "di", "che", "non", "per", "con", "una", "uno", "sono",
        "come", "perche", "cosa", "quale", "quali", "questo", "questa", "hai", "puoi", "mi",
        "ti", "del", "della", "nel", "nella", "anche", "piu", "molto", "tuo", "tua", "ci",
        "allora", "quindi", "parlami", "raccontami", "spiegami", "dove", "quando", "abbiamo",
        "essere", "fatto", "lavoro", "esperienza", "grazie", "bene", "sei", "ha", "ho", "e"
    ]

    private static let englishMarkers: Set<String> = [
        "the", "and", "is", "are", "you", "your", "what", "why", "how", "when", "where", "which",
        "who", "can", "could", "would", "do", "did", "have", "has", "of", "to", "in", "on",
        "with", "for", "that", "this", "about", "tell", "me", "walk", "through", "describe",
        "explain", "it", "was", "were", "be", "an", "we", "our", "so", "thank", "thanks"
    ]

    /// Rileva italiano/inglese con un conteggio di parole funzionali.
    /// Ritorna `.unknown` se il testo e' troppo corto o ambiguo.
    public static func detectLanguage(_ text: String) -> SpokenLanguage {
        let toks = tokens(text)
        guard !toks.isEmpty else { return .unknown }
        var it = 0, en = 0
        for t in toks {
            if italianMarkers.contains(t) { it += 1 }
            if englishMarkers.contains(t) { en += 1 }
        }
        if it == en { return .unknown }
        let total = max(it + en, 1)
        if it > en, Double(it) / Double(total) >= 0.6 { return .italian }
        if en > it, Double(en) / Double(total) >= 0.6 { return .english }
        return .unknown
    }

    // MARK: Similarita'

    /// Frazione dei token di `a` contenuti in `b` (0...1).
    public static func containment(of a: String, in b: String) -> Double {
        let ta = tokens(a)
        guard !ta.isEmpty else { return 0 }
        let tb = Set(tokens(b))
        let hits = ta.filter { tb.contains($0) }.count
        return Double(hits) / Double(ta.count)
    }

    /// Tronca un testo a `maxChars` caratteri cercando di non spezzare le parole.
    public static func truncate(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars, maxChars > 1 else { return text }
        let idx = text.index(text.startIndex, offsetBy: maxChars)
        var cut = String(text[..<idx])
        if let lastSpace = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: lastSpace) > maxChars / 2 {
            cut = String(cut[..<lastSpace])
        }
        return cut + "…"
    }
}

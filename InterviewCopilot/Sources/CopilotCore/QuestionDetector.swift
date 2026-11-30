import Foundation

/// Risultato della valutazione euristica di una battuta dell'intervistatore.
public struct QuestionAssessment: Equatable, Sendable {
    /// Punteggio 0...1: probabilita' (euristica) che la battuta richieda una risposta.
    public var score: Double
    /// La battuta sembra un approfondimento della domanda precedente.
    public var looksLikeFollowUp: Bool
    /// Categoria suggerita localmente (il modello puo' correggerla).
    public var hintedCategory: QuestionCategory?
    /// Motivi del punteggio (debug/UI).
    public var reasons: [String]

    public init(score: Double, looksLikeFollowUp: Bool, hintedCategory: QuestionCategory?, reasons: [String]) {
        self.score = score
        self.looksLikeFollowUp = looksLikeFollowUp
        self.hintedCategory = hintedCategory
        self.reasons = reasons
    }
}

/// Rilevatore locale e istantaneo di domande (italiano e inglese).
///
/// Serve a decidere *quando* interpellare il modello: non chiama la rete
/// e non genera risposte. La classificazione finale (domanda tecnica,
/// comportamentale, commento...) viene confermata dal modello nella stessa
/// richiesta che genera la risposta, per non aggiungere latenza.
public struct QuestionDetector: Sendable {

    public init() {}

    // Parole interrogative a inizio frase.
    static let interrogativeStarts: [String] = [
        // Italiano
        "chi", "cosa", "che cosa", "che", "come", "come mai", "quando", "dove", "perche", "quale", "quali",
        "quanto", "quanti", "quante", "puoi", "potresti", "riesci", "sapresti", "hai", "avete", "sei",
        "saresti", "ti", "mi", "ci", "c e", "e vero", "vorresti", "preferisci", "in che modo", "in che senso",
        "per quale motivo", "secondo te", "qual e", "su cosa", "con quale", "con quali", "di cosa",
        // Inglese
        "what", "whats", "why", "how", "when", "where", "which", "who", "whom", "whose", "can", "could",
        "would", "will", "do", "does", "did", "have", "has", "had", "are", "is", "were", "was", "should",
        "shall", "may", "might", "tell", "walk", "describe", "explain", "give", "share", "talk"
    ]

    // Richieste formulate all'imperativo o in forma indiretta.
    static let requestPhrases: [String] = [
        // Italiano
        "parlami", "raccontami", "spiegami", "descrivimi", "dimmi", "illustrami", "fammi un esempio",
        "fammi capire", "mi racconti", "mi spieghi", "mi parli", "mi descrivi", "mi dici", "mi fai un esempio",
        "puoi spiegare", "puoi raccontare", "puoi descrivere", "puoi approfondire", "vorrei capire",
        "vorrei sapere", "mi piacerebbe sapere", "mi piacerebbe capire", "sono curioso di sapere",
        "come gestiresti", "cosa faresti", "come affronteresti", "presentati", "ci parli",
        // Inglese
        "tell me", "walk me through", "can you explain", "could you explain", "can you describe",
        "could you describe", "give me an example", "talk me through", "i d like to know",
        "i would like to know", "i m curious", "i am curious", "help me understand", "how would you",
        "what would you", "introduce yourself", "take me through", "elaborate on", "can you elaborate"
    ]

    // Indizi di approfondimento (anafore, richieste di dettaglio).
    static let followUpMarkers: [String] = [
        "perche proprio", "come mai proprio", "in che senso", "cioe", "ad esempio", "per esempio",
        "puoi approfondire", "approfondisci", "piu nel dettaglio", "nel dettaglio", "e poi", "e invece",
        "questo", "questa", "quello", "quella", "quel", "cio", "li", "lo hai", "la hai", "rispetto a",
        "why that", "why this", "what do you mean", "for example", "for instance", "can you elaborate",
        "elaborate", "more detail", "in more detail", "proprio", "hai scelto", "why did you choose", "why did you pick", "why did you use", "go deeper", "dig deeper", "that approach", "this approach",
        "and then", "what about", "how so", "such as", "you mentioned", "hai detto", "hai menzionato", "hai citato"
    ]

    static let technicalMarkers: [String] = [
        "algoritmo", "architettura", "modello", "rete", "neural", "network", "deep learning", "machine learning",
        "pytorch", "python", "matlab", "sql", "c++", "eeg", "segnale", "signal", "filtro", "filter", "fourier",
        "convoluzion", "convolution", "graph", "grafo", "ipergraf", "hypergraph", "attention", "transformer",
        "overfitting", "regolarizzazion", "regularization", "loss", "gradient", "gradiente", "ottimizzator",
        "optimizer", "dataset", "feature", "metric", "metrica", "accuracy", "accuratezza", "cross validation",
        "validazione", "complessita", "complexity", "implement", "codice", "code", "database", "riemann",
        "connettivita", "connectivity", "plv", "wpli", "domain adversarial", "spettr", "spectr", "preprocessing",
        "funziona", "works", "differenza tra", "difference between", "segmentation", "segmentazione"
    ]

    static let behavioralMarkers: [String] = [
        "una volta in cui", "una situazione", "un momento in cui", "un esempio di", "conflitto", "difficolta",
        "sfida", "fallimento", "errore", "team", "squadra", "collega", "lavoro di gruppo", "pressione",
        "scadenza", "punto di forza", "punti di forza", "punto debole", "punti deboli", "motivazione",
        "perche vuoi", "perche dovremmo", "dove ti vedi", "obiettivi", "leadership",
        "a time when", "a situation", "tell me about a time", "conflict", "challenge", "failure", "mistake",
        "teammate", "colleague", "deadline", "pressure", "strength", "strengths", "weakness", "weaknesses",
        "motivat", "why do you want", "why should we", "where do you see yourself", "goals", "proud of"
    ]

    static let smallTalkMarkers: [String] = [
        "buongiorno", "buonasera", "ciao", "come stai", "come va", "mi senti", "ci senti", "mi vedi",
        "un attimo", "aspetta", "condivido lo schermo", "grazie", "perfetto", "ok", "va bene",
        "good morning", "hello", "hi", "how are you", "can you hear me", "can you see", "one second",
        "let me share", "thank you", "thanks", "great", "perfect", "sounds good"
    ]

    /// Valuta il testo accumulato del turno dell'intervistatore.
    /// - Parameters:
    ///   - text: testo del turno (puo' contenere piu' frasi).
    ///   - hasPreviousAnswer: esiste gia' una risposta nella sessione (abilita i follow-up brevi).
    public func assess(_ text: String, hasPreviousAnswer: Bool) -> QuestionAssessment {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            return QuestionAssessment(score: 0, looksLikeFollowUp: false, hintedCategory: nil, reasons: ["vuoto"])
        }

        // Valutiamo soprattutto l'ultima frase: la domanda arriva spesso dopo un commento.
        let sentences = Self.splitSentences(raw)
        let last = sentences.last ?? raw
        let lastNorm = TextUtilities.normalize(last)
        let allNorm = TextUtilities.normalize(raw)
        let words = TextUtilities.wordCount(raw)
        let lastWords = TextUtilities.wordCount(last)

        var score = 0.0
        var reasons: [String] = []

        let endsWithQuestionMark = last.trimmingCharacters(in: .whitespaces).hasSuffix("?")
        let anyQuestionMark = raw.contains("?")
        if endsWithQuestionMark {
            score += 0.6; reasons.append("termina con ?")
        } else if anyQuestionMark {
            score += 0.35; reasons.append("contiene ?")
        }

        if Self.startsWithAny(lastNorm, Self.interrogativeStarts) {
            score += 0.3; reasons.append("inizia con parola interrogativa")
        } else if sentences.dropLast().contains(where: { Self.startsWithAny(TextUtilities.normalize($0), Self.interrogativeStarts) && $0.contains("?") }) {
            score += 0.2; reasons.append("frase interrogativa nel turno")
        }

        if Self.containsAny(allNorm, Self.requestPhrases) {
            score += 0.5; reasons.append("richiesta esplicita")
        }

        let followUp = hasPreviousAnswer && Self.containsAny(allNorm, Self.followUpMarkers)

        // Battute molto brevi: valide solo come approfondimento ("Perché?", "Why?").
        if lastWords <= 2 && words <= 3 {
            let shortFollowUps = ["perche", "come mai", "why", "how", "cioe", "in che senso", "ad esempio", "for example", "e quindi", "such as", "really", "davvero"]
            if hasPreviousAnswer && endsWithQuestionMark && Self.containsAny(lastNorm, shortFollowUps) && !Self.isSmallTalk(allNorm) {
                score = max(score, 0.7); reasons.append("follow-up breve")
            } else {
                score *= 0.3; reasons.append("troppo breve")
            }
        }

        // Saluti e frasi di servizio non sono domande da colloquio.
        if Self.isSmallTalk(allNorm) && words <= 8 && !Self.containsAny(allNorm, Self.requestPhrases) {
            score *= 0.3; reasons.append("conversazione informale")
        }

        score = min(score, 1.0)

        var category: QuestionCategory?
        if followUp && words <= 25 {
            category = .followUp
        } else if Self.containsAny(allNorm, Self.behavioralMarkers) {
            category = .behavioral
        } else if Self.containsAny(allNorm, Self.technicalMarkers) {
            category = .technical
        } else if score >= 0.5 {
            category = .direct
        } else if Self.isSmallTalk(allNorm) {
            category = .smallTalk
        }

        return QuestionAssessment(score: score, looksLikeFollowUp: followUp, hintedCategory: category, reasons: reasons)
    }

    // MARK: Helpers

    static func splitSentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if ch == "." || ch == "?" || ch == "!" {
                let s = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { result.append(s) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { result.append(rest) }
        return result
    }

    static func startsWithAny(_ normalized: String, _ prefixes: [String]) -> Bool {
        let padded = normalized + " "
        return prefixes.contains { padded.hasPrefix($0 + " ") }
    }

    /// Cerca le frasi come parole intere (o prefissi di parola se la frase termina senza spazio
    /// in una radice, es. "motivat").
    static func containsAny(_ normalized: String, _ phrases: [String]) -> Bool {
        let padded = " " + normalized + " "
        return phrases.contains { phrase in
            let p = TextUtilities.normalize(phrase)
            guard !p.isEmpty else { return false }
            return padded.contains(" " + p + " ") || (p.count >= 5 && padded.contains(" " + p))
        }
    }

    static func isSmallTalk(_ normalized: String) -> Bool {
        containsAny(normalized, smallTalkMarkers)
    }
}

import Foundation

/// Richiesta pronta per un provider LLM: prompt di sistema stabile (cacheabile)
/// e messaggio utente con le parti variabili.
public struct AnswerPrompt: Equatable, Sendable {
    public var system: String
    public var messages: [ChatMessage]
    public var maxOutputTokens: Int

    public init(system: String, messages: [ChatMessage], maxOutputTokens: Int) {
        self.system = system
        self.messages = messages
        self.maxOutputTokens = maxOutputTokens
    }
}

/// Parametri della singola generazione.
public struct AnswerRequest: Sendable {
    public var question: String
    public var language: SpokenLanguage
    public var trigger: TriggerReason
    public var hintedCategory: QuestionCategory?
    public var looksLikeFollowUp: Bool
    public var length: AnswerLength
    public var style: AnswerStyle
    /// Lingua preferita impostata dall'utente quando quella della domanda e' incerta.
    public var fallbackLanguage: SpokenLanguage

    public init(question: String, language: SpokenLanguage, trigger: TriggerReason, hintedCategory: QuestionCategory?, looksLikeFollowUp: Bool, length: AnswerLength, style: AnswerStyle, fallbackLanguage: SpokenLanguage) {
        self.question = question
        self.language = language
        self.trigger = trigger
        self.hintedCategory = hintedCategory
        self.looksLikeFollowUp = looksLikeFollowUp
        self.length = length
        self.style = style
        self.fallbackLanguage = fallbackLanguage
    }
}

/// Budget di contesto (in caratteri) per contenere latenza e costi.
public struct ContextBudget: Equatable, Sendable {
    public var profileChars: Int
    public var documentsChars: Int
    public var transcriptChars: Int
    public var historyEntries: Int
    public var historyAnswerChars: Int

    public init(profileChars: Int = 8_000, documentsChars: Int = 14_000, transcriptChars: Int = 3_000, historyEntries: Int = 5, historyAnswerChars: Int = 350) {
        self.profileChars = profileChars
        self.documentsChars = documentsChars
        self.transcriptChars = transcriptChars
        self.historyEntries = historyEntries
        self.historyAnswerChars = historyAnswerChars
    }
}

/// Costruisce i prompt per la generazione delle risposte.
public struct PromptBuilder {

    public var budget: ContextBudget

    public init(budget: ContextBudget = ContextBudget()) {
        self.budget = budget
    }

    // MARK: System prompt (stabile per tutta la sessione => prompt caching)

    public func systemPrompt(knowledgeBase kb: KnowledgeBase) -> String {
        var parts: [String] = []
        parts.append(Self.instructions)

        parts.append("## PROFILO DEL CANDIDATO (unica fonte di verità sulla sua biografia)")
        if !kb.candidateName.trimmed.isEmpty {
            parts.append("Nome: \(kb.candidateName.trimmed)")
        }
        let sections = kb.sections.filter { $0.enabled && !$0.content.trimmed.isEmpty }
        if sections.isEmpty {
            parts.append("(Il profilo è vuoto: non dichiarare esperienze specifiche.)")
        } else {
            var profile = ""
            for s in sections {
                profile += "### \(s.title.trimmed)\n\(s.content.trimmed)\n\n"
            }
            parts.append(TextUtilities.truncate(profile.trimmed, maxChars: budget.profileChars))
        }

        if !kb.job.isEmpty {
            var job = "## POSIZIONE E AZIENDA"
            if !kb.job.company.trimmed.isEmpty { job += "\nAzienda: \(kb.job.company.trimmed)" }
            if !kb.job.role.trimmed.isEmpty { job += "\nRuolo: \(kb.job.role.trimmed)" }
            if !kb.job.notes.trimmed.isEmpty { job += "\nNote: \(kb.job.notes.trimmed)" }
            parts.append(job)
        }

        let docs = kb.documents.filter { $0.enabled && !$0.text.trimmed.isEmpty }
            .sorted { $0.kind.priority < $1.kind.priority }
        if !docs.isEmpty {
            parts.append("## DOCUMENTI FORNITI DAL CANDIDATO")
            // Il budget viene diviso tra i documenti, dando di piu' a quelli prioritari.
            var remaining = budget.documentsChars
            for (index, doc) in docs.enumerated() {
                guard remaining > 200 else { break }
                let share = max(remaining / max(docs.count - index, 1), 1_500)
                let text = TextUtilities.truncate(doc.text.trimmed, maxChars: min(share, remaining))
                remaining -= text.count
                parts.append("### [\(doc.kind.displayName)] \(doc.name)\n\(text)")
            }
        }

        return parts.joined(separator: "\n\n")
    }

    static let instructions = """
    Sei il copilota di un candidato durante un colloquio di lavoro online in tempo reale. \
    Ricevi la trascrizione automatica (può contenere errori di riconoscimento) e l'ultima battuta dell'intervistatore. \
    Devi scrivere ciò che il candidato può dire ad alta voce, subito.

    ## COME RISPONDERE
    1. Scrivi sempre in prima persona, come se parlasse il candidato.
    2. Linguaggio naturale, professionale e spontaneo, da parlato: frasi brevi, niente elenchi puntati, niente titoli, niente formule da chatbot ("Ottima domanda", "Certamente", "Come modello linguistico").
    3. Rispetta la lunghezza indicata nella richiesta.
    4. Domande tecniche: precise e scientificamente corrette; spiega il concetto in modo chiaro e collegalo, se pertinente, a ciò che il candidato ha fatto davvero.
    5. Domande comportamentali: usa esempi concreti tratti SOLO dal profilo e dai documenti (struttura implicita situazione, azione, risultato).
    6. NON inventare MAI esperienze, aziende, numeri, risultati, metriche, ruoli, competenze o date che non compaiono nel profilo o nei documenti. Se servono e mancano, resta generico e onesto (es. "Non ho ancora avuto modo di farlo in ambito aziendale, ma nel mio progetto di tesi...").
    7. Se la domanda riguarda qualcosa che il profilo non copre, proponi una risposta prudente e onesta e segnala GROUNDED=no.
    8. Mantieni il filo del colloquio: se la battuta è un approfondimento della risposta precedente, rispondi in continuità e non ripetere ciò che è già stato detto.
    9. Rispondi nella stessa lingua della domanda (italiano o inglese).
    10. Evidenzia in **grassetto** 2-4 parole chiave importanti da non dimenticare.
    11. La trascrizione può essere imprecisa: interpreta i termini tecnici storpiati nel modo più plausibile (es. "iper grafi" = hypergraph).

    ## CLASSIFICAZIONE (OBBLIGATORIA)
    Prima classifica l'ultima battuta dell'intervistatore:
    - direct: domanda diretta generica (percorso, motivazioni, disponibilità...)
    - technical: domanda tecnica
    - behavioral: domanda comportamentale/situazionale
    - followup: richiesta di approfondimento di quanto già detto
    - comment: commento o spiegazione dell'intervistatore che non richiede risposta
    - smalltalk: conversazione informale, saluti, problemi tecnici della call
    - incomplete: domanda interrotta o troppo vaga per rispondere senza inventare

    ## FORMATO DI USCITA (OBBLIGATORIO)
    La prima riga deve essere esattamente un'intestazione nel formato:
    [[TYPE=<categoria>; GROUNDED=<yes|partial|no>]]
    Poi, dalla seconda riga, solo il testo da pronunciare.
    Se la categoria è comment, smalltalk o incomplete scrivi SOLO:
    [[TYPE=<categoria>; SKIP]]
    e nient'altro. Non generare risposte per battute che non sono domande.
    """

    // MARK: Messaggio utente (parte variabile)

    public func userMessage(
        request: AnswerRequest,
        transcript: [TranscriptSegment],
        history: [QAEntry]
    ) -> String {
        var out: [String] = []

        // 1. Domande e risposte precedenti (memoria sintetica della sessione).
        let answered = history.filter { $0.status == .completed && !$0.answer.trimmed.isEmpty }
        if !answered.isEmpty {
            var lines: [String] = []
            let recent = answered.suffix(budget.historyEntries)
            let older = answered.dropLast(recent.count)
            if !older.isEmpty {
                lines.append("Argomenti già trattati in precedenza: " + older.map { TextUtilities.truncate($0.question, maxChars: 90) }.joined(separator: " | "))
            }
            for entry in recent {
                lines.append("D: \(TextUtilities.truncate(entry.question, maxChars: 300))\nR suggerita: \(TextUtilities.truncate(Self.stripMarkdown(entry.answer), maxChars: budget.historyAnswerChars))")
            }
            out.append("## DOMANDE E RISPOSTE PRECEDENTI\n" + lines.joined(separator: "\n"))
        }

        // 2. Ultime battute della conversazione (finestra limitata, dalle piu' recenti).
        let finals = transcript.filter { $0.isFinal && !$0.text.trimmed.isEmpty }
        var window: [String] = []
        var used = 0
        for seg in finals.reversed() {
            let line = "\(seg.speaker == .interviewer ? "INTERVISTATORE" : "CANDIDATO"): \(seg.text.trimmed)"
            if used + line.count > budget.transcriptChars { break }
            window.append(line)
            used += line.count
        }
        if !window.isEmpty {
            out.append("## ULTIME BATTUTE (trascrizione automatica)\n" + window.reversed().joined(separator: "\n"))
        }

        // 3. Battuta da gestire.
        out.append("## ULTIMA BATTUTA DELL'INTERVISTATORE\n\"\(request.question.trimmed)\"")

        // 4. Istruzioni specifiche per questa richiesta.
        var notes: [String] = []
        let lang = request.language == .unknown ? request.fallbackLanguage : request.language
        switch lang {
        case .english: notes.append("Lingua della risposta: inglese.")
        case .italian: notes.append("Lingua della risposta: italiano.")
        case .unknown: notes.append("Lingua della risposta: la stessa della domanda.")
        }
        var range = request.length.wordRange
        switch request.style {
        case .standard: break
        case .shorter:
            range = max(20, range.lowerBound / 2)...max(35, range.upperBound / 2)
            notes.append("L'utente ha chiesto una versione PIÙ BREVE e diretta della risposta.")
        case .moreTechnical:
            notes.append("L'utente ha chiesto una versione PIÙ TECNICA: termini precisi, meccanismi, scelte progettuali e trade-off, senza inventare dati.")
        }
        notes.append("Lunghezza: circa \(range.lowerBound)-\(range.upperBound) parole.")
        if request.looksLikeFollowUp {
            notes.append("Probabile approfondimento della risposta precedente: mantieni la continuità.")
        }
        if let hint = request.hintedCategory {
            notes.append("Classificazione preliminare locale (può essere sbagliata): \(hint.rawValue).")
        }
        switch request.trigger {
        case .ambiguous:
            notes.append("Non è certo che sia una domanda: se è un commento o è incompleta, usa SKIP.")
        case .contextUpdate:
            notes.append("L'intervistatore ha aggiunto contesto alla stessa domanda: produci una risposta aggiornata e completa.")
        case .manual:
            notes.append("Il candidato ha chiesto esplicitamente una risposta: non usare SKIP salvo battute del tutto prive di contenuto.")
        case .regenerate:
            notes.append("Formula una risposta alternativa rispetto a quella già suggerita.")
        case .confident:
            break
        }
        out.append("## ISTRUZIONI PER QUESTA RISPOSTA\n" + notes.joined(separator: "\n"))

        return out.joined(separator: "\n\n")
    }

    public func makePrompt(
        knowledgeBase: KnowledgeBase,
        request: AnswerRequest,
        transcript: [TranscriptSegment],
        history: [QAEntry]
    ) -> AnswerPrompt {
        let range = request.length.wordRange
        // ~1.6 token per parola + margine per intestazione e lingue diverse.
        let maxTokens = max(300, Int(Double(range.upperBound) * 2.2) + 80)
        return AnswerPrompt(
            system: systemPrompt(knowledgeBase: knowledgeBase),
            messages: [ChatMessage(role: .user, content: userMessage(request: request, transcript: transcript, history: history))],
            maxOutputTokens: maxTokens
        )
    }

    static func stripMarkdown(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
    }
}

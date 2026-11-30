import Foundation

// MARK: - Conversazione

/// Chi sta parlando. La distinzione si basa sulla sorgente audio:
/// audio di sistema = intervistatore, microfono = utente.
public enum Speaker: String, Codable, Sendable, CaseIterable {
    case interviewer
    case user

    public var displayName: String {
        switch self {
        case .interviewer: return "Intervistatore"
        case .user: return "Tu"
        }
    }
}

/// Lingue supportate per trascrizione e risposta.
public enum SpokenLanguage: String, Codable, Sendable, CaseIterable {
    case italian = "it"
    case english = "en"
    case unknown = "und"

    public var displayName: String {
        switch self {
        case .italian: return "Italiano"
        case .english: return "English"
        case .unknown: return "?"
        }
    }

    public var shortCode: String {
        switch self {
        case .italian: return "IT"
        case .english: return "EN"
        case .unknown: return "--"
        }
    }

    /// Identificatore locale per i motori di riconoscimento vocale.
    public var localeIdentifier: String {
        switch self {
        case .italian: return "it-IT"
        case .english: return "en-US"
        case .unknown: return "it-IT"
        }
    }

    public init(code: String?) {
        guard let code = code?.lowercased() else { self = .unknown; return }
        if code.hasPrefix("it") { self = .italian }
        else if code.hasPrefix("en") { self = .english }
        else { self = .unknown }
    }
}

/// Un segmento di trascrizione. I segmenti non finali vengono aggiornati
/// progressivamente finche' il motore STT non li conferma.
public struct TranscriptSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var speaker: Speaker
    public var text: String
    public var isFinal: Bool
    public var confidence: Double?
    public var language: SpokenLanguage
    public let startedAt: Date
    public var updatedAt: Date
    /// true se il segmento fa parte di una domanda per cui e' stata generata una risposta.
    public var isQuestion: Bool

    public init(
        id: UUID = UUID(),
        speaker: Speaker,
        text: String,
        isFinal: Bool,
        confidence: Double? = nil,
        language: SpokenLanguage = .unknown,
        startedAt: Date = Date(),
        updatedAt: Date = Date(),
        isQuestion: Bool = false
    ) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.isFinal = isFinal
        self.confidence = confidence
        self.language = language
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.isQuestion = isQuestion
    }
}

// MARK: - Domande e risposte

/// Classificazione della battuta dell'intervistatore.
public enum QuestionCategory: String, Codable, Sendable, CaseIterable {
    case direct
    case technical
    case behavioral
    case followUp = "followup"
    case comment
    case smallTalk = "smalltalk"
    case incomplete

    /// Solo queste categorie producono una risposta suggerita.
    public var isAnswerable: Bool {
        switch self {
        case .direct, .technical, .behavioral, .followUp: return true
        case .comment, .smallTalk, .incomplete: return false
        }
    }

    public var displayName: String {
        switch self {
        case .direct: return "Domanda diretta"
        case .technical: return "Tecnica"
        case .behavioral: return "Comportamentale"
        case .followUp: return "Approfondimento"
        case .comment: return "Commento"
        case .smallTalk: return "Conversazione informale"
        case .incomplete: return "Incompleta"
        }
    }

    public init?(token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch t {
        case "direct", "diretta": self = .direct
        case "technical", "tecnica": self = .technical
        case "behavioral", "behavioural", "comportamentale": self = .behavioral
        case "followup", "follow-up", "follow_up", "approfondimento": self = .followUp
        case "comment", "commento": self = .comment
        case "smalltalk", "small_talk", "small-talk", "informale": self = .smallTalk
        case "incomplete", "incompleta": self = .incomplete
        default: return nil
        }
    }
}

/// Quanto la risposta si basa su informazioni presenti nel profilo.
public enum Grounding: String, Codable, Sendable {
    case grounded = "yes"
    case partial
    case ungrounded = "no"
    case unknown

    public init(token: String) {
        switch token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "yes", "si", "sì", "true": self = .grounded
        case "partial", "parziale": self = .partial
        case "no", "false": self = .ungrounded
        default: self = .unknown
        }
    }
}

/// Lunghezza preferita delle risposte.
public enum AnswerLength: String, Codable, Sendable, CaseIterable {
    case short
    case medium
    case long

    public var wordRange: ClosedRange<Int> {
        switch self {
        case .short: return 35...60
        case .medium: return 50...120
        case .long: return 110...180
        }
    }

    public var displayName: String {
        switch self {
        case .short: return "Breve (35-60 parole)"
        case .medium: return "Media (50-120 parole)"
        case .long: return "Estesa (110-180 parole)"
        }
    }
}

/// Variante richiesta dall'utente per una risposta (rigenera, piu' breve, piu' tecnica).
public enum AnswerStyle: String, Codable, Sendable {
    case standard
    case shorter
    case moreTechnical
}

/// Perche' e' partita la generazione: utile per mostrare all'utente quanto
/// e' affidabile il riconoscimento della domanda.
public enum TriggerReason: String, Codable, Sendable {
    /// Domanda riconosciuta con alta confidenza dall'euristica locale.
    case confident
    /// Battuta ambigua: il modello decide se e' una domanda (puo' scartarla).
    case ambiguous
    /// L'intervistatore ha aggiunto contesto alla stessa domanda: risposta aggiornata.
    case contextUpdate
    /// L'utente ha premuto "Rispondi ora".
    case manual
    /// Rigenerazione richiesta dall'utente.
    case regenerate
}

public enum AnswerStatus: String, Codable, Sendable {
    case generating
    case completed
    case skipped
    case failed
    case cancelled
}

/// Una coppia domanda/risposta della sessione.
public struct QAEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var question: String
    public var category: QuestionCategory?
    public var grounding: Grounding
    public var answer: String
    public var language: SpokenLanguage
    public var trigger: TriggerReason
    public var style: AnswerStyle
    public var status: AnswerStatus
    public var errorMessage: String?
    public let createdAt: Date
    /// Secondi dalla fine della domanda al primo token visibile.
    public var firstTokenLatency: Double?
    /// Secondi dalla fine della domanda alla risposta completa.
    public var totalLatency: Double?
    public var providerDescription: String

    public init(
        id: UUID = UUID(),
        question: String,
        category: QuestionCategory? = nil,
        grounding: Grounding = .unknown,
        answer: String = "",
        language: SpokenLanguage,
        trigger: TriggerReason,
        style: AnswerStyle = .standard,
        status: AnswerStatus = .generating,
        errorMessage: String? = nil,
        createdAt: Date = Date(),
        firstTokenLatency: Double? = nil,
        totalLatency: Double? = nil,
        providerDescription: String = ""
    ) {
        self.id = id
        self.question = question
        self.category = category
        self.grounding = grounding
        self.answer = answer
        self.language = language
        self.trigger = trigger
        self.style = style
        self.status = status
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.firstTokenLatency = firstTokenLatency
        self.totalLatency = totalLatency
        self.providerDescription = providerDescription
    }
}

// MARK: - Messaggi LLM

public struct ChatMessage: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    public var role: Role
    public var content: String

    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

import Foundation

/// Azione decisa dal motore dei turni.
public enum TurnAction: Equatable, Sendable {
    case none
    /// Genera (o rigenera) una risposta per il testo indicato.
    case generate(question: String, reason: TriggerReason, assessment: QuestionAssessment)
}

/// Parametri temporali del rilevamento di fine turno.
public struct TurnEngineConfig: Equatable, Sendable {
    /// Silenzio dopo cui una domanda chiara viene considerata conclusa.
    public var confidentSilence: TimeInterval
    /// Silenzio ridotto quando la domanda e' inequivocabile (termina con "?" e punteggio alto).
    public var clearQuestionSilence: TimeInterval
    /// Silenzio dopo cui una battuta ambigua viene sottoposta al modello.
    public var ambiguousSilence: TimeInterval
    /// Soglia di punteggio per una domanda "chiara".
    public var confidentThreshold: Double
    /// Soglia minima per sottoporre al modello una battuta ambigua.
    public var ambiguousThreshold: Double
    /// Parole minime per considerare una battuta ambigua (sotto: si attende altro contesto).
    public var minimumWordsForAmbiguous: Int
    /// Parole dell'utente che chiudono il turno dell'intervistatore.
    public var userWordsToCloseTurn: Int

    public init(
        confidentSilence: TimeInterval = 0.9,
        clearQuestionSilence: TimeInterval = 0.55,
        ambiguousSilence: TimeInterval = 2.0,
        confidentThreshold: Double = 0.55,
        ambiguousThreshold: Double = 0.25,
        minimumWordsForAmbiguous: Int = 6,
        userWordsToCloseTurn: Int = 4
    ) {
        self.confidentSilence = confidentSilence
        self.clearQuestionSilence = min(clearQuestionSilence, confidentSilence)
        self.ambiguousSilence = ambiguousSilence
        self.confidentThreshold = confidentThreshold
        self.ambiguousThreshold = ambiguousThreshold
        self.minimumWordsForAmbiguous = minimumWordsForAmbiguous
        self.userWordsToCloseTurn = userWordsToCloseTurn
    }
}

/// Segue il turno corrente dell'intervistatore e decide quando generare una risposta.
///
/// E' deterministico e guidato dal tempo passato come parametro (`now`), quindi
/// e' completamente testabile. L'app chiama `tick(now:)` ogni ~150 ms.
///
/// Regole principali:
/// - non genera per ogni frase: attende una pausa (fine turno);
/// - domanda chiara + pausa breve => genera subito;
/// - battuta ambigua + pausa lunga => chiede al modello, che puo' rispondere SKIP;
/// - battuta troppo corta/vaga => attende altro contesto, non genera;
/// - se l'intervistatore prosegue la stessa domanda dopo il trigger, aggiorna la risposta;
/// - quando l'utente inizia a parlare, il turno si chiude.
public final class TurnEngine {

    public var config: TurnEngineConfig
    private let detector = QuestionDetector()

    /// Segmenti finali del turno corrente.
    private var finalParts: [String] = []
    /// Testo parziale (non ancora confermato) dell'ultimo segmento.
    private var partialText: String = ""
    private var lastInterviewerActivity: Date?
    /// Testo per cui e' gia' stata avviata una generazione nel turno corrente.
    private var triggeredText: String?
    /// Testo gia' sottoposto al modello come ambiguo (per non ripetere).
    private var ambiguousSubmittedText: String?
    private var userWordsSinceTurn = 0
    public private(set) var hasPreviousAnswer = false

    public init(config: TurnEngineConfig = TurnEngineConfig()) {
        self.config = config
    }

    /// Testo corrente del turno dell'intervistatore (finali + parziale).
    public var currentTurnText: String {
        (finalParts + (partialText.isEmpty ? [] : [partialText])).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Input

    /// Nuovo testo dall'intervistatore. `isFinal` indica un segmento confermato.
    public func interviewerUpdate(text: String, isFinal: Bool, at now: Date) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        // Se l'utente ha gia' parlato dopo l'ultima battuta, questo e' un nuovo turno.
        if userWordsSinceTurn >= config.userWordsToCloseTurn {
            resetTurn()
        }

        let before = currentTurnText
        if isFinal {
            finalParts.append(clean)
            partialText = ""
        } else {
            partialText = clean
        }
        // Alcuni motori ripetono risultati intermedi identici: il "silenzio" si azzera
        // solo se il testo cambia davvero (o se arriva un segmento finale).
        if isFinal || currentTurnText != before || lastInterviewerActivity == nil {
            lastInterviewerActivity = now
        }
        userWordsSinceTurn = 0
    }

    /// Nuovo testo dall'utente (microfono).
    public func userUpdate(text: String, isFinal: Bool, at now: Date) {
        let words = TextUtilities.wordCount(text)
        if isFinal {
            userWordsSinceTurn += words
        } else {
            userWordsSinceTurn = max(userWordsSinceTurn, words)
        }
    }

    /// Segnala che una risposta e' stata completata (abilita i follow-up brevi).
    public func markAnswered() {
        hasPreviousAnswer = true
    }

    /// Azzera tutto (nuova sessione / "Clear conversation").
    public func reset() {
        resetTurn()
        hasPreviousAnswer = false
    }

    /// Forza la generazione sul testo corrente ("Rispondi ora").
    public func forceTrigger() -> TurnAction {
        let text = currentTurnText
        guard !text.isEmpty else { return .none }
        triggeredText = text
        let assessment = detector.assess(text, hasPreviousAnswer: hasPreviousAnswer)
        return .generate(question: text, reason: .manual, assessment: assessment)
    }

    // MARK: Clock

    public func tick(now: Date) -> TurnAction {
        guard let last = lastInterviewerActivity else { return .none }
        let text = currentTurnText
        guard !text.isEmpty else { return .none }

        // L'utente sta rispondendo: non generiamo su un turno vecchio.
        if userWordsSinceTurn >= config.userWordsToCloseTurn { return .none }

        let silence = now.timeIntervalSince(last)
        let assessment = detector.assess(text, hasPreviousAnswer: hasPreviousAnswer)

        if let triggered = triggeredText {
            // Gia' generato in questo turno: aggiorniamo solo se e' arrivato contesto nuovo
            // significativo e l'intervistatore ha fatto di nuovo una pausa.
            guard text != triggered, silence >= config.confidentSilence else { return .none }
            let addedWords = TextUtilities.wordCount(text) - TextUtilities.wordCount(triggered)
            guard addedWords >= 3 else { return .none }
            triggeredText = text
            return .generate(question: text, reason: .contextUpdate, assessment: assessment)
        }

        // Testo gia' valutato dal modello come "non da rispondere": attendiamo novita'.
        if ambiguousSubmittedText == text { return .none }

        // Domanda inequivocabile ("...?" con indizi forti): si parte prima.
        let endsWithQuestion = text.trimmingCharacters(in: .whitespaces).hasSuffix("?")
        let requiredSilence = (endsWithQuestion && assessment.score >= 0.8) ? config.clearQuestionSilence : config.confidentSilence
        if assessment.score >= config.confidentThreshold && silence >= requiredSilence {
            triggeredText = text
            return .generate(question: text, reason: .confident, assessment: assessment)
        }

        if assessment.score >= config.ambiguousThreshold,
           silence >= config.ambiguousSilence,
           TextUtilities.wordCount(text) >= config.minimumWordsForAmbiguous {
            ambiguousSubmittedText = text
            triggeredText = text
            return .generate(question: text, reason: .ambiguous, assessment: assessment)
        }

        return .none
    }

    /// Il modello ha classificato la battuta come non meritevole di risposta
    /// (commento, small talk, domanda incompleta): si torna in attesa di altro
    /// contesto mantenendo il testo del turno, cosi' se l'intervistatore completa
    /// la domanda verra' rivalutata nel suo insieme.
    public func modelSkipped(text: String) {
        if triggeredText == text {
            triggeredText = nil
            ambiguousSubmittedText = text
        }
    }

    private func resetTurn() {
        finalParts = []
        partialText = ""
        triggeredText = nil
        ambiguousSubmittedText = nil
        lastInterviewerActivity = nil
        userWordsSinceTurn = 0
    }
}

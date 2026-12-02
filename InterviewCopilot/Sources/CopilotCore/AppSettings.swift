import Foundation

/// Provider LLM supportati.
public enum LLMProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case anthropic
    case gemini
    case openAI
    case groq
    case openRouter
    case ollama
    case lmStudio
    case customOpenAICompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .anthropic: return "Anthropic (Claude)"
        case .gemini: return "Google Gemini"
        case .openAI: return "OpenAI"
        case .groq: return "Groq"
        case .openRouter: return "OpenRouter"
        case .ollama: return "Ollama (locale)"
        case .lmStudio: return "LM Studio (locale)"
        case .customOpenAICompatible: return "Endpoint compatibile OpenAI"
        }
    }

    /// I modelli locali non inviano dati a servizi esterni.
    public var isLocal: Bool {
        self == .ollama || self == .lmStudio
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .ollama, .lmStudio: return false
        case .customOpenAICompatible: return false // opzionale
        default: return true
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com/v1"
        // Endpoint compatibile OpenAI di Gemini (chiave da Google AI Studio).
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openAI: return "https://api.openai.com/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://localhost:11434/v1"
        case .lmStudio: return "http://localhost:1234/v1"
        case .customOpenAICompatible: return "http://localhost:8000/v1"
        }
    }

    /// Modelli suggeriti (modificabili liberamente nelle impostazioni).
    public var suggestedModels: [String] {
        switch self {
        case .anthropic: return ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
        case .gemini: return [ModelChain.autoKeyword, "gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite"]
        case .openAI: return ["gpt-4.1-mini", "gpt-4.1", "gpt-4o-mini"]
        case .groq: return ["llama-3.3-70b-versatile"]
        case .openRouter: return ["anthropic/claude-sonnet-5.5", "openai/gpt-4.1-mini"]
        case .ollama: return ["llama3.1:8b", "qwen2.5:14b", "mistral-nemo"]
        case .lmStudio: return ["local-model"]
        case .customOpenAICompatible: return ["model-name"]
        }
    }

    /// Chiave Keychain per l'API key di questo provider.
    public var keychainAccount: String { "llm.\(rawValue)" }
}

/// Motori di Speech-to-Text supportati.
public enum STTProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Apple Speech framework, riconoscimento on-device (nessun dato inviato).
    case appleOnDevice
    /// Deepgram streaming (cloud): rilevamento automatico della lingua.
    case deepgram

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleOnDevice: return "Apple Speech (on-device, locale)"
        case .deepgram: return "Deepgram Nova-3 (cloud, lingua automatica)"
        }
    }

    public var isLocal: Bool { self == .appleOnDevice }

    public var supportsAutomaticLanguage: Bool { self == .deepgram }

    public static let deepgramKeychainAccount = "stt.deepgram"
}

/// Livello di ragionamento per i modelli Anthropic (output_config.effort).
public enum ReasoningEffort: String, Codable, Sendable, CaseIterable {
    case low, medium, high
}

/// Politica di conservazione della cronologia.
public enum HistoryRetention: String, Codable, Sendable, CaseIterable {
    /// Nulla viene salvato su disco: tutto si cancella alla chiusura della sessione.
    case sessionOnly
    /// Le domande/risposte (non l'audio) vengono salvate in locale.
    case saveLocally

    public var displayName: String {
        switch self {
        case .sessionOnly: return "Solo durante la sessione (nessun salvataggio)"
        case .saveLocally: return "Salva domande e risposte in locale"
        }
    }
}

/// Impostazioni dell'applicazione. Le API key NON sono qui: stanno nel Keychain.
public struct AppSettings: Codable, Equatable, Sendable {
    // AI
    public var llmProvider: LLMProviderKind
    public var llmModel: String
    public var llmBaseURL: String
    public var temperature: Double
    public var reasoningEffort: ReasoningEffort
    public var answerLength: AnswerLength

    // Speech-to-Text
    public var sttProvider: STTProviderKind
    public var preferredLanguage: SpokenLanguage
    public var automaticLanguage: Bool
    public var transcribeMicrophone: Bool

    // Audio
    public var captureSystemAudio: Bool
    /// UID CoreAudio del dispositivo di input (nil = predefinito di sistema).
    public var inputDeviceUID: String?
    /// Cancellazione dell'eco del microfono tramite voice processing di macOS.
    public var echoCancellation: Bool

    // Rilevamento
    public var confidentSilence: Double
    public var ambiguousSilence: Double
    public var autoAnswer: Bool
    /// Modalita' prova: le domande dette al microfono vengono trattate come domande
    /// dell'intervistatore (per simulare un colloquio da soli).
    public var practiceMode: Bool
    /// Con il modello "auto" usa per primi i modelli piu' veloci.
    public var preferSpeed: Bool

    // Privacy
    public var historyRetention: HistoryRetention
    public var historyRetentionDays: Int

    // UI
    public var compactMode: Bool
    public var keepWindowOnTop: Bool
    public var answerFontSize: Double

    public init(
        llmProvider: LLMProviderKind = .anthropic,
        llmModel: String = "claude-opus-5-5",
        llmBaseURL: String = LLMProviderKind.anthropic.defaultBaseURL,
        temperature: Double = 0.4,
        reasoningEffort: ReasoningEffort = .low,
        answerLength: AnswerLength = .medium,
        sttProvider: STTProviderKind = .appleOnDevice,
        preferredLanguage: SpokenLanguage = .italian,
        automaticLanguage: Bool = true,
        transcribeMicrophone: Bool = true,
        captureSystemAudio: Bool = true,
        inputDeviceUID: String? = nil,
        echoCancellation: Bool = false,
        confidentSilence: Double = 0.9,
        ambiguousSilence: Double = 2.0,
        autoAnswer: Bool = true,
        practiceMode: Bool = false,
        preferSpeed: Bool = true,
        historyRetention: HistoryRetention = .sessionOnly,
        historyRetentionDays: Int = 7,
        compactMode: Bool = false,
        keepWindowOnTop: Bool = false,
        answerFontSize: Double = 17
    ) {
        self.llmProvider = llmProvider
        self.llmModel = llmModel
        self.llmBaseURL = llmBaseURL
        self.temperature = temperature
        self.reasoningEffort = reasoningEffort
        self.answerLength = answerLength
        self.sttProvider = sttProvider
        self.preferredLanguage = preferredLanguage
        self.automaticLanguage = automaticLanguage
        self.transcribeMicrophone = transcribeMicrophone
        self.captureSystemAudio = captureSystemAudio
        self.inputDeviceUID = inputDeviceUID
        self.echoCancellation = echoCancellation
        self.confidentSilence = confidentSilence
        self.ambiguousSilence = ambiguousSilence
        self.autoAnswer = autoAnswer
        self.practiceMode = practiceMode
        self.preferSpeed = preferSpeed
        self.historyRetention = historyRetention
        self.historyRetentionDays = historyRetentionDays
        self.compactMode = compactMode
        self.keepWindowOnTop = keepWindowOnTop
        self.answerFontSize = answerFontSize
    }

    // Decodifica tollerante: i campi mancanti (es. file di configurazione vecchi)
    // assumono il valore predefinito invece di far fallire il caricamento.
    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        llmProvider = (try? c.decode(LLMProviderKind.self, forKey: .llmProvider)) ?? d.llmProvider
        llmModel = (try? c.decode(String.self, forKey: .llmModel)) ?? d.llmModel
        llmBaseURL = (try? c.decode(String.self, forKey: .llmBaseURL)) ?? llmProvider.defaultBaseURL
        temperature = (try? c.decode(Double.self, forKey: .temperature)) ?? d.temperature
        reasoningEffort = (try? c.decode(ReasoningEffort.self, forKey: .reasoningEffort)) ?? d.reasoningEffort
        answerLength = (try? c.decode(AnswerLength.self, forKey: .answerLength)) ?? d.answerLength
        sttProvider = (try? c.decode(STTProviderKind.self, forKey: .sttProvider)) ?? d.sttProvider
        preferredLanguage = (try? c.decode(SpokenLanguage.self, forKey: .preferredLanguage)) ?? d.preferredLanguage
        automaticLanguage = (try? c.decode(Bool.self, forKey: .automaticLanguage)) ?? d.automaticLanguage
        transcribeMicrophone = (try? c.decode(Bool.self, forKey: .transcribeMicrophone)) ?? d.transcribeMicrophone
        captureSystemAudio = (try? c.decode(Bool.self, forKey: .captureSystemAudio)) ?? d.captureSystemAudio
        inputDeviceUID = try? c.decodeIfPresent(String.self, forKey: .inputDeviceUID)
        echoCancellation = (try? c.decode(Bool.self, forKey: .echoCancellation)) ?? d.echoCancellation
        confidentSilence = (try? c.decode(Double.self, forKey: .confidentSilence)) ?? d.confidentSilence
        ambiguousSilence = (try? c.decode(Double.self, forKey: .ambiguousSilence)) ?? d.ambiguousSilence
        autoAnswer = (try? c.decode(Bool.self, forKey: .autoAnswer)) ?? d.autoAnswer
        practiceMode = (try? c.decode(Bool.self, forKey: .practiceMode)) ?? d.practiceMode
        preferSpeed = (try? c.decode(Bool.self, forKey: .preferSpeed)) ?? d.preferSpeed
        historyRetention = (try? c.decode(HistoryRetention.self, forKey: .historyRetention)) ?? d.historyRetention
        historyRetentionDays = (try? c.decode(Int.self, forKey: .historyRetentionDays)) ?? d.historyRetentionDays
        compactMode = (try? c.decode(Bool.self, forKey: .compactMode)) ?? d.compactMode
        keepWindowOnTop = (try? c.decode(Bool.self, forKey: .keepWindowOnTop)) ?? d.keepWindowOnTop
        answerFontSize = (try? c.decode(Double.self, forKey: .answerFontSize)) ?? d.answerFontSize
    }

    public var turnEngineConfig: TurnEngineConfig {
        TurnEngineConfig(confidentSilence: confidentSilence, ambiguousSilence: ambiguousSilence)
    }
}

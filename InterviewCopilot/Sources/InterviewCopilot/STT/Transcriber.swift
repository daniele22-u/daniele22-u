import AVFoundation
import CopilotCore

/// Aggiornamento emesso da un motore STT per un singolo canale audio.
/// Ogni aggiornamento non finale sostituisce il precedente; quello finale
/// chiude l'enunciato corrente.
struct TranscriptionUpdate {
    var text: String
    var isFinal: Bool
    var confidence: Double?
    var language: SpokenLanguage
}

/// Stato di un motore di trascrizione.
enum TranscriberStatus: Equatable {
    case idle
    case running
    case reconnecting
    case failed(String)
}

/// Interfaccia comune per i motori di Speech-to-Text in streaming.
/// Un'istanza gestisce un solo canale (intervistatore oppure utente).
protocol StreamingTranscriber: AnyObject {
    var onUpdate: ((TranscriptionUpdate) -> Void)? { get set }
    var onStatus: ((TranscriberStatus) -> Void)? { get set }
    func start() async throws
    /// Accoda audio (chiamato dal thread audio: deve essere non bloccante).
    func append(_ buffer: AVAudioPCMBuffer)
    func stop()
}

enum TranscriberFactory {
    enum FactoryError: LocalizedError {
        case missingDeepgramKey
        var errorDescription: String? {
            "API key Deepgram mancante. Inseriscila in Impostazioni > Trascrizione."
        }
    }

    static func make(settings: AppSettings, label: String) throws -> StreamingTranscriber {
        switch settings.sttProvider {
        case .appleOnDevice:
            return AppleSpeechTranscriber(language: settings.preferredLanguage == .unknown ? .italian : settings.preferredLanguage, label: label)
        case .deepgram:
            guard let key = KeychainStore.read(account: STTProviderKind.deepgramKeychainAccount), !key.isEmpty else {
                throw FactoryError.missingDeepgramKey
            }
            let language: SpokenLanguage? = settings.automaticLanguage ? nil : settings.preferredLanguage
            return DeepgramTranscriber(apiKey: key, fixedLanguage: language, label: label)
        }
    }
}

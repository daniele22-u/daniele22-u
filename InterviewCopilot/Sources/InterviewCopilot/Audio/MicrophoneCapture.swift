import AVFoundation
import AudioToolbox
import CoreAudio

/// Acquisizione del microfono con AVAudioEngine.
///
/// I buffer vengono consegnati su un thread audio: il callback deve essere
/// veloce e non bloccante. Nessun audio viene salvato su disco.
final class MicrophoneCapture {

    enum CaptureError: LocalizedError {
        case deviceNotFound
        case cannotSelectDevice(OSStatus)
        case invalidFormat

        var errorDescription: String? {
            switch self {
            case .deviceNotFound: return "Il dispositivo di input selezionato non è disponibile."
            case .cannotSelectDevice(let s): return "Impossibile selezionare il microfono (errore \(s))."
            case .invalidFormat: return "Formato audio del microfono non valido (0 canali o 0 Hz). Controlla il dispositivo di input."
            }
        }
    }

    private let engine = AVAudioEngine()
    private(set) var isRunning = false
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onLevel: ((Float) -> Void)?

    /// Avvia la cattura.
    /// - Parameters:
    ///   - deviceUID: UID CoreAudio del microfono (nil = predefinito).
    ///   - echoCancellation: abilita il voice processing di macOS (riduce l'eco degli altoparlanti).
    func start(deviceUID: String?, echoCancellation: Bool) throws {
        stop()
        let input = engine.inputNode

        if let uid = deviceUID {
            guard let deviceID = AudioDevices.deviceID(forUID: uid) else { throw CaptureError.deviceNotFound }
            guard let unit = input.audioUnit else { throw CaptureError.cannotSelectDevice(-1) }
            var id = deviceID
            let status = AudioUnitSetProperty(
                unit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &id,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            guard status == noErr else { throw CaptureError.cannotSelectDevice(status) }
        }

        if echoCancellation {
            do {
                try input.setVoiceProcessingEnabled(true)
                if #available(macOS 14.0, *) {
                    // Riduce al minimo l'abbassamento del volume delle altre app (la call).
                    input.voiceProcessingOtherAudioDuckingConfiguration =
                        AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                }
            } catch {
                NSLog("InterviewCopilot: voice processing non disponibile: \(error.localizedDescription)")
            }
        }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.invalidFormat }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.onLevel?(AudioUtilities.level(of: buffer))
            self.onBuffer?(buffer)
        }

        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if engine.inputNode.isVoiceProcessingEnabled {
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
        isRunning = false
    }
}

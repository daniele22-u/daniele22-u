import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Acquisizione dell'audio di sistema (ciò che dicono gli altri partecipanti della call)
/// tramite ScreenCaptureKit, senza driver o dispositivi virtuali di terze parti.
///
/// Note sui limiti di macOS:
/// - richiede il permesso "Registrazione schermo e audio di sistema";
/// - ScreenCaptureKit cattura sempre anche un flusso video: qui viene richiesto alla
///   risoluzione minima e al frame rate minimo, e i frame vengono scartati;
/// - l'audio dell'app stessa viene escluso (`excludesCurrentProcessAudio`).
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {

    enum CaptureError: LocalizedError {
        case noDisplay
        case permissionDenied(String)

        var errorDescription: String? {
            switch self {
            case .noDisplay: return "Nessuno schermo disponibile per ScreenCaptureKit."
            case .permissionDenied(let details):
                return "Permesso di registrazione schermo/audio di sistema mancante. Concedilo in Impostazioni di Sistema > Privacy e sicurezza > Registrazione schermo e audio di sistema, poi riavvia l'app. (\(details))"
            }
        }
    }

    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "interviewcopilot.systemaudio", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "interviewcopilot.systemvideo", qos: .background)

    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// Chiamato se lo stream si interrompe (es. permesso revocato, display scollegato).
    var onStop: ((Error?) -> Void)?

    private(set) var isRunning = false

    func start() async throws {
        await stop()

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.permissionDenied(error.localizedDescription)
        }
        guard let display = content.displays.first else { throw CaptureError.noDisplay }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 1
        // Video al minimo indispensabile (non utilizzato).
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 3
        config.showsCursor = false

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        do {
            try await stream.startCapture()
        } catch {
            throw CaptureError.permissionDenied(error.localizedDescription)
        }
        self.stream = stream
        isRunning = true
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        isRunning = false
        try? await stream.stopCapture()
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, let pcm = Self.pcmBuffer(from: sampleBuffer) else { return }
        onLevel?(AudioUtilities.level(of: pcm))
        onBuffer?(pcm)
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        isRunning = false
        self.stream = nil
        onStop?(error)
    }

    // MARK: Conversione CMSampleBuffer -> AVAudioPCMBuffer

    static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return nil }
        var asbd = asbdPointer.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frames),
            into: buffer.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return buffer
    }
}

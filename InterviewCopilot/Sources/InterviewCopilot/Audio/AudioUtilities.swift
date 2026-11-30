import AVFoundation
import Accelerate

/// Conversioni e misure sui buffer audio.
enum AudioUtilities {

    /// Livello RMS normalizzato 0...1 (scala logaritmica, per i VU meter).
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(data[0], 1, &rms, vDSP_Length(buffer.frameLength))
        let db = 20 * log10(max(rms, 0.000_01))
        // -60 dB => 0, 0 dB => 1
        return max(0, min(1, (db + 60) / 60))
    }
}

/// Converte buffer arbitrari in PCM 16 bit, 16 kHz, mono (formato richiesto da Deepgram)
/// oppure in Float32 mono a frequenza fissa.
final class PCMConverter {
    let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    init(outputFormat: AVAudioFormat) {
        self.outputFormat = outputFormat
    }

    static func linear16Mono16k() -> PCMConverter {
        PCMConverter(outputFormat: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!)
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if inputFormat != buffer.format || converter == nil {
            inputFormat = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: outputFormat)
        }
        guard let converter else { return nil }

        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }

        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, out.frameLength > 0 else { return nil }
        return out
    }

    /// Byte little-endian del buffer Int16 interleaved.
    static func data(fromInt16 buffer: AVAudioPCMBuffer) -> Data? {
        guard let channel = buffer.int16ChannelData else { return nil }
        let count = Int(buffer.frameLength) * Int(buffer.format.channelCount)
        return Data(bytes: channel[0], count: count * MemoryLayout<Int16>.size)
    }
}

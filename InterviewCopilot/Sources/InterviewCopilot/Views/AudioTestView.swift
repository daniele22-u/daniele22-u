import AVFoundation
import CopilotCore
import SwiftUI

/// Test audio prima del colloquio: livelli di microfono e audio di sistema e
/// trascrizione di prova, senza chiamare il modello AI.
@MainActor
final class AudioTestController: ObservableObject {
    @Published var running = false
    @Published var micLevel: Float = 0
    @Published var systemLevel: Float = 0
    @Published var micText = ""
    @Published var systemText = ""
    @Published var error: String?

    private let mic = MicrophoneCapture()
    private let system = SystemAudioCapture()
    private var micSTT: StreamingTranscriber?
    private var systemSTT: StreamingTranscriber?
    private let micLimiter = RateLimiter(interval: 0.08)
    private let systemLimiter = RateLimiter(interval: 0.08)

    func start(settings: AppSettings, permissions: PermissionsManager) async {
        error = nil
        micText = ""
        systemText = ""
        do {
            if permissions.microphone != .granted { _ = await permissions.requestMicrophone() }
            if settings.sttProvider == .appleOnDevice && permissions.speech != .granted { _ = await permissions.requestSpeech() }

            let micT = try TranscriberFactory.make(settings: settings, label: "test-mic")
            micT.onUpdate = { [weak self] u in Task { @MainActor in self?.micText = u.text } }
            micT.onStatus = { [weak self] status in
                if case .failed(let message) = status { Task { @MainActor in self?.error = message } }
            }
            try await micT.start()
            micSTT = micT

            let micLimiter = self.micLimiter
            mic.onBuffer = { [weak micT] buffer in micT?.append(buffer) }
            mic.onLevel = { [weak self] level in
                guard micLimiter.allow() else { return }
                Task { @MainActor in self?.micLevel = level }
            }
            try mic.start(deviceUID: settings.inputDeviceUID, echoCancellation: settings.echoCancellation)

            if settings.captureSystemAudio {
                let sysT = try TranscriberFactory.make(settings: settings, label: "test-system")
                sysT.onUpdate = { [weak self] u in Task { @MainActor in self?.systemText = u.text } }
                sysT.onStatus = { [weak self] status in
                    if case .failed(let message) = status { Task { @MainActor in self?.error = message } }
                }
                try await sysT.start()
                systemSTT = sysT
                let systemLimiter = self.systemLimiter
                system.onBuffer = { [weak sysT] buffer in sysT?.append(buffer) }
                system.onLevel = { [weak self] level in
                    guard systemLimiter.allow() else { return }
                    Task { @MainActor in self?.systemLevel = level }
                }
                try await system.start()
            }
            running = true
        } catch {
            self.error = error.localizedDescription
            await stop()
        }
    }

    func stop() async {
        mic.stop()
        await system.stop()
        micSTT?.stop()
        systemSTT?.stop()
        micSTT = nil
        systemSTT = nil
        running = false
        micLevel = 0
        systemLevel = 0
    }
}

struct AudioTestView: View {
    @EnvironmentObject private var controller: SessionController
    @StateObject private var test = AudioTestController()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Test audio").font(.title2.weight(.semibold))
            Text("Avvia una chiamata di prova o riproduci un video con qualcuno che parla, poi parla anche tu. Verifica che entrambe le barre si muovano e che il testo venga trascritto. Il modello AI non viene chiamato.")
                .font(.callout).foregroundStyle(.secondary)

            channel(title: "Audio di sistema (intervistatore)", level: test.systemLevel, text: test.systemText, color: Theme.interviewer, enabled: controller.settings.captureSystemAudio)
            channel(title: "Microfono (tu)", level: test.micLevel, text: test.micText, color: Theme.user, enabled: true)

            if let error = test.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).textSelection(.enabled)
            }

            HStack {
                Spacer()
                if test.running {
                    Button("Ferma test") { Task { await test.stop() } }
                } else {
                    Button("Avvia test") {
                        Task { await test.start(settings: controller.settings, permissions: controller.permissions) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.listeningState != .idle)
                }
            }
            if controller.listeningState != .idle {
                Text("Ferma la sessione in corso per eseguire il test.").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(20)
        .onDisappear { Task { await test.stop() } }
    }

    private func channel(title: String, level: Float, text: String, color: Color, enabled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if !enabled { Text("disattivato").font(.caption).foregroundStyle(.secondary) }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(level))
                }
            }
            .frame(height: 8)
            Text(text.isEmpty ? "(nessun testo)" : text)
                .font(.callout)
                .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))
        }
    }
}

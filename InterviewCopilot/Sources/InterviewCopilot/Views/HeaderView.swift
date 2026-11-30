import AppKit
import CopilotCore
import SwiftUI

/// Header: nome app, stato AI, stato acquisizione audio, lingua riconosciuta.
struct HeaderView: View {
    @EnvironmentObject private var controller: SessionController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.and.mic")
                    .foregroundStyle(Theme.accent)
                Text("Interview Copilot")
                    .font(.headline)
            }

            Divider().frame(height: 18)

            AudioStatusPill(state: controller.listeningState)

            if controller.listeningState == .listening {
                if controller.settings.captureSystemAudio {
                    LevelMeter(level: controller.systemLevel, label: "Interlocutore", color: Theme.interviewer)
                }
                if controller.settings.transcribeMicrophone {
                    LevelMeter(level: controller.micLevel, label: "Tu", color: Theme.user)
                }
            }

            Spacer()

            LanguagePill()

            AIStatusPill(status: controller.aiStatus)

            Button {
                controller.settings.compactMode.toggle()
            } label: {
                Image(systemName: controller.settings.compactMode ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
            }
            .buttonStyle(.borderless)
            .help(controller.settings.compactMode ? "Modalità espansa" : "Modalità compatta")

            Button {
                openWindow(id: "knowledge")
            } label: {
                Image(systemName: "person.text.rectangle")
            }
            .buttonStyle(.borderless)
            .help("Profilo e documenti")

            if #available(macOS 14.0, *) {
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("Impostazioni")
            } else {
                Button {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("Impostazioni")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

struct AudioStatusPill: View {
    let state: ListeningState
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .scaleEffect(state == .listening && pulse ? 1.25 : 1)
                .animation(state == .listening ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true) : .default, value: pulse)
            Text(label).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.15), in: Capsule())
        .onAppear { pulse = true }
        .help(help)
    }

    private var color: Color {
        switch state {
        case .listening: return .red
        case .paused: return .orange
        case .starting: return .yellow
        case .idle: return .gray
        }
    }

    private var label: String {
        switch state {
        case .listening: return "Audio attivo"
        case .paused: return "In pausa"
        case .starting: return "Avvio…"
        case .idle: return "Audio non attivo"
        }
    }

    private var help: String {
        switch state {
        case .listening: return "L'app sta acquisendo e trascrivendo l'audio della chiamata."
        case .paused: return "Acquisizione audio sospesa: nessun audio viene acquisito."
        case .starting: return "Avvio di acquisizione e trascrizione."
        case .idle: return "Nessun audio viene acquisito."
        }
    }
}

struct AIStatusPill: View {
    let status: AIStatus

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(status.label)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.13), in: Capsule())
        .help(help)
    }

    private var icon: String {
        switch status {
        case .ready: return "checkmark.circle.fill"
        case .generating: return "sparkles"
        case .notConfigured: return "key.slash"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch status {
        case .ready: return .green
        case .generating: return .blue
        case .notConfigured: return .orange
        case .error: return .red
        }
    }

    private var help: String {
        switch status {
        case .ready: return "Provider AI configurato."
        case .generating: return "Generazione della risposta in corso."
        case .notConfigured(let m), .error(let m): return m
        }
    }
}

struct LanguagePill: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        Menu {
            ForEach([SpokenLanguage.italian, .english], id: \.self) { lang in
                Button(lang.displayName) { controller.setPreferredLanguage(lang) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                Text(shownLanguage.shortCode)
                if controller.settings.sttProvider.supportsAutomaticLanguage && controller.settings.automaticLanguage {
                    Text("auto").foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(helpText)
    }

    private var shownLanguage: SpokenLanguage {
        controller.detectedLanguage == .unknown ? controller.settings.preferredLanguage : controller.detectedLanguage
    }

    private var helpText: String {
        if controller.settings.sttProvider.supportsAutomaticLanguage && controller.settings.automaticLanguage {
            return "Lingua riconosciuta automaticamente da Deepgram."
        }
        return "Apple Speech riconosce una lingua alla volta: scegli qui la lingua del colloquio."
    }
}

struct LevelMeter: View {
    let level: Float
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(level))
                }
            }
            .frame(width: 46, height: 5)
            .animation(.linear(duration: 0.08), value: level)
        }
        .help("Livello audio: \(label)")
    }
}

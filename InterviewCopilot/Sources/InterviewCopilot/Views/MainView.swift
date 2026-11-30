import AppKit
import CopilotCore
import SwiftUI

/// Finestra principale: header, trascrizione, risposta AI (elemento dominante), controlli.
struct MainView: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()
            Divider()
            if let message = controller.errorMessage {
                ErrorBanner(message: message) { controller.errorMessage = nil }
            }
            content
            Divider()
            ControlsBar()
        }
        .frame(minWidth: controller.settings.compactMode ? 420 : 820,
               minHeight: controller.settings.compactMode ? 300 : 520)
        .background(Theme.background)
        .background(WindowConfigurator(keepOnTop: controller.settings.keepWindowOnTop))
        .sheet(isPresented: $controller.showConsentSheet) {
            ConsentView()
                .environmentObject(controller)
        }
        .animation(.easeOut(duration: 0.2), value: controller.settings.compactMode)
    }

    @ViewBuilder
    private var content: some View {
        if controller.settings.compactMode {
            AnswerPanel(compact: true)
        } else {
            HSplitView {
                TranscriptView()
                    .frame(minWidth: 260, idealWidth: 340, maxWidth: 520)
                AnswerPanel(compact: false)
                    .frame(minWidth: 460)
            }
        }
    }
}

// MARK: - Tema

enum Theme {
    static let background = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let accent = Color.accentColor
    static let keyword = Color(red: 0.98, green: 0.80, blue: 0.35)
    static let interviewer = Color(red: 0.45, green: 0.70, blue: 1.0)
    static let user = Color(red: 0.55, green: 0.85, blue: 0.60)
    static let questionHighlight = Color(red: 0.98, green: 0.80, blue: 0.35).opacity(0.18)
}

// MARK: - Banner errori

struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(message).font(.callout).textSelection(.enabled)
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.18))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Finestra sempre in primo piano (opzionale)

/// Imposta il livello della finestra. Nessuna funzione di occultamento:
/// la finestra resta visibile normalmente, anche nella condivisione schermo.
struct WindowConfigurator: NSViewRepresentable {
    let keepOnTop: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { apply(to: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { apply(to: nsView.window) }
    }

    private func apply(to window: NSWindow?) {
        window?.level = keepOnTop ? .floating : .normal
    }
}

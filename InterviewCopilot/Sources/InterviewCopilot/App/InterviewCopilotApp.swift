import AppKit
import CopilotCore
import SwiftUI

@main
struct InterviewCopilotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = SessionController()

    var body: some Scene {
        WindowGroup("Interview Copilot", id: "main") {
            MainView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Sessione") {
                Button("Start Listening") { controller.requestStart() }
                    .keyboardShortcut("l", modifiers: [.command])
                    .disabled(controller.listeningState != .idle)
                Button(controller.listeningState == .paused ? "Resume Listening" : "Pause Listening") {
                    controller.listeningState == .paused ? controller.resume() : controller.pause()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(controller.listeningState != .listening && controller.listeningState != .paused)
                Button("Stop Session") { controller.stopSession() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(controller.listeningState == .idle)
                Divider()
                Button("Rispondi ora") { controller.answerNow() }
                    .keyboardShortcut(.return, modifiers: [.command])
                Button("Regenerate Answer") { controller.regenerate() }
                    .keyboardShortcut("r", modifiers: [.command])
                Button("Copia risposta") { controller.copyAnswer() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
                Button("Clear Conversation") { controller.clearConversation() }
                    .keyboardShortcut("k", modifiers: [.command])
            }
        }

        Window("Profilo e documenti", id: "knowledge") {
            KnowledgeBaseView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 820, height: 680)

        Window("Test audio", id: "audiotest") {
            AudioTestView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 560, height: 460)

        Settings {
            SettingsView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Necessario quando l'app viene avviata con `swift run` (senza bundle .app):
        // la rende un'app "regolare" con icona nel Dock e menu.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

import CopilotCore
import SwiftUI

/// Controlli di sessione: Start / Pause / Resume / Stop / Clear / Rispondi ora / Regenerate.
struct ControlsBar: View {
    @EnvironmentObject private var controller: SessionController
    @State private var confirmClear = false

    var body: some View {
        HStack(spacing: 8) {
            switch controller.listeningState {
            case .idle:
                Button {
                    controller.requestStart()
                } label: {
                    Label("Start Listening", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            case .starting:
                ProgressView().controlSize(.small)
                Text("Avvio…").font(.callout)
            case .listening:
                Button { controller.pause() } label: { Label("Pause Listening", systemImage: "pause.fill") }
                    .buttonStyle(.bordered)
            case .paused:
                Button { controller.resume() } label: { Label("Resume Listening", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
            }

            if controller.listeningState != .idle {
                Button(role: .destructive) { controller.stopSession() } label: {
                    Label("Stop Session", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
            }

            Divider().frame(height: 18)

            Button { controller.answerNow() } label: {
                Label("Rispondi ora", systemImage: "sparkles")
            }
            .help("Genera subito una risposta sull'ultima battuta dell'intervistatore (⌘↩)")

            Button { controller.regenerate() } label: {
                Label("Regenerate Answer", systemImage: "arrow.clockwise")
            }
            .disabled(controller.displayedEntry == nil)

            Spacer()

            Toggle(isOn: $controller.settings.practiceMode) {
                Text("Modalità prova").font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Per allenarti da solo: risponde anche alle domande che dici tu al microfono.")

            Toggle(isOn: $controller.settings.autoAnswer) {
                Text("Risposta automatica").font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Se disattivata, le risposte vengono generate solo con \"Rispondi ora\".")

            Button { confirmClear = true } label: {
                Label("Clear Conversation", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .help("Clear Conversation: cancella trascrizione e risposte della sessione")
            .confirmationDialog("Cancellare trascrizione e risposte della sessione?", isPresented: $confirmClear) {
                Button("Cancella", role: .destructive) { controller.clearConversation() }
            }
        }
        .controlSize(controller.settings.compactMode ? .small : .regular)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .labelStyle(controller.settings.compactMode ? AnyLabelStyle(IconOnlyLabelStyle()) : AnyLabelStyle(TitleAndIconLabelStyle()))
    }
}

/// Informativa mostrata prima di ogni sessione di ascolto.
struct ConsentView: View {
    @EnvironmentObject private var controller: SessionController
    @State private var participantsConsent = false
    @State private var rulesChecked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Prima di iniziare", systemImage: "hand.raised.fill")
                .font(.title2.weight(.semibold))

            Text("Interview Copilot ascolterà l'audio della videochiamata (audio di sistema) e il tuo microfono per trascrivere la conversazione e suggerirti risposte.")

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(controller.dataFlowSummary.enumerated()), id: \.offset) { _, row in
                    Label(row.0, systemImage: row.1 ? "lock.fill" : "icloud.and.arrow.up")
                        .foregroundStyle(row.1 ? Color.green : Color.orange)
                        .font(.callout)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.card))

            Text("Registrare o trascrivere una conversazione può richiedere il consenso di tutti i partecipanti secondo la legge applicabile, e può essere vietato dalle regole della piattaforma, dell'azienda o del processo di selezione. Sei responsabile di verificarlo.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Toggle("Ho informato i partecipanti e ho ottenuto il loro consenso, ove richiesto", isOn: $participantsConsent)
            Toggle("Ho verificato che le regole della piattaforma e dell'organizzazione lo consentono", isOn: $rulesChecked)

            HStack {
                Spacer()
                Button("Annulla") { controller.showConsentSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Avvia ascolto") { controller.consentAccepted() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!(participantsConsent && rulesChecked))
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}

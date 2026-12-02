import CopilotCore
import SwiftUI

/// Impostazioni: AI, Trascrizione, Audio, Risposte, Privacy.
struct SettingsView: View {
    var body: some View {
        TabView {
            AISettingsTab().tabItem { Label("AI", systemImage: "sparkles") }
            STTSettingsTab().tabItem { Label("Trascrizione", systemImage: "waveform") }
            AudioSettingsTab().tabItem { Label("Audio", systemImage: "speaker.wave.2") }
            AnswerSettingsTab().tabItem { Label("Risposte", systemImage: "text.bubble") }
            PrivacySettingsTab().tabItem { Label("Privacy", systemImage: "lock.shield") }
        }
        .frame(width: 620, height: 520)
    }
}

// MARK: - AI

struct AISettingsTab: View {
    @EnvironmentObject private var controller: SessionController
    @State private var apiKey = ""
    @State private var keySaved = false
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section("Provider") {
                Picker("Provider AI", selection: providerBinding) {
                    ForEach(LLMProviderKind.allCases) { Text($0.displayName).tag($0) }
                }
                HStack {
                    TextField("Modello", text: $controller.settings.llmModel)
                    Menu("Suggeriti") {
                        ForEach(controller.settings.llmProvider.suggestedModels, id: \.self) { model in
                            Button(model) { controller.settings.llmModel = model }
                        }
                    }
                    .fixedSize()
                }
                Text(modelHint)
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Priorità alla velocità (con \"auto\": prima i modelli più rapidi)", isOn: $controller.settings.preferSpeed)
                TextField("URL base API", text: $controller.settings.llmBaseURL)
                    .font(.system(.body, design: .monospaced))
                if controller.settings.llmProvider.isLocal {
                    Text("Modello locale: nessun dato lascia il Mac. Avvia prima il server (es. `ollama serve` e `ollama pull \(controller.settings.llmModel)`).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("API key (salvata nel Keychain di macOS)") {
                HStack {
                    SecureField(keySaved ? "•••••••• (salvata)" : "Incolla l'API key", text: $apiKey)
                    Button("Salva") { saveKey() }
                        .disabled(apiKey.isEmpty)
                    Button("Rimuovi", role: .destructive) { removeKey() }
                        .disabled(!keySaved)
                }
                if !controller.settings.llmProvider.requiresAPIKey {
                    Text("Per questo provider l'API key è facoltativa.").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Generazione") {
                if controller.settings.llmProvider == .anthropic {
                    Picker("Livello di ragionamento", selection: $controller.settings.reasoningEffort) {
                        Text("Basso (più veloce)").tag(ReasoningEffort.low)
                        Text("Medio").tag(ReasoningEffort.medium)
                        Text("Alto (più lento)").tag(ReasoningEffort.high)
                    }
                    Text("Con Anthropic la temperatura non è configurabile: la API non accetta più i parametri di campionamento. Per la massima velocità usa effort basso o un modello più piccolo (claude-haiku-5-5).")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("Temperatura")
                        Slider(value: $controller.settings.temperature, in: 0...1, step: 0.05)
                        Text(String(format: "%.2f", controller.settings.temperature)).monospacedDigit().frame(width: 40)
                    }
                }
            }

            Section {
                HStack {
                    Button(testing ? "Test in corso…" : "Prova connessione") {
                        testing = true
                        Task {
                            testResult = await controller.testAIConnection()
                            testing = false
                        }
                    }
                    .disabled(testing)
                    if let testResult {
                        Text(testResult).font(.caption).textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: loadKeyState)
        .onChange(of: controller.settings.llmProvider) { _ in loadKeyState() }
    }

    private var modelHint: String {
        let chain = ModelChain.resolve(provider: controller.settings.llmProvider, modelField: controller.settings.llmModel, preferSpeed: controller.settings.preferSpeed)
        if chain.count > 1 {
            return "Cascata automatica: se un modello è sovraccarico o ha finito la quota si passa al successivo. Ordine: " + chain.joined(separator: " → ")
        }
        return "Scrivi \"auto\" per la cascata automatica, oppure più modelli separati da virgola."
    }

    private var providerBinding: Binding<LLMProviderKind> {
        Binding(
            get: { controller.settings.llmProvider },
            set: { newValue in
                guard newValue != controller.settings.llmProvider else { return }
                controller.settings.llmProvider = newValue
                controller.settings.llmBaseURL = newValue.defaultBaseURL
                controller.settings.llmModel = newValue.suggestedModels.first ?? ""
            }
        )
    }

    private func loadKeyState() {
        apiKey = ""
        keySaved = KeychainStore.hasValue(account: controller.settings.llmProvider.keychainAccount)
        testResult = nil
    }

    private func saveKey() {
        do {
            try KeychainStore.save(apiKey, account: controller.settings.llmProvider.keychainAccount)
            apiKey = ""
            keySaved = true
            controller.refreshAIStatus()
        } catch {
            testResult = error.localizedDescription
        }
    }

    private func removeKey() {
        try? KeychainStore.delete(account: controller.settings.llmProvider.keychainAccount)
        keySaved = false
        controller.refreshAIStatus()
    }
}

// MARK: - Trascrizione

struct STTSettingsTab: View {
    @EnvironmentObject private var controller: SessionController
    @State private var deepgramKey = ""
    @State private var deepgramSaved = false

    var body: some View {
        Form {
            Section("Motore Speech-to-Text") {
                Picker("Provider", selection: $controller.settings.sttProvider) {
                    ForEach(STTProviderKind.allCases) { Text($0.displayName).tag($0) }
                }
                switch controller.settings.sttProvider {
                case .appleOnDevice:
                    Text("Elaborazione locale e gratuita. Limite: riconosce una lingua per volta (scegli sotto o dall'header). Il modello della lingua deve essere installato: Impostazioni di Sistema > Tastiera > Dettatura.")
                        .font(.caption).foregroundStyle(.secondary)
                case .deepgram:
                    Text("L'audio viene inviato a Deepgram (cloud). Supporta il rilevamento automatico e il passaggio tra italiano e inglese nella stessa conversazione.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            Section("Lingua") {
                Picker("Lingua preferita", selection: $controller.settings.preferredLanguage) {
                    Text("Italiano").tag(SpokenLanguage.italian)
                    Text("English").tag(SpokenLanguage.english)
                }
                Toggle("Rilevamento automatico della lingua", isOn: $controller.settings.automaticLanguage)
                    .disabled(!controller.settings.sttProvider.supportsAutomaticLanguage)
                if !controller.settings.sttProvider.supportsAutomaticLanguage {
                    Text("Disponibile con Deepgram. Con Apple Speech la lingua della risposta segue comunque la lingua della domanda trascritta.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if controller.settings.sttProvider == .deepgram {
                Section("API key Deepgram (Keychain)") {
                    HStack {
                        SecureField(deepgramSaved ? "•••••••• (salvata)" : "Incolla l'API key Deepgram", text: $deepgramKey)
                        Button("Salva") {
                            try? KeychainStore.save(deepgramKey, account: STTProviderKind.deepgramKeychainAccount)
                            deepgramKey = ""
                            deepgramSaved = KeychainStore.hasValue(account: STTProviderKind.deepgramKeychainAccount)
                        }
                        .disabled(deepgramKey.isEmpty)
                        Button("Rimuovi", role: .destructive) {
                            try? KeychainStore.delete(account: STTProviderKind.deepgramKeychainAccount)
                            deepgramSaved = false
                        }
                        .disabled(!deepgramSaved)
                    }
                }
            }

            Section("Rilevamento delle domande") {
                Toggle("Genera automaticamente le risposte", isOn: $controller.settings.autoAnswer)
                HStack {
                    Text("Pausa per domanda chiara")
                    Slider(value: $controller.settings.confidentSilence, in: 0.5...2.0, step: 0.1)
                    Text(String(format: "%.1f s", controller.settings.confidentSilence)).monospacedDigit().frame(width: 48)
                }
                HStack {
                    Text("Pausa per battuta ambigua")
                    Slider(value: $controller.settings.ambiguousSilence, in: 1.0...4.0, step: 0.1)
                    Text(String(format: "%.1f s", controller.settings.ambiguousSilence)).monospacedDigit().frame(width: 48)
                }
                Text("Pause più brevi = risposte più rapide ma più rischio di rispondere a domande non concluse.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { deepgramSaved = KeychainStore.hasValue(account: STTProviderKind.deepgramKeychainAccount) }
    }
}

// MARK: - Audio

struct AudioSettingsTab: View {
    @EnvironmentObject private var controller: SessionController
    @Environment(\.openWindow) private var openWindow
    @State private var devices: [AudioInputDevice] = []

    var body: some View {
        Form {
            Section("Sorgenti") {
                Toggle("Acquisisci audio di sistema (intervistatore) con ScreenCaptureKit", isOn: $controller.settings.captureSystemAudio)
                Toggle("Trascrivi il microfono (le tue risposte)", isOn: $controller.settings.transcribeMicrophone)
            }

            Section("Microfono") {
                Picker("Dispositivo di input", selection: $controller.settings.inputDeviceUID) {
                    Text("Predefinito di sistema (\(AudioDevices.defaultInputDeviceName() ?? "?"))").tag(String?.none)
                    ForEach(devices) { device in
                        Text(device.name).tag(String?.some(device.uid))
                    }
                }
                Toggle("Cancellazione eco (voice processing di macOS)", isOn: $controller.settings.echoCancellation)
                Text("Utile se non usi le cuffie: riduce la voce dell'intervistatore captata dal microfono. In ogni caso l'app scarta le trascrizioni del microfono che duplicano l'audio di sistema. Consigliato: cuffie.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Aggiorna elenco dispositivi") { devices = AudioDevices.inputDevices() }
            }

            PermissionsSection(permissions: controller.permissions)

            Section {
                Button("Apri test audio…") { openWindow(id: "audiotest") }
                    .disabled(controller.listeningState != .idle)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = AudioDevices.inputDevices()
            controller.permissions.refresh()
        }
    }
}

struct PermissionsSection: View {
    @ObservedObject var permissions: PermissionsManager

    var body: some View {
        Section("Permessi macOS") {
            PermissionRow(title: "Microfono", state: permissions.microphone) {
                Task { _ = await permissions.requestMicrophone() }
            } openSettings: { permissions.openSystemSettings(.microphone) }
            PermissionRow(title: "Registrazione schermo e audio di sistema", state: permissions.screenCapture) {
                permissions.requestScreenCapture()
            } openSettings: { permissions.openSystemSettings(.screenCapture) }
            PermissionRow(title: "Riconoscimento vocale (Apple Speech)", state: permissions.speech) {
                Task { _ = await permissions.requestSpeech() }
            } openSettings: { permissions.openSystemSettings(.speech) }
            HStack {
                Button("Verifica permessi") {
                    permissions.refresh()
                    Task { await permissions.verifyScreenCapture() }
                }
                Button("Riavvia l'app") { permissions.relaunchApp() }
            }
            Text("Dopo aver attivato la Registrazione schermo macOS applica il permesso solo dopo un riavvio dell'app. Se risulta ancora negato dopo il riavvio, vedi README > Permessi (firma stabile).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PermissionRow: View {
    let title: String
    let state: PermissionState
    let request: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack {
            Image(systemName: state == .granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(state == .granted ? Color.green : Color.orange)
            Text(title)
            Spacer()
            Text(state.label).font(.caption).foregroundStyle(.secondary)
            if state != .granted {
                Button("Richiedi", action: request)
                Button("Impostazioni", action: openSettings)
            }
        }
    }
}

// MARK: - Risposte

struct AnswerSettingsTab: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        Form {
            Section("Risposte") {
                Picker("Lunghezza preferita", selection: $controller.settings.answerLength) {
                    ForEach(AnswerLength.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                HStack {
                    Text("Dimensione testo risposta")
                    Slider(value: $controller.settings.answerFontSize, in: 13...26, step: 1)
                    Text("\(Int(controller.settings.answerFontSize)) pt").monospacedDigit().frame(width: 44)
                }
            }
            Section("Finestra") {
                Toggle("Modalità compatta", isOn: $controller.settings.compactMode)
                Toggle("Mantieni la finestra in primo piano", isOn: $controller.settings.keepWindowOnTop)
                Text("La finestra resta sempre visibile normalmente, anche nella condivisione dello schermo: l'app non offre funzioni di occultamento.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Privacy

struct PrivacySettingsTab: View {
    @EnvironmentObject private var controller: SessionController
    @State private var confirmDelete = false
    @State private var deleted = false

    var body: some View {
        Form {
            Section("Dove vanno i tuoi dati") {
                ForEach(Array(controller.dataFlowSummary.enumerated()), id: \.offset) { _, row in
                    Label(row.0, systemImage: row.1 ? "lock.fill" : "icloud.and.arrow.up")
                        .foregroundStyle(row.1 ? Color.green : Color.orange)
                }
                Text("Nessun dato viene inviato a servizi che non hai configurato tu. L'audio non viene mai registrato su file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Cronologia") {
                Picker("Conservazione", selection: $controller.settings.historyRetention) {
                    ForEach(HistoryRetention.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                if controller.settings.historyRetention == .saveLocally {
                    Stepper("Elimina dopo \(controller.settings.historyRetentionDays) giorni", value: $controller.settings.historyRetentionDays, in: 1...365)
                    Text("Percorso: \(Persistence.historyDirectory.path)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Button("Elimina tutta la cronologia salvata", role: .destructive) { confirmDelete = true }
                if deleted { Text("Cronologia eliminata.").font(.caption).foregroundStyle(.green) }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Eliminare definitivamente tutta la cronologia salvata?", isPresented: $confirmDelete) {
            Button("Elimina", role: .destructive) {
                controller.deleteAllSavedHistory()
                deleted = true
            }
        }
    }
}

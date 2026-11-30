import AppKit
import AVFoundation
import CoreGraphics
import Speech

/// Stato di un permesso macOS.
enum PermissionState: Equatable {
    case granted
    case denied
    case notDetermined

    var label: String {
        switch self {
        case .granted: return "Concesso"
        case .denied: return "Negato"
        case .notDetermined: return "Da richiedere"
        }
    }
}

/// Gestione dei permessi: Microfono, Registrazione schermo e audio di sistema
/// (ScreenCaptureKit), Riconoscimento vocale (solo per Apple Speech).
@MainActor
final class PermissionsManager: ObservableObject {
    @Published private(set) var microphone: PermissionState = .notDetermined
    @Published private(set) var screenCapture: PermissionState = .notDetermined
    @Published private(set) var speech: PermissionState = .notDetermined

    func refresh() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = .granted
        case .denied, .restricted: microphone = .denied
        case .notDetermined: microphone = .notDetermined
        @unknown default: microphone = .notDetermined
        }

        // CGPreflightScreenCaptureAccess non distingue "negato" da "mai chiesto".
        screenCapture = CGPreflightScreenCaptureAccess() ? .granted : .notDetermined

        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = .granted
        case .denied, .restricted: speech = .denied
        case .notDetermined: speech = .notDetermined
        @unknown default: speech = .notDetermined
        }
    }

    func requestMicrophone() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
        return granted
    }

    /// Mostra la richiesta di sistema. Su macOS il permesso di registrazione schermo
    /// diventa effettivo spesso solo dopo il riavvio dell'app.
    @discardableResult
    func requestScreenCapture() -> Bool {
        let granted = CGRequestScreenCaptureAccess()
        refresh()
        return granted
    }

    func requestSpeech() async -> Bool {
        let status = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        refresh()
        return status == .authorized
    }

    enum Pane: String {
        case microphone = "Privacy_Microphone"
        case screenCapture = "Privacy_ScreenCapture"
        case speech = "Privacy_SpeechRecognition"
    }

    /// Apre il pannello corretto di Impostazioni di Sistema > Privacy e sicurezza.
    func openSystemSettings(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

// swift-tools-version:5.9
//
// Interview Copilot: assistente AI per colloqui di lavoro online (macOS).
//
// Struttura:
//  - CopilotCore: logica pura (rilevamento domande, prompt, parsing stream,
//    deduplicazione). Dipende solo da Foundation ed e' testabile con `swift test`.
//  - InterviewCopilot: app SwiftUI macOS (audio, STT, LLM, UI, Keychain).

import PackageDescription

let package = Package(
    name: "InterviewCopilot",
    defaultLocalization: "it",
    platforms: [
        // ScreenCaptureKit audio capture richiede macOS 13 Ventura o successivo.
        .macOS(.v13)
    ],
    products: [
        .executable(name: "InterviewCopilot", targets: ["InterviewCopilot"]),
        .library(name: "CopilotCore", targets: ["CopilotCore"])
    ],
    targets: [
        .target(
            name: "CopilotCore",
            path: "Sources/CopilotCore"
        ),
        .executableTarget(
            name: "InterviewCopilot",
            dependencies: ["CopilotCore"],
            path: "Sources/InterviewCopilot",
            linkerSettings: [
                // Incorpora Info.plist nell'eseguibile: necessario perche' macOS mostri
                // le richieste di permesso (microfono, riconoscimento vocale) anche
                // quando l'app viene avviata con `swift run` senza bundle .app.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist"
                ]),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Security"),
                .linkedFramework("CoreAudio")
            ]
        ),
        .testTarget(
            name: "CopilotCoreTests",
            dependencies: ["CopilotCore"],
            path: "Tests/CopilotCoreTests"
        )
    ]
)

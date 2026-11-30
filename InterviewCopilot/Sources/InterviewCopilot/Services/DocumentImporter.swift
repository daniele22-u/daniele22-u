import Foundation
import PDFKit
import CopilotCore

/// Estrae il testo dai documenti dell'utente. Tutto avviene in locale:
/// il testo viene inviato al provider AI solo come contesto delle risposte.
enum DocumentImporter {

    enum ImportError: LocalizedError {
        case unreadable(String)
        case empty(String)
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return "Impossibile leggere \(name)."
            case .empty(let name): return "\(name) non contiene testo estraibile (PDF scansionato? Serve un PDF con testo selezionabile)."
            case .unsupported(let ext): return "Formato .\(ext) non supportato. Usa PDF, TXT o MD."
            }
        }
    }

    static let supportedExtensions = ["pdf", "txt", "md", "markdown", "text"]

    static func importDocument(at url: URL, kind: DocumentKind) throws -> ContextDocument {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        let text: String
        switch ext {
        case "pdf":
            guard let pdf = PDFDocument(url: url) else { throw ImportError.unreadable(name) }
            text = pdf.string ?? ""
        case "txt", "md", "markdown", "text":
            if let s = try? String(contentsOf: url, encoding: .utf8) {
                text = s
            } else if let s = try? String(contentsOf: url, encoding: .isoLatin1) {
                text = s
            } else {
                throw ImportError.unreadable(name)
            }
        default:
            throw ImportError.unsupported(ext)
        }

        let cleaned = normalizeWhitespace(text)
        guard !cleaned.isEmpty else { throw ImportError.empty(name) }
        return ContextDocument(kind: kind, name: name, text: cleaned)
    }

    /// Compatta spazi e righe vuote multiple tipiche del testo estratto da PDF.
    static func normalizeWhitespace(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
        var out: [String] = []
        var emptyRun = 0
        for line in lines {
            if line.isEmpty {
                emptyRun += 1
                if emptyRun <= 1 { out.append("") }
            } else {
                emptyRun = 0
                out.append(line)
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

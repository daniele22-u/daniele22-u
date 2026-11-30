import Foundation
import CopilotCore

/// Persistenza locale in ~/Library/Application Support/InterviewCopilot.
/// Nessun file audio viene mai scritto su disco.
enum Persistence {

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("InterviewCopilot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var historyDirectory: URL {
        let dir = directory.appendingPathComponent("History", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var settingsURL: URL { directory.appendingPathComponent("settings.json") }
    private static var knowledgeBaseURL: URL { directory.appendingPathComponent("knowledge-base.json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: Impostazioni

    static func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let s = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return s
    }

    static func save(_ settings: AppSettings) {
        write(settings, to: settingsURL)
    }

    // MARK: Knowledge base

    static func loadKnowledgeBase() -> KnowledgeBase {
        guard let data = try? Data(contentsOf: knowledgeBaseURL),
              let kb = try? decoder.decode(KnowledgeBase.self, from: data) else {
            return .initial
        }
        return kb
    }

    static func save(_ kb: KnowledgeBase) {
        write(kb, to: knowledgeBaseURL)
    }

    // MARK: Cronologia

    struct SessionRecord: Codable {
        var startedAt: Date
        var endedAt: Date
        var entries: [QAEntry]
    }

    static func saveSession(_ record: SessionRecord) {
        guard !record.entries.isEmpty else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = historyDirectory.appendingPathComponent("session_\(formatter.string(from: record.startedAt)).json")
        write(record, to: url)
    }

    static func loadSessions() -> [SessionRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: historyDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(SessionRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    /// Elimina le sessioni piu' vecchie di `days` giorni.
    static func pruneHistory(olderThan days: Int) {
        let limit = Date().addingTimeInterval(-Double(max(days, 0)) * 86_400)
        let files = (try? FileManager.default.contentsOfDirectory(at: historyDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if date < limit { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Cancella tutta la cronologia salvata.
    static func deleteAllHistory() {
        try? FileManager.default.removeItem(at: historyDirectory)
    }

    // MARK: Helpers

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        do {
            let data = try encoder.encode(value)
            try data.write(to: url, options: [.atomic])
        } catch {
            NSLog("InterviewCopilot: salvataggio fallito \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}

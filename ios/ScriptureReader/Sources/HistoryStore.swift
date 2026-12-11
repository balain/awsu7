import Foundation

struct HistoryEntry: Codable, Hashable {
    var label: String
    var requested: Double
}

struct HistoryRow: Hashable {
    var label: String
    var cached: Bool
}

/// Reference history and passage cache, the native counterpart of the `scripture-reader` IndexedDB.
/// History entries and cached passages are independent: clearing cache keeps history and vice versa.
@MainActor
final class HistoryStore {
    private var history: [String: HistoryEntry] = [:]
    private var passages: [String: [Verse]] = [:]
    private let directory: URL
    private var historyURL: URL { directory.appending(path: "history.json") }
    private var passagesURL: URL { directory.appending(path: "passages.json") }
    private(set) var loadError: String?

    init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        directory = base.appending(path: "ScriptureReader", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: historyURL) {
                history = Dictionary(uniqueKeysWithValues: try JSONDecoder().decode([HistoryEntry].self, from: data).map { ($0.label, $0) })
            }
            if let data = try? Data(contentsOf: passagesURL) {
                passages = try JSONDecoder().decode([String: [Verse]].self, from: data)
            }
        } catch {
            loadError = "History or cache could not be opened on this device."
        }
    }

    private func persistHistory() throws {
        try JSONEncoder().encode(Array(history.values)).write(to: historyURL, options: .atomic)
    }

    private func persistPassages() throws {
        try JSONEncoder().encode(passages).write(to: passagesURL, options: .atomic)
    }

    func record(_ label: String, requested: Double) throws {
        history[label] = HistoryEntry(label: label, requested: requested)
        try persistHistory()
    }

    func cached(_ label: String) -> [Verse]? { passages[label] }

    func cache(_ verses: [Verse], for label: String) throws {
        passages[label] = verses
        try persistPassages()
    }

    var cacheCount: Int { passages.count }

    /// Most recent first. Returns up to `pageSize + 1` rows so callers can tell whether an older page exists.
    func page(_ index: Int, pageSize: Int) -> [HistoryRow] {
        history.values.sorted { $0.requested > $1.requested }
            .dropFirst(index * pageSize).prefix(pageSize + 1)
            .map { HistoryRow(label: $0.label, cached: passages[$0.label] != nil) }
    }

    func clearCache(_ labels: [String]) throws {
        for label in labels { passages[label] = nil }
        try persistPassages()
    }

    func clearAllCache() throws {
        passages.removeAll()
        try persistPassages()
    }

    func delete(_ label: String) throws -> HistoryEntry? {
        guard let entry = history.removeValue(forKey: label) else { return nil }
        try persistHistory()
        return entry
    }

    func restore(_ entry: HistoryEntry) throws {
        if history[entry.label] == nil { history[entry.label] = entry }
        try persistHistory()
    }
}

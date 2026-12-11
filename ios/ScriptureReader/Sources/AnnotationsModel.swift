import Foundation
import SwiftUI

/// A highlight, bookmark or note on one verse, keyed `book:chapter:verse`, or a tombstone
/// (`deleted`) for a verse that has none now. Same shape as the web's `annotations` store.
struct AnnotationRecord: Codable, Equatable {
    var ref: String
    var label: String?
    var highlight: String?
    var bookmarked: Int?
    var note: String?
    var updated: Int?
    var deleted: Bool?

    var isEmpty: Bool { highlight == nil && bookmarked == nil && note == nil }

    static func ref(_ bookId: Int, _ chapter: Int, _ verse: Int) -> String { "\(bookId):\(chapter):\(verse)" }
}

enum HighlightColor: String, CaseIterable, Identifiable {
    case yellow, green, blue, pink
    var id: Self { self }

    /// `--highlight-*` in styles.css.
    var color: Color {
        switch self {
        case .yellow: Color(light: 0xfbeea0, dark: 0x5b5017)
        case .green: Color(light: 0xcdebd0, dark: 0x24502e)
        case .blue: Color(light: 0xcfe2fa, dark: 0x213f63)
        case .pink: Color(light: 0xf8d2e2, dark: 0x5d2843)
        }
    }
}

/// The verse whose menu is open, and the later verses of its passage a highlight can run through.
struct VerseMenuTarget: Identifiable {
    var ref: String
    var label: String
    var later: [(ref: String, label: String)]
    var id: String { ref }
}

/// Port of annotations.js. Marks are kept on this device and, with the Session Notes key in the
/// Keychain, synced through `/api/session-notes/annotations`. Each change is stamped `updated`
/// and queued, one entry per verse holding the record or a tombstone, until the server has it.
/// The newest version of a verse wins on both sides.
@MainActor @Observable
final class AnnotationsModel {
    private(set) var records: [String: AnnotationRecord] = [:]
    var menu: VerseMenuTarget?
    var syncStatus = ""
    var syncStatusIsError = false
    var saveError: String?

    private var queue: [String: AnnotationRecord] = [:]
    private let fileURL: URL
    private let client: @MainActor () -> APIClient
    private let loadKey: () -> String
    private var syncTimer: Task<Void, Never>?
    private var syncing = false
    private var syncAgain = false

    private struct Stored: Codable {
        var records: [AnnotationRecord]
        var queue: [AnnotationRecord]
    }

    init(client: @escaping @MainActor () -> APIClient, loadKey: @escaping () -> String = KeyStore.load, directory: URL? = nil) {
        self.client = client
        self.loadKey = loadKey
        let base = directory ?? (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                              appropriateFor: nil, create: true))?
            .appending(path: "ScriptureReader", directoryHint: .isDirectory) ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appending(path: "annotations.json")
        if let data = try? Data(contentsOf: fileURL), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            records = Dictionary(stored.records.map { ($0.ref, $0) }) { _, last in last }
            queue = Dictionary(stored.queue.map { ($0.ref, $0) }) { _, last in last }
        }
    }

    func record(_ bookId: Int, _ chapter: Int, _ verse: Int) -> AnnotationRecord? {
        records[AnnotationRecord.ref(bookId, chapter, verse)]
    }

    func highlight(_ bookId: Int, _ chapter: Int, _ verse: Int) -> Color? {
        record(bookId, chapter, verse)?.highlight.flatMap(HighlightColor.init)?.color
    }

    var pendingCount: Int { queue.count }

    private func persist() {
        do {
            let stored = Stored(records: records.values.sorted { $0.ref < $1.ref }, queue: queue.values.sorted { $0.ref < $1.ref })
            try JSONEncoder().encode(stored).write(to: fileURL, options: .atomic)
            saveError = nil
        } catch {
            saveError = "Could not save highlights, bookmarks and notes on this device. They last until the app closes."
        }
    }

    // MARK: Changes

    func setHighlight(_ ref: String, label: String, _ color: HighlightColor?) {
        save(ref, label: label) { $0.highlight = color?.rawValue }
    }

    func toggleBookmark(_ ref: String, label: String) {
        let marked = records[ref]?.bookmarked != nil
        save(ref, label: label) { $0.bookmarked = marked ? nil : Self.now() }
    }

    /// Clearing the text deletes the note.
    func setNote(_ ref: String, label: String, _ text: String) {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note != (records[ref]?.note ?? "") else { return }
        save(ref, label: label) { $0.note = note.isEmpty ? nil : Self.limitNote(note) }
    }

    /// The server allows 500 UTF-16 code units (JavaScript's `length`); this keeps whole characters.
    static func limitNote(_ text: String) -> String {
        var units = 0
        var result = ""
        for character in text {
            units += character.utf16.count
            if units > 500 { break }
            result.append(character)
        }
        return result
    }

    private func save(_ ref: String, label: String, _ change: (inout AnnotationRecord) -> Void) {
        var next = records[ref] ?? AnnotationRecord(ref: ref)
        next.label = label
        change(&next)
        next.updated = Self.now()
        if next.isEmpty {
            records[ref] = nil
            queue[ref] = AnnotationRecord(ref: ref, updated: next.updated, deleted: true)
        } else {
            records[ref] = next
            queue[ref] = next
        }
        persist()
        scheduleSync()
    }

    static func now() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

    // MARK: Sync

    private func scheduleSync() {
        syncTimer?.cancel()
        syncTimer = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await sync()
        }
    }

    private struct RecordList: Codable { var records: [AnnotationRecord] }

    func sync() async {
        let key = loadKey()
        guard !key.isEmpty else {
            setSync("Not synced: open Session Notes and enter the access key to sync marks with the server. Your marks are kept on this device.")
            return
        }
        if syncing {
            syncAgain = true
            return
        }
        syncing = true
        defer {
            syncing = false
            if syncAgain {
                syncAgain = false
                Task { await sync() }
            }
        }
        let api = client()
        do {
            // Batches stay well under the server's limits (10,000 records, 2 MB), and each one is
            // acknowledged as it lands, so a large offline backlog can't stall sync.
            let queued = queue.values.sorted { $0.ref < $1.ref }
            var remote: [AnnotationRecord] = []
            var index = 0
            repeat {
                let sent = Array(queued[index..<min(index + 500, queued.count)])
                let (data, status) = try await api.data(
                    "api/session-notes/annotations", method: "PUT", body: try JSONEncoder().encode(RecordList(records: sent)),
                    headers: ["Authorization": "Bearer " + key, "Content-Type": "application/json"], timeout: 15)
                guard (200..<300).contains(status), let list = try? JSONDecoder().decode(RecordList.self, from: data) else {
                    throw HTTPError(status: status, body: try? JSONDecoder().decode(APIErrorBody.self, from: data))
                }
                // A verse changed again while this was in flight stays queued.
                for record in sent where queue[record.ref] == record { queue[record.ref] = nil }
                remote = list.records
                index += 500
            } while index < queued.count
            applyRemote(remote)
            persist()
            setSync("Synced with this server at " + Date().formatted(date: .omitted, time: .shortened) + ".")
        } catch let error as HTTPError {
            // Nothing local is removed on a failed sync; changes not yet confirmed stay queued.
            persist()
            setSync(error.status == 401 ? "Not synced: the server did not accept the Session Notes access key. Your marks are kept on this device."
                    : error.status == 429 || error.status == 503 ? (error.body?.error ?? "Could not sync with the server.") + " Your marks are kept on this device."
                    : "Could not sync with the server. Your marks are kept on this device, and sync will try again after the next change.",
                    error: true)
        } catch {
            persist()
            let offline = (error as? URLError).map { [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains($0.code) } ?? false
            setSync(offline ? "You’re offline. Your marks are kept on this device and sync after the next change or when you return to the app."
                    : "Could not sync with the server. Your marks are kept on this device, and sync will try again after the next change.",
                    error: true)
        }
    }

    private func setSync(_ message: String, error: Bool = false) {
        syncStatus = message
        syncStatusIsError = error
    }

    /// Takes each verse from the server whose version is newer than this device's.
    func applyRemote(_ remote: [AnnotationRecord]) {
        for record in remote where queue[record.ref] == nil {
            let local = records[record.ref]
            guard let local else {
                if record.deleted != true { records[record.ref] = record }
                continue
            }
            guard (record.updated ?? 0) > (local.updated ?? 0) else { continue }
            records[record.ref] = record.deleted == true ? nil : record
        }
    }
}

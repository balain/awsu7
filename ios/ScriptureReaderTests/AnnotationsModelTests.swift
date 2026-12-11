import XCTest
@testable import ScriptureReader

@MainActor
final class AnnotationsModelTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func model(server: String = "http://127.0.0.1:9", key: String = "") -> AnnotationsModel {
        let api = APIClient(baseURL: URL(string: server)!)
        return AnnotationsModel(client: { api }, loadKey: { key }, directory: directory)
    }

    func testNewestVersionOfAVerseWins() {
        let annotations = model()
        annotations.setHighlight("43:3:16", label: "John 3:16", .yellow)
        let local = annotations.records["43:3:16"]!
        annotations.applyRemote([AnnotationRecord(ref: "43:3:17", label: "John 3:17", bookmarked: 5, updated: 1)])
        XCTAssertEqual(annotations.records["43:3:17"]?.bookmarked, 5)
        // A queued local change is kept over anything the server sends for that verse.
        annotations.applyRemote([AnnotationRecord(ref: "43:3:16", label: "John 3:16", highlight: "pink", updated: local.updated! + 1)])
        XCTAssertEqual(annotations.records["43:3:16"]?.highlight, "yellow")
        // An older server version doesn't replace a newer local one; a newer one, or its removal, does.
        annotations.applyRemote([AnnotationRecord(ref: "43:3:17", label: "John 3:17", highlight: "blue", updated: 0)])
        XCTAssertNil(annotations.records["43:3:17"]?.highlight)
        annotations.applyRemote([AnnotationRecord(ref: "43:3:17", label: "John 3:17", highlight: "blue", updated: 2)])
        XCTAssertEqual(annotations.records["43:3:17"]?.highlight, "blue")
        annotations.applyRemote([AnnotationRecord(ref: "43:3:17", updated: 3, deleted: true)])
        XCTAssertNil(annotations.records["43:3:17"])
    }

    func testMarksAreKeptOnTheDevice() {
        let annotations = model()
        annotations.toggleBookmark("1:1:1", label: "Genesis 1:1")
        annotations.setNote("1:1:1", label: "Genesis 1:1", "  In the beginning  ")
        let reopened = model()
        XCTAssertNotNil(reopened.records["1:1:1"]?.bookmarked)
        XCTAssertEqual(reopened.records["1:1:1"]?.note, "In the beginning")
        XCTAssertEqual(reopened.pendingCount, 1)
    }

    func testNoteFitsTheServersUTF16Limit() {
        let annotations = model()
        annotations.setNote("1:1:1", label: "Genesis 1:1", String(repeating: "🙂", count: 300))
        let note = annotations.records["1:1:1"]!.note!
        XCTAssertEqual(note.utf16.count, 500)
        XCTAssertEqual(note, String(repeating: "🙂", count: 250))
    }

    func testUnreachableServerKeepsMarksAndSaysSo() async {
        let annotations = model(key: "some-key")
        annotations.setHighlight("1:1:1", label: "Genesis 1:1", .green)
        await annotations.sync()
        XCTAssertTrue(annotations.syncStatusIsError)
        XCTAssertTrue(annotations.syncStatus.contains("kept on this device"), annotations.syncStatus)
        XCTAssertEqual(annotations.records["1:1:1"]?.highlight, "green")
        XCTAssertEqual(annotations.pendingCount, 1)
    }

    // MARK: Against a running server

    /// Set `TEST_RUNNER_ANNOTATIONS_SERVER` and `TEST_RUNNER_ANNOTATIONS_KEY` to run these against
    /// `node server.js` started with `SESSION_NOTES_KEY` and a scratch `SESSION_NOTES_DB_PATH`.
    private func live() throws -> (server: String, key: String) {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["ANNOTATIONS_SERVER"], let key = env["ANNOTATIONS_KEY"] else {
            throw XCTSkip("No ANNOTATIONS_SERVER")
        }
        return (server, key)
    }

    private func serverRecords(_ server: String, _ key: String, put: [[String: Any]] = []) async throws -> [String: [String: Any]] {
        var request = URLRequest(url: URL(string: server)!.appending(path: "api/session-notes/annotations"))
        request.httpMethod = "PUT"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["records": put])
        let (data, _) = try await URLSession.shared.data(for: request)
        let records = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["records"] as? [[String: Any]])
        return Dictionary(records.map { ($0["ref"] as! String, $0) }) { _, last in last }
    }

    func testLiveSyncBothWays() async throws {
        let (server, key) = try live()
        let now = AnnotationsModel.now()
        // A mark made in the web reader appears here after a sync.
        _ = try await serverRecords(server, key, put: [
            ["ref": "43:3:16", "label": "John 3:16", "highlight": "green", "note": "From the web", "updated": now],
        ])
        let annotations = model(server: server, key: key)
        await annotations.sync()
        XCTAssertFalse(annotations.syncStatusIsError, annotations.syncStatus)
        XCTAssertEqual(annotations.records["43:3:16"]?.highlight, "green")
        XCTAssertEqual(annotations.records["43:3:16"]?.note, "From the web")

        // A mark made here reaches the server.
        // (A highlight rather than a bookmark toggle, so whatever the server already holds can't flip it.)
        annotations.setHighlight("43:3:17", label: "John 3:17", .pink)
        await annotations.sync()
        XCTAssertEqual(annotations.pendingCount, 0)
        var remote = try await serverRecords(server, key)
        XCTAssertEqual(remote["43:3:17"]?["highlight"] as? String, "pink")

        // Removing a mark here removes it on the server.
        annotations.setHighlight("43:3:16", label: "John 3:16", nil)
        annotations.setNote("43:3:16", label: "John 3:16", "")
        await annotations.sync()
        remote = try await serverRecords(server, key)
        XCTAssertEqual(remote["43:3:16"]?["deleted"] as? Bool, true)

        // Removing a mark on the web removes it here.
        _ = try await serverRecords(server, key, put: [["ref": "43:3:17", "updated": AnnotationsModel.now() + 1000, "deleted": true]])
        await annotations.sync()
        XCTAssertNil(annotations.records["43:3:17"])
    }

    func testLiveWrongKeyKeepsMarksAndSaysSo() async throws {
        let (server, _) = try live()
        let annotations = model(server: server, key: "wrong-key")
        annotations.setHighlight("1:1:2", label: "Genesis 1:2", .pink)
        await annotations.sync()
        XCTAssertTrue(annotations.syncStatus.contains("did not accept the Session Notes access key"), annotations.syncStatus)
        XCTAssertEqual(annotations.records["1:1:2"]?.highlight, "pink")
        XCTAssertEqual(annotations.pendingCount, 1)
    }
}

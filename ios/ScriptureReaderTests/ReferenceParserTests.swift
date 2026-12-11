import XCTest
@testable import ScriptureReader

final class ReferenceParserTests: XCTestCase {
    /// The parser examples shared with the web app's tests (`reference-cases.json` at the repo root).
    private struct Cases: Decodable {
        struct Parse: Decodable {
            let input: String
            let label: String?
            let bookId: Int?
            let spans: [VerseSpan]?
            let error: String?
        }
        struct Split: Decodable {
            let input: String
            let references: [String]
        }
        let parse: [Parse]
        let split: [Split]
        // `shorthand` cases are skipped: the iOS app doesn't expand shorthand such as `:18` or `ch 4`.
    }

    private func loadCases() throws -> Cases {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference-cases", withExtension: "json"))
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    func testSharedParseCases() throws {
        let cases = try loadCases().parse
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            if let error = item.error {
                XCTAssertThrowsError(try ReferenceParser.parse(item.input), item.input) { thrown in
                    XCTAssertEqual((thrown as? ReferenceError)?.message, error, item.input)
                }
            } else {
                let reference = try ReferenceParser.parse(item.input)
                XCTAssertEqual(reference.label, item.label, item.input)
                XCTAssertEqual(reference.bookId, item.bookId, item.input)
                XCTAssertEqual(reference.spans, item.spans, item.input)
            }
        }
    }

    func testSharedSplitCases() throws {
        let cases = try loadCases().split
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(ReferenceParser.split(item.input), item.references, item.input)
        }
    }

    func testMergeVerseSpans() {
        XCTAssertEqual(mergeVerseSpans([.init(start: 5, end: 3), .init(start: 1, end: 2), .init(start: 4, end: 8)]),
                       [.init(start: 1, end: 2), .init(start: 3, end: 8)])
    }

    func testNotesSpanEncodesNullEnd() throws {
        let data = try JSONEncoder().encode(VerseSpan(startChapter: 1, start: 1, endChapter: 1, end: nil))
        XCTAssertTrue(String(data: data, encoding: .utf8)!.contains("\"end\":null"))
    }

    @MainActor func testServerURLNormalization() {
        XCTAssertEqual(ReaderModel.normalizedServerURL("mbp.tail1234.ts.net")?.absoluteString, "http://mbp.tail1234.ts.net:3000")
        XCTAssertEqual(ReaderModel.normalizedServerURL(" 100.64.0.1:3000/ ")?.absoluteString, "http://100.64.0.1:3000")
        XCTAssertEqual(ReaderModel.normalizedServerURL("https://mbp.tail1234.ts.net")?.absoluteString, "https://mbp.tail1234.ts.net")
        XCTAssertNil(ReaderModel.normalizedServerURL(""))
    }
}

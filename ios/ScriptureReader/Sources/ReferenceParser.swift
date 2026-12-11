import Foundation

struct VerseSpan: Codable, Hashable {
    var startChapter: Int
    var start: Int
    var endChapter: Int
    /// `nil` means through the end of `endChapter`.
    var end: Int?

    enum CodingKeys: String, CodingKey { case startChapter, start, endChapter, end }

    init(startChapter: Int, start: Int, endChapter: Int, end: Int?) {
        self.startChapter = startChapter
        self.start = start
        self.endChapter = endChapter
        self.end = end
    }

    /// The notes server requires an explicit `null` end for whole-chapter spans.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(startChapter, forKey: .startChapter)
        try c.encode(start, forKey: .start)
        try c.encode(endChapter, forKey: .endChapter)
        try c.encode(end, forKey: .end)
    }
}

struct ParsedReference: Hashable {
    let bookId: Int
    let label: String
    let spans: [VerseSpan]
}

struct ReferenceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Port of `splitReferences` and `parseReference` from app.js.
enum ReferenceParser {
    private static func normalizeBook(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: #"[\s.]+"#, with: "", options: .regularExpression)
    }

    private static let aliases: [String: Book] = {
        var map: [String: Book] = [:]
        for book in Books.all {
            for alias in [book.code, book.name] + book.aliases {
                map[normalizeBook(alias)] = book
            }
        }
        return map
    }()

    private static let splitter = try! NSRegularExpression(pattern: #"[;\n]+|,(?=\s*(?:[1-3]\s*)?\p{L})"#)
    private static let referencePattern = try! NSRegularExpression(
        pattern: #"^(.+?)\s*(\d{1,3})(?:\s*-\s*(\d{1,3}))?(?:\s*:\s*(.*))?$"#, options: [.dotMatchesLineSeparators])
    private static let rangePattern = try! NSRegularExpression(
        pattern: #"^(?:(\d{1,3})\s*:\s*)?(\d{1,3})(?:\s*-\s*(?:(\d{1,3})\s*:\s*)?(\d{1,3}))?$"#)
    private static let ordinalPatterns: [(Int, NSRegularExpression)] = [
        (1, "first|1st|i"), (2, "second|2nd|ii"), (3, "third|3rd|iii"),
    ].map { ($0.0, try! NSRegularExpression(pattern: "^(?:" + $0.1 + #")[.\s]+"#)) }

    static func split(_ raw: String) -> [String] {
        let ns = raw as NSString
        var parts: [String] = []
        var previous = 0
        for match in splitter.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: NSRange(location: previous, length: match.range.location - previous)))
            previous = match.range.location + match.range.length
        }
        parts.append(ns.substring(from: previous))
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in string: String) -> String? {
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return (string as NSString).substring(with: range)
    }

    static func parse(_ input: String) throws -> ParsedReference {
        let text = input.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        guard let match = referencePattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else {
            throw ReferenceError(message: "Enter a book and chapter, such as John 3 or John 3:16.")
        }
        var bookName = group(match, 1, in: text)!.trimmingCharacters(in: .whitespaces).lowercased()
        for (number, pattern) in ordinalPatterns {
            bookName = pattern.stringByReplacingMatches(
                in: bookName, range: NSRange(location: 0, length: (bookName as NSString).length), withTemplate: "\(number) ")
        }
        let normalized = normalizeBook(bookName)
        let possible = Books.all.filter { normalizeBook($0.name).hasPrefix(normalized) }
        guard let book = aliases[normalized] ?? (normalized.count >= 2 && possible.count == 1 ? possible[0] : nil) else {
            throw ReferenceError(message: "Use a full book name or an unambiguous abbreviation.")
        }

        let firstChapter = Int(group(match, 2, in: text)!)!
        let secondChapter = group(match, 3, in: text).flatMap(Int.init)
        if firstChapter < 1 || firstChapter > book.chapters ||
            (secondChapter.map { $0 < firstChapter || $0 > book.chapters } ?? false) {
            throw ReferenceError(message: "This chapter is outside the book’s range.")
        }
        let verseInput = group(match, 4, in: text)
        if let secondChapter {
            if let verseInput, !verseInput.isEmpty {
                throw ReferenceError(message: "Use chapter:verse-chapter:verse for cross-chapter verse ranges.")
            }
            let label = book.name + " \(firstChapter)" + (secondChapter == firstChapter ? "" : "-\(secondChapter)")
            return ParsedReference(bookId: book.id, label: label,
                                   spans: [VerseSpan(startChapter: firstChapter, start: 1, endChapter: secondChapter, end: nil)])
        }
        let label = book.name + " \(firstChapter)"
        guard let verseInput, !verseInput.isEmpty else {
            return ParsedReference(bookId: book.id, label: label,
                                   spans: [VerseSpan(startChapter: firstChapter, start: 1, endChapter: firstChapter, end: nil)])
        }
        var spans: [VerseSpan] = []
        var labels: [String] = []
        var chapter = firstChapter
        for item in verseInput.split(separator: ",", omittingEmptySubsequences: false) {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let range = rangePattern.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)),
                  !(spans.isEmpty && group(range, 1, in: trimmed) != nil) else {
                throw ReferenceError(message: "Use a verse number, comma-separated verses, or a range.")
            }
            let startChapter = group(range, 1, in: trimmed).flatMap(Int.init) ?? chapter
            let endChapter = group(range, 3, in: trimmed).flatMap(Int.init) ?? startChapter
            let start = Int(group(range, 2, in: trimmed)!)!
            let end = Int(group(range, 4, in: trimmed) ?? group(range, 2, in: trimmed)!)!
            if startChapter < 1 || endChapter > book.chapters || start < 1 || end < 1 ||
                endChapter < startChapter || (endChapter == startChapter && end < start) {
                throw ReferenceError(message: "Check the chapter and verse numbers and the order of the range.")
            }
            labels.append((startChapter == chapter ? "" : "\(startChapter):") + "\(start)" +
                (endChapter != startChapter ? "-\(endChapter):\(end)" : end != start ? "-\(end)" : ""))
            spans.append(VerseSpan(startChapter: startChapter, start: start, endChapter: endChapter, end: end))
            chapter = endChapter
        }
        return ParsedReference(bookId: book.id, label: label + ":" + labels.joined(separator: ", "), spans: spans)
    }

    /// True when two references share at least one verse (from session-notes.js `overlaps`).
    static func overlaps(_ left: (bookId: Int, spans: [VerseSpan]), _ right: (bookId: Int, spans: [VerseSpan])) -> Bool {
        guard left.bookId == right.bookId else { return false }
        return left.spans.contains { a in
            right.spans.contains { b in
                a.startChapter * 1000 + a.start <= b.endChapter * 1000 + (b.end ?? 999) &&
                    b.startChapter * 1000 + b.start <= a.endChapter * 1000 + (a.end ?? 999)
            }
        }
    }
}

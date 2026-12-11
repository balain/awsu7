import Foundation

struct CrossReferenceCounts: Codable, Hashable {
    var total: Int
    var bookCount: Int
}

/// The chapter API's verse record. Also the cached passage format.
struct Verse: Codable, Hashable {
    var chapter: Int
    var number: Int
    var english: String?
    var original: String?
    var language: String?
    var lxx: String?
    /// Absent (not loaded) is distinct from `null` (unavailable). Encoded as `crossReferenceState`.
    var crossReferenceCounts: CrossReferenceCounts?
    var crossReferencesUnavailable: Bool = false

    enum CodingKeys: String, CodingKey { case chapter, number, english, original, language, lxx, crossReferenceCounts }

    init(chapter: Int, number: Int, english: String? = nil, original: String? = nil,
         language: String? = nil, lxx: String? = nil) {
        self.chapter = chapter
        self.number = number
        self.english = english
        self.original = original
        self.language = language
        self.lxx = lxx
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chapter = try c.decode(Int.self, forKey: .chapter)
        number = try c.decode(Int.self, forKey: .number)
        // The chapter API maps each translation ID to its text; cached passages hold the NASB string.
        if let text = try? c.decodeIfPresent(String.self, forKey: .english) {
            english = text
        } else {
            english = try c.decodeIfPresent([String: String?].self, forKey: .english)?["NASB"] ?? nil
        }
        original = try c.decodeIfPresent(String.self, forKey: .original)
        language = try c.decodeIfPresent(String.self, forKey: .language)
        lxx = try c.decodeIfPresent(String.self, forKey: .lxx)
        if c.contains(.crossReferenceCounts) {
            crossReferenceCounts = try c.decodeIfPresent(CrossReferenceCounts.self, forKey: .crossReferenceCounts)
            crossReferencesUnavailable = crossReferenceCounts == nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(chapter, forKey: .chapter)
        try c.encode(number, forKey: .number)
        try c.encodeIfPresent(english, forKey: .english)
        try c.encodeIfPresent(original, forKey: .original)
        try c.encodeIfPresent(language, forKey: .language)
        try c.encodeIfPresent(lxx, forKey: .lxx)
        try c.encodeIfPresent(crossReferenceCounts, forKey: .crossReferenceCounts)
    }
}

// MARK: Search

struct EditionEvidence: Codable, Hashable {
    var positions: [Int]?
    var offsets: [Int]?
    var ranges: [[Int]]?
}

struct SearchMatch: Codable, Hashable {
    var bookId: Int
    var chapter: Int
    var verse: Int
    var text: String?
    var highlights: [[Int]]?
    var original: String?
    var language: String?
    var lxx: String?
    var editions: [String: EditionEvidence]?

    var englishHighlights: [[Int]] { highlights ?? editions?["NAS95"]?.ranges ?? [] }
}

struct SearchResponse: Codable {
    var edition: String?
    var page: Int
    var pageSize: Int
    var total: Int
    var matches: [SearchMatch]
}

struct APIErrorBody: Codable {
    var error: String?
    var field: String?
    var offset: Int?
}

// MARK: Cross-references

struct BookCount: Codable, Hashable {
    var bookId: Int
    var count: Int
}

struct CrossReferenceTarget: Codable, Hashable {
    var bookId: Int
    var chapter: Int
    var startVerse: Int
    var endVerse: Int
    var excerpt: String?
}

struct CrossReferencePage: Codable {
    var page: Int
    var pageSize: Int
    var total: Int
    var filteredTotal: Int
    var books: [BookCount]
    var targets: [CrossReferenceTarget]
}

// MARK: Words

struct DictionarySource: Codable, Hashable {
    var source: String
    var definitions: [String]
    var attribution: String?
    var url: String?
    var license: String?
    var changes: String?
}

struct WordDetails: Codable {
    var form: String
    var reference: String
    var edition: String
    var language: String
    var matched: Bool
    var surface: String?
    var lemma: String?
    var strong: String?
    var translit: String?
    var gloss: String?
    var morph: String?
    var definitions: [DictionarySource]?
}

struct UsageBook: Codable, Hashable {
    var bookId: Int
    var book: String
    var occurrences: Int
    var exactForm: Int
}

struct WordUsage: Codable {
    var basis: String
    var occurrences: Int
    var exactForm: Int
    var byBook: [UsageBook]
}

struct OccurrenceVerse: Codable {
    var chapter: Int
    var verse: Int
    var offsets: [Int]
}

struct WordOccurrences: Codable {
    var form: String
    var edition: String
    var corpus: String
    var verses: [OccurrenceVerse]
}

// MARK: Interlinear

struct InterlinearWord: Codable, Hashable {
    var surface: String
    var start: Int
    var end: Int
    var wordNum: Int
    var lemma: String?
    var grammar: String?
    var grammarFull: String?
    var english: String?
    var groupIds: [String]?
}

struct InterlinearVerse: Codable, Hashable {
    var verse: Int
    var text: String
    var words: [InterlinearWord]
}

struct AlignmentSource: Codable, Hashable {
    var ref: [Int]
    var wordNum: Int
}

struct AlignmentSpan: Codable, Hashable {
    var ref: [Int]
    var start: Int
    var end: Int
}

struct AlignmentGroup: Codable, Hashable {
    var relation: String?
    var text: String
    var sources: [AlignmentSource]
    var spans: [AlignmentSpan]
}

struct InterlinearChapter: Codable {
    var english: String
    var verses: [InterlinearVerse]
    var releaseId: String?
    var groups: [String: AlignmentGroup]?
    var targetTexts: [String: String]?

    func verse(_ number: Int) -> InterlinearVerse? { verses.first { $0.verse == number } }
}

// MARK: Corpus

enum Corpus: String, CaseIterable, Hashable {
    case WLC, LXX, GNT

    var isHebrew: Bool { self == .WLC }
}

/// Identifies one tapped original-language word: `/api/words/{corpus}/{book}/{chapter}/{verse}/{offset}`.
struct WordPath: Hashable, Identifiable {
    var corpus: Corpus
    var bookId: Int
    var chapter: Int
    var verse: Int
    var offset: Int

    var id: String { path }
    var path: String { "\(corpus.rawValue)/\(bookId)/\(chapter)/\(verse)/\(offset)" }
    var url: URL { URL(string: "word://\(path)")! }

    init(corpus: Corpus, bookId: Int, chapter: Int, verse: Int, offset: Int) {
        self.corpus = corpus
        self.bookId = bookId
        self.chapter = chapter
        self.verse = verse
        self.offset = offset
    }

    init?(url: URL) {
        guard url.scheme == "word", let host = url.host() else { return nil }
        let parts = [host] + url.pathComponents.filter { $0 != "/" }
        guard parts.count == 5, let corpus = Corpus(rawValue: parts[0]) else { return nil }
        let numbers = parts.dropFirst().compactMap(Int.init)
        guard numbers.count == 4 else { return nil }
        self.init(corpus: corpus, bookId: numbers[0], chapter: numbers[1], verse: numbers[2], offset: numbers[3])
    }
}

import Foundation

struct HTTPError: LocalizedError {
    let status: Int
    let body: APIErrorBody?
    var errorDescription: String? { body?.error ?? "Request failed (\(status))." }
}

/// Talks to the Scripture Reader Node server (`server.js`). All routes mirror the web client.
final class APIClient: @unchecked Sendable {
    var baseURL: URL
    private let session: URLSession
    private let decoder = JSONDecoder()

    init(baseURL: URL) {
        self.baseURL = baseURL
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 12
        session = URLSession(configuration: config)
    }

    func url(_ path: String, query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // Keep "+" literal-safe for the server's URLSearchParams.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    func data(_ path: String, query: [String: String] = [:], method: String = "GET",
              body: Data? = nil, headers: [String: String] = [:], timeout: TimeInterval = 12) async throws -> (Data, Int) {
        var request = URLRequest(url: url(path, query: query), timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String, query: [String: String] = [:]) async throws -> T {
        let (data, status) = try await data(path, query: query)
        guard (200..<300).contains(status) else {
            throw HTTPError(status: status, body: try? decoder.decode(APIErrorBody.self, from: data))
        }
        return try decoder.decode(T.self, from: data)
    }

    // MARK: Routes

    func chapter(_ bookId: Int, _ chapter: Int) async throws -> [Verse] {
        try await get([Verse].self, "api/chapters/\(bookId)/\(chapter)")
    }

    func verseCounts() async throws -> [[Int]] {
        try await get([[Int]].self, "api/verse-counts")
    }

    func chapterCrossReferenceCounts(_ bookId: Int, _ chapter: Int) async throws -> [String: CrossReferenceCounts] {
        try await get([String: CrossReferenceCounts].self, "api/cross-references/\(bookId)/\(chapter)")
    }

    func crossReferences(_ bookId: Int, _ chapter: Int, _ verse: Int, page: Int, book: Int?) async throws -> CrossReferencePage {
        var query = ["page": String(page)]
        if let book { query["book"] = String(book) }
        return try await get(CrossReferencePage.self, "api/cross-references/\(bookId)/\(chapter)/\(verse)", query: query)
    }

    func word(_ path: WordPath) async throws -> WordDetails {
        try await get(WordDetails.self, "api/words/" + path.path)
    }

    func usage(_ path: WordPath) async throws -> WordUsage {
        try await get(WordUsage.self, "api/words/" + path.path + "/usage")
    }

    func occurrences(_ path: WordPath, book: Int, exact: Bool) async throws -> WordOccurrences {
        try await get(WordOccurrences.self, "api/words/" + path.path + "/occurrences/\(book)/" + (exact ? "exact" : "all"))
    }

    func interlinear(_ corpus: Corpus, _ bookId: Int, _ chapter: Int, english: String) async throws -> InterlinearChapter {
        try await get(InterlinearChapter.self, "api/interlinear/\(corpus.rawValue)/\(bookId)/\(chapter)", query: ["english": english])
    }

    /// Reads the NAS95 alignment release the server injects into the reader HTML.
    func alignmentRelease() async -> String {
        guard let (data, status) = try? await data(""), status == 200,
              let html = String(data: data, encoding: .utf8),
              let range = html.range(of: #"data-nas95-alignment="([^"]*)""#, options: .regularExpression) else { return "" }
        return String(html[range]).replacingOccurrences(of: "data-nas95-alignment=", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}

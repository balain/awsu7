import SwiftUI

enum EntryMode: String, CaseIterable {
    case reference, search, cross

    var shortLabel: String {
        switch self {
        case .reference: "Ref"
        case .search: "Text"
        case .cross: "Cross"
        }
    }

    var placeholder: String {
        switch self {
        case .reference: "John 3; Gen 1:1–3"
        case .search: "e.g. \"light shines\""
        case .cross: "WLC:@H7225 AND NAS95:beginning"
        }
    }

    var help: String {
        self == .cross ? "Same verse. Try GNT:(@πιστεύω >2 @εἰς) AND NAS95:\"believe in\"." : "Use double quotes for a phrase."
    }
}

struct TargetRange: Hashable {
    var chapter: Int
    var startVerse: Int
    var endVerse: Int
}

struct OccurrenceHighlights: Hashable {
    var corpus: Corpus
    var byVerse: [String: Set<Int>]
}

struct PassageBlock: Identifiable, Hashable {
    let id = UUID()
    var label: String
    var bookId: Int
    var verses: [Verse]
    var expanded = true
    var occurrenceHighlights: OccurrenceHighlights?
    var searchMatch: SearchMatch?
    var targetRange: TargetRange?

    var crossChapter: Bool { verses.first?.chapter != verses.last?.chapter }

    func isTarget(_ verse: Verse) -> Bool {
        if let searchMatch, searchMatch.chapter == verse.chapter, searchMatch.verse == verse.number { return true }
        if let targetRange, targetRange.chapter == verse.chapter,
           (targetRange.startVerse...targetRange.endVerse).contains(verse.number) { return true }
        return false
    }

    static func rowID(_ block: UUID, _ verse: Verse) -> String { "\(block)-\(verse.chapter)-\(verse.number)" }
}

enum ResultItem: Identifiable, Hashable {
    case passage(PassageBlock)
    case error(String)
    case empty(String)

    var id: String {
        switch self {
        case .passage(let block): block.id.uuidString
        case .error(let message): "error-" + message
        case .empty(let message): "empty-" + message
        }
    }
}

struct ActiveSearch {
    var query: String
    var book: Int?
    var mode: EntryMode
    var response: SearchResponse
    var selected: Int?
}

/// One open cross-reference panel beneath a verse.
struct CrossReferenceState {
    var bookId: Int
    var chapter: Int
    var verse: Int
    var blockID: UUID
    var bookFilter: Int?
    var page = 0
    var total: Int?
    var filteredTotal = 0
    var pageSize = 0
    var counts: [BookCount] = []
    var targets: [CrossReferenceTarget] = []
    var loading = false
    var error: String?
    var navigation = ""
    var task: Task<Void, Never>?

    var key: String { "\(blockID)-\(chapter)-\(verse)" }
}

/// Snapshot taken before following a cross-reference so "Back to cross-references" can restore it.
struct ReaderSnapshot {
    var items: [ResultItem]
    var status: String
    var miniText: String?
    var heading: String
    var backToSearchVisible: Bool
    var crossReferences: CrossReferenceState
    var showingSearch: Bool
    var scrollTarget: String
}

@MainActor @Observable
final class ReaderModel {
    let preferences: Preferences
    let history = HistoryStore()
    private(set) var api: APIClient

    // Entry
    var entryMode: EntryMode = .reference
    var input = "" {
        didSet {
            if input != oldValue, let task = crossSearchTask {
                task.cancel()
                crossSearchTask = nil
            }
        }
    }
    var searchBook: Int?
    var miniOverride: String?

    // Reader
    var busy = false
    var status = ""
    var heading = "Passages"
    var items: [ResultItem] = [.empty("Look up a reference to start reading.")]
    var editVisible = false
    var activeSearch: ActiveSearch?
    var showingSearch = false
    var backToSearchVisible = false
    var crossReferenceTrail: [ReaderSnapshot] = []
    var crossReferences: CrossReferenceState?
    var scrollRequest: (id: String, token: Int)?
    private var scrollToken = 0

    // Lazy data
    var verseCounts: [[Int]]?
    private var verseCountsTask: Task<[[Int]], Error>?
    var chapterCrossCounts: [String: [String: CrossReferenceCounts]] = [:]
    private var chapterCrossCountsLoading: Set<String> = []
    var alignmentRelease = ""

    // Interlinear
    var interlinearChapters: [String: InterlinearChapter] = [:]
    private var interlinearLoading: Set<String> = []
    private var interlinearFailed: Set<String> = []
    var focusedAlignment: (id: String, group: AlignmentGroup, targetTexts: [String: String])?

    // Dialogs
    var selectedWord: WordPath?
    var selectedWordForm = ""

    func openWord(_ path: WordPath, form: String) {
        guard selectedWord == nil else { return }
        selectedWordForm = form
        selectedWord = path
    }

    // History UI
    var historyPage = 0
    var historyRows: [HistoryRow] = []
    var historyHasMore = false
    var historyStatus = ""
    var manageStatus = ""
    var deletedEntry: HistoryEntry?
    var cacheEmpty = true

    private var crossSearchTask: Task<Void, Never>?

    init(preferences: Preferences) {
        self.preferences = preferences
        api = APIClient(baseURL: Self.normalizedServerURL(preferences.serverURL) ?? URL(string: "http://127.0.0.1:3000")!)
        if let error = history.loadError {
            historyStatus = error
            manageStatus = error
        }
        refreshHistory()
    }

    var serverStatus = ""

    /// Accepts "host", "host:port" or a full URL; adds http:// and port 3000 when omitted.
    static func normalizedServerURL(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        guard !value.isEmpty else { return nil }
        if value.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) == nil { value = "http://" + value }
        guard var components = URLComponents(string: value), let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = components.host, !host.isEmpty else { return nil }
        if components.port == nil && scheme == "http" { components.port = 3000 }
        return components.url
    }

    func applyServerURL() {
        guard let url = Self.normalizedServerURL(preferences.serverURL) else {
            serverStatus = "Enter a server address like http://100.64.0.1:3000."
            return
        }
        if preferences.serverURL != url.absoluteString { preferences.serverURL = url.absoluteString }
        api = APIClient(baseURL: url)
        verseCounts = nil
        verseCountsTask = nil
        chapterCrossCounts = [:]
        interlinearChapters = [:]
        serverStatus = "Connecting to \(url.absoluteString)…"
        let api = api
        Task {
            do {
                _ = try await api.verseCounts()
                guard api.baseURL == self.api.baseURL else { return }
                serverStatus = "Connected to \(url.absoluteString)."
                await start()
            } catch {
                guard api.baseURL == self.api.baseURL else { return }
                serverStatus = "Couldn't reach \(url.absoluteString): \(error.localizedDescription)"
            }
        }
    }

    func start() async {
        alignmentRelease = await api.alignmentRelease()
        if alignmentRelease.isEmpty && preferences.interlinearMode == "nas95" { preferences.interlinearMode = "gloss" }
        _ = try? await loadVerseCounts()
    }

    var miniText: String {
        let text = (miniOverride ?? input).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? entryMode.placeholder : text
    }

    func setEntryMode(_ mode: EntryMode) {
        entryMode = mode
    }

    func requestScroll(_ id: String) {
        scrollToken += 1
        scrollRequest = (id, scrollToken)
    }

    // MARK: Data loading

    func loadVerseCounts() async throws -> [[Int]] {
        if let verseCounts { return verseCounts }
        if verseCountsTask == nil {
            let api = api
            verseCountsTask = Task {
                let counts = try await api.verseCounts()
                guard counts.count == Books.all.count else { throw ReferenceError(message: "Invalid verse counts response.") }
                return counts
            }
        }
        do {
            let counts = try await verseCountsTask!.value
            verseCounts = counts
            return counts
        } catch {
            verseCountsTask = nil
            throw error
        }
    }

    func verseCount(_ bookId: Int, _ chapter: Int) async throws -> Int {
        if let counts = try? await loadVerseCounts(), let count = counts[safe: bookId - 1]?[safe: chapter - 1], count > 0 {
            return count
        }
        return try await loadChapter(bookId, chapter).lastVerse
    }

    private func loadChapter(_ bookId: Int, _ chapter: Int) async throws -> (verses: [Int: Verse], lastVerse: Int) {
        let rows: [Verse]
        do {
            rows = try await api.chapter(bookId, chapter)
        } catch is HTTPError {
            throw ReferenceError(message: "Could not load this chapter from the Bible database. Try again.")
        }
        guard !rows.isEmpty else { throw ReferenceError(message: "This chapter has no text in the Bible database.") }
        let verses = Dictionary(rows.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        return (verses, verses.keys.max()!)
    }

    /// Port of `loadPassage`: holds up to four chapters during one submission.
    private func loadPassage(_ reference: ParsedReference, chapters: inout [(key: String, value: (verses: [Int: Verse], lastVerse: Int))]) async throws -> [Verse] {
        var verses: [String: Verse] = [:]
        for span in reference.spans {
            for chapter in span.startChapter...span.endChapter {
                let key = "\(reference.bookId)/\(chapter)"
                if !chapters.contains(where: { $0.key == key }) {
                    if chapters.count == 4 { chapters.removeFirst() }
                    chapters.append((key, try await loadChapter(reference.bookId, chapter)))
                }
                let content = chapters.first { $0.key == key }!.value
                let first = chapter == span.startChapter ? span.start : 1
                let last = chapter == span.endChapter && span.end != nil ? span.end! : content.lastVerse
                if first > content.lastVerse || last > content.lastVerse {
                    throw ReferenceError(message: "A verse number exceeds the length of its chapter.")
                }
                if first <= last {
                    for number in first...last {
                        verses["\(chapter):\(number)"] = content.verses[number] ?? Verse(chapter: chapter, number: number)
                    }
                }
            }
        }
        return verses.values.sorted { ($0.chapter, $0.number) < ($1.chapter, $1.number) }
    }

    func crossReferenceCounts(for verse: Verse, bookId: Int) -> CrossReferenceCounts? {
        if let counts = verse.crossReferenceCounts { return counts }
        if verse.crossReferencesUnavailable { return nil }
        return chapterCrossCounts["\(bookId)/\(verse.chapter)"].map {
            $0[String(verse.number)] ?? CrossReferenceCounts(total: 0, bookCount: 0)
        }
    }

    /// Loads per-verse counts for cached passages that predate them (`/api/cross-references/{book}/{chapter}`).
    func requestCrossReferenceCounts(bookId: Int, chapter: Int) {
        let key = "\(bookId)/\(chapter)"
        guard chapterCrossCounts[key] == nil, !chapterCrossCountsLoading.contains(key) else { return }
        chapterCrossCountsLoading.insert(key)
        Task {
            if let counts = try? await api.chapterCrossReferenceCounts(bookId, chapter) {
                chapterCrossCounts[key] = counts
            }
            chapterCrossCountsLoading.remove(key)
        }
    }

    // MARK: Lookup

    func submit() {
        let value = input
        if entryMode == .reference, let first = value.first, "\"“”".contains(first) { entryMode = .search }
        miniOverride = value
        switch entryMode {
        case .search: runSearch(query: value.trimmingCharacters(in: .whitespacesAndNewlines), book: searchBook, mode: .search)
        case .cross: runSearch(query: value, book: searchBook, mode: .cross)
        case .reference: runLookup(value)
        }
    }

    func clearInput() {
        guard !busy else { return }
        input = ""
    }

    private func beginReading() {
        resetCrossReferenceView()
        editVisible = true
        requestScroll("reader-top")
    }

    func runLookup(_ raw: String) {
        guard !busy else { return }
        busy = true
        activeSearch = nil
        showingSearch = false
        status = "Loading passages…"
        heading = "Passages"
        backToSearchVisible = false
        items = []
        beginReading()
        Task { await performLookup(raw) }
    }

    private func performLookup(_ raw: String) async {
        let inputs = ReferenceParser.split(raw)
        var chapters: [(key: String, value: (verses: [Int: Verse], lastVerse: Int))] = []
        var seen: Set<String> = []
        var found = 0
        var failed = 0
        var storageError = history.loadError != nil
        let requested = Date().timeIntervalSince1970 * 1000

        for value in inputs {
            let reference: ParsedReference
            do {
                reference = try ReferenceParser.parse(value)
            } catch {
                failed += 1
                items.append(.error(value + " — " + error.localizedDescription))
                continue
            }
            let label = reference.label
            if seen.contains(label) { continue }
            seen.insert(label)

            do {
                try history.record(label, requested: requested + Double(max(0, inputs.count - seen.count)))
            } catch {
                storageError = true
            }
            var verses = history.cached(label)
            if verses == nil {
                do {
                    verses = try await loadPassage(reference, chapters: &chapters)
                } catch let error as ReferenceError {
                    failed += 1
                    items.append(.error(label + " — " + error.message))
                    continue
                } catch {
                    failed += 1
                    items.append(.error(label + " — Could not load the passage from the Bible database. Try again."))
                    continue
                }
                do {
                    try history.cache(verses!, for: label)
                } catch {
                    storageError = true
                }
            }
            items.append(.passage(PassageBlock(label: label, bookId: reference.bookId, verses: verses!)))
            found += 1
        }

        if !seen.isEmpty {
            historyPage = 0
            historyStatus = ""
            if deletedEntry == nil { manageStatus = "" }
            refreshHistory()
        }
        if inputs.isEmpty {
            status = "Enter at least one Bible reference."
            items.append(.empty("Look up a reference to start reading."))
        } else {
            status = [
                "\(found)" + (found == 1 ? " passage loaded." : " passages loaded."),
                failed > 0 ? "\(failed)" + (failed == 1 ? " reference failed." : " references failed.") : "",
                storageError ? "History or cache unavailable on this device." : "",
            ].filter { !$0.isEmpty }.joined(separator: " ")
        }
        busy = false
    }

    func toggleExpanded(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id.uuidString }), case .passage(var block) = items[index] else { return }
        block.expanded.toggle()
        items[index] = .passage(block)
    }

    // MARK: Search

    func runSearch(query: String, book: Int?, page: Int = 1, mode: EntryMode, paging: Bool = false) {
        guard !busy else { return }
        resetCrossReferenceView()
        if !paging {
            activeSearch = nil
            items = []
        }
        busy = true
        heading = "Search results"
        showingSearch = !paging ? false : showingSearch
        backToSearchVisible = false
        editVisible = true
        let cross = mode == .cross
        status = cross ? "Searching Bible editions…" : "Searching the NASB…"
        requestScroll("reader-top")
        let task = Task { await performSearch(query: query, book: book, page: page, mode: mode) }
        if cross { crossSearchTask = task }
    }

    private func performSearch(query: String, book: Int?, page: Int, mode: EntryMode) async {
        defer {
            busy = false
            crossSearchTask = nil
        }
        let cross = mode == .cross
        let limit = cross ? 1000 : 300
        if query.count > limit {
            status = "Enter up to \(limit.formatted()) characters."
            return
        }
        var params = ["q": query, "page": String(page)]
        if let book { params["book"] = String(book) }
        do {
            let (data, code) = try await api.data(cross ? "api/cross-search" : "api/search", query: params)
            if Task.isCancelled { throw CancellationError() }
            if code == 400 || (cross && code == 503) {
                let body = try JSONDecoder().decode(APIErrorBody.self, from: data)
                status = body.field == "q" ? (body.error ?? "") + " (Character \((body.offset ?? 0) + 1))" : body.error ?? ""
                return
            }
            guard (200..<300).contains(code) else { throw HTTPError(status: code, body: nil) }
            let response = try JSONDecoder().decode(SearchResponse.self, from: data)
            if Task.isCancelled { throw CancellationError() }
            activeSearch = ActiveSearch(query: query, book: book, mode: mode, response: response)
            renderSearchResults()
        } catch {
            status = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                ? "Search cancelled. Submit the updated query."
                : "Could not search the Bible database. Try again."
        }
    }

    func renderSearchResults() {
        guard let search = activeSearch else { return }
        let response = search.response
        heading = "Search results"
        backToSearchVisible = false
        showingSearch = true
        items = []
        let label = search.mode == .cross ? "Cross-language" : response.edition ?? "NASB"
        let scope = search.book.map { label + " · " + Books.name($0) } ?? label
        let pageCount = Int((Double(response.total) / Double(max(response.pageSize, 1))).rounded(.up))
        status = (response.total == 0 ? "No matching verses" : response.total.formatted() +
            (response.total == 1 ? " matching verse" : " matching verses")) + " · " + scope +
            (pageCount > 1 ? " · Page \(response.page) of \(pageCount)" : "")
        requestScroll(search.selected.map { "match-\($0)" } ?? "reader-top")
    }

    var canPageBack: Bool { !busy && (activeSearch?.response.page ?? 1) > 1 }
    var canPageForward: Bool {
        guard let r = activeSearch?.response else { return false }
        return !busy && r.page * r.pageSize < r.total
    }
    var showsPaging: Bool {
        guard showingSearch, let r = activeSearch?.response else { return false }
        return r.total > r.pageSize
    }

    func page(_ step: Int) {
        guard let search = activeSearch else { return }
        runSearch(query: search.query, book: search.book, page: search.response.page + step, mode: search.mode, paging: true)
    }

    func openSearchMatch(_ index: Int) {
        guard !busy, let match = activeSearch?.response.matches[safe: index] else { return }
        busy = true
        status = "Loading the chapter…"
        Task {
            defer { busy = false }
            do {
                let block = try await loadContextChapter(bookId: match.bookId, chapter: match.chapter,
                                                         startVerse: match.verse, endVerse: match.verse, searchMatch: match)
                activeSearch?.selected = index
                backToSearchVisible = true
                showContext(block, reference: Books.verseLabel(match.bookId, match.chapter, match.verse))
            } catch {
                status = "Could not load the chapter. Select the verse to try again."
            }
        }
    }

    func backToSearch() {
        guard let search = activeSearch, !busy else { return }
        resetCrossReferenceView()
        entryMode = search.mode
        input = search.query
        searchBook = search.book
        miniOverride = nil
        renderSearchResults()
    }

    private func loadContextChapter(bookId: Int, chapter: Int, startVerse: Int, endVerse: Int,
                                    searchMatch: SearchMatch? = nil) async throws -> PassageBlock {
        var (verses, lastVerse) = try await loadChapter(bookId, chapter)
        if searchMatch == nil {
            if endVerse > lastVerse { throw ReferenceError(message: "Target range is outside the chapter.") }
            for number in startVerse...endVerse where verses[number] == nil {
                verses[number] = Verse(chapter: chapter, number: number)
            }
        }
        return PassageBlock(label: Books.name(bookId) + " \(chapter)", bookId: bookId,
                            verses: verses.values.sorted { $0.number < $1.number }, searchMatch: searchMatch,
                            targetRange: TargetRange(chapter: chapter, startVerse: startVerse, endVerse: endVerse))
    }

    private func showContext(_ block: PassageBlock, reference: String) {
        heading = "Passages"
        showingSearch = false
        items = [.passage(block)]
        status = reference
        miniOverride = reference
        if let target = block.verses.first(where: block.isTarget) {
            requestScroll(PassageBlock.rowID(block.id, target))
        } else {
            requestScroll("reader-top")
        }
    }

    // MARK: Cross-references

    func resetCrossReferenceView() {
        crossReferences?.task?.cancel()
        crossReferences = nil
        for snapshot in crossReferenceTrail { snapshot.crossReferences.task?.cancel() }
        crossReferenceTrail.removeAll()
    }

    func toggleCrossReferences(bookId: Int, verse: Verse, blockID: UUID) {
        guard !busy else { return }
        let wasOpen = crossReferences.map { $0.blockID == blockID && $0.chapter == verse.chapter && $0.verse == verse.number } ?? false
        crossReferences?.task?.cancel()
        crossReferences = nil
        if wasOpen { return }
        crossReferences = CrossReferenceState(bookId: bookId, chapter: verse.chapter, verse: verse.number, blockID: blockID)
        loadCrossReferences()
    }

    func loadCrossReferences() {
        guard var state = crossReferences, !state.loading else { return }
        state.loading = true
        state.error = nil
        let page = state.page + 1
        let key = state.key
        let api = api
        state.task = Task {
            do {
                let result = try await api.crossReferences(state.bookId, state.chapter, state.verse, page: page, book: state.bookFilter)
                guard !Task.isCancelled, var current = crossReferences, current.key == key else { return }
                if current.total == nil {
                    current.total = result.total
                    current.counts = result.books
                }
                current.targets += result.targets
                current.page = page
                current.filteredTotal = result.filteredTotal
                current.pageSize = result.pageSize
                current.loading = false
                current.task = nil
                crossReferences = current
            } catch {
                guard !Task.isCancelled, var current = crossReferences, current.key == key else { return }
                current.loading = false
                current.task = nil
                current.error = (error as? HTTPError)?.status == 503
                    ? "Cross-reference data is unavailable." : "Could not load cross-references."
                crossReferences = current
            }
        }
        crossReferences = state
    }

    func filterCrossReferences(_ book: Int?) {
        guard var state = crossReferences else { return }
        let selected = book == state.bookFilter ? nil : book
        if selected == state.bookFilter { return }
        state.task?.cancel()
        state.task = nil
        state.loading = false
        state.bookFilter = selected
        state.page = 0
        state.targets = []
        state.error = nil
        crossReferences = state
        loadCrossReferences()
    }

    func crossReferenceFeedback(_ state: CrossReferenceState) -> String {
        if state.loading { return "Loading cross-references…" }
        if let error = state.error { return error }
        guard let total = state.total else { return "" }
        if total == 0 { return "This verse has no cross-references." }
        let scope = state.bookFilter.map(Books.name) ?? "All books"
        return scope + " · " + Self.referenceCount(state.filteredTotal)
    }

    static func referenceCount(_ count: Int) -> String {
        count.formatted() + (count == 1 ? " reference" : " references")
    }

    static func referenceSummary(_ total: Int, _ books: Int) -> String {
        referenceCount(total) + " across " + books.formatted() + (books == 1 ? " book" : " books")
    }

    func openCrossReferenceTarget(_ target: CrossReferenceTarget) {
        guard !busy, let source = crossReferences else { return }
        busy = true
        crossReferences?.navigation = "Loading the chapter…"
        let snapshot = ReaderSnapshot(items: items, status: status, miniText: miniOverride, heading: heading,
                                      backToSearchVisible: backToSearchVisible, crossReferences: source,
                                      showingSearch: showingSearch,
                                      scrollTarget: "xref-\(source.key)")
        Task {
            defer { busy = false }
            do {
                let block = try await loadContextChapter(bookId: target.bookId, chapter: target.chapter,
                                                         startVerse: target.startVerse, endVerse: target.endVerse)
                var saved = snapshot
                saved.crossReferences.navigation = ""
                crossReferenceTrail.append(saved)
                crossReferences = nil
                backToSearchVisible = false
                showContext(block, reference: Books.verseLabel(target.bookId, target.chapter, target.startVerse, target.endVerse))
            } catch {
                crossReferences?.navigation = "Could not load the chapter. Select the reference to try again."
            }
        }
    }

    func backToCrossReferences() {
        guard !busy, let snapshot = crossReferenceTrail.popLast() else { return }
        crossReferences?.task?.cancel()
        crossReferences = snapshot.crossReferences
        backToSearchVisible = snapshot.backToSearchVisible
        items = snapshot.items
        status = snapshot.status
        heading = snapshot.heading
        showingSearch = snapshot.showingSearch
        miniOverride = snapshot.miniText
        requestScroll(snapshot.scrollTarget)
    }

    // MARK: Word occurrences

    func showOccurrences(_ word: WordPath, book: Int, exact: Bool) {
        guard !busy else { return }
        busy = true
        resetCrossReferenceView()
        activeSearch = nil
        showingSearch = false
        backToSearchVisible = false
        heading = "Passages"
        items = []
        status = "Loading matching verses…"
        requestScroll("reader-top")
        Task {
            defer { busy = false }
            do {
                let result = try await api.occurrences(word, book: book, exact: exact)
                guard !result.verses.isEmpty else {
                    status = "No matching verses in " + Books.name(book) + "."
                    return
                }
                let spans = result.verses.map { VerseSpan(startChapter: $0.chapter, start: $0.verse, endChapter: $0.chapter, end: $0.verse) }
                let chapter = result.verses.first!.chapter == result.verses.last!.chapter ? " \(result.verses.first!.chapter)" : ""
                let label = Books.name(book) + chapter + " · " + result.form + " · " + (exact ? "Exact form" : "All forms")
                var chapters: [(key: String, value: (verses: [Int: Verse], lastVerse: Int))] = []
                let verses = try await loadPassage(ParsedReference(bookId: book, label: label, spans: spans), chapters: &chapters)
                let corpus = Corpus(rawValue: result.corpus) ?? word.corpus
                let byVerse = Dictionary(result.verses.map { ("\($0.chapter):\($0.verse)", Set($0.offsets)) }, uniquingKeysWith: { $0.union($1) })
                items = [.passage(PassageBlock(label: label, bookId: book, verses: verses,
                                               occurrenceHighlights: OccurrenceHighlights(corpus: corpus, byVerse: byVerse)))]
                miniOverride = label
                status = verses.count.formatted() + (verses.count == 1 ? " matching verse" : " matching verses") + " · " + result.edition
            } catch {
                status = "Could not load matching verses. Try again."
            }
        }
    }

    // MARK: Interlinear

    func effectiveInterlinearMode(_ corpus: Corpus) -> String {
        corpus == .LXX ? "gloss" : (alignmentRelease.isEmpty ? "gloss" : preferences.interlinearMode)
    }

    private func interlinearKey(_ corpus: Corpus, _ bookId: Int, _ chapter: Int) -> String {
        let mode = effectiveInterlinearMode(corpus)
        return "\(corpus.rawValue)/\(bookId)/\(chapter):\(mode):" + (mode == "nas95" ? alignmentRelease : "")
    }

    func cachedInterlinear(_ corpus: Corpus, _ bookId: Int, _ chapter: Int) -> InterlinearChapter? {
        interlinearChapters[interlinearKey(corpus, bookId, chapter)]
    }

    func requestInterlinear(_ corpus: Corpus, _ bookId: Int, _ chapter: Int) {
        let key = interlinearKey(corpus, bookId, chapter)
        guard interlinearChapters[key] == nil, !interlinearLoading.contains(key), !interlinearFailed.contains(key) else { return }
        interlinearLoading.insert(key)
        let mode = effectiveInterlinearMode(corpus)
        let release = alignmentRelease
        Task {
            do {
                let payload = try await api.interlinear(corpus, bookId, chapter, english: mode)
                if payload.english == "nas95" && payload.releaseId != release { throw ReferenceError(message: "Alignment release changed") }
                if interlinearChapters.count > 60 { interlinearChapters.removeValue(forKey: interlinearChapters.keys.first!) }
                interlinearChapters[key] = payload
            } catch {
                interlinearFailed.insert(key)
            }
            interlinearLoading.remove(key)
        }
    }

    func markInterlinearMissing(_ corpus: Corpus, _ bookId: Int, _ chapter: Int) {
        let key = interlinearKey(corpus, bookId, chapter) + ":missing"
        if !interlinearFailed.contains(key) { interlinearFailed.insert(key) }
    }

    func retryInterlinear() {
        interlinearFailed.removeAll()
    }

    var interlinearLoadingNow: Bool { preferences.showOriginal && preferences.showInterlinear && !interlinearLoading.isEmpty }

    var interlinearStatus: String {
        guard preferences.showOriginal && preferences.showInterlinear else { return "" }
        if !interlinearLoading.isEmpty { return "Loading interlinear…" }
        return interlinearFailed.isEmpty ? "" : "Interlinear is unavailable for some verses."
    }

    // MARK: History

    func refreshHistory() {
        var rows = history.page(historyPage, pageSize: 25)
        if historyPage > 0 && rows.isEmpty {
            historyPage = 0
            rows = history.page(0, pageSize: 25)
        }
        historyHasMore = rows.count > 25
        historyRows = Array(rows.prefix(25))
        cacheEmpty = history.cacheCount == 0
        if historyRows.isEmpty {
            if historyStatus.isEmpty { historyStatus = "No references yet." }
            if manageStatus.isEmpty { manageStatus = "No references yet." }
        }
    }

    func openHistory(_ label: String) {
        guard !busy else { return }
        entryMode = .reference
        input = label
        miniOverride = nil
        runLookup(label)
    }

    func clearSelectedCache(_ labels: Set<String>) {
        do {
            try history.clearCache(Array(labels))
            historyStatus = "Cleared \(labels.count)" + (labels.count == 1 ? " cached passage." : " cached passages.")
        } catch {
            historyStatus = "Could not update the history or cache."
        }
        refreshHistory()
    }

    func clearAllCache() {
        do {
            try history.clearAllCache()
            historyStatus = "Cache cleared. History is still available."
        } catch {
            historyStatus = "Could not update the history or cache."
        }
        refreshHistory()
    }

    func stepHistoryPage(_ step: Int, manage: Bool) {
        historyPage = max(0, historyPage + step)
        if manage {
            manageStatus = deletedEntry.map { "Deleted " + $0.label + " from history." } ?? ""
        } else {
            historyStatus = ""
        }
        refreshHistory()
    }

    func deleteHistory(_ label: String) {
        do {
            if let entry = try history.delete(label) {
                deletedEntry = entry
                manageStatus = "Deleted " + label + " from history."
            } else {
                manageStatus = label + " is already absent from history."
            }
        } catch {
            manageStatus = "Could not update the history or cache."
        }
        refreshHistory()
    }

    func undoDelete() {
        guard let entry = deletedEntry else { return }
        do {
            try history.restore(entry)
            deletedEntry = nil
            manageStatus = "Restored " + entry.label + " to history."
        } catch {
            manageStatus = "Could not update the history or cache."
        }
        refreshHistory()
    }

    // MARK: Picker

    func applySelection(_ reference: String) {
        guard !busy else { return }
        var next = reference
        if preferences.selectionMode != .replace {
            let canonical = (try? ReferenceParser.parse(reference).label) ?? reference
            let existing = ReferenceParser.split(input).filter { item in
                if let parsed = try? ReferenceParser.parse(item) { return parsed.label != canonical }
                return item != canonical && item != reference
            }
            next = (preferences.selectionMode == .append ? existing + [reference] : [reference] + existing).joined(separator: "; ")
        }
        entryMode = .reference
        input = next
        miniOverride = nil
        runLookup(next)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

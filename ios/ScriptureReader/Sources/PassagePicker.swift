import SwiftUI

struct VerseRangeSpan: Hashable {
    var start: Int
    var end: Int
}

func mergeVerseSpans(_ spans: [VerseRangeSpan]) -> [VerseRangeSpan] {
    let sorted = spans.map { VerseRangeSpan(start: min($0.start, $0.end), end: max($0.start, $0.end)) }
        .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    var merged: [VerseRangeSpan] = []
    for span in sorted {
        if let last = merged.last, span.start <= last.end {
            merged[merged.count - 1].end = max(last.end, span.end)
        } else {
            merged.append(span)
        }
    }
    return merged
}

enum PickerStep: String { case book, chapter, verse }

/// Book → chapter → verse picker. Tap to step through; press and drag across chapters or verses to select a range.
struct PassagePicker: View {
    @Environment(ReaderModel.self) private var model
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss

    @State private var step: PickerStep = .book
    @State private var bookId: Int?
    @State private var chapterStart: Int?
    @State private var chapterEnd: Int?
    @State private var verseSpans: [VerseRangeSpan] = []
    @State private var verseStart: Int?
    @State private var verseEnd: Int?
    @State private var anchorLocked = false
    @State private var rangeMode = false
    @State private var multiMode = false
    @State private var verseCount: Int?
    @State private var verseError: String?
    @State private var dragging: PickerStep?
    @State private var dragAnchor: Int?
    @State private var rangeSecondTap = false

    private var tileSize: CGFloat { 40 * prefs.bubbleScale }
    private let spacing: CGFloat = 6

    private var singleChapter: Bool { chapterStart != nil && (chapterEnd == nil || chapterEnd == chapterStart) }

    private var currentSpans: [VerseRangeSpan] {
        var spans = verseSpans
        if let verseStart, let verseEnd { spans.append(VerseRangeSpan(start: verseStart, end: verseEnd)) }
        return mergeVerseSpans(spans)
    }

    private func reference(short: Bool) -> String? {
        guard let bookId, let book = Books.book(bookId), let chapterStart else { return nil }
        let name = short ? book.shortLabel : book.name
        let end = chapterEnd ?? chapterStart
        if end != chapterStart { return name + " \(min(chapterStart, end))-\(max(chapterStart, end))" }
        let spans = currentSpans
        if spans.isEmpty { return name + " \(chapterStart)" }
        return name + " \(chapterStart):" + spans.map { $0.start == $0.end ? "\($0.start)" : "\($0.start)-\($0.end)" }.joined(separator: ", ")
    }

    private var preview: String {
        guard let bookId else { return "Choose a book, chapter, and verse" }
        if chapterStart == nil { return Books.name(bookId) + " — choose a chapter" }
        return reference(short: false) ?? ""
    }

    private var hint: String {
        switch step {
        case .book: return "Tap a book"
        case .chapter: return "Tap a chapter, or press and drag across chapters"
        case .verse:
            if rangeMode && singleChapter {
                return anchorLocked && verseStart != nil ? "From :\(verseStart!) — drag or tap end" : "Range: drag or tap start & end"
            }
            if dragging == .verse, anchorLocked, let verseStart { return "From :\(verseStart) — drag to end" }
            if !currentSpans.isEmpty {
                return multiMode ? "Tap or drag to add another verse span" : "Release to " + prefs.selectionMode.verb.lowercased()
            }
            return "Tap a verse, press and drag across verses, or tap Range"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview).font(.headline).foregroundStyle(Palette.ink)
                    Text(hint).font(.caption).foregroundStyle(Palette.muted)
                }
                actions
                tabs
                ScrollView {
                    switch step {
                    case .book: bookGrid
                    case .chapter: chapterGrid
                    case .verse: verseGrid
                    }
                }
                .scrollDisabled(dragging != nil)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { gridWidth = $0 }
            }
            .padding(.horizontal)
            .padding(.top, 4)
            .background(Palette.paper)
            .navigationTitle("Pick passage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .task { _ = try? await model.loadVerseCounts() }
    }

    // MARK: Header

    private var actions: some View {
        HStack(spacing: 8) {
            if step == .verse && singleChapter {
                Button("Range") {
                    rangeMode.toggle()
                    if !rangeMode && verseStart != nil && verseSpans.isEmpty {
                        verseStart = nil
                        verseEnd = nil
                        anchorLocked = false
                    }
                }
                .buttonStyle(.pill(selected: rangeMode))
                .accessibilityAddTraits(rangeMode ? .isSelected : [])
                Button("Multi") { multiMode.toggle() }
                    .buttonStyle(.pill(selected: multiMode))
                    .accessibilityHint("Add several verse spans before committing")
                    .accessibilityAddTraits(multiMode ? .isSelected : [])
            }
            if singleChapter, let bookId, let chapterStart {
                Button("Whole ch. \(chapterStart)") { run(Books.all[bookId - 1].shortLabel + " \(chapterStart)") }
                    .buttonStyle(.pill)
            }
            Spacer(minLength: 0)
            if let ref = reference(short: true), !(singleChapter && currentSpans.isEmpty) {
                Button(prefs.selectionMode.verb) { run(ref) }
                    .buttonStyle(.pillProminent)
            }
        }
        .disabled(model.busy)
    }

    private var tabs: some View {
        let shortBook = bookId.map { Books.all[$0 - 1].shortLabel }
        let lo = chapterStart.map { min($0, chapterEnd ?? $0) }
        let hi = chapterStart.map { max($0, chapterEnd ?? $0) }
        let spans = currentSpans
        return HStack(spacing: 6) {
            tab(.book, shortBook.map { "Book: " + $0 } ?? "Book", enabled: true)
            tab(.chapter, lo.map { $0 == hi ? "Ch: \($0)" : "Ch: \($0)–\(hi!)" } ?? "Chapter", enabled: bookId != nil)
            tab(.verse, spans.isEmpty ? "Verses"
                : "Verses: " + spans.map { $0.start == $0.end ? "\($0.start)" : "\($0.start)–\($0.end)" }.joined(separator: ","),
                enabled: singleChapter)
        }
    }

    private func tab(_ target: PickerStep, _ label: String, enabled: Bool) -> some View {
        Button(label) { step = target }
            .buttonStyle(.pill(selected: step == target))
            .lineLimit(1)
            .disabled(!enabled)
            .accessibilityAddTraits(step == target ? .isSelected : [])
    }

    // MARK: Books

    private var bookGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: spacing, lineSpacing: spacing) {
                ForEach(Books.all) { book in
                    let selected = book.id == bookId
                    Button {
                        selectBook(book.id)
                        step = .chapter
                    } label: {
                        Text(book.shortLabel)
                            .font(.system(size: 13 * prefs.bubbleScale, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: tileSize * 1.25, height: tileSize)
                            .background(selected ? Palette.accent.opacity(0.25) : book.category.tileBackground)
                            .overlay(alignment: book.isOldTestament ? .bottom : .top) {
                                Rectangle().fill(book.category.tileBar).frame(height: 2)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: book.isOldTestament ? 3 : 8))
                            .overlay(RoundedRectangle(cornerRadius: book.isOldTestament ? 3 : 8)
                                .stroke(selected ? Palette.accent : book.category.tileBorder, lineWidth: selected ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(book.name + ", " + (book.isOldTestament ? "Old Testament" : "New Testament") + ", " + book.category.label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            legend
        }
        .padding(.bottom)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach([true, false], id: \.self) { old in
                FlowLayout(spacing: 10, lineSpacing: 4) {
                    Text(old ? "OT" : "NT").font(.caption.weight(.bold))
                    ForEach(BookCategory.allCases.filter { $0.isOldTestament == old }, id: \.self) { category in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 2).fill(category.tileBackground)
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(category.tileBar))
                                .frame(width: 12, height: 12)
                            Text(category.shortLabel).font(.caption)
                        }
                    }
                }
            }
        }
        .foregroundStyle(Palette.muted)
        .accessibilityHidden(true)
    }

    // MARK: Number grids

    private var chapterGrid: some View {
        Group {
            if let bookId, let book = Books.book(bookId) {
                let lo = chapterStart.map { min($0, chapterEnd ?? $0) }
                let hi = chapterStart.map { max($0, chapterEnd ?? $0) }
                numberGrid(count: book.chapters, kind: .chapter) { value in
                    let inRange = lo != nil && value >= lo! && value <= hi!
                    return (inRange && (value == lo || value == hi), inRange, false)
                }
            } else {
                Text("Select a book.").foregroundStyle(Palette.muted)
            }
        }
    }

    private var verseGrid: some View {
        Group {
            if !singleChapter, let lo = chapterStart, let hi = chapterEnd {
                Text("Chapters \(min(lo, hi))–\(max(lo, hi)) selected.").foregroundStyle(Palette.muted)
            } else if chapterStart == nil {
                Text("Select a chapter.").foregroundStyle(Palette.muted)
            } else if let verseError {
                Text(verseError).foregroundStyle(Palette.muted)
            } else if let verseCount {
                let spans = currentSpans
                numberGrid(count: verseCount, kind: .verse) { value in
                    let inSpan = spans.contains { value >= $0.start && value <= $0.end }
                    let endpoint = spans.contains { value == $0.start || value == $0.end }
                    return (endpoint, inSpan, anchorLocked && value == verseStart)
                }
            } else {
                Text("Loading verses…").foregroundStyle(Palette.muted)
            }
        }
    }

    private func numberGrid(count: Int, kind: PickerStep, state: @escaping (Int) -> (selected: Bool, inRange: Bool, anchor: Bool)) -> some View {
        let columns = gridColumns
        let rows = (count + columns - 1) / columns
        return ZStack(alignment: .topLeading) {
            ForEach(1...count, id: \.self) { value in
                let index = value - 1
                let s = state(value)
                Text("\(value)")
                    .font(.system(size: 14 * prefs.bubbleScale, weight: s.selected ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(s.selected ? Palette.paper : Palette.ink)
                    .frame(width: tileSize, height: tileSize)
                    .background(s.selected ? Palette.accent : s.inRange ? Palette.hover : Palette.field,
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(s.anchor ? Palette.accent : Palette.border, lineWidth: s.anchor ? 2 : 1))
                    .offset(x: CGFloat(index % columns) * (tileSize + spacing),
                            y: CGFloat(index / columns) * (tileSize + spacing))
                    .accessibilityElement()
                    .accessibilityLabel(kind == .chapter ? "Chapter \(value)" : "Verse \(value)")
                    .accessibilityAddTraits(s.inRange ? [.isButton, .isSelected] : [.isButton])
                    .accessibilityAction { tap(value, kind: kind) }
            }
        }
        .frame(width: gridWidth, height: CGFloat(rows) * (tileSize + spacing), alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(gridGesture(columns: columns, count: count, kind: kind))
        .simultaneousGesture(SpatialTapGesture().onEnded { event in
            if let value = hit(event.location, columns: columns, count: count) { tap(value, kind: kind) }
        })
    }

    @State private var gridWidth: CGFloat = 320
    @State private var suppressTapUntil = Date.distantPast
    private var gridColumns: Int { max(1, Int((gridWidth + spacing) / (tileSize + spacing))) }

    private func hit(_ point: CGPoint, columns: Int, count: Int) -> Int? {
        guard point.x >= 0, point.y >= 0 else { return nil }
        let col = Int(point.x / (tileSize + spacing))
        let row = Int(point.y / (tileSize + spacing))
        guard col < columns else { return nil }
        let value = row * columns + col + 1
        return (1...count).contains(value) ? value : nil
    }

    private func gridGesture(columns: Int, count: Int, kind: PickerStep) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, let drag) = value, let drag else { return }
                guard let hitValue = hit(drag.location, columns: columns, count: count) else { return }
                if dragging == nil { beginDrag(hitValue, kind: kind) } else { moveDrag(hitValue, kind: kind) }
            }
            .onEnded { _ in endDrag(kind: kind) }
    }

    // MARK: Selection logic (mirrors app.js picker handlers)

    private func selectBook(_ id: Int) {
        if bookId == id { return }
        bookId = id
        chapterStart = nil
        chapterEnd = nil
        resetVerses()
    }

    private func resetVerses() {
        verseSpans = []
        verseStart = nil
        verseEnd = nil
        anchorLocked = false
    }

    private func selectChapterRange(_ start: Int, _ end: Int) {
        let changed = start == end && (chapterStart != start || chapterEnd != start || verseCount == nil)
        chapterStart = start
        chapterEnd = end
        resetVerses()
        if start == end && changed, let bookId { loadVerses(bookId, start) }
    }

    private func loadVerses(_ book: Int, _ chapter: Int) {
        verseCount = nil
        verseError = nil
        Task {
            do {
                let count = try await model.verseCount(book, chapter)
                if bookId == book && chapterStart == chapter { verseCount = count }
            } catch {
                if bookId == book && chapterStart == chapter { verseError = "Could not load verse count." }
            }
        }
    }

    private func tap(_ value: Int, kind: PickerStep) {
        guard !model.busy, dragging == nil, Date() > suppressTapUntil else { return }
        if kind == .chapter {
            selectChapterRange(value, value)
            step = .verse
            return
        }
        if rangeMode {
            if anchorLocked, verseStart != nil {
                verseEnd = value
                finishVerseSpan(secondTap: true)
            } else {
                if !multiMode { verseSpans = [] }
                verseStart = value
                verseEnd = value
                anchorLocked = true
            }
            return
        }
        if !multiMode { verseSpans = [] }
        verseStart = value
        verseEnd = value
        finishVerseSpan(secondTap: false)
    }

    private func beginDrag(_ value: Int, kind: PickerStep) {
        guard !model.busy else { return }
        dragging = kind
        if kind == .chapter {
            dragAnchor = value
            selectChapterRange(value, value)
        } else {
            rangeSecondTap = rangeMode && anchorLocked && verseStart != nil
            if rangeSecondTap {
                verseEnd = value
            } else {
                if !multiMode { verseSpans = [] }
                anchorLocked = true
                verseStart = value
                verseEnd = value
            }
        }
    }

    private func moveDrag(_ value: Int, kind: PickerStep) {
        if kind == .chapter {
            if let dragAnchor, chapterEnd != value {
                chapterStart = dragAnchor
                chapterEnd = value
                resetVerses()
            }
        } else {
            verseEnd = value
        }
    }

    private func endDrag(kind: PickerStep) {
        guard dragging != nil else { return }
        dragging = nil
        suppressTapUntil = Date().addingTimeInterval(0.35)
        if kind == .chapter {
            if let chapterStart, let chapterEnd, chapterEnd != chapterStart, let ref = reference(short: true) {
                run(ref)
            } else if chapterStart != nil {
                step = .verse
            }
        } else {
            finishVerseSpan(secondTap: rangeSecondTap)
        }
    }

    private func finishVerseSpan(secondTap: Bool) {
        guard let start = verseStart, let end = verseEnd else { return }
        if rangeMode && !secondTap && start == end {
            anchorLocked = true
        } else if multiMode {
            verseSpans = mergeVerseSpans(verseSpans + [VerseRangeSpan(start: start, end: end)])
            verseStart = nil
            verseEnd = nil
            anchorLocked = false
        } else if let ref = reference(short: true) {
            run(ref)
        }
    }

    private func run(_ reference: String) {
        guard !model.busy else { return }
        dismiss()
        model.applySelection(reference)
    }
}

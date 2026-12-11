import SwiftUI

enum ActiveSheet: Identifiable {
    case picker, history, settings, notes
    var id: Self { self }
}

struct ContentView: View {
    @Environment(ReaderModel.self) private var model
    @Environment(NotesModel.self) private var notes
    @Environment(AnnotationsModel.self) private var annotations
    @Environment(Preferences.self) private var prefs
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var sheet: ActiveSheet?
    @State private var collapsed = false
    @State private var lastOffset: CGFloat = 0
    @State private var scrollDelta: CGFloat = 0
    @State private var lockUntil = Date.distantPast
    @FocusState private var inputFocused: Bool
    @State private var started = false

    private var splitLayout: Bool { sizeClass == .regular }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if splitLayout && notes.open {
                SplitWorkspace(reader: { reader }, notes: { NotesPanel { notes.setOpen(false) } })
            } else {
                reader
            }
        }
        .background(Palette.canvas)
        .environment(\.openURL, OpenURLAction { url in
            if let path = WordPath(url: url) {
                let form = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "w" }?.value
                model.openWord(path, form: form ?? "")
                return .handled
            }
            return .systemAction
        })
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .picker:
                PassagePicker().presentationDetents([.medium, .large])
            case .history:
                HistorySheet()
            case .settings:
                SettingsSheet()
            case .notes:
                NotesPanel { notes.setOpen(false) }
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
        .sheet(item: Binding(get: { model.selectedWord }, set: { model.selectedWord = $0 })) { path in
            WordDetailsSheet(path: path, form: model.selectedWordForm)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { annotations.menu }, set: { annotations.menu = $0 })) { target in
            VerseMenuSheet(target: target)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: notes.loaded) { _, loaded in
            // Entering the Session Notes key also turns on sync for highlights, bookmarks and notes.
            if loaded { Task { await annotations.sync() } }
        }
        .onChange(of: notes.open) { _, open in
            if !splitLayout {
                if open && sheet == nil { sheet = .notes }
                if !open && sheet == .notes { sheet = nil }
            }
        }
        .onChange(of: sheet) { old, new in
            if old == .notes && new != .notes && notes.open { notes.setOpen(false) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                notes.becameActive()
                Task { await annotations.sync() }
            }
        }
        .task {
            guard !started else { return }
            started = true
            if prefs.historyOnStart { sheet = .history }
            Task { await annotations.sync() }
            await model.start()
            if let mode = UserDefaults.standard.string(forKey: "viewMode").flatMap(ViewMode.init) { prefs.viewMode = mode }
            // Launch arguments for testing, e.g. `-lookup "John 3:16"` or `-search "light shines"`.
            if let lookup = UserDefaults.standard.string(forKey: "lookup") {
                model.input = lookup
                model.submit()
            } else if let search = UserDefaults.standard.string(forKey: "search") {
                model.entryMode = .search
                model.input = search
                model.submit()
            }
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        VStack(spacing: 6) {
            if collapsed {
                MiniBar(expand: {
                    setCollapsed(false)
                    inputFocused = true
                }, toggleNotes: toggleNotes)
            } else {
                LookupBar(inputFocused: $inputFocused, openPicker: { sheet = .picker },
                          openHistory: { sheet = .history }, openSettings: { sheet = .settings }, toggleNotes: toggleNotes)
            }
            if model.backToSearchVisible || !model.crossReferenceTrail.isEmpty {
                HStack {
                    if model.backToSearchVisible {
                        Button("← Back to results") { model.backToSearch() }.buttonStyle(.pill).disabled(model.busy)
                    }
                    if !model.crossReferenceTrail.isEmpty {
                        Button("← Back to cross-references") { model.backToCrossReferences() }.buttonStyle(.pill).disabled(model.busy)
                    }
                    Spacer()
                }
            }
            if let session = notes.activeSession {
                HStack {
                    Text("Capturing in " + NotesModel.label(session) + " · " + NotesModel.displayDate(session))
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button("End capture") { notes.endCapture() }
                        .buttonStyle(.pill)
                        .font(.caption)
                        .disabled(notes.view == .sessionForm)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Palette.tint, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.border).frame(height: 1) }
        .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
        .zIndex(1)
        .animation(.snappy(duration: 0.2), value: collapsed)
    }

    private func toggleNotes() {
        if splitLayout {
            notes.toggle()
        } else if sheet == .notes {
            notes.setOpen(false)
        } else {
            notes.setOpen(true)
        }
    }

    private func setCollapsed(_ value: Bool) {
        guard collapsed != value else { return }
        collapsed = value
        lockUntil = Date().addingTimeInterval(0.26)
        scrollDelta = 0
    }

    // MARK: Reader

    private var reader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Link(destination: URL(string: "https://www.lockman.org/new-american-standard-bible-nasb/")!) {
                            ViewThatFits {
                                Text("New American Standard Bible")
                                Text("NASB")
                            }
                            .font(.system(.subheadline, design: .serif).weight(.semibold))
                        }
                        .layoutPriority(1)
                        Text(model.status)
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.updatesFrequently)
                        if model.editVisible {
                            Button(model.entryMode == .reference ? "Edit" : "Edit search") {
                                setCollapsed(false)
                                inputFocused = true
                            }
                            .font(.footnote)
                        }
                    }
                    .id("reader-top")
                    Text(model.heading).font(.caption2).foregroundStyle(.clear).frame(height: 0)
                        .accessibilityAddTraits(.isHeader)
                    if !model.interlinearStatus.isEmpty {
                        Text(model.interlinearStatus).font(.footnote).foregroundStyle(Palette.muted)
                    }
                    if model.busy && model.items.isEmpty && !model.showingSearch {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                    ResultsView()
                    if model.showsPaging {
                        HStack {
                            Button("Previous") { model.page(-1) }.buttonStyle(.pill).disabled(!model.canPageBack)
                            Spacer()
                            Button("Next") { model.page(1) }.buttonStyle(.pill).disabled(!model.canPageForward)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.scrollRequest?.token) { _, _ in
                guard let id = model.scrollRequest?.id else { return }
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .top) }
            }
            .onScrollGeometryChange(for: ScrollMetrics.self) { geo in
                ScrollMetrics(offset: geo.contentOffset.y + geo.contentInsets.top,
                              scrollable: geo.contentSize.height - geo.containerSize.height)
            } action: { _, metrics in
                handleScroll(metrics)
            }
        }
    }

    private struct ScrollMetrics: Equatable {
        var offset: CGFloat
        var scrollable: CGFloat
    }

    /// Port of the web toolbar's collapse-on-scroll behavior.
    private func handleScroll(_ metrics: ScrollMetrics) {
        let y = metrics.offset
        let dy = y - lastOffset
        lastOffset = y
        guard Date() >= lockUntil else { return }
        if y <= 16 {
            scrollDelta = 0
            setCollapsed(false)
            return
        }
        if (dy > 0 && scrollDelta < 0) || (dy < 0 && scrollDelta > 0) { scrollDelta = 0 }
        scrollDelta += dy
        let canCollapse = !inputFocused && sheet == nil && model.selectedWord == nil && metrics.scrollable >= 140
        if scrollDelta > 40 && y > 80 && canCollapse {
            setCollapsed(true)
        } else if scrollDelta < -24 {
            setCollapsed(false)
        }
    }
}

// MARK: - Lookup bar

struct LookupBar: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(ReaderModel.self) private var model
    @Environment(NotesModel.self) private var notes
    @Environment(Preferences.self) private var prefs
    var inputFocused: FocusState<Bool>.Binding
    var openPicker: () -> Void
    var openHistory: () -> Void
    var openSettings: () -> Void
    var toggleNotes: () -> Void
    @State private var showHelp = false

    private var searching: Bool { model.entryMode != .reference }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Menu {
                    Picker("Entry mode", selection: Binding(get: { model.entryMode }, set: { model.setEntryMode($0) })) {
                        Text("Reference").tag(EntryMode.reference)
                        Text("Text search").tag(EntryMode.search)
                        Text("Cross-language").tag(EntryMode.cross)
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(model.entryMode.shortLabel)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(Palette.tint, in: RoundedRectangle(cornerRadius: 7))
                }
                .disabled(model.busy)
                .accessibilityLabel("Entry mode")
                .accessibilityValue(model.entryMode.shortLabel)

                HStack(spacing: 0) {
                    TextField(model.entryMode.placeholder, text: inputBinding, axis: .vertical)
                        .lineLimit(1...5)
                        .focused(inputFocused)
                        .submitLabel(searching ? .search : .go)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { model.submit() }
                        .accessibilityLabel(model.entryMode == .cross ? "Cross-language query"
                                            : searching ? "NASB text" : "Bible references")
                        .accessibilityHint(searching ? model.entryMode.help : "")
                    if !model.input.isEmpty {
                        Button {
                            model.clearInput()
                            inputFocused.wrappedValue = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                        .accessibilityLabel(searching ? "Clear search text" : "Clear references")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.fieldBorder))

                if searching {
                    Menu {
                        Picker("Search book", selection: Binding(get: { model.searchBook ?? 0 },
                                                                 set: { model.searchBook = $0 == 0 ? nil : $0 })) {
                            Text("All books").tag(0)
                            ForEach(Books.all) { Text($0.name).tag($0.id) }
                        }
                    } label: {
                        Image(systemName: model.searchBook == nil ? "books.vertical" : "books.vertical.fill")
                            .frame(width: 30, height: 32)
                    }
                    .disabled(model.busy)
                    .accessibilityLabel("Search book")
                    .accessibilityValue(model.searchBook.map(Books.name) ?? "All books")
                    Button {
                        showHelp.toggle()
                    } label: {
                        Image(systemName: "questionmark.circle").frame(width: 28, height: 32)
                    }
                    .accessibilityLabel("Search syntax help")
                    .popover(isPresented: $showHelp) {
                        Text(model.entryMode.help)
                            .font(.footnote)
                            .padding()
                            .presentationCompactAdaptation(.popover)
                    }
                } else {
                    Button(action: openPicker) {
                        Image(systemName: "book").frame(width: 30, height: 32)
                    }
                    .disabled(model.busy)
                    .accessibilityLabel("Pick passage")
                }
                Button(searching ? "Search" : "Go") {
                    inputFocused.wrappedValue = false
                    model.submit()
                }
                .buttonStyle(.pillProminent)
                .disabled(model.busy)
            }

            HStack(spacing: 8) {
                ViewModeControl(compact: sizeClass == .compact)
                if !model.alignmentRelease.isEmpty && prefs.showOriginal && prefs.showInterlinear {
                    Picker("Interlinear English line", selection: Binding(get: { prefs.interlinearMode },
                                                                          set: { prefs.interlinearMode = $0; model.retryInterlinear() })) {
                        Text("Gloss").tag("gloss")
                        Text("NAS95").tag("nas95")
                    }
                    .pickerStyle(.menu)
                    .font(.subheadline)
                }
                Spacer(minLength: 0)
                NotesToggle(action: toggleNotes)
                Button(action: openHistory) { Image(systemName: "clock") }
                    .accessibilityLabel("History")
                    .frame(width: 32, height: 30)
                Button(action: openSettings) { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
                    .frame(width: 32, height: 30)
            }
            .foregroundStyle(Palette.ink)
        }
    }

    /// Return submits (like Enter on the web); pasted line breaks are kept.
    private var inputBinding: Binding<String> {
        Binding(get: { model.input }, set: { value in
            var value = String(value.prefix(2000))
            if value.hasSuffix("\n") && value.count == model.input.count + 1 && value.dropLast() == model.input[...] {
                value.removeLast()
                model.input = value
                inputFocused.wrappedValue = false
                model.submit()
                return
            }
            model.input = value
        })
    }
}

struct ViewModeControl: View {
    @Environment(ReaderModel.self) private var model
    @Environment(Preferences.self) private var prefs
    let compact: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment(.en, compact ? "EN" : "English", hint: "English only")
            segment(.orig, "Orig", hint: "English and original languages")
            segment(.int, compact ? "Int" : "Interlinear", hint: "Interlinear")
        }
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.fieldBorder.opacity(0.6)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Text display mode")
    }

    private func segment(_ mode: ViewMode, _ label: String, hint: String) -> some View {
        let selected = prefs.viewMode == mode
        return Button {
            prefs.viewMode = mode
            model.retryInterlinear()
        } label: {
            HStack(spacing: 4) {
                Text(label).lineLimit(1).fixedSize()
                if mode == .int && model.interlinearLoadingNow {
                    ProgressView().controlSize(.mini)
                }
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, compact ? 7 : 10)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Palette.paper : Palette.ink)
            .background(selected ? Palette.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct NotesToggle: View {
    @Environment(NotesModel.self) private var notes
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("Notes")
                if notes.activeSession != nil {
                    Circle().fill(Palette.accent).frame(width: 7, height: 7)
                }
            }
        }
        .buttonStyle(.pill(selected: notes.open))
        .accessibilityLabel(notes.activeSession.map { "Session Notes. Active session: " + NotesModel.label($0) } ?? "Session Notes")
    }
}

struct MiniBar: View {
    @Environment(ReaderModel.self) private var model
    var expand: () -> Void
    var toggleNotes: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: expand) {
                HStack(spacing: 6) {
                    Text(model.entryMode.shortLabel)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.tint, in: Capsule())
                    Text(model.miniText).font(.subheadline).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text("▾").foregroundStyle(Palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Expand lookup bar")
            NotesToggle(action: toggleNotes)
            ViewModeControl(compact: true)
        }
    }
}

// MARK: - Split workspace (regular width)

struct SplitWorkspace<Reader: View, Notes: View>: View {
    @ViewBuilder var reader: () -> Reader
    @ViewBuilder var notes: () -> Notes
    @AppStorage("scripture-reader-split-width") private var ratio = 0.62
    @State private var collapsed: String = ""
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let available = geo.size.width - 28
            HStack(spacing: 0) {
                if collapsed != "reader" {
                    reader().frame(width: collapsed == "notes" ? available : max(280, min(available - 280, available * ratio)))
                }
                divider(available: available)
                if collapsed != "notes" {
                    notes().frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func divider(available: CGFloat) -> some View {
        VStack(spacing: 8) {
            Button(collapsed == "reader" ? "›" : "‹") { collapsed = collapsed == "reader" ? "" : "reader" }
                .accessibilityLabel(collapsed == "reader" ? "Expand Scripture" : "Collapse Scripture")
            Capsule().fill(Palette.border).frame(width: 4, height: 44)
                .accessibilityElement()
                .accessibilityLabel("Resize Scripture and Session Notes")
                .accessibilityValue(collapsed == "reader" ? "Scripture collapsed" : collapsed == "notes"
                                    ? "Session Notes collapsed" : "Scripture width \(Int(ratio * 100))%")
                .accessibilityAdjustableAction { direction in
                    collapsed = ""
                    ratio = min(0.85, max(0.15, ratio + (direction == .increment ? 0.05 : -0.05)))
                }
            Button(collapsed == "notes" ? "‹" : "›") { collapsed = collapsed == "notes" ? "" : "notes" }
                .accessibilityLabel(collapsed == "notes" ? "Expand Session Notes" : "Collapse Session Notes")
        }
        .font(.headline)
        .foregroundStyle(Palette.muted)
        .frame(width: 28)
        .frame(maxHeight: .infinity)
        .background(Palette.canvas)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragStart == nil { dragStart = collapsed == "reader" ? 0 : collapsed == "notes" ? 1 : ratio }
                collapsed = ""
                ratio = min(1, max(0, dragStart! + value.translation.width / available))
            }
            .onEnded { _ in
                let width = ratio * available
                if width < 48 {
                    collapsed = "reader"
                    ratio = dragStart.map { $0 > 0 && $0 < 1 ? $0 : 0.62 } ?? 0.62
                } else if width > available - 48 {
                    collapsed = "notes"
                    ratio = dragStart.map { $0 > 0 && $0 < 1 ? $0 : 0.62 } ?? 0.62
                }
                dragStart = nil
            })
    }
}

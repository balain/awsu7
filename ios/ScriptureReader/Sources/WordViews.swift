import SwiftUI

private let dictionaryNames = [
    "bdb": "Brown–Driver–Briggs",
    "lsj": "Liddell–Scott–Jones",
    "ubs-hebrew": "UBS Dictionary of Biblical Hebrew",
    "ubs-greek": "UBS Dictionary of New Testament Greek",
    "brief": "Brief lexicon",
]

private func isPlaceholder(_ value: String?) -> Bool {
    guard let value, !value.isEmpty else { return true }
    return value.allSatisfy { $0 == "-" }
}

struct WordDetailsSheet: View {
    @Environment(ReaderModel.self) private var model
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    let path: WordPath
    let form: String
    @State private var word: WordDetails?
    @State private var status = "Loading word details…"
    @State private var showUsage = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(word?.form ?? form)
                        .font(prefs.originalFont(path.corpus, size: 30))
                        .frame(maxWidth: .infinity, alignment: path.corpus.isHebrew ? .trailing : .leading)
                    if let word {
                        Text(word.reference + " · " + word.edition).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    if !status.isEmpty {
                        Text(status).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    if let word, word.matched { details(word) }
                }
                .padding()
            }
            .background(Palette.paper)
            .navigationTitle("Word details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
            .sheet(isPresented: $showUsage) {
                if let word { OccurrencesSheet(path: path, word: word) { dismiss() } }
            }
        }
        .task {
            do {
                let result = try await model.api.word(path)
                word = result
                status = result.matched ? "" : "Lexical data is unavailable for this occurrence."
            } catch {
                if !Task.isCancelled { status = "Could not load word details. Try again." }
            }
        }
    }

    @ViewBuilder
    private func details(_ word: WordDetails) -> some View {
        let language: Corpus? = path.corpus
        let fields: [(String, String?, Bool)] = [
            ("Tagged form", word.surface != word.form ? word.surface : nil, true),
            ("Lemma", word.lemma, true),
            ("Transliteration", word.translit, false),
            ("Gloss", word.gloss, false),
            ("Morphology", word.morph, false),
            ("Strong’s", word.strong, false),
        ]
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(fields.filter { !isPlaceholder($0.1) }, id: \.0) { label, value, original in
                GridRow {
                    Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.muted)
                    Text(value!)
                        .font(original ? prefs.originalFont(language!, size: 18) : .body)
                        .textSelection(.enabled)
                }
            }
        }

        Text("Definitions").font(.system(.title3, design: .serif).weight(.semibold)).padding(.top, 6)
        let definitions = word.definitions ?? []
        if definitions.isEmpty {
            Text("No dictionary definitions for this word.").font(.subheadline).foregroundStyle(Palette.muted)
        }
        ForEach(Array(definitions.enumerated()), id: \.offset) { index, source in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(source.definitions.enumerated()), id: \.offset) { _, definition in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•")
                            Text(definition).textSelection(.enabled)
                        }
                    }
                    if let attribution = source.attribution {
                        HStack(spacing: 4) {
                            Text(attribution)
                            if let url = source.url, url.hasPrefix("https://"), let link = URL(string: url) {
                                Link(source.license ?? "Source", destination: link)
                            } else if let license = source.license {
                                Text(license)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        if let changes = source.changes {
                            Text(changes).font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                }
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(dictionaryNames[source.source] ?? source.source).font(.subheadline.weight(.semibold))
            }
            .tint(Palette.ink)
            .modifier(InitiallyExpanded(expanded: index == 0))
        }

        if word.strong != nil || word.lemma != nil {
            Button("Occurrences by book") { showUsage = true }
                .foregroundStyle(Palette.accent)
                .padding(.top, 6)
        }
    }
}

/// DisclosureGroup needs a binding to start open; this keeps the first dictionary expanded like the web dialog.
private struct InitiallyExpanded: ViewModifier {
    let expanded: Bool
    @State private var isExpanded: Bool?
    func body(content: Content) -> some View {
        content.disclosureGroupStyle(ExpandableStyle(isExpanded: Binding(
            get: { isExpanded ?? expanded }, set: { isExpanded = $0 })))
    }
}

private struct ExpandableStyle: DisclosureGroupStyle {
    @Binding var isExpanded: Bool
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.snappy) { isExpanded.toggle() }
            } label: {
                HStack {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    configuration.label
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded { configuration.content }
        }
        .padding(10)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct OccurrencesSheet: View {
    @Environment(ReaderModel.self) private var model
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    let path: WordPath
    let word: WordDetails
    let closeAll: () -> Void
    @State private var usage: WordUsage?
    @State private var status = "Loading occurrence counts…"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 4) {
                        Text(word.form).font(prefs.originalFont(path.corpus, size: 20))
                        Text("· " + word.edition)
                    }
                    Text(status).font(.subheadline).foregroundStyle(Palette.muted)
                    if let usage, !usage.byBook.isEmpty { table(usage.byBook) }
                }
                .padding()
            }
            .background(Palette.paper)
            .navigationTitle("Occurrences by book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
        .task {
            do {
                let result = try await model.api.usage(path)
                usage = result
                status = result.basis + " · " + result.occurrences.formatted() + " occurrences in this edition · " +
                    result.exactForm.formatted() + " exact tagged-form matches"
            } catch {
                if !Task.isCancelled { status = "Could not load occurrence counts. Reopen this popup to try again." }
            }
        }
    }

    private func table(_ rows: [UsageBook]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Text("Book").bold()
                Text("All forms").bold().gridColumnAlignment(.trailing)
                Text("Exact form").bold().gridColumnAlignment(.trailing)
            }
            .font(.subheadline)
            Divider()
            ForEach(rows, id: \.bookId) { row in
                GridRow {
                    Text(row.book).font(.subheadline.weight(.semibold))
                    countLink(row, exact: false, count: row.occurrences)
                    countLink(row, exact: true, count: row.exactForm)
                }
            }
        }
    }

    private func countLink(_ row: UsageBook, exact: Bool, count: Int) -> some View {
        Button(count.formatted()) {
            closeAll()
            model.showOccurrences(path, book: row.bookId, exact: exact)
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(Palette.accent)
        .accessibilityLabel((exact ? "Exact form" : "All forms") + " in " + row.book + " (\(count.formatted()))")
    }
}

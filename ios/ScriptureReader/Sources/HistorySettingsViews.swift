import SwiftUI

struct HistorySheet: View {
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button("Clear selected cache") {
                            model.clearSelectedCache(selection)
                            selection.removeAll()
                        }
                        .disabled(model.busy || selection.isEmpty)
                        Spacer()
                        Button("Clear all cache") { model.clearAllCache() }
                            .disabled(model.busy || model.cacheEmpty)
                    }
                    .buttonStyle(.pill)
                    if !model.historyStatus.isEmpty {
                        Text(model.historyStatus).font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                Section {
                    ForEach(model.historyRows, id: \.label) { row in
                        HStack(spacing: 10) {
                            Button {
                                if selection.contains(row.label) { selection.remove(row.label) } else { selection.insert(row.label) }
                            } label: {
                                Image(systemName: selection.contains(row.label) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(row.cached ? Palette.accent : Palette.muted.opacity(0.4))
                            }
                            .buttonStyle(.plain)
                            .disabled(!row.cached || model.busy)
                            .accessibilityLabel("Select " + row.label)
                            Button(row.label) {
                                dismiss()
                                model.openHistory(row.label)
                            }
                            .foregroundStyle(Palette.ink)
                            .disabled(model.busy)
                            Spacer()
                            Text(row.cached ? "Cached" : "Uncached").font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                }
                HistoryPager(manage: false)
            }
            .scrollContentBackground(.hidden)
            .background(Palette.canvas)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
            .onChange(of: model.historyRows) { _, rows in
                selection.formIntersection(Set(rows.filter(\.cached).map(\.label)))
            }
        }
    }
}

struct HistoryPager: View {
    @Environment(ReaderModel.self) private var model
    let manage: Bool

    var body: some View {
        if model.historyPage > 0 || model.historyHasMore {
            HStack {
                Button("Newer") { model.stepHistoryPage(-1, manage: manage) }
                    .disabled(model.busy || model.historyPage == 0)
                Spacer()
                Button("Older") { model.stepHistoryPage(1, manage: manage) }
                    .disabled(model.busy || !model.historyHasMore)
            }
            .buttonStyle(.pill)
        }
    }
}

struct SettingsSheet: View {
    @Environment(ReaderModel.self) private var model
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    @State private var serverURL = ""

    var body: some View {
        @Bindable var prefs = prefs
        NavigationStack {
            Form {
                Section {
                    Picker("Theme", selection: $prefs.theme) {
                        ForEach(ThemeChoice.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    slider("Space between verses", value: $prefs.verseSpacing, range: 0...32, step: 1, unit: " px")
                    slider("Passage font size", value: $prefs.verseSize, range: 10...48, step: 1, unit: " px")
                    Picker("English font", selection: $prefs.englishFont) {
                        ForEach(FontChoice.english) { Text($0.label).tag($0.id) }
                    }
                    Picker("Hebrew font", selection: $prefs.hebrewFont) {
                        ForEach(FontChoice.hebrew) { Text($0.label).tag($0.id) }
                    }
                    Picker("Greek font", selection: $prefs.greekFont) {
                        ForEach(FontChoice.greek) { Text($0.label).tag($0.id) }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        preview("In the beginning", "בְּרֵאשִׁית", .WLC)
                        preview("The light shines", "τὸ φῶς φαίνει", .GNT)
                    }
                    .padding(.vertical, 4)
                    .accessibilityLabel("Font preview")
                } footer: {
                    Text("Fonts use your device’s installed typefaces.")
                }

                Section {
                    slider("Navigator bubble size", value: $prefs.pickerBubbleSize, range: 80...150, step: 10, unit: "%")
                    Picker("Picker selection", selection: $prefs.selectionMode) {
                        ForEach(SelectionMode.allCases, id: \.self) { Text($0.verb).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Open History on startup", isOn: $prefs.historyOnStart)
                }

                Section {
                    TextField("http://127.0.0.1:3000", text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(applyServer)
                    Button("Connect", action: applyServer)
                        .disabled(serverURL.trimmingCharacters(in: .whitespaces).isEmpty)
                    if !model.serverStatus.isEmpty {
                        Text(model.serverStatus).font(.footnote).foregroundStyle(Palette.muted)
                    }
                } header: {
                    Text("Server")
                } footer: {
                    Text("The Scripture Reader server that supplies Bible text, search, and Session Notes. http:// and port 3000 are added if you leave them out.")
                }

                Section {
                    DisclosureGroup("Manage history") {
                        HStack {
                            Text(model.manageStatus).font(.footnote).foregroundStyle(Palette.muted)
                            Spacer()
                            if model.deletedEntry != nil {
                                Button("Undo") { model.undoDelete() }.buttonStyle(.pill).disabled(model.busy)
                            }
                        }
                        ForEach(model.historyRows, id: \.label) { row in
                            HStack {
                                Text(row.label)
                                Spacer()
                                Button("Delete") { model.deleteHistory(row.label) }
                                    .buttonStyle(.pill)
                                    .disabled(model.busy)
                                    .accessibilityLabel("Delete " + row.label + " from history")
                            }
                        }
                        HistoryPager(manage: true)
                    }
                    DisclosureGroup("Credits") {
                        Text(creditText).font(.footnote)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.canvas)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
            .onAppear { serverURL = prefs.serverURL }
        }
    }

    private var creditText: AttributedString {
        (try? AttributedString(markdown: "Cross-reference data adapted from [OpenBible.info](https://www.openbible.info/labs/cross-references/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)."))
            ?? AttributedString("Cross-reference data adapted from OpenBible.info under CC BY 4.0.")
    }

    private func applyServer() {
        prefs.serverURL = serverURL.trimmingCharacters(in: .whitespaces)
        model.applyServerURL()
        serverURL = prefs.serverURL
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int(value.wrappedValue))" + unit).monospacedDigit().foregroundStyle(Palette.muted)
            }
            Slider(value: value, in: range, step: step).accessibilityLabel(label)
        }
    }

    private func preview(_ english: String, _ original: String, _ corpus: Corpus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(english).font(prefs.englishFont())
            Text(original)
                .font(prefs.originalFont(corpus))
                .frame(maxWidth: .infinity, alignment: corpus.isHebrew ? .trailing : .leading)
                .padding(.leading, 12)
        }
    }
}

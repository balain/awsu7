import SwiftUI

/// The per-verse menu (`#verse-menu` in index.html): highlight colors, an optional run through later
/// verses, bookmark, and a note. Closing the menu saves the note; clearing its text deletes it.
struct VerseMenuSheet: View {
    @Environment(AnnotationsModel.self) private var annotations
    @Environment(\.dismiss) private var dismiss
    let target: VerseMenuTarget
    @State private var note = ""
    @State private var openedNote = ""
    @State private var through = ""
    @State private var confirmation = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        let record = annotations.records[target.ref]
        NavigationStack {
            Form {
                Section("Highlight") {
                    HStack(spacing: 10) {
                        colorButton(nil, selected: record?.highlight == nil)
                        ForEach(HighlightColor.allCases) { color in
                            colorButton(color, selected: record?.highlight == color.rawValue)
                        }
                    }
                    if !target.later.isEmpty {
                        Picker("Through", selection: $through) {
                            Text("This verse only").tag("")
                            ForEach(target.later, id: \.ref) { Text($0.label).tag($0.ref) }
                        }
                    }
                    if !confirmation.isEmpty {
                        Text(confirmation).font(.caption).foregroundStyle(Palette.muted)
                    }
                }
                Section {
                    Button(record?.bookmarked != nil ? "Remove bookmark" : "Bookmark",
                           systemImage: record?.bookmarked != nil ? "star.fill" : "star") {
                        annotations.toggleBookmark(target.ref, label: target.label)
                    }
                }
                Section("Note") {
                    TextField("Add a note", text: $note, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($noteFocused)
                        .onChange(of: note) { _, value in
                            let limited = AnnotationsModel.limitNote(value)
                            if limited != value { note = limited }
                        }
                }
                Section {
                    if let error = annotations.saveError {
                        Text(error).font(.caption).foregroundStyle(Palette.error)
                    }
                    if !annotations.syncStatus.isEmpty {
                        Text(annotations.syncStatus).font(.caption)
                            .foregroundStyle(annotations.syncStatusIsError ? Palette.error : Palette.muted)
                    }
                }
            }
            .navigationTitle(target.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear {
            openedNote = record?.note ?? ""
            note = openedNote
        }
        .onDisappear {
            // Only an edit is saved, so closing the menu can't undo a note that synced in meanwhile.
            if note != openedNote { annotations.setNote(target.ref, label: target.label, note) }
        }
    }

    private func colorButton(_ color: HighlightColor?, selected: Bool) -> some View {
        Button {
            // Each verse in the run gets its own record, so it can be changed on its own later.
            annotations.setHighlight(target.ref, label: target.label, color)
            if !through.isEmpty {
                for verse in target.later {
                    annotations.setHighlight(verse.ref, label: verse.label, color)
                    if verse.ref == through { break }
                }
                let end = target.later.first { $0.ref == through }?.label ?? ""
                confirmation = (color == nil ? "Removed the highlight from " : "Highlighted ") + target.label + " through " + end + "."
            }
        } label: {
            ZStack {
                Circle().fill(color?.color ?? Palette.field)
                Circle().stroke(selected ? Palette.accent : Palette.fieldBorder, lineWidth: selected ? 3 : 1)
                if color == nil { Image(systemName: "slash.circle").foregroundStyle(Palette.muted) }
            }
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color.map { $0.rawValue.capitalized } ?? "No highlight")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

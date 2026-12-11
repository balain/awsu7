import SwiftUI

struct NotesPanel: View {
    @Environment(NotesModel.self) private var notes
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Session Notes").font(.system(.title3, design: .serif)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close", action: onClose).buttonStyle(.pill)
            }
            .padding([.horizontal, .top])
            .padding(.bottom, 6)
            if !notes.status.isEmpty {
                Text(notes.status)
                    .font(.footnote)
                    .foregroundStyle(notes.statusIsError ? Palette.error : Palette.muted)
                    .padding(.horizontal)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch notes.view {
                    case .unlock: UnlockView()
                    case .archive: ArchiveView()
                    case .sessionForm: SessionFormView()
                    case .session: SessionView()
                    case .unconfigured:
                        Text("Session Notes is not configured on this server.").foregroundStyle(Palette.muted)
                    case nil: EmptyView()
                    }
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Palette.paper)
    }
}

private struct UnlockView: View {
    @Environment(NotesModel.self) private var notes
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Use the same access key on each device to open your notes.").font(.subheadline).foregroundStyle(Palette.muted)
            SecureField("Notes access key", text: $key)
                .textContentType(.password)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            Button("Unlock notes", action: submit)
                .buttonStyle(.pillProminent)
                .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || notes.working)
        }
    }

    private func submit() {
        guard !key.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        notes.unlock(key)
        key = ""
    }
}

private struct ArchiveView: View {
    @Environment(NotesModel.self) private var notes

    var body: some View {
        @Bindable var notes = notes
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Start a session") { if !notes.working { notes.startSessionForm() } }
                    .buttonStyle(.pillProminent)
                Button("Refresh") { notes.work { try await notes.refresh() } }
                    .buttonStyle(.pill)
            }
            TextField("Scripture, title, teacher or note", text: $notes.query)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search sessions")
            Picker("Session type", selection: $notes.filterType) {
                Text("All session types").tag("")
                ForEach(NotesModel.sessionTypes, id: \.0) { Text($0.1).tag($0.0) }
            }
            HStack {
                OptionalDatePicker(label: "From", date: $notes.from)
                OptionalDatePicker(label: "Through", date: $notes.through)
            }
            let list = notes.filteredSessions
            ForEach(list) { session in
                Button {
                    if !notes.working { notes.activate(session.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NotesModel.displayDate(session) + (session.title.isEmpty ? "" : " · " + NotesModel.typeLabel(session.type)))
                            .font(.caption).foregroundStyle(Palette.muted)
                        Text(NotesModel.label(session)).font(.headline).foregroundStyle(Palette.ink)
                        Text([session.teacher, "\(session.entries.count)" + (session.entries.count == 1 ? " entry" : " entries")]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(session.id == notes.activeId ? Palette.tint : Palette.field, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(session.id == notes.activeId ? Palette.accent : Palette.border))
                }
                .buttonStyle(.plain)
            }
            if list.isEmpty {
                Text(notes.sessions.isEmpty ? "Start a session to save your first notes." : "No sessions match these filters.")
                    .font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
    }
}

private struct OptionalDatePicker: View {
    let label: String
    @Binding var date: Date?

    var body: some View {
        if let value = date {
            HStack(spacing: 4) {
                DatePicker(label, selection: Binding(get: { value }, set: { date = $0 }), displayedComponents: .date)
                    .environment(\.timeZone, TimeZone(identifier: "UTC")!)
                Button {
                    date = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted)
                }
                .accessibilityLabel("Clear " + label)
            }
        } else {
            Button(label + "…") { date = Date() }.buttonStyle(.pill)
        }
    }
}

private struct SessionFormView: View {
    @Environment(NotesModel.self) private var notes

    var body: some View {
        @Bindable var notes = notes
        VStack(alignment: .leading, spacing: 12) {
            Text(notes.formRevision > 0 ? "Edit session" : "Start a session").font(.headline)
            Picker("Session type", selection: $notes.formType) {
                ForEach(NotesModel.sessionTypes, id: \.0) { Text($0.1).tag($0.0) }
            }
            DatePicker("Date", selection: $notes.formDate, displayedComponents: .date)
                .environment(\.timeZone, TimeZone(identifier: "UTC")!)
            TextField("Title (optional)", text: $notes.formTitle)
                .textFieldStyle(.roundedBorder)
                .onChange(of: notes.formTitle) { _, v in if v.count > 120 { notes.formTitle = String(v.prefix(120)) } }
            TextField("Teacher or speaker (optional)", text: $notes.formTeacher)
                .textFieldStyle(.roundedBorder)
                .onChange(of: notes.formTeacher) { _, v in if v.count > 120 { notes.formTeacher = String(v.prefix(120)) } }
            HStack {
                Button(notes.formRevision > 0 ? "Save details" : "Start session") { notes.saveSessionForm() }
                    .buttonStyle(.pillProminent)
                    .disabled(notes.working)
                Button("Cancel") { notes.cancelSessionForm() }.buttonStyle(.pill)
            }
        }
    }
}

private struct SessionView: View {
    @Environment(NotesModel.self) private var notes
    @FocusState private var noteFocused: Bool
    @State private var pendingDelete: NoteEntry?

    var body: some View {
        @Bindable var notes = notes
        if let session = notes.activeSession {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button("‹ All sessions") { notes.back() }.buttonStyle(.pill)
                    Button("Edit details") { notes.editSession() }.buttonStyle(.pill)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(NotesModel.displayDate(session) + (session.title.isEmpty ? "" : " · " + NotesModel.typeLabel(session.type)))
                        .font(.caption).foregroundStyle(Palette.muted)
                    Text(NotesModel.label(session)).font(.system(.title3, design: .serif).weight(.semibold))
                    if !session.teacher.isEmpty {
                        Text(session.teacher).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                }

                composer
                    .disabled(notes.composerDisabled)

                if session.entries.isEmpty {
                    Text("Entries appear here as you capture them.").font(.subheadline).foregroundStyle(Palette.muted)
                }
                ForEach(Array(session.entries.enumerated()), id: \.element.id) { index, entry in
                    entryRow(entry, index: index, count: session.entries.count)
                }
            }
            .confirmationDialog("Delete this entry?", isPresented: Binding(get: { pendingDelete != nil },
                                                                           set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let entry = pendingDelete { notes.delete(entry) }
                    pendingDelete = nil
                }
            }
            .onChange(of: notes.composerFocusToken) { noteFocused = true }
        }
    }

    private var composer: some View {
        @Bindable var notes = notes
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(notes.entryHeading).font(.subheadline.weight(.semibold))
                Spacer()
                Text(notes.saveStatus).font(.caption).foregroundStyle(notes.saveStatusIsError ? Palette.error : Palette.muted)
            }
            Picker("Written by", selection: edited(\.source)) {
                Text("Teacher").tag("teacher")
                Text("My notes").tag("personal")
            }
            .pickerStyle(.segmented)
            TextField("Rom 8:1–4", text: edited(\.referencesText, limit: 2000))
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("Scripture references")
            TextField("Write a comment or thought", text: edited(\.noteText, limit: 8000), axis: .vertical)
                .lineLimit(3...10)
                .textFieldStyle(.roundedBorder)
                .focused($noteFocused)
                .accessibilityLabel("Note")
            HStack {
                Toggle("Highlight verses", isOn: edited(\.highlight))
                    .toggleStyle(.switch)
                    .fixedSize()
                    .font(.subheadline)
                Spacer()
                Button(notes.nextLabel) { notes.submitEntry() }.buttonStyle(.pillProminent)
            }
            if notes.recoveryVisible {
                HStack {
                    if notes.copyVisible { Button("Save as new entry") { notes.saveAsNew() }.buttonStyle(.pill) }
                    Button("Discard changes") { notes.discardEdit() }.buttonStyle(.pill)
                }
            }
        }
        .padding(10)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.border))
    }

    /// A binding that autosaves only on user edits, not when the composer is reset in code.
    private func edited<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<NotesModel, T>) -> Binding<T> {
        Binding(get: { notes[keyPath: keyPath] }, set: { value in
            guard notes[keyPath: keyPath] != value else { return }
            notes[keyPath: keyPath] = value
            notes.scheduleSave()
        })
    }

    private func edited(_ keyPath: ReferenceWritableKeyPath<NotesModel, String>, limit: Int) -> Binding<String> {
        Binding(get: { notes[keyPath: keyPath] }, set: { value in
            let value = String(value.prefix(limit))
            guard notes[keyPath: keyPath] != value else { return }
            notes[keyPath: keyPath] = value
            notes.scheduleSave()
        })
    }

    private func entryRow(_ entry: NoteEntry, index: Int, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.source == "teacher" ? "Teacher" : "My notes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                Spacer()
                Button("Edit") { notes.edit(entry) }
                Button("↑") { notes.move(entry, up: true) }
                    .disabled(index == 0)
                    .accessibilityLabel("Move entry \(index + 1) up")
                Button("↓") { notes.move(entry, up: false) }
                    .disabled(index == count - 1)
                    .accessibilityLabel("Move entry \(index + 1) down")
                Button("Delete") { pendingDelete = entry }
            }
            .buttonStyle(.pill)
            .font(.caption)
            if !entry.references.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(entry.references, id: \.label) { ref in
                        Button(ref.label) { notes.openPassage(ref.label) }
                            .buttonStyle(.pill)
                            .accessibilityLabel(entry.highlight ? "Open highlighted passage " + ref.label : ref.label)
                    }
                }
            }
            if !entry.text.isEmpty {
                Text(entry.text).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(entry.highlight ? Palette.sessionHighlight : Palette.paper, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.border))
    }
}

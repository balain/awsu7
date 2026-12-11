import SwiftUI

@main
struct ScriptureReaderApp: App {
    @State private var preferences: Preferences
    @State private var reader: ReaderModel
    @State private var notes: NotesModel
    @State private var annotations: AnnotationsModel

    init() {
        let preferences = Preferences()
        let reader = ReaderModel(preferences: preferences)
        _preferences = State(initialValue: preferences)
        _reader = State(initialValue: reader)
        _notes = State(initialValue: NotesModel(reader: reader))
        _annotations = State(initialValue: AnnotationsModel(client: { reader.api }))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(preferences)
                .environment(reader)
                .environment(notes)
                .environment(annotations)
                .preferredColorScheme(preferences.theme.colorScheme)
                .tint(Palette.accent)
        }
    }
}

import SwiftUI

enum ThemeChoice: String, CaseIterable, Codable {
    case system, light, dark
    var label: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum SelectionMode: String, CaseIterable, Codable {
    case prepend, append, replace
    var verb: String { rawValue.capitalized }
}

enum ViewMode: String, CaseIterable {
    case en, orig, int
}

struct FontChoice: Hashable, Identifiable {
    let id: String
    let label: String
    /// Installed face name; nil uses the generic family.
    let face: String?
    let serif: Bool

    func font(size: CGFloat) -> Font {
        if let face, UIFont(name: face, size: size) != nil { return .custom(face, fixedSize: size) }
        return .system(size: size, design: serif ? .serif : .default)
    }

    static let english = [
        FontChoice(id: "system-ui, sans-serif", label: "System sans-serif", face: nil, serif: false),
        FontChoice(id: "Georgia, serif", label: "Georgia", face: "Georgia", serif: true),
        FontChoice(id: "Arial, sans-serif", label: "Arial", face: "ArialMT", serif: false),
        FontChoice(id: "Times New Roman, serif", label: "Times New Roman", face: "TimesNewRomanPSMT", serif: true),
    ]
    static let hebrew = [
        FontChoice(id: "serif", label: "System serif", face: nil, serif: true),
        FontChoice(id: "SBL Hebrew, serif", label: "SBL Hebrew", face: "SBLHebrew", serif: true),
        FontChoice(id: "Ezra SIL, serif", label: "Ezra SIL", face: "EzraSIL", serif: true),
        FontChoice(id: "Arial, sans-serif", label: "Arial", face: "ArialMT", serif: false),
    ]
    static let greek = [
        FontChoice(id: "serif", label: "System serif", face: nil, serif: true),
        FontChoice(id: "SBL Greek, serif", label: "SBL Greek", face: "SBLGreek", serif: true),
        FontChoice(id: "Gentium Plus, serif", label: "Gentium Plus", face: "GentiumPlus", serif: true),
        FontChoice(id: "Georgia, serif", label: "Georgia", face: "Georgia", serif: true),
    ]
}

/// Mirrors the `scripture-reader-preferences` localStorage record. Values persist immediately.
@MainActor @Observable
final class Preferences {
    private let defaults = UserDefaults.standard
    private static let key = "scripture-reader-preferences"

    var theme: ThemeChoice = .system { didSet { save() } }
    var verseSize: Double = 12 { didSet { save() } }
    var verseSpacing: Double = 16 { didSet { save() } }
    var englishFont = FontChoice.english[0].id { didSet { save() } }
    var hebrewFont = FontChoice.hebrew[0].id { didSet { save() } }
    var greekFont = FontChoice.greek[0].id { didSet { save() } }
    var pickerBubbleSize: Double = 100 { didSet { save() } }
    var selectionMode: SelectionMode = .prepend { didSet { save() } }
    var historyOnStart = false { didSet { save() } }
    var showOriginal = true { didSet { save() } }
    var showInterlinear = false { didSet { save() } }
    var interlinearMode = "gloss" { didSet { save() } }
    var serverURL = "http://127.0.0.1:3000" { didSet { save() } }

    private var loading = true

    init() {
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let value = (saved["theme"] as? String).flatMap(ThemeChoice.init) { theme = value }
            if let value = saved["verseSize"] as? Double, (10...48).contains(value) { verseSize = value }
            if let value = saved["verseSpacing"] as? Double, (0...32).contains(value) { verseSpacing = value }
            if let value = saved["englishFont"] as? String, FontChoice.english.contains(where: { $0.id == value }) { englishFont = value }
            if let value = saved["hebrewFont"] as? String, FontChoice.hebrew.contains(where: { $0.id == value }) { hebrewFont = value }
            if let value = saved["greekFont"] as? String, FontChoice.greek.contains(where: { $0.id == value }) { greekFont = value }
            if let value = saved["pickerBubbleSize"] as? Double, (80...150).contains(value) { pickerBubbleSize = value }
            if let value = (saved["selectionMode"] as? String).flatMap(SelectionMode.init) { selectionMode = value }
            historyOnStart = saved["historyOnStart"] as? Bool == true
            showOriginal = saved["showOriginal"] as? Bool != false
            showInterlinear = saved["showInterlinear"] as? Bool == true
            interlinearMode = saved["interlinearMode"] as? String == "nas95" ? "nas95" : "gloss"
            if let value = saved["serverURL"] as? String, URL(string: value) != nil { serverURL = value }
        }
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let values: [String: Any] = [
            "theme": theme.rawValue, "verseSize": verseSize, "verseSpacing": verseSpacing,
            "englishFont": englishFont, "hebrewFont": hebrewFont, "greekFont": greekFont,
            "pickerBubbleSize": pickerBubbleSize, "selectionMode": selectionMode.rawValue,
            "historyOnStart": historyOnStart, "showOriginal": showOriginal,
            "showInterlinear": showInterlinear, "interlinearMode": interlinearMode, "serverURL": serverURL,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: values) { defaults.set(data, forKey: Self.key) }
    }

    var viewMode: ViewMode {
        get { !showOriginal ? .en : showInterlinear ? .int : .orig }
        set {
            showOriginal = newValue != .en
            showInterlinear = newValue == .int
        }
    }

    var bubbleScale: CGFloat { pickerBubbleSize / 100 }
    var originalSize: CGFloat { verseSize * 1.15 }

    func englishFont(size: CGFloat? = nil) -> Font {
        (FontChoice.english.first { $0.id == englishFont } ?? FontChoice.english[0]).font(size: size ?? verseSize)
    }

    func originalFont(_ corpus: Corpus, size: CGFloat? = nil) -> Font {
        let choices = corpus.isHebrew ? FontChoice.hebrew : FontChoice.greek
        let id = corpus.isHebrew ? hebrewFont : greekFont
        return (choices.first { $0.id == id } ?? choices[0]).font(size: size ?? originalSize)
    }
}

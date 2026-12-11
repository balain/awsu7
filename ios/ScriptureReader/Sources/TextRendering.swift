import SwiftUI

enum TextRendering {
    private static let wordPattern = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+"#)

    /// Original-language text where every word is a `word://` link. `highlights` holds UTF-16 start offsets.
    static func original(_ text: String, corpus: Corpus, bookId: Int, chapter: Int, verse: Int,
                         highlights: Set<Int>?) -> AttributedString {
        let ns = text as NSString
        let result = NSMutableAttributedString(string: text)
        for match in wordPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let path = WordPath(corpus: corpus, bookId: bookId, chapter: chapter, verse: verse, offset: match.range.location)
            let word = ns.substring(with: match.range)
            var components = URLComponents(url: path.url, resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "w", value: word)]
            result.addAttribute(.link, value: components.url ?? path.url, range: match.range)
        }
        var attributed = AttributedString(result)
        if let highlights, !highlights.isEmpty {
            for match in wordPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            where highlights.contains(match.range.location) {
                if let range = Range(match.range, in: attributed) {
                    attributed[range].backgroundColor = Palette.mark
                    attributed[range].inlinePresentationIntent = .stronglyEmphasized
                }
            }
        }
        return attributed
    }

    /// English text with UTF-16 `[start, end)` ranges marked.
    static func english(_ text: String, highlights: [[Int]], linked: [(Int, Int)] = []) -> AttributedString {
        var attributed = AttributedString(text)
        let length = (text as NSString).length
        for pair in highlights where pair.count == 2 {
            let start = max(0, min(pair[0], length)), end = max(start, min(pair[1], length))
            if let range = Range(NSRange(location: start, length: end - start), in: attributed) {
                attributed[range].backgroundColor = Palette.mark
            }
        }
        for (start, end) in linked {
            let s = max(0, min(start, length)), e = max(s, min(end, length))
            if let range = Range(NSRange(location: s, length: e - s), in: attributed) {
                attributed[range].backgroundColor = Palette.linked
                attributed[range].underlineStyle = .single
            }
        }
        return attributed
    }
}

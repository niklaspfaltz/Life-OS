import Foundation

/// Case- and diacritic-insensitive text matching used by every search field.
public enum TextSearch {
    public static func normalize(_ text: String) -> String {
        fold(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Case/diacritic folding without trimming (keeps character offsets comparable).
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// True when every whitespace-separated term of `query` occurs in at least one field.
    public static func matches(_ query: String, fields: [String?]) -> Bool {
        let terms = normalize(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return true }
        let haystack = fields.compactMap { $0 }.map(normalize)
        return terms.allSatisfy { term in haystack.contains { $0.contains(term) } }
    }

    /// A short excerpt around the first occurrence of the first query term.
    public static func excerpt(of text: String, around query: String?, radius: Int = 80) -> String {
        let collapsed = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        guard let query, let term = normalize(query).split(separator: " ").first.map(String.init),
              !term.isEmpty else {
            return truncate(collapsed, to: radius * 2)
        }
        let normalized = fold(collapsed)
        guard normalized.count == collapsed.count,
              let range = normalized.range(of: term) else {
            return truncate(collapsed, to: radius * 2)
        }
        let offset = normalized.distance(from: normalized.startIndex, to: range.lowerBound)
        let startOffset = max(0, offset - radius)
        let endOffset = min(collapsed.count, offset + term.count + radius)
        let start = collapsed.index(collapsed.startIndex, offsetBy: startOffset)
        let end = collapsed.index(collapsed.startIndex, offsetBy: endOffset)
        var result = String(collapsed[start..<end]).trimmingCharacters(in: .whitespaces)
        if startOffset > 0 { result = "…" + result }
        if endOffset < collapsed.count { result += "…" }
        return result
    }

    public static func truncate(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        return String(text.prefix(length)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

import Foundation

public enum KnowledgeKind: String, Codable, CaseIterable, Sendable {
    case note, idea, bookSummary, quote, learning

    public var title: String {
        switch self {
        case .note: "Note"
        case .idea: "Idea"
        case .bookSummary: "Book Summary"
        case .quote: "Quote"
        case .learning: "Learning"
        }
    }

    public var symbol: String {
        switch self {
        case .note: "doc.text"
        case .idea: "lightbulb"
        case .bookSummary: "book"
        case .quote: "quote.opening"
        case .learning: "graduationcap"
        }
    }
}

public struct KnowledgeNoteSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var title: String
    public var body: String
    public var kind: KnowledgeKind
    public var tags: [String]
    public var isFavorite: Bool
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, body: String = "", kind: KnowledgeKind = .note, tags: [String] = [],
                isFavorite: Bool = false, updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.body = body
        self.kind = kind
        self.tags = tags
        self.isFavorite = isFavorite
        self.updatedAt = updatedAt
    }
}

/// `[[Wiki Links]]` between notes.
public enum WikiLinkParser {
    /// Titles referenced as `[[Title]]` or `[[Title|alias]]`, in order of first appearance, deduplicated.
    public static func linkedTitles(in text: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var remainder = Substring(text)
        while let open = remainder.range(of: "[[") {
            let afterOpen = remainder[open.upperBound...]
            guard let close = afterOpen.range(of: "]]") else { break }
            let inner = afterOpen[..<close.lowerBound]
            let title = inner.split(separator: "|", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if !title.isEmpty, !title.contains("[["), seen.insert(TextSearch.normalize(title)).inserted {
                result.append(title)
            }
            remainder = afterOpen[close.upperBound...]
        }
        return result
    }

    /// Resolves linked titles to note IDs (case/diacritic-insensitive title match).
    public static func resolveLinks(in text: String, notes: [KnowledgeNoteSnapshot]) -> [UUID] {
        let byTitle = Dictionary(notes.map { (TextSearch.normalize($0.title), $0.id) }, uniquingKeysWith: { first, _ in first })
        return linkedTitles(in: text).compactMap { byTitle[TextSearch.normalize($0)] }
    }

    /// Notes whose body links to `note` (backlinks).
    public static func backlinks(to note: KnowledgeNoteSnapshot, in notes: [KnowledgeNoteSnapshot]) -> [KnowledgeNoteSnapshot] {
        let target = TextSearch.normalize(note.title)
        return notes.filter { other in
            other.id != note.id && linkedTitles(in: other.body).contains { TextSearch.normalize($0) == target }
        }
    }
}

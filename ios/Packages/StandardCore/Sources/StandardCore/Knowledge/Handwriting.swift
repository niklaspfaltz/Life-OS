import Foundation

/// The paper behind a handwritten note.
public enum NotePaper: String, Codable, CaseIterable, Sendable {
    case blank, lined, grid, dotted

    public var title: String {
        switch self {
        case .blank: "Blank"
        case .lined: "Lined"
        case .grid: "Grid"
        case .dotted: "Dotted"
        }
    }

    public var symbol: String {
        switch self {
        case .blank: "rectangle"
        case .lined: "line.3.horizontal"
        case .grid: "squareshape.split.3x3"
        case .dotted: "circle.grid.3x3"
        }
    }

    /// Where the ruled lines (lined, grid) or the rows of dots (dotted) run, in page points.
    /// Lined paper leaves two lines free at the top for a heading.
    public func rows(pageHeight: Double) -> [Double] {
        let spacing = HandwritingLayout.lineSpacing
        let first: Double
        switch self {
        case .blank: return []
        case .lined: first = spacing * 2
        case .grid, .dotted: first = spacing
        }
        guard pageHeight >= first else { return [] }
        return Array(stride(from: first, through: pageHeight, by: spacing))
    }

    /// Where the vertical lines of grid paper and the dots of a row run, in page points.
    public func columns(pageWidth: Double) -> [Double] {
        let spacing = HandwritingLayout.lineSpacing
        guard self == .grid || self == .dotted, pageWidth >= spacing else { return [] }
        return Array(stride(from: spacing, through: pageWidth, by: spacing))
    }
}

/// Sizes of a handwritten page. A page keeps the width it was first written at; other screens
/// scale it to fit, so the writing looks the same on an iPhone and an iPad.
public enum HandwritingLayout {
    /// Distance between lines, grid lines and dots, in page points.
    public static let lineSpacing: Double = 36
    /// Narrowest and widest page a new note gets.
    public static let pageWidths: ClosedRange<Double> = 320...1024
    /// How far you can zoom in to write small, beyond fitting the page to the screen.
    public static let maximumZoom: Double = 3

    /// The width of a new page: the screen's width, within `pageWidths`.
    public static func newPageWidth(viewWidth: Double) -> Double {
        guard viewWidth.isFinite, viewWidth > 0 else { return pageWidths.lowerBound }
        return min(max(viewWidth.rounded(), pageWidths.lowerBound), pageWidths.upperBound)
    }

    /// The zoom at which the page fills the width of the view.
    public static func fitScale(viewWidth: Double, pageWidth: Double) -> Double {
        guard viewWidth > 0, pageWidth > 0 else { return 1 }
        return viewWidth / pageWidth
    }

    /// The height of the page while writing: at least what is on screen, and always room below
    /// the lowest stroke (at least three quarters of a screen), ending on a full line.
    /// - Parameters:
    ///   - drawingBottom: the lowest point of the writing, nil for an empty page.
    ///   - visibleHeight: the height of the view, in page points.
    public static func pageHeight(drawingBottom: Double?, visibleHeight: Double) -> Double {
        let screen = max(visibleHeight, lineSpacing * 4)
        guard let drawingBottom, drawingBottom.isFinite, drawingBottom > 0 else { return screen }
        let wanted = drawingBottom + max(screen * 0.75, lineSpacing * 6)
        return max(screen, roundedUpToLine(wanted))
    }

    /// The height of a read-only preview: down to one line below the lowest stroke, at least
    /// four lines.
    public static func previewHeight(drawingBottom: Double?) -> Double {
        let minimum = lineSpacing * 4
        guard let drawingBottom, drawingBottom.isFinite, drawingBottom > 0 else { return minimum }
        return max(minimum, roundedUpToLine(drawingBottom + lineSpacing))
    }

    private static func roundedUpToLine(_ value: Double) -> Double {
        (value / lineSpacing).rounded(.up) * lineSpacing
    }
}

/// What the device recognised in a handwritten note: used for search and for its title.
public enum HandwrittenNote {
    /// The title a handwritten note gets when the user gives it none.
    public static let defaultTitle = "Handwritten note"
    /// The longest recognised text kept for search.
    public static let textLimit = 5000
    /// The longest title taken from the handwriting.
    public static let titleLimit = 60

    /// The recognised lines as one text: each line trimmed, with single spaces, empty lines
    /// dropped, at most `textLimit` characters.
    public static func text(fromLines lines: [String]) -> String {
        let cleaned = lines
            .map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return cleaned.count <= textLimit ? cleaned : String(cleaned.prefix(textLimit))
    }

    /// The title to save: what the user typed, or the default title.
    public static func title(typed: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultTitle : trimmed
    }

    /// A title from the first recognised line, for a note that still has the default title;
    /// nil when the note has a title of its own or the line has fewer than two letters.
    public static func suggestedTitle(current: String, recognized: String) -> String? {
        guard current == defaultTitle else { return nil }
        guard let line = recognized.split(whereSeparator: { $0.isNewline }).first.map(String.init) else { return nil }
        let collapsed = line.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard collapsed.filter(\.isLetter).count >= 2 else { return nil }
        guard collapsed.count > titleLimit else { return collapsed }
        let cut = collapsed.prefix(titleLimit)
        let words = cut.split(separator: " ").dropLast()
        let shortened = words.isEmpty ? String(cut) : words.joined(separator: " ")
        return shortened + "…"
    }
}

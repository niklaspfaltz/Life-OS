import Foundation

/// The look of the journal: paper, ink, typeface and lines. Chosen in the app guide or in
/// Settings → Journal, changeable at any time. Every style keeps body text at 7:1 or more
/// against its paper in light and dark mode (tested), so writing stays easy to read.
public enum JournalStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case classic, minimal, notebook, typewriter, linen, blush, midnight

    public var id: String { rawValue }

    public enum Typeface: String, Codable, Sendable { case serif, sans, mono, rounded }

    public var title: String {
        switch self {
        case .classic: "Classic"
        case .minimal: "Minimal"
        case .notebook: "Notebook"
        case .typewriter: "Typewriter"
        case .linen: "Linen"
        case .blush: "Blush"
        case .midnight: "Midnight"
        }
    }

    public var summary: String {
        switch self {
        case .classic: "Serif type on warm paper"
        case .minimal: "Clean type on a plain white page"
        case .notebook: "Ruled lines and blue ink"
        case .typewriter: "Monospaced type, like a typed page"
        case .linen: "Soft rounded type on sage paper"
        case .blush: "Serif type on rose paper"
        case .midnight: "Light ink on deep blue, day and night"
        }
    }

    public var typeface: Typeface {
        switch self {
        case .classic, .notebook, .blush: .serif
        case .minimal: .sans
        case .typewriter: .mono
        case .linen: .rounded
        case .midnight: .serif
        }
    }

    /// Ruled lines behind the text.
    public var isRuled: Bool { self == .notebook }

    /// Extra space between lines, in points.
    public var lineSpacing: Double {
        switch self {
        case .notebook: 8
        case .typewriter: 6
        case .minimal: 3
        default: 5
        }
    }

    /// Paper, ink, secondary ink and rule colours (sRGB) in light and dark mode.
    public struct Palette: Hashable, Sendable {
        public var paper: UInt32
        public var ink: UInt32
        public var secondaryInk: UInt32
        public var rule: UInt32
    }

    public var light: Palette {
        switch self {
        case .classic: Palette(paper: 0xF2EDE3, ink: 0x1F1E1C, secondaryInk: 0x55524D, rule: 0xE0D8C8)
        case .minimal: Palette(paper: 0xFFFFFF, ink: 0x1A1A1A, secondaryInk: 0x585858, rule: 0xE6E6E6)
        case .notebook: Palette(paper: 0xFBF8F0, ink: 0x1D2A44, secondaryInk: 0x4A5670, rule: 0xC9D5E4)
        case .typewriter: Palette(paper: 0xF4F1EA, ink: 0x2A2724, secondaryInk: 0x5A5650, rule: 0xE2DDD2)
        case .linen: Palette(paper: 0xEEF1EA, ink: 0x24302A, secondaryInk: 0x4E5C53, rule: 0xD6DDD2)
        case .blush: Palette(paper: 0xF8EFEE, ink: 0x3A262C, secondaryInk: 0x6A4F57, rule: 0xEAD7D6)
        case .midnight: Palette(paper: 0x1C2333, ink: 0xECEAF2, secondaryInk: 0xB6B9C9, rule: 0x2E3750)
        }
    }

    public var dark: Palette {
        switch self {
        case .classic: Palette(paper: 0x1C1B19, ink: 0xF2EFE9, secondaryInk: 0xB4AEA6, rule: 0x2E2C29)
        case .minimal: Palette(paper: 0x121212, ink: 0xF0F0F0, secondaryInk: 0xB0B0B0, rule: 0x2A2A2A)
        case .notebook: Palette(paper: 0x171A20, ink: 0xDDE5F2, secondaryInk: 0xA3AFC2, rule: 0x2A3242)
        case .typewriter: Palette(paper: 0x191817, ink: 0xE8E3DA, secondaryInk: 0xADA79C, rule: 0x2C2A27)
        case .linen: Palette(paper: 0x181C18, ink: 0xE3E9E2, secondaryInk: 0xA8B3AA, rule: 0x2A302A)
        case .blush: Palette(paper: 0x1F1819, ink: 0xF2E4E6, secondaryInk: 0xC2A9AE, rule: 0x33282A)
        case .midnight: Palette(paper: 0x11151F, ink: 0xE6E4EE, secondaryInk: 0xAAADBF, rule: 0x252C3F)
        }
    }

    /// The style earlier builds showed for "Serif type in Journal" on or off.
    public static func migrated(serif: Bool) -> JournalStyle { serif ? .classic : .minimal }
}

/// WCAG 2 contrast, for checking styles and presets.
public enum ColorContrast {
    public static func luminance(_ hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(hex >> 16) + 0.7152 * channel(hex >> 8) + 0.0722 * channel(hex)
    }

    public static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

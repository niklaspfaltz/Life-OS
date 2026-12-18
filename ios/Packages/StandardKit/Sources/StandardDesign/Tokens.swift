import Observation
import SwiftUI
import UIKit
import StandardCore

/// The accent the user chose (Settings → Look, or a change Claude proposed and the user
/// approved). Views read it through `StandardColor.accent`, so they redraw when it changes.
/// The app sets it from the preferences, the widgets from their snapshot.
@Observable
public final class StandardTheme: @unchecked Sendable {
    public static let shared = StandardTheme()
    public var accent: AccentPreset = .champagne
    public init() {}
}

/// Colour tokens (docs/DESIGN_SYSTEM.md). Every colour is dynamic for light and dark mode.
public enum StandardColor {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    // Palette
    public static let charcoal = dynamic(0x1F1E1C, 0xF2EFE9)
    public static let warmWhite = dynamic(0xFAF8F4, 0x121211)
    public static let cream = dynamic(0xF2EDE3, 0x1C1B19)
    public static let elevated = dynamic(0xFFFFFF, 0x242320)
    // Text colours meet WCAG AA (4.5:1) with margin on background, surface and elevated surfaces in
    // both modes: secondary text is at least 6:1, tertiary text and accents at least 5:1.
    public static let mutedGrey = dynamic(0x55524D, 0xB4AEA6)
    public static let faintGrey = dynamic(0x5E5B56, 0xA29C94)
    public static let hairline = dynamic(0xE3DDD2, 0x2E2C29)
    public static let champagne = dynamic(0x6E5B37, 0xC9AE7C)
    public static let olive = dynamic(0x5A6345, 0x9BA383)
    public static let slateBlue = dynamic(0x435B79, 0x8099B8)
    public static let amber = dynamic(0x7E5427, 0xD19A5E)
    public static let clay = dynamic(0x96402F, 0xD88478)

    // Semantic aliases
    public static let background = warmWhite
    public static let surface = cream
    public static let surfaceElevated = elevated
    public static let textPrimary = charcoal
    public static let textSecondary = mutedGrey
    public static let textTertiary = faintGrey
    public static let separator = hairline
    /// The accent preset the user chose (`StandardTheme`); champagne by default.
    public static var accent: Color { StandardColor.accent(for: StandardTheme.shared.accent) }
    public static let positive = olive
    public static let informative = slateBlue
    public static let warning = amber
    public static let destructive = clay

    /// One accent preset in light and dark mode (Settings shows them as swatches).
    public static func accent(for preset: AccentPreset) -> Color { accentColors[preset] ?? champagne }

    private static let accentColors: [AccentPreset: Color] = Dictionary(uniqueKeysWithValues: AccentPreset.allCases.map {
        ($0, dynamic($0.lightHex, $0.darkHex))
    })

    /// Muted category colours for lists, events and habits (hex strings are stored in data).
    public static let categoryPalette: [String] = ["#A88B57", "#66704F", "#4A6382", "#B0763A", "#7A6A8C", "#5E7F7A", "#8C6B5D", "#6E6A63"]

    public static func category(_ hex: String?) -> Color {
        guard let hex, let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return accent }
        return Color(uiColor: UIColor(hex: value))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Typography built on text styles so Dynamic Type scales everything.
public enum StandardFont {
    public static let display = Font.system(.largeTitle, design: .default).weight(.semibold)
    public static let title = Font.system(.title, design: .default).weight(.semibold)
    public static let headline = Font.system(.headline)
    public static let body = Font.system(.body)
    public static let callout = Font.system(.callout)
    public static let footnote = Font.system(.footnote)
    public static let caption = Font.system(.caption, design: .default).weight(.medium)
    public static let metric = Font.system(.title, design: .rounded).weight(.semibold).monospacedDigit()
    /// A large number on a screen, such as the chosen focus length. A text style, so Xcode's
    /// accessibility audit sees it scale: it reports text with a point size as not scaling, even
    /// when a `@ScaledMetric` sets that size.
    public static let metricDisplay = Font.system(.largeTitle, design: .rounded).weight(.light).monospacedDigit()
    /// The running focus timer's numerals, inside a ring of fixed size. Pass a
    /// `@ScaledMetric(relativeTo: .largeTitle)` size so it follows Dynamic Type.
    public static func metricLarge(size: CGFloat) -> Font {
        // fixed size: callers pass a @ScaledMetric size (scripts/check-dynamic-type.py checks each call)
        Font.system(size: size, weight: .light, design: .rounded).monospacedDigit()
    }
    public static func journal(serif: Bool) -> Font { Font.system(.body, design: serif ? .serif : .default) }
}

public enum StandardSpacing {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let s: CGFloat = 12
    public static let m: CGFloat = 16
    public static let l: CGFloat = 20
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
    public static let xxxl: CGFloat = 48
    public static let screenMargin: CGFloat = 20
}

public extension LayoutDensity {
    /// Space between the sections of a screen (half as much when compact, so the choice shows).
    var sectionSpacing: CGFloat { self == .compact ? StandardSpacing.s : StandardSpacing.xl }
    /// Padding inside a card.
    var cardPadding: CGFloat { self == .compact ? StandardSpacing.s : StandardSpacing.m }
}

private struct StandardDensityKey: EnvironmentKey {
    static let defaultValue: LayoutDensity = .comfortable
}

public extension EnvironmentValues {
    /// How closely elements sit (Settings → Look). Touch targets keep their size either way.
    var standardDensity: LayoutDensity {
        get { self[StandardDensityKey.self] }
        set { self[StandardDensityKey.self] = newValue }
    }
}

public enum StandardRadius {
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 12
    public static let large: CGFloat = 18
    public static let sheet: CGFloat = 26
}

public enum StandardMotion {
    public static let spring = Animation.spring(response: 0.35, dampingFraction: 0.86)

    /// Spring, or a plain fade when Reduce Motion is on.
    public static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : spring
    }
}

@MainActor
public enum Haptics {
    public static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    public static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    public static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}


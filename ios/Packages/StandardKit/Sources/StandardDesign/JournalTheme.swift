import SwiftUI
import StandardCore

/// The colours and type of a journal style (`JournalStyle`), for the journal list, the
/// editor, the evening reflection and the style previews in the guide and Settings.
public struct JournalTheme {
    public let style: JournalStyle

    public init(_ style: JournalStyle) { self.style = style }

    public var paper: Color { StandardColor.dynamic(style.light.paper, style.dark.paper) }
    public var ink: Color { StandardColor.dynamic(style.light.ink, style.dark.ink) }
    public var secondaryInk: Color { StandardColor.dynamic(style.light.secondaryInk, style.dark.secondaryInk) }
    public var rule: Color { StandardColor.dynamic(style.light.rule, style.dark.rule) }

    /// Midnight keeps its dark paper in light mode too, so controls on it use the dark scheme.
    public var prefersDarkControls: Bool { ColorContrast.luminance(style.light.paper) < 0.2 }

    public var design: Font.Design {
        switch style.typeface {
        case .serif: .serif
        case .sans: .default
        case .mono: .monospaced
        case .rounded: .rounded
        }
    }

    public func font(_ textStyle: Font.TextStyle = .body) -> Font { Font.system(textStyle, design: design) }
    public var titleFont: Font { Font.system(.title3, design: design).weight(.semibold) }
    public var lineSpacing: CGFloat { CGFloat(style.lineSpacing) }
}

/// Paper with ruled lines for the notebook style; plain paper for the others.
public struct JournalPaper: View {
    let theme: JournalTheme
    @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 30

    public init(theme: JournalTheme) { self.theme = theme }

    public var body: some View {
        theme.paper
            .overlay {
                if theme.style.isRuled {
                    Canvas { context, size in
                        var y = lineHeight
                        while y < size.height {
                            context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(theme.rule))
                            y += lineHeight
                        }
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// A small page in a style: used where the user picks one (guide, Settings → Journal).
public struct JournalStyleSwatch: View {
    let style: JournalStyle
    let selected: Bool

    public init(style: JournalStyle, selected: Bool) {
        self.style = style
        self.selected = selected
    }

    public var body: some View {
        let theme = JournalTheme(style)
        VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(theme.font(.headline)).foregroundStyle(theme.ink)
            Text("A quiet walk, then dinner with friends.")
                .font(theme.font(.caption))
                .foregroundStyle(theme.secondaryInk)
                .lineLimit(3)
                .lineSpacing(2)
            Spacer(minLength: 0)
            Text(style.title).font(.caption.weight(.semibold)).foregroundStyle(theme.ink)
        }
        .padding(10)
        .frame(width: 118, height: 132, alignment: .topLeading)
        .background(JournalPaper(theme: theme))
        .clipShape(RoundedRectangle(cornerRadius: StandardRadius.small, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StandardRadius.small, style: .continuous)
                .strokeBorder(selected ? StandardColor.accent : StandardColor.separator, lineWidth: selected ? 2.5 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(style.title): \(style.summary)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A horizontal row of style swatches.
public struct JournalStylePicker: View {
    @Binding var selection: JournalStyle

    public init(selection: Binding<JournalStyle>) { _selection = selection }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: StandardSpacing.s) {
                ForEach(JournalStyle.allCases) { style in
                    Button { selection = style } label: { JournalStyleSwatch(style: style, selected: selection == style) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

import SwiftUI
import StandardCore

/// Surface container: cream fill, hairline border, large radius.
public struct StandardCard<Content: View>: View {
    @Environment(\.standardDensity) private var density
    private let padding: CGFloat?
    private let content: Content

    /// - Parameter padding: nil follows the density the user chose.
    public init(padding: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding ?? density.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous).strokeBorder(StandardColor.separator, lineWidth: 1))
    }
}

/// Uppercase caption label with an optional trailing action.
public struct SectionHeader: View {
    private let title: String
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        HStack(alignment: .center) {
            Text(title.uppercased())
                .font(StandardFont.caption)
                .tracking(0.8)
                .foregroundStyle(StandardColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: StandardSpacing.s)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(StandardFont.footnote.weight(.medium))
                        .foregroundStyle(StandardColor.accent)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Label + metric + optional footnote. `provenance` makes recorded vs estimated values explicit.
public struct StatTile: View {
    private let label: String
    private let value: String
    private let footnote: String?
    private let provenance: MetricProvenance?

    public init(_ label: String, value: String, footnote: String? = nil, provenance: MetricProvenance? = nil) {
        self.label = label
        self.value = value
        self.footnote = footnote
        self.provenance = provenance
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
            Text(label).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            // One text that wraps rather than truncates or shrinks out of Dynamic Type.
            Text(value).font(StandardFont.metric).foregroundStyle(StandardColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let text = footnote ?? provenance.map({ $0 == .recorded ? "Recorded" : "Estimate" }) {
                Text(text).font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Thin progress ring with a champagne stroke.
public struct ProgressRing: View {
    private let progress: Double
    private let lineWidth: CGFloat
    private let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(progress: Double, lineWidth: CGFloat = 3, tint: Color = StandardColor.accent) {
        self.progress = min(max(progress, 0), 1)
        self.lineWidth = lineWidth
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            Circle().stroke(StandardColor.separator, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(StandardMotion.animation(reduceMotion: reduceMotion), value: progress)
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
    }
}

/// Circular check with a success haptic.
public struct CompletionCheck: View {
    private let isOn: Bool
    private let tint: Color
    private let action: () -> Void

    public init(isOn: Bool, tint: Color = StandardColor.positive, action: @escaping () -> Void) {
        self.isOn = isOn
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button {
            if !isOn { Haptics.success() } else { Haptics.selection() }
            action()
        } label: {
            ZStack {
                Circle().strokeBorder(isOn ? tint : StandardColor.mutedGrey, lineWidth: 1.5)
                if isOn {
                    Circle().fill(tint).padding(3)
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(StandardColor.background)
                }
            }
            .frame(width: 22, height: 22)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Completed" : "Not completed")
        .accessibilityAddTraits(.isButton)
    }
}

/// One to three small bars for task priority — no loud colours.
public struct PriorityMark: View {
    private let priority: TaskPriority

    public init(_ priority: TaskPriority) { self.priority = priority }

    public var body: some View {
        if priority != .none {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(index < priority.rawValue ? StandardColor.charcoal : StandardColor.separator)
                        .frame(width: 3, height: 6 + CGFloat(index) * 2)
                }
            }
            .accessibilityLabel("\(priority.name.capitalized) priority")
        }
    }
}

public struct TagChip: View {
    private let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(StandardFont.caption)
            .padding(.horizontal, StandardSpacing.xs)
            .padding(.vertical, 3)
            .overlay(Capsule().strokeBorder(StandardColor.separator))
            .foregroundStyle(StandardColor.textSecondary)
    }
}

public struct EmptyStateView: View {
    private let symbol: String
    private let title: String
    private let message: String
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(symbol: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: StandardSpacing.s) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(StandardColor.mutedGrey)
                .accessibilityHidden(true)
            Text(title).font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(SecondaryButtonStyle()).padding(.top, StandardSpacing.xs)
            }
        }
        .padding(StandardSpacing.xxl)
        .frame(maxWidth: .infinity)
    }
}

public struct LoadingStateView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    private let rows: Int

    public init(rows: Int = 3) { self.rows = rows }

    public var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            ForEach(0..<rows, id: \.self) { _ in
                RoundedRectangle(cornerRadius: StandardRadius.small).fill(StandardColor.separator).frame(height: 14)
            }
        }
        .opacity(pulse ? 0.45 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityLabel("Loading")
    }
}

public struct PrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StandardFont.headline)
            .foregroundStyle(StandardColor.background)
            .padding(.vertical, StandardSpacing.s)
            .padding(.horizontal, StandardSpacing.l)
            .frame(minHeight: 44)
            .background(StandardColor.charcoal.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
    }
}

public struct SecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StandardFont.callout.weight(.medium))
            .foregroundStyle(StandardColor.textPrimary)
            .padding(.vertical, StandardSpacing.xs)
            .padding(.horizontal, StandardSpacing.m)
            .frame(minHeight: 44)
            .background(StandardColor.surface, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

public struct QuickActionButton: View {
    private let title: String
    private let symbol: String
    private let action: () -> Void

    public init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(spacing: StandardSpacing.xs) {
                Image(systemName: symbol).font(.title3.weight(.light)).accessibilityHidden(true)
                Text(title).font(StandardFont.footnote)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(StandardColor.textPrimary)
            .padding(.horizontal, StandardSpacing.xxs)
            .padding(.vertical, StandardSpacing.s)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(StandardColor.surfaceElevated, in: RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous).strokeBorder(StandardColor.separator))
        }
        .buttonStyle(.plain)
    }
}

/// A label and a read-only value in a list row. The value uses the design system's secondary
/// text colour (the system grey is too light on STANDARD's warm backgrounds); at accessibility
/// text sizes the value moves under the label instead of being cut off.
/// Stat tiles side by side; stacked at accessibility text sizes, where side-by-side columns
/// would break their words mid-word.
public struct StatRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.m))
            : AnyLayout(HStackLayout(alignment: .top, spacing: StandardSpacing.s))
        layout { content }
    }
}

public struct InfoRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let title: String
    private let value: String

    public init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    public var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: StandardSpacing.s))
        layout {
            Text(title).foregroundStyle(StandardColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !stacked { Spacer(minLength: 0) }
            Text(value).foregroundStyle(StandardColor.textSecondary)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        // No accessibility element of its own: inside a NavigationLink the link reads both texts,
        // and a nested element there is one the accessibility audit cannot locate.
    }
}

/// Section header and footer text for lists and forms, in the design system's secondary text
/// colour. `Section { … } header: { Text("Title").sectionText() }`
public extension View {
    func sectionText() -> some View { foregroundStyle(StandardColor.textSecondary) }
}

/// Lays its children out in rows and wraps to a new row when one is full, so filter chips stay
/// on screen and readable at every text size instead of scrolling off the edge.
public struct FlowLayout: Layout {
    private let spacing: CGFloat

    public init(spacing: CGFloat = StandardSpacing.xs) { self.spacing = spacing }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: frames.isEmpty ? 0 : y + rowHeight))
    }
}

/// Equal-width columns, rows as tall as their tallest item. Unlike a lazy grid it keeps every
/// item's identity when the column count changes (for example with Dynamic Type).
public struct ColumnsLayout: Layout {
    private let columns: Int
    private let spacing: CGFloat

    public init(columns: Int, spacing: CGFloat = StandardSpacing.s) {
        self.columns = max(columns, 1)
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? idealWidth(subviews)
        let heights = rowHeights(width: width, subviews: subviews)
        let height = heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = columnWidth(bounds.width)
        let heights = rowHeights(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            for index in row * columns..<min((row + 1) * columns, subviews.count) {
                let x = bounds.minX + CGFloat(index - row * columns) * (column + spacing)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: column, height: height))
            }
            y += height + spacing
        }
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        max((width - spacing * CGFloat(columns - 1)) / CGFloat(columns), 0)
    }

    private func idealWidth(_ subviews: Subviews) -> CGFloat {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return widest * CGFloat(columns) + spacing * CGFloat(columns - 1)
    }

    private func rowHeights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let column = columnWidth(width)
        return stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }
                .max() ?? 0
        }
    }
}

/// Capsule filter chip: cream, or charcoal when selected. 44 pt tall.
/// Two to four choices side by side, like the system's segmented control, but with labels that
/// follow Dynamic Type: the system control keeps its labels small at the largest text sizes.
/// At the accessibility sizes the choices stack, so long labels stay whole.
public struct SegmentedPicker<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let options: [(value: Value, label: String)]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(_ title: String, selection: Binding<Value>, options: [(Value, String)]) {
        self.title = title
        _selection = selection
        self.options = options.map { (value: $0.0, label: $0.1) }
    }

    public var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(options.indices, id: \.self) { index in
                segment(options[index])
            }
        }
        .padding(2)
        .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ option: (value: Value, label: String)) -> some View {
        let selected = option.value == selection
        return Button {
            selection = option.value
        } label: {
            Text(option.label)
                .font(StandardFont.footnote.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? StandardColor.textPrimary : StandardColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, StandardSpacing.xs)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: StandardRadius.medium - 2, style: .continuous)
                            .fill(StandardColor.surfaceElevated)
                            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

public struct FilterChip: View {
    private let title: String
    private let selected: Bool
    private let action: () -> Void

    public init(_ title: String, selected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            // The capsule fills the whole 44 pt frame, so the text always sits on one colour.
            Text(title).font(StandardFont.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? StandardColor.background : StandardColor.textPrimary)
                .padding(.horizontal, StandardSpacing.m)
                .frame(minHeight: 44)
                .background(selected ? StandardColor.charcoal : StandardColor.surface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Every switch in the accent. Before, a switch took whatever tint was nearest: the accent on
/// screens with `standardScreen()`, charcoal under the tab bar's tint, the system green in sheets.
public struct StandardToggleStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(StandardColor.accent)
    }
}

/// Screen background + standard list styling.
public struct StandardScreen: ViewModifier {
    @Environment(\.standardDensity) private var density

    public func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .listSectionSpacing(density == .compact ? .compact : .default)
            .background(StandardColor.background.ignoresSafeArea())
            .tint(StandardColor.accent)
    }
}

public extension View {
    func standardScreen() -> some View { modifier(StandardScreen()) }
}

/// Small coloured dot used for categories, calendars and lists.
public struct CategoryDot: View {
    private let hex: String?
    public init(_ hex: String?) { self.hex = hex }
    public var body: some View {
        Circle().fill(StandardColor.category(hex)).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

/// Formats durations consistently ("7 h 20 min", "45 min").
public enum DurationText {
    public static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

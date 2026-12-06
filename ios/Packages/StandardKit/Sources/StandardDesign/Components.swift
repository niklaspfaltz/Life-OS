import SwiftUI
import StandardCore

/// Surface container: cream fill, hairline border, large radius.
public struct StandardCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    public init(padding: CGFloat = StandardSpacing.m, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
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
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(StandardFont.caption)
                .tracking(0.8)
                .foregroundStyle(StandardColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.accent)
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
            Text(value).font(StandardFont.metric).foregroundStyle(StandardColor.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.6)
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
            Text(title).font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
            Text(message).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).multilineTextAlignment(.center)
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
            .overlay(Capsule().strokeBorder(StandardColor.separator))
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
                Image(systemName: symbol).font(.system(size: 20, weight: .light))
                Text(title).font(StandardFont.footnote).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(StandardColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(StandardColor.surfaceElevated, in: RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous).strokeBorder(StandardColor.separator))
        }
        .buttonStyle(.plain)
    }
}

/// Screen background + standard list styling.
public struct StandardScreen: ViewModifier {
    public func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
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

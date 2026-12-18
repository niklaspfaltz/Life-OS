import SwiftUI
import UniformTypeIdentifiers
import StandardCore
import StandardDesign
import StandardIntegrations

// MARK: - Layout

/// The size a Home card was given, read by `HomeCardsLayout`.
struct HomeCardSizeKey: LayoutValueKey {
    static let defaultValue: HomeCardSize = .wide
}

/// Home's cards in rows (`HomeRows`): a wide card fills its row, two small cards share one at
/// half the width each and as tall as the taller of the two. A card that shows nothing takes no
/// room and no spacing.
struct HomeCardsLayout: Layout {
    var spacing: CGFloat
    var pairsSmallCards: Bool

    private struct Row {
        var indices: [Int]
        var small: Bool
        var height: CGFloat
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        let sizes = subviews.map { $0[HomeCardSizeKey.self] }
        let half = max((width - spacing) / 2, 0)
        return HomeRows.group(sizes, pairingSmall: pairsSmallCards).map { indices in
            let small = pairsSmallCards && sizes[indices[0]] == .small
            let cardWidth = small ? half : width
            let height = indices.map { subviews[$0].sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height }.max() ?? 0
            return Row(indices: indices, small: small, height: height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let heights = rows(subviews, width: width).map(\.height).filter { $0 > 0 }
        let height = heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let half = max((bounds.width - spacing) / 2, 0)
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            for (position, index) in row.indices.enumerated() {
                let x = bounds.minX + (row.small ? CGFloat(position) * (half + spacing) : 0)
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: row.small ? half : bounds.width, height: row.height))
            }
            if row.height > 0 { y += row.height + spacing }
        }
    }
}

// MARK: - Editing

/// What a card on Home does while Home is being edited, and the menu it shows when touched and
/// held: remove it, change its size, drag it elsewhere.
struct HomeCardChrome: ViewModifier {
    let section: DashboardSection
    let size: HomeCardSize
    let editing: Bool
    var onEdit: () -> Void
    var onRemove: () -> Void
    var onResize: (HomeCardSize) -> Void
    @State private var previewSize: CGSize = .zero
    var onDragStart: () -> Void
    var onShift: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // The card is one group, so its menu and actions belong to the card and not to every
            // text in it (each would become a tap target too small to hit). While arranging it is
            // one element that VoiceOver can move; what is inside cannot be used then anyway.
            // Outside arranging, Home's "Edit Home" button starts it.
            .accessibilityElement(children: editing ? .ignore : .contain)
            .accessibilityLabel(section.title)
            .accessibilityActions {
                if editing {
                    Button("Move up") { onShift(-1) }
                    Button("Move down") { onShift(1) }
                }
            }
            // While arranging, a tap does not open or tick anything inside the card.
            .overlay { if editing { Color.clear.contentShape(Rectangle()) } }
            .overlay(alignment: .topLeading) {
                if editing {
                    EditBadge(symbol: "minus", label: "Remove \(section.title)", action: onRemove)
                        .offset(x: -14, y: -14)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .overlay(alignment: .topTrailing) {
                if editing, section.sizes.count > 1 {
                    let other: HomeCardSize = size == .small ? .wide : .small
                    EditBadge(symbol: size == .small ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                              label: other == .wide ? "Make \(section.title) wide" : "Make \(section.title) small") { onResize(other) }
                        .offset(x: 14, y: -14)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: editing)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            .contextMenu {
                if !editing {
                    Button(action: onEdit) { Label("Edit Home", systemImage: "square.grid.2x2") }
                }
                if section.sizes.count > 1 {
                    ForEach(section.sizes, id: \.self) { option in
                        Button { onResize(option) } label: {
                            Label(option.title, systemImage: option == .small ? "square" : "rectangle")
                        }
                        .disabled(option == size)
                    }
                }
                Button(role: .destructive, action: onRemove) { Label("Remove from Home", systemImage: "minus.circle") }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { previewSize = $0 }
            .onDrag {
                onDragStart()
                return NSItemProvider(object: section.rawValue as NSString)
            } preview: {
                content
                    .frame(width: previewSize.width, height: previewSize.height, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: StandardRadius.large))
            }
    }
}

/// The round − and resize buttons on a card while Home is edited (44 pt to tap, 26 pt to see).
private struct EditBadge: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(StandardColor.textPrimary)
                .frame(width: 26, height: 26)
                .background(StandardColor.surfaceElevated, in: Circle())
                .overlay(Circle().strokeBorder(StandardColor.separator))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Moves the card being dragged to where the card under the finger is, as the finger moves.
struct HomeCardDropDelegate: DropDelegate {
    let target: DashboardSection
    @Binding var dragging: DashboardSection?
    let hover: (CGFloat?) -> Void
    let move: (DashboardSection, DashboardSection) -> Void

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        move(dragging, target)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        hover(info.location.y)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { hover(nil) }

    func performDrop(info: DropInfo) -> Bool {
        hover(nil)
        dragging = nil
        return true
    }
}

// MARK: - Small widgets

/// A small Home widget: an icon and a title on top, the content below, filling the card.
struct SmallWidgetCard<Content: View>: View {
    private let title: String
    private let symbol: String
    private let content: Content
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 132

    init(_ title: String, symbol: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                Label(title, systemImage: symbol)
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                    .lineLimit(1)
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minHeight: minHeight)
    }
}

/// The time on flip cards. A tap opens the flip clock full screen.
struct FlipClockWidget: View {
    @Environment(AppModel.self) private var app
    let size: HomeCardSize
    @ScaledMetric(relativeTo: .largeTitle) private var smallHeight: CGFloat = 64
    @ScaledMetric(relativeTo: .largeTitle) private var wideHeight: CGFloat = 104

    var body: some View {
        Button { StandbyPresenter.shared.show(page: .flipClock, app: app) } label: {
            TimelineView(.everyMinute) { context in
                let parts = ClockText.parts(context.date)
                StandardCard {
                    VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                        if size == .small {
                            Label("Flip clock", systemImage: "clock")
                                .font(StandardFont.caption)
                                .foregroundStyle(StandardColor.textSecondary)
                                .lineLimit(1)
                        }
                        GeometryReader { geo in
                            let spacing = geo.size.width * 0.04
                            let width = max(min((geo.size.width - spacing) / 2, geo.size.height / 1.15), 1)
                            HStack(spacing: spacing) {
                                FlipCard(value: parts.hours, size: CGSize(width: width, height: width * 1.15))
                                FlipCard(value: parts.minutes, size: CGSize(width: width, height: width * 1.15))
                            }
                            .foregroundStyle(Color(white: 0.96))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(height: size == .small ? smallHeight : wideHeight)
                        Text(dateLine(context.date, period: parts.period))
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: size == .small ? .leading : .center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Flip clock, \(ClockText.time(Date()))")
        .accessibilityHint("Opens the flip clock full screen")
        .accessibilityAddTraits(.isButton)
    }

    private func dateLine(_ date: Date, period: String?) -> String {
        let day = size == .small ? date.formatted(.dateTime.weekday(.abbreviated).day())
            : date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return period.map { "\($0) · \(day)" } ?? day
    }
}

// MARK: - Gallery

/// The widgets that are not on Home, to add one in the size wanted, like the iOS widget gallery.
struct HomeWidgetGallery: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [DashboardSection: HomeCardSize] = [:]

    var body: some View {
        let available = app.preferences.dashboardLayout.hiddenSections
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    if available.isEmpty {
                        StandardCard {
                            Text("Every widget is on Home. Remove one with − to add it again later.")
                                .font(StandardFont.callout)
                                .foregroundStyle(StandardColor.textSecondary)
                        }
                    } else {
                        Text("A new widget goes to the top of Home; drag it where you want it.")
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    ForEach(available) { section in row(section) }
                    NavigationLink { DashboardArrangeList() } label: {
                        HStack {
                            Text("Arrange as a list").font(StandardFont.callout)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(StandardColor.textTertiary).accessibilityHidden(true)
                        }
                        .padding(.vertical, StandardSpacing.s)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.gallery.list")
                }
                .padding(.horizontal, StandardSpacing.screenMargin)
                .padding(.vertical, StandardSpacing.m)
            }
            .standardScreen()
            .navigationTitle("Add widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(_ section: DashboardSection) -> some View {
        let size = chosen[section] ?? section.defaultSize
        return StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                HStack(alignment: .top, spacing: StandardSpacing.s) {
                    Image(systemName: section.symbol)
                        .font(.title3)
                        .foregroundStyle(StandardColor.accent)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.title).font(StandardFont.headline)
                        Text(section.summary)
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: StandardSpacing.s) {
                        sizePicker(section, size: size)
                        Spacer(minLength: 0)
                        addButton(section, size: size)
                    }
                    VStack(alignment: .leading, spacing: StandardSpacing.s) {
                        sizePicker(section, size: size)
                        addButton(section, size: size)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.gallery.\(section.rawValue)")
    }

    @ViewBuilder
    private func sizePicker(_ section: DashboardSection, size: HomeCardSize) -> some View {
        if section.sizes.count > 1 {
            SegmentedPicker("Size", selection: Binding(get: { size }, set: { chosen[section] = $0 }),
                            options: section.sizes.map { ($0, $0.title) })
                .fixedSize()
        }
    }

    private func addButton(_ section: DashboardSection, size: HomeCardSize) -> some View {
        Button("Add") {
            withAnimation(.snappy) { app.preferences.dashboardLayout.add(section, size: size) }
            Haptics.success()
            dismiss()
        }
        .buttonStyle(PrimaryButtonStyle())
        .fixedSize()
        .accessibilityLabel("Add \(section.title)")
    }
}

/// Show, hide and reorder Home's cards in a list (Settings → Home & tab bar, and the widget gallery).
struct DashboardArrangeList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                ForEach(app.preferences.dashboardLayout.order) { section in
                    Toggle(isOn: Binding(get: { app.preferences.dashboardLayout.isVisible(section) },
                                         set: { app.preferences.dashboardLayout.setVisible(section, $0) })) {
                        Label(section.title, systemImage: section.symbol)
                    }
                }
                .onMove { app.preferences.dashboardLayout.move(fromOffsets: $0, toOffset: $1) }
            } footer: {
                Text("Drag to reorder. Hidden cards stay available in their modules. On Home, touch and hold a card to edit it there.")
                    .sectionText()
            }
            Section {
                Button("Restore default layout") { app.preferences.dashboardLayout.reset() }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Arrange Home")
        .navigationBarTitleDisplayMode(.inline)
    }
}

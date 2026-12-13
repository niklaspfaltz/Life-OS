import SwiftUI
import UIKit
import StandardCore
import StandardDesign
import StandardIntegrations

/// Views the hands-on tour can point at (`TourStep.anchor`), by id.
struct TourAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Marks this view for the tour; nil marks nothing (for one view of a ForEach).
    func tourAnchor(_ id: String?) -> some View {
        anchorPreference(key: TourAnchorKey.self, value: .bounds) { anchor in
            guard let id else { return [:] }
            return [id: anchor]
        }
    }

    /// Shows the tour's card over this screen while the current step belongs to it.
    func tourOverlay(_ screen: TourScreen) -> some View {
        overlayPreferenceValue(TourAnchorKey.self) { anchors in
            TourOverlay(screen: screen, anchors: anchors)
        }
    }
}

/// A card that says what to try, and for a step that points at something on the screen a soft
/// dim with a ring around it. Touches go through everything but the card, so the gesture
/// works on the real screen.
struct TourOverlay: View {
    @Environment(AppModel.self) private var app
    let screen: TourScreen
    let anchors: [String: Anchor<CGRect>]

    var body: some View {
        if let step = app.tour.current, step.screen == screen {
            GeometryReader { proxy in
                let ring = ring(for: step, in: proxy)
                ZStack {
                    if let ring {
                        TourDim(hole: ring, origin: proxy.frame(in: .global).origin)
                        RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous)
                            .strokeBorder(StandardColor.accent, lineWidth: 2)
                            .frame(width: ring.width, height: ring.height)
                            .position(x: ring.midX, y: ring.midY)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    VStack(spacing: 0) {
                        if cardAtTop(step, ring: ring, height: proxy.size.height) {
                            TourCard(step: step)
                            Spacer(minLength: 0)
                        } else {
                            Spacer(minLength: 0)
                            TourCard(step: step)
                        }
                    }
                    .padding(StandardSpacing.m)
                }
            }
            .transition(.opacity)
        }
    }

    /// The step's view, where it is on screen (nil when it is not, or hardly: the card alone
    /// then says what to do).
    private func ring(for step: TourStep, in proxy: GeometryProxy) -> CGRect? {
        guard let id = step.anchor, let anchor = anchors[id] else { return nil }
        let visible = proxy[anchor].intersection(CGRect(origin: .zero, size: proxy.size))
        guard !visible.isNull, visible.height >= 24 else { return nil }
        return visible.insetBy(dx: -6, dy: -6)
    }

    /// The card goes where there is more room: above or below the ring.
    private func cardAtTop(_ step: TourStep, ring: CGRect?, height: CGFloat) -> Bool {
        guard let ring else { return step.placement == .top }
        return ring.minY > height - ring.maxY
    }
}

/// Dims the whole screen, the bars included, but for a rounded hole at `hole` (given in the
/// space whose global origin is `origin`).
private struct TourDim: View {
    let hole: CGRect
    let origin: CGPoint

    var body: some View {
        GeometryReader { proxy in
            let own = proxy.frame(in: .global).origin
            TourDimShape(hole: hole.offsetBy(dx: origin.x - own.x, dy: origin.y - own.y))
                .fill(Color.black.opacity(0.3), style: FillStyle(eoFill: true))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TourDimShape: Shape {
    var hole: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: hole, cornerSize: CGSize(width: StandardRadius.large, height: StandardRadius.large), style: .continuous)
        return path
    }
}

/// What to do now, where the tour is, and the way on or out.
private struct TourCard: View {
    @Environment(AppModel.self) private var app
    let step: TourStep

    var body: some View {
        let tour = app.tour
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            HStack(spacing: StandardSpacing.s) {
                Image(systemName: step.gesture.symbol)
                    .font(StandardFont.headline)
                    .foregroundStyle(StandardColor.accent)
                    .accessibilityHidden(true)
                Text(tour.position)
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                    .accessibilityLabel("Step \(tour.position)")
                Spacer(minLength: StandardSpacing.s)
                Button {
                    withAnimation(StandardMotion.spring) { tour.end() }
                } label: {
                    Text("End tour")
                        .font(StandardFont.footnote.weight(.medium))
                        .foregroundStyle(StandardColor.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tour.end")
            }
            Text(step.title)
                .font(StandardFont.headline)
                .foregroundStyle(StandardColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(step.message)
                .font(StandardFont.callout)
                .foregroundStyle(StandardColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                // A step that waits for a gesture can be passed too, so nobody gets stuck.
                if step.until == .next {
                    Button(tour.isLast ? "Done" : "Next") { advance(tour) }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("tour.next")
                } else {
                    Button("Skip this step") { advance(tour) }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("tour.next")
                }
            }
        }
        .padding(StandardSpacing.m)
        .frame(maxWidth: 520)
        .background(StandardColor.surfaceElevated, in: RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous).strokeBorder(StandardColor.separator))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tour.card")
        .onAppear { announce() }
        .onChange(of: step.id) { _, _ in announce() }
    }

    private func advance(_ tour: TourController) {
        withAnimation(StandardMotion.spring) { tour.next() }
    }

    /// VoiceOver reads the new step without hunting for the card.
    private func announce() {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: "\(step.title). \(step.message)")
    }
}

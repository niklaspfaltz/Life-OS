import SwiftUI
import StandardCore
import StandardDesign

/// One way to go by public transport: when the first vehicle leaves and when you arrive at the
/// door, the lines in order, and when to set off.
struct TripRow: View {
    let trip: TransitItinerary
    let now: Date
    var selected = false

    var body: some View {
        let leave = TransitPlanner.minutesUntil(trip.leaveAt, now: now)
        let shape = RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous)
        HStack(alignment: .center, spacing: StandardSpacing.s) {
            VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                HStack(spacing: 6) {
                    Text("\(trip.connection.departure.best.formatted(date: .omitted, time: .shortened)) → \(trip.arriveAt.formatted(date: .omitted, time: .shortened))")
                        .font(StandardFont.headline.monospacedDigit())
                    DelayBadge(time: trip.connection.departure)
                }
                LegStrip(trip: trip)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(leave <= 0 ? "Now" : leave < 60 ? "\(leave) min" : trip.leaveAt.formatted(date: .omitted, time: .shortened))
                    .font(StandardFont.headline.monospacedDigit())
                    .foregroundStyle(leave <= 2 ? StandardColor.warning : StandardColor.textPrimary)
                Text("leave").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .padding(StandardSpacing.s)
        .background(selected ? StandardColor.accent.opacity(0.12) : StandardColor.surface.opacity(0.6), in: shape)
        .overlay { shape.strokeBorder(selected ? StandardColor.accent : Color.clear, lineWidth: 1.5) }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The trip at a glance: the walk, the lines, the walk, the time door to door.
struct LegStrip: View {
    let trip: TransitItinerary

    var body: some View {
        let rides = trip.connection.legs.filter { !$0.isWalk }
        VStack(alignment: .leading, spacing: 3) {
            if let first = rides.first {
                Text("Board at \(first.from.name)").font(StandardFont.caption).foregroundStyle(StandardColor.textPrimary)
                if let last = rides.last {
                    Text("Get off at \(last.to.name)").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
            HStack(spacing: 4) {
                if trip.walkToStop >= 60 { walk(trip.walkToStop) }
                ForEach(Array(rides.prefix(3).enumerated()), id: \.offset) { index, leg in
                    if index > 0 || trip.walkToStop >= 60 { separator }
                    LineChip(leg: leg)
                }
                if rides.count > 3 {
                    Text("+\(rides.count - 3)").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
                if trip.walkFromStop >= 60 {
                    separator
                    walk(trip.walkFromStop)
                }
                Text("· \(DurationText.hoursMinutes(trip.duration))")
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenSummary(rides))
        }
    }

    private var separator: some View {
        Image(systemName: "chevron.compact.right")
            .font(StandardFont.caption)
            .foregroundStyle(StandardColor.textTertiary)
            .accessibilityHidden(true)
    }

    private func walk(_ seconds: TimeInterval) -> some View {
        HStack(spacing: 1) {
            Image(systemName: "figure.walk")
            Text("\(Int((seconds / 60).rounded()))")
        }
        .font(StandardFont.caption)
        .foregroundStyle(StandardColor.textSecondary)
    }

    private func spokenSummary(_ rides: [TransitLeg]) -> String {
        var parts: [String] = []
        if trip.walkToStop >= 60 { parts.append("walk \(DurationText.hoursMinutes(trip.walkToStop))") }
        parts += rides.map { $0.line ?? "ride" }
        if trip.walkFromStop >= 60 { parts.append("walk \(DurationText.hoursMinutes(trip.walkFromStop))") }
        parts.append("\(DurationText.hoursMinutes(trip.duration)) in all")
        return parts.joined(separator: ", ")
    }
}

/// A trip step by step: each walk, each ride with its platform, stops and times, the arrival.
struct TripTimeline: View {
    let steps: [NavStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                HStack(alignment: .top, spacing: StandardSpacing.s) {
                    VStack(spacing: 2) {
                        icon(step)
                        if step.id != steps.last?.id {
                            Capsule()
                                .fill(step.kind == .ride ? Directions.lineColor(category: step.category) : StandardColor.separator)
                                .frame(width: step.kind == .ride ? 4 : 2)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.xs) {
                            Text(step.instruction).font(StandardFont.callout.weight(.semibold))
                            Spacer(minLength: 0)
                            if let departure = step.departure {
                                Text(departure.best.formatted(date: .omitted, time: .shortened)).font(StandardFont.callout.monospacedDigit())
                                DelayBadge(time: departure)
                            }
                        }
                        if let detail = step.detail {
                            Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                        if step.kind == .ride, let place = step.place {
                            Text(getOff(step, at: place)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                    }
                    .padding(.bottom, StandardSpacing.s)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func icon(_ step: NavStep) -> some View {
        Image(systemName: step.symbol)
            .font(StandardFont.caption.weight(.bold))
            .foregroundStyle(step.kind == .ride ? Color.white : StandardColor.textPrimary)
            .frame(width: 28, height: 28)
            .background(Circle().fill(step.kind == .ride ? Directions.lineColor(category: step.category) : StandardColor.surface))
            .accessibilityHidden(true)
    }

    private func getOff(_ step: NavStep, at place: String) -> String {
        guard let departure = step.departure else { return "Get off at \(place)" }
        return "Get off at \(place) · \(departure.best.addingTimeInterval(step.duration).formatted(date: .omitted, time: .shortened))"
    }
}

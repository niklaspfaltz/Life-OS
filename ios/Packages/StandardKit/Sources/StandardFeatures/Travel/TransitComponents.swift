import SwiftUI
import StandardCore
import StandardDesign

/// "+3" in red for a delay, "on time" in green once a live forecast says so.
struct DelayBadge: View {
    let time: TransitTime

    var body: some View {
        if let delay = time.delayMinutes {
            Text(delay == 0 ? "on time" : (delay > 0 ? "+\(delay)" : "\(delay)"))
                .font(StandardFont.caption.weight(.semibold))
                .foregroundStyle(delay >= 3 ? StandardColor.destructive : (delay > 0 ? StandardColor.warning : StandardColor.positive))
                .accessibilityLabel(delay == 0 ? "On time" : (delay > 0 ? "\(delay) minutes late" : "\(-delay) minutes early"))
        }
    }
}

/// Line chip: symbol and "B 31".
struct LineChip: View {
    let leg: TransitLeg

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: leg.symbol).imageScale(.small)
            if let line = leg.line { Text(line) }
        }
        .font(StandardFont.caption.weight(.semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(StandardColor.accent.opacity(0.15), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(leg.line ?? "Walk")
    }
}

/// One connection: departure (with delay), lines, platform, arrival, and when to leave.
struct TransitConnectionRow: View {
    let connection: TransitConnection
    let now: Date
    var walkMinutes = 0
    @State private var details = false

    var body: some View {
        let leave = connection.departure.best.addingTimeInterval(TimeInterval(-walkMinutes * 60))
        let minutes = TransitPlanner.minutesUntil(leave, now: now)
        Button { details = true } label: {
            HStack(alignment: .top, spacing: StandardSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    if !Calendar.current.isDate(connection.departure.best, inSameDayAs: now) {
                        Text(connection.departure.best.formatted(.dateTime.weekday().day().month())).font(StandardFont.caption)
                    }
                    HStack(spacing: 6) {
                        Text(connection.departure.planned.formatted(date: .omitted, time: .shortened))
                            .font(StandardFont.headline.monospacedDigit())
                            .strikethrough(connection.departure.delayMinutes.map { $0 != 0 } ?? false, color: StandardColor.textTertiary)
                        if let expected = connection.departure.expected, connection.departure.delayMinutes != 0 {
                            Text(expected.formatted(date: .omitted, time: .shortened))
                                .font(StandardFont.headline.monospacedDigit())
                                .foregroundStyle(StandardColor.destructive)
                        }
                        DelayBadge(time: connection.departure)
                    }
                    HStack(spacing: 4) {
                        ForEach(Array(connection.legs.filter { !$0.isWalk }.prefix(3).enumerated()), id: \.offset) { _, leg in
                            LineChip(leg: leg)
                        }
                        if let ride = connection.firstRide, ride.from.id != connection.from.id {
                            Text("Board at \(ride.from.name)").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        } else if let direction = connection.firstRide?.direction {
                            Text("→ \(direction)").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(1)
                        }
                    }
                    Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(leave < now.addingTimeInterval(-60) ? "Past" : minutes <= 0 ? "Now" : minutes < 60 ? "\(minutes) min" : leave.formatted(date: .omitted, time: .shortened))
                        .font(StandardFont.headline)
                        .foregroundStyle(minutes <= 2 ? StandardColor.warning : StandardColor.textPrimary)
                    Text(walkMinutes > 0 ? "leave" : "departs").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Show stops, platforms and changes")
        .sheet(isPresented: $details) { ConnectionDetails(connection: connection) }
    }

    private var detail: String {
        var parts: [String] = []
        if let platform = connection.firstRide?.platform ?? connection.platform, !platform.isEmpty { parts.append("Pl. \(platform)") }
        parts.append("arr. \(connection.arrival.best.formatted(date: .omitted, time: .shortened))")
        parts.append(connection.transfers == 0 ? "direct" : "\(connection.transfers) change\(connection.transfers == 1 ? "" : "s")")
        parts.append("\(Int(connection.duration / 60)) min")
        return parts.joined(separator: " · ")
    }
}

extension TransitRoute {
    /// "After “Fussball” · ends 19:30" for the card.
    func triggerText(_ query: TransitQuery?) -> String {
        switch timing {
        case .now: return "Next departures"
        case .afterEvent:
            guard let event = query?.event else { return "After “\(eventKeyword)” — none in the next 7 days" }
            return "After \(event.title) · ends \(event.end.formatted(date: .abbreviated, time: .shortened))"
        case .beforeEvent:
            guard let event = query?.event else { return "Before “\(eventKeyword)” — none in the next 7 days" }
            return "To \(event.title) · starts \(event.start.formatted(date: .abbreviated, time: .shortened))"
        }
    }
}

private struct ConnectionDetails: View {
    let connection: TransitConnection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(connection.from.name) → \(connection.to.name)").font(.headline)
                    Text(connection.departure.best.formatted(date: .abbreviated, time: .shortened)
                         + " → " + connection.arrival.best.formatted(date: .omitted, time: .shortened))
                    Text("\(Int(connection.duration / 60)) min · \(connection.transfers) changes")
                }
                ForEach(Array(connection.legs.enumerated()), id: \.offset) { _, leg in
                    Section {
                        Label(leg.isWalk ? "Walk" : (leg.line ?? "Ride"), systemImage: leg.symbol)
                            .font(.headline)
                        if let direction = leg.direction { Text("Towards \(direction)") }
                        Text("\(leg.departure.best.formatted(date: .omitted, time: .shortened)) · \(leg.from.name)")
                        if let platform = leg.platform, !platform.isEmpty { Text("Platform \(platform)") }
                        if leg.stops.count > 2 {
                            DisclosureGroup("Intermediate stops") {
                                ForEach(Array(leg.stops.dropFirst().dropLast())) { stop in Text(stop.name) }
                            }
                        }
                        Text("\(leg.arrival.best.formatted(date: .omitted, time: .shortened)) · \(leg.to.name)")
                    }
                }
            }
            .standardScreen()
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

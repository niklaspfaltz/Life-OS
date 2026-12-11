import SwiftUI
import StandardCore
import StandardDesign

// MARK: Flip clock

struct FlipClockPage: View {
    let now: Date
    let showsSeconds: Bool

    var body: some View {
        let parts = ClockText.parts(now)
        GeometryReader { geo in
            let count: CGFloat = showsSeconds ? 3 : 2
            let spacing = geo.size.width * 0.03
            let width = min((geo.size.width - spacing * (count - 1)) / count, geo.size.height * 0.62)
            let height = width * 1.15
            VStack(spacing: height * 0.1) {
                HStack(spacing: spacing) {
                    FlipCard(value: parts.hours, size: CGSize(width: width, height: height))
                    FlipCard(value: parts.minutes, size: CGSize(width: width, height: height))
                    if showsSeconds {
                        FlipCard(value: parts.seconds, size: CGSize(width: width, height: height))
                    }
                }
                Text(dateLine)
                    .font(.system(size: max(16, height * 0.13), weight: .medium, design: .rounded))
                    .opacity(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ClockText.time(now)), \(dateLine)")
    }

    private var dateLine: String {
        let parts = ClockText.parts(now)
        let date = now.formatted(.dateTime.weekday(.wide).day().month(.wide))
        return parts.period.map { "\($0) · \(date)" } ?? date
    }
}

/// A split-flap card: the top leaf falls, then the bottom leaf lands with the new value.
struct FlipCard: View {
    let value: String
    let size: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current = ""
    @State private var previous = ""
    @State private var topAngle: Double = 0
    @State private var bottomAngle: Double = 0
    @State private var phase = 0   // 0 idle, 1 top leaf falling, 2 bottom leaf landing

    var body: some View {
        let gap = max(1, size.height * 0.012)
        ZStack {
            VStack(spacing: gap) {
                half(current, top: true)
                half(phase == 0 ? current : previous, top: false)
            }
            if phase == 1 {
                VStack(spacing: gap) {
                    half(previous, top: true)
                        .rotation3DEffect(.degrees(topAngle), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.4)
                    Color.clear.frame(width: size.width, height: (size.height - gap) / 2)
                }
            }
            if phase == 2 {
                VStack(spacing: gap) {
                    Color.clear.frame(width: size.width, height: (size.height - gap) / 2)
                    half(current, top: false)
                        .rotation3DEffect(.degrees(bottomAngle), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.4)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear { current = value; previous = value }
        .onChange(of: value) { old, new in flip(from: current.isEmpty ? old : current, to: new) }
    }

    private func half(_ text: String, top: Bool) -> some View {
        let gap = max(1, size.height * 0.012)
        let halfHeight = (size.height - gap) / 2
        return Text(text)
            .font(.system(size: size.height * 0.72, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .frame(width: size.width, height: size.height)
            .background(RoundedRectangle(cornerRadius: size.width * 0.08).fill(Color(white: 0.13)))
            .frame(width: size.width, height: halfHeight, alignment: top ? .top : .bottom)
            .clipped()
            .overlay(alignment: top ? .bottom : .top) {
                Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1)
            }
    }

    private func flip(from old: String, to new: String) {
        guard old != new else { return }
        previous = old
        current = new
        guard !reduceMotion else { phase = 0; return }
        topAngle = 0
        bottomAngle = 90
        phase = 1
        withAnimation(.easeIn(duration: 0.18)) { topAngle = -90 } completion: {
            phase = 2
            withAnimation(.easeOut(duration: 0.2)) { bottomAngle = 0 } completion: { phase = 0 }
        }
    }
}

// MARK: Analog clock

struct AnalogClockPage: View {
    let now: Date
    let showsSeconds: Bool

    var body: some View {
        VStack(spacing: 16) {
            AnalogClockFace(date: now, showsSeconds: showsSeconds)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 520)
            Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(.title3, design: .rounded)).opacity(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ClockText.time(now))
    }
}

struct AnalogClockFace: View {
    let date: Date
    var timeZone: TimeZone = .current
    var showsSeconds = false

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            var calendar = Calendar.current
            calendar.timeZone = timeZone
            let c = calendar.dateComponents([.hour, .minute, .second], from: date)
            let seconds = Double(c.second ?? 0)
            let minutes = Double(c.minute ?? 0) + seconds / 60
            let hours = Double((c.hour ?? 0) % 12) + minutes / 60

            for tick in 0..<60 {
                let major = tick % 5 == 0
                let angle = Double(tick) / 60 * 2 * .pi
                let outer = radius * 0.96, inner = radius * (major ? 0.84 : 0.91)
                var path = Path()
                path.move(to: point(center, angle, inner))
                path.addLine(to: point(center, angle, outer))
                context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: major ? radius * 0.025 : radius * 0.008, lineCap: .round))
            }
            hand(context, center, hours / 12 * 2 * .pi, radius * 0.5, radius * 0.045)
            hand(context, center, minutes / 60 * 2 * .pi, radius * 0.78, radius * 0.03)
            if showsSeconds {
                hand(context, center, seconds / 60 * 2 * .pi, radius * 0.86, radius * 0.01, color: .orange)
            }
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius * 0.03, y: center.y - radius * 0.03,
                                                width: radius * 0.06, height: radius * 0.06)), with: .foreground)
        }
    }

    private func point(_ center: CGPoint, _ angle: Double, _ length: CGFloat) -> CGPoint {
        CGPoint(x: center.x + CGFloat(sin(angle)) * length, y: center.y - CGFloat(cos(angle)) * length)
    }

    private func hand(_ context: GraphicsContext, _ center: CGPoint, _ angle: Double, _ length: CGFloat, _ width: CGFloat,
                      color: Color? = nil) {
        var path = Path()
        path.move(to: point(center, angle + .pi, length * 0.12))
        path.addLine(to: point(center, angle, length))
        let style = StrokeStyle(lineWidth: width, lineCap: .round)
        if let color { context.stroke(path, with: .color(color), style: style) } else { context.stroke(path, with: .foreground, style: style) }
    }
}

// MARK: World clock

struct WorldClockStandbyPage: View {
    let now: Date
    let zones: [String]

    var body: some View {
        let local = TimeZone.current
        let others = zones.compactMap(TimeZone.init(identifier:)).filter { $0.identifier != local.identifier }
        VStack(alignment: .leading, spacing: 18) {
            row(local, isLocal: true)
            Divider().overlay(Color.white.opacity(0.2))
            if others.isEmpty {
                Text("Add cities in standby settings.").font(.title3).opacity(0.6)
            }
            ForEach(others, id: \.identifier) { row($0, isLocal: false) }
        }
        .frame(maxWidth: 720, maxHeight: .infinity)
    }

    private func row(_ zone: TimeZone, isLocal: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isLocal ? "Here" : city(zone)).font(.system(isLocal ? .title : .title2, design: .rounded).weight(.semibold))
                Text(offsetText(zone)).font(.callout).opacity(0.6)
            }
            Spacer()
            Text(ClockText.time(now, timeZone: zone))
                .font(.system(size: isLocal ? 64 : 44, weight: .medium, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func city(_ zone: TimeZone) -> String {
        (zone.identifier.split(separator: "/").last.map(String.init) ?? zone.identifier).replacingOccurrences(of: "_", with: " ")
    }

    /// Days since 1970 of the calendar date `date` falls on in `zone`.
    private static func dayIndex(_ date: Date, in zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.date(from: parts) ?? date
        return Int((day.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    private func offsetText(_ zone: TimeZone) -> String {
        let diff = (zone.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now)) / 60
        let dayShift = Self.dayIndex(now, in: zone) - Self.dayIndex(now, in: .current)
        let dayText = dayShift == 0 ? "Today" : (dayShift > 0 ? "Tomorrow" : "Yesterday")
        guard diff != 0 else { return "\(dayText), same time" }
        let hours = Double(diff) / 60
        let formatted = hours == hours.rounded() ? String(format: "%+.0f", hours) : String(format: "%+.1f", hours)
        return "\(dayText), \(formatted) h"
    }
}

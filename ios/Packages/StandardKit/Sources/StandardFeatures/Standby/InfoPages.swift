import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

extension AppModel {
    /// Today's own events and Apple Calendar entries, without duplicates, all-day first.
    func standbyEvents(on now: Date, calendar: Calendar = .current) -> [AgendaEvent] {
        let day = DayMath.dayInterval(containing: now, calendar: calendar)
        let own = store.planner.occurrences(in: day)
        let apple = todayAppleEvents.filter { $0.interval.intersects(day) }
        return CalendarGrid.deduplicate(own + apple).sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }
}

/// The big clock line most info pages start with.
struct StandbyClockHeader: View {
    let now: Date
    var size: CGFloat = 72

    var body: some View {
        let parts = ClockText.parts(now)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(parts.hours):\(parts.minutes)")
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if let period = parts.period { Text(period).font(.system(size: size * 0.3, weight: .medium)).opacity(0.7) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(size: max(17, size * 0.26), weight: .medium, design: .rounded))
                .opacity(0.65)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(ClockText.time(now)), \(now.formatted(.dateTime.weekday(.wide).day().month(.wide)))")
    }
}

// MARK: Weather

struct WeatherStandbyPage: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let weather = app.weather
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(alignment: .center, spacing: 40)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 32))
            layout {
                VStack(alignment: .leading, spacing: 12) {
                    StandbyClockHeader(now: now, size: wide ? 96 : 80)
                    if let place = weather.place {
                        Label(place.name, systemImage: "location").font(.title3).opacity(0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let report = weather.report {
                    current(report).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    placeholder(weather).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: Int(now.timeIntervalSince1970 / 1800)) { await app.weather.refresh() }
    }

    private func current(_ report: WeatherReport) -> some View {
        let today = report.today(now)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: report.condition.symbol(isDay: report.isDay))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 64))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.degrees(report.temperature))
                        .font(.system(size: 64, weight: .semibold, design: .rounded))
                    Text(report.condition.title).font(.title3).opacity(0.75)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 18) {
                if let today {
                    Label("\(Self.degrees(today.high)) / \(Self.degrees(today.low))", systemImage: "thermometer.medium")
                }
                if let feels = report.feelsLike { Text("Feels \(Self.degrees(feels))") }
                if let chance = today?.precipitationChance, chance > 0 { Label("\(chance)%", systemImage: "drop") }
            }
            .font(.headline).opacity(0.8)
            HStack(spacing: 14) {
                ForEach(report.upcomingHours(from: now, count: 6), id: \.time) { hour in
                    VStack(spacing: 6) {
                        Text(hour.time.formatted(.dateTime.hour())).font(.caption).opacity(0.6)
                        Image(systemName: WeatherCondition(code: hour.code).symbol()).symbolRenderingMode(.multicolor)
                        Text(Self.degrees(hour.temperature)).font(.callout.weight(.medium))
                    }
                    .frame(minWidth: 40)
                    .accessibilityElement(children: .combine)
                }
            }
            if let today, let sunrise = today.sunrise, let sunset = today.sunset {
                HStack(spacing: 18) {
                    Label(sunrise.formatted(date: .omitted, time: .shortened), systemImage: "sunrise")
                    Label(sunset.formatted(date: .omitted, time: .shortened), systemImage: "sunset")
                }
                .font(.callout).opacity(0.65)
            }
            if report.isStale(at: now) {
                Text("Updated \(report.fetchedAt.formatted(.relative(presentation: .named)))").font(.caption).opacity(0.5)
            }
        }
    }

    @ViewBuilder
    private func placeholder(_ weather: WeatherStore) -> some View {
        if !weather.isEnabled {
            Text("Choose a place in standby settings to see the weather here.").font(.title3).opacity(0.6)
        } else if weather.isLoading {
            ProgressView().tint(.white)
        } else {
            Text(weather.lastError ?? "No forecast yet.").font(.title3).opacity(0.6)
        }
    }

    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
}

// MARK: Today

struct TodayStandbyPage: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let events = app.standbyEvents(on: now)
        let allDay = events.filter(\.isAllDay)
        let timed = events.filter { !$0.isAllDay }
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 40)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
            layout {
                VStack(alignment: .leading, spacing: 12) {
                    StandbyClockHeader(now: now, size: wide ? 88 : 72)
                    if let report = app.weather.report {
                        Label(WeatherStandbyPage.degrees(report.temperature), systemImage: report.condition.symbol(isDay: report.isDay))
                            .font(.title2).symbolRenderingMode(.multicolor).opacity(0.85)
                    }
                    ForEach(allDay) { event in
                        Text(event.title).font(.headline).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(StandardColor.category(event.colorHex).opacity(0.35), in: Capsule())
                    }
                }
                .frame(maxWidth: wide ? 360 : .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    if timed.isEmpty {
                        Text(allDay.isEmpty ? "Nothing in the calendar today." : "No timed entries today.")
                            .font(.title3).opacity(0.6)
                    }
                    ForEach(timed.prefix(wide ? 7 : 6)) { event in row(event) }
                    if timed.count > (wide ? 7 : 6) {
                        Text("+\(timed.count - (wide ? 7 : 6)) more").font(.callout).opacity(0.5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func row(_ event: AgendaEvent) -> some View {
        let past = event.end <= now
        let running = event.start <= now && event.end > now
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(StandardColor.category(event.colorHex)).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.title3.weight(running ? .semibold : .regular)).lineLimit(1)
                Text(DayText.timeRange(event.start, event.end) + (event.location.map { " · \($0)" } ?? ""))
                    .font(.callout).opacity(0.6).lineLimit(1)
            }
            Spacer(minLength: 0)
            if running { Text("Now").font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).background(.white.opacity(0.2), in: Capsule()) }
        }
        .frame(height: 48)
        .opacity(past ? 0.4 : 1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Next up

struct NextUpStandbyPage: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let events = app.standbyEvents(on: now).filter { !$0.isAllDay && $0.end > now }
        let next = events.first
        let tasks = Array(app.store.tasks.tasks(matching: TaskQuery(view: .today), now: now).filter { !$0.isCompleted }.prefix(4))
        VStack(alignment: .leading, spacing: 28) {
            StandbyClockHeader(now: now, size: 56)
            if let next {
                VStack(alignment: .leading, spacing: 8) {
                    Text(next.start <= now ? "Now" : "In \(countdown(to: next.start))")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .foregroundStyle(StandardColor.category(next.colorHex))
                    Text(next.title).font(.system(size: 44, weight: .semibold, design: .rounded)).lineLimit(2).minimumScaleFactor(0.6)
                    Text(DayText.timeRange(next.start, next.end) + (next.location.map { " · \($0)" } ?? ""))
                        .font(.title3).opacity(0.65)
                    if let after = events.dropFirst().first {
                        Text("Then \(after.title) at \(after.start.formatted(date: .omitted, time: .shortened))")
                            .font(.headline).opacity(0.5).padding(.top, 6)
                    }
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("Nothing else in the calendar today.").font(.title2).opacity(0.6)
            }
            if !tasks.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Open today").font(.headline).opacity(0.5)
                    ForEach(tasks) { task in
                        Label(task.title, systemImage: "circle").font(.title3).lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func countdown(to date: Date) -> String {
        let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

// MARK: Day progress

struct DayProgressStandbyPage: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let calendar = Calendar.current
        let hours = app.preferences.planning.activeHours
        let fraction = StandbySettings.dayProgress(now, startHour: hours.startMinutes / 60, endHour: Int(ceil(Double(hours.endMinutes) / 60)),
                                                   calendar: calendar)
        let tasks = DailyTaskProgress.compute(tasks: app.store.tasks.snapshots(of: app.store.tasks.allTasks()), now: now, calendar: calendar)
        let habits = HabitDayProgress.compute(habits: app.store.habits.habits().map(\.snapshot), day: now, calendar: calendar)
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height) * 0.62
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 48)) : AnyLayout(VStackLayout(spacing: 32))
            layout {
                ZStack {
                    ring(fraction, color: StandardColor.accent, width: side * 0.07)
                    VStack(spacing: 4) {
                        Text("\(Int((fraction * 100).rounded()))%").font(.system(size: side * 0.22, weight: .semibold, design: .rounded))
                        Text("of your day").font(.title3).opacity(0.6)
                        Text(ClockText.time(now)).font(.title2.monospacedDigit()).opacity(0.8).padding(.top, 6)
                    }
                }
                .frame(width: side, height: side)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Int((fraction * 100).rounded())) percent of your day has passed. \(ClockText.time(now))")
                VStack(alignment: .leading, spacing: 20) {
                    stat("Tasks", done: tasks.completed, total: tasks.total, fraction: tasks.fraction, color: StandardColor.positive)
                    stat("Habits", done: habits.done, total: habits.due, fraction: habits.fraction, color: StandardColor.informative)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func ring(_ fraction: Double, color: Color, width: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: width)
            Circle().trim(from: 0, to: fraction).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
        }
    }

    private func stat(_ title: String, done: Int, total: Int, fraction: Double, color: Color) -> some View {
        HStack(spacing: 14) {
            ring(fraction, color: color, width: 7).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).opacity(0.6)
                Text(total == 0 ? "None today" : "\(done) of \(total)").font(.title2.weight(.semibold))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

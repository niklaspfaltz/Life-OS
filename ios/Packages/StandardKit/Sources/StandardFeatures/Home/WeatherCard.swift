import SwiftUI
import StandardCore
import StandardDesign
import StandardIntegrations

/// The weather on Home: where the user is (or the city they chose), now and the next hours.
/// A tap opens the weather full screen. Until the weather is on, the card offers to turn it on.
struct WeatherCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    let size: HomeCardSize
    let now: Date
    @State private var choosingPlace = false
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 132

    var body: some View {
        let weather = app.weather
        Group {
            if let report = weather.report, let place = weather.place {
                Button { StandbyPresenter.shared.show(page: .weather, app: app) } label: {
                    if size == .small { small(report, place: place) } else { wide(report, place: place) }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the weather full screen")
                .accessibilityIdentifier("home.weather")
            } else {
                setup(weather)
            }
        }
        // Every half hour while Home is open; opening the app refreshes it too.
        .task(id: Int(now.timeIntervalSince1970 / 1800)) { await weather.refresh() }
        .sheet(isPresented: $choosingPlace) {
            NavigationStack {
                WeatherPlaceView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingPlace = false } }
                    }
            }
        }
    }

    // MARK: With a forecast

    private func small(_ report: WeatherReport, place: Place) -> some View {
        let today = report.today(now)
        return StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                placeLabel(place)
                HStack(alignment: .center, spacing: StandardSpacing.xs) {
                    conditionSymbol(report)
                    Text(Self.degrees(report.temperature))
                        .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
                        .foregroundStyle(StandardColor.textPrimary)
                }
                Text(report.condition.title)
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
                if let today {
                    Text("H \(Self.degrees(today.high))  L \(Self.degrees(today.low))")
                        .font(StandardFont.footnote.monospacedDigit())
                        .foregroundStyle(StandardColor.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minHeight: minHeight)
    }

    private func wide(_ report: WeatherReport, place: Place) -> some View {
        let today = report.today(now)
        let stacked = typeSize.isAccessibilitySize
        let hours = report.upcomingHours(from: now, count: stacked ? 3 : 6)
        let topRow = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: StandardSpacing.xs))
        let mainRow = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: StandardSpacing.s))
        return StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                topRow {
                    placeLabel(place)
                    if !stacked { Spacer(minLength: StandardSpacing.xs) }
                    if let note = note(report) {
                        Text(note)
                            .font(StandardFont.caption)
                            .foregroundStyle(StandardColor.textSecondary)
                            .multilineTextAlignment(stacked ? .leading : .trailing)
                    }
                }
                mainRow {
                    HStack(spacing: StandardSpacing.xs) {
                        conditionSymbol(report)
                        Text(Self.degrees(report.temperature))
                            .font(.system(.largeTitle, design: .rounded).weight(.semibold).monospacedDigit())
                            .foregroundStyle(StandardColor.textPrimary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.condition.title)
                            .font(StandardFont.headline)
                            .foregroundStyle(StandardColor.textPrimary)
                        Text(details(report, today: today))
                            .font(StandardFont.footnote.monospacedDigit())
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                }
                if hours.count > 1 {
                    Divider()
                    HStack(spacing: 0) {
                        ForEach(Array(hours.enumerated()), id: \.element.time) { index, hour in
                            VStack(spacing: StandardSpacing.xxs) {
                                Text(index == 0 ? "Now" : hour.time.formatted(.dateTime.hour()))
                                    .font(StandardFont.caption)
                                    .foregroundStyle(StandardColor.textSecondary)
                                Image(systemName: index == 0 ? report.condition.symbol(isDay: report.isDay)
                                    : WeatherCondition(code: hour.code).symbol(isDay: isDay(hour.time, report: report)))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(StandardColor.accent)
                                    .font(StandardFont.body)
                                    .frame(minHeight: 22)
                                Text(Self.degrees(index == 0 ? report.temperature : hour.temperature))
                                    .font(StandardFont.callout.weight(.medium).monospacedDigit())
                                    .foregroundStyle(StandardColor.textPrimary)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if report.isStale(at: now) {
                    Text("Updated \(report.fetchedAt.formatted(.relative(presentation: .named)))")
                        .font(StandardFont.caption)
                        .foregroundStyle(StandardColor.textTertiary)
                }
            }
        }
    }

    private func placeLabel(_ place: Place) -> some View {
        Label(place.name, systemImage: place.isCurrentLocation ? "location.fill" : "mappin")
            .font(StandardFont.caption)
            .foregroundStyle(StandardColor.textSecondary)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
    }

    private func conditionSymbol(_ report: WeatherReport) -> some View {
        Image(systemName: report.condition.symbol(isDay: report.isDay))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(StandardColor.accent)
            .font(.system(size: symbolSize))
            .accessibilityHidden(true)
    }

    /// "H 14° · L 6° · Feels 10°"
    private func details(_ report: WeatherReport, today: WeatherReport.Day?) -> String {
        var parts: [String] = []
        if let today { parts.append("H \(Self.degrees(today.high)) · L \(Self.degrees(today.low))") }
        if let feels = report.feelsLike, Int(feels.rounded()) != Int(report.temperature.rounded()) {
            parts.append("Feels \(Self.degrees(feels))")
        }
        return parts.joined(separator: " · ")
    }

    /// Rain coming up, or the sun going down soon.
    private func note(_ report: WeatherReport) -> String? {
        if WeatherCondition(code: report.code).isWet { return nil }
        if let wet = report.nextWetHour(from: now) {
            let kind = WeatherCondition(code: wet.code).title.lowercased().contains("snow") ? "Snow" : "Rain"
            return "\(kind) around \(wet.time.formatted(.dateTime.hour()))"
        }
        if let sunset = report.today(now)?.sunset, sunset > now, sunset.timeIntervalSince(now) < 3 * 3600 {
            return "Sunset \(sunset.formatted(date: .omitted, time: .shortened))"
        }
        return nil
    }

    private func isDay(_ time: Date, report: WeatherReport) -> Bool {
        guard let day = report.today(time), let sunrise = day.sunrise, let sunset = day.sunset,
              Calendar.current.isDate(day.date, inSameDayAs: time) else { return report.isDay }
        return time >= sunrise && time < sunset
    }

    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }

    // MARK: Turning it on

    @ViewBuilder
    private func setup(_ weather: WeatherStore) -> some View {
        StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                Label("Weather", systemImage: "cloud.sun")
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                if weather.isLocating || (weather.isLoading && weather.report == nil) {
                    HStack(spacing: StandardSpacing.xs) {
                        ProgressView()
                        Text(weather.isLocating ? "Finding where you are…" : "Loading the forecast…")
                            .font(StandardFont.callout)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                } else {
                    Text(message(weather))
                        .font(StandardFont.callout)
                        .foregroundStyle(StandardColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    buttons(weather)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minHeight: size == .small ? minHeight : nil)
    }

    private func message(_ weather: WeatherStore) -> String {
        if weather.locationDenied { return "Life OS may not use your location. Choose a city, or allow it in the Settings app." }
        if weather.isEnabled, let error = weather.lastError { return error }
        if weather.isEnabled { return "No forecast yet." }
        return weather.canFollowLocation ? "See the weather where you are, now and for the next hours." : "Choose a city to see its weather here."
    }

    @ViewBuilder
    private func buttons(_ weather: WeatherStore) -> some View {
        let showsLocation = weather.canFollowLocation && !weather.locationDenied && !weather.isEnabled
        let layout = size == .small || typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.xs))
            : AnyLayout(HStackLayout(spacing: StandardSpacing.xs))
        layout {
            if showsLocation {
                Button {
                    Task { await weather.followLocation() }
                } label: {
                    Label("Use my location", systemImage: "location.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("home.weather.location")
            }
            if weather.isEnabled, weather.lastError != nil {
                Button("Try again") { Task { await weather.refresh(force: true) } }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Button("Choose a city") { choosingPlace = true }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("home.weather.city")
        }
    }
}

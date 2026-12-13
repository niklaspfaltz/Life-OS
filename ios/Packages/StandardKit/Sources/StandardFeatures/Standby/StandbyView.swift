import Combine
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import StandardShared

/// Fullscreen pages to leave open on a stand or desk: flip clock, weather, today's calendar
/// and more. Swipe between pages, tap for controls. The screen stays on while it is open,
/// dims and turns red at night, and shifts a few points every minute against burn-in.
///
/// StandbyPresenter shows it above everything else; `onClose` closes it there.
struct StandbyView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var page: StandbyPage
    /// The page a shortcut or link asked for; shown even when switched off in Settings.
    @State private var requested: StandbyPage?
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var showingSettings = false
    private let route: StandbyRoute?
    private let onClose: (() -> Void)?

    /// `start` is a page asked for by name (nil: `firstPage`, the first one switched on).
    init(start: StandbyPage? = nil, firstPage: StandbyPage = .flipClock, route: StandbyRoute? = nil, onClose: (() -> Void)? = nil) {
        _page = State(initialValue: start ?? firstPage)
        _requested = State(initialValue: start)
        self.route = route
        self.onClose = onClose
    }

    var body: some View {
        let settings = app.preferences.standby
        let pages = settings.shownPages(requested: requested)
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let night = settings.isNight(now)
            ZStack {
                Color.black.ignoresSafeArea()
                TabView(selection: $page) {
                    ForEach(pages) { item in
                        StandbyPageView(page: item, now: now, settings: settings)
                            .padding(24)
                            .offset(burnInShift(now))
                            .tag(item)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: controlsVisible ? .always : .never))
                .foregroundStyle(night ? StandbyStyle.night : Color.white)
                .opacity(night ? 0.55 : 1)
                if controlsVisible { controls(title: page.title) }
            }
            .contentShape(Rectangle())
            .onTapGesture { toggleControls() }
        }
        // Dark here only: `preferredColorScheme` would reach the window below and leave the
        // whole app dark after standby closed. The hosting controller is dark too.
        .environment(\.colorScheme, .dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            if !pages.contains(page) { page = pages[0] }
            UIApplication.shared.isIdleTimerDisabled = true
            OrientationPolicy.allowsLandscape = true
            OrientationPolicy.landscapeOnly = settings.alwaysLandscape
            updateOrientation()
            scheduleHide()
            Task { await app.weather.refresh() }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            OrientationPolicy.allowsLandscape = false
            OrientationPolicy.landscapeOnly = false
            updateOrientation(portrait: true)
            hideTask?.cancel()
        }
        // Switched in standby's own settings sheet.
        .onChange(of: settings.alwaysLandscape) { _, sideways in
            OrientationPolicy.landscapeOnly = sideways
            updateOrientation()
        }
        // Standby is hosted outside the app's scene, so the app's own notifications say when
        // it comes back (the screen stays on only while STANDARD is in front).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            UIApplication.shared.isIdleTimerDisabled = true
            Task { await app.weather.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: route?.requested) { _, asked in
            guard let asked else { return }
            route?.requested = nil
            requested = asked
            withAnimation { page = asked }
        }
        .sheet(isPresented: $showingSettings, onDismiss: scheduleHide) {
            NavigationStack {
                StandbySettingsView(showsStart: false)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } } }
            }
        }
    }

    private func controls(title: String) -> some View {
        VStack {
            HStack(spacing: 12) {
                Button { close() } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                        .background(.white.opacity(0.15), in: Circle())
                }
                .accessibilityLabel("Close standby")
                .accessibilityIdentifier("standby.close")
                Spacer()
                Text(title).font(.headline).foregroundStyle(.white.opacity(0.8))
                Spacer()
                Button { showingSettings = true; hideTask?.cancel() } label: {
                    Image(systemName: "slider.horizontal.3").font(.headline).frame(width: 44, height: 44)
                        .background(.white.opacity(0.15), in: Circle())
                }
                .accessibilityLabel("Standby settings")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            Spacer()
        }
        .transition(.opacity)
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
        if controlsVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { controlsVisible = false }
        }
    }

    /// Moves the content by up to 4 points, changing once a minute.
    private func burnInShift(_ now: Date) -> CGSize {
        let minute = Int(now.timeIntervalSince1970 / 60)
        return CGSize(width: CGFloat(minute % 5 - 2) * 2, height: CGFloat((minute / 5) % 5 - 2) * 2)
    }

    private func updateOrientation(portrait: Bool = false) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        // Every screen in the presentation chain, standby itself included, is asked again.
        var controller = scene.windows.first?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        // Asked for outright, the turn happens with Portrait Orientation Lock on too (the way
        // video players go full screen).
        if portrait {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        } else if OrientationPolicy.landscapeOnly {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in }
        }
    }
}

enum StandbyStyle {
    /// Deep red at night: bright enough to read, dark enough not to light the room.
    static let night = Color(red: 1, green: 0.27, blue: 0.2)
    static let card = Color.white.opacity(0.09)
    static let secondary = Color.white.opacity(0.6)
}

struct StandbyPageView: View {
    let page: StandbyPage
    let now: Date
    let settings: StandbySettings

    var body: some View {
        switch page {
        case .flipClock: FlipClockPage(now: now, showsSeconds: settings.showsSeconds)
        case .weather: WeatherStandbyPage(now: now)
        case .today: TodayStandbyPage(now: now)
        case .nextUp: NextUpStandbyPage(now: now)
        case .dayProgress: DayProgressStandbyPage(now: now)
        case .worldClock: WorldClockStandbyPage(now: now, zones: settings.worldClockZones)
        case .analogClock: AnalogClockPage(now: now, showsSeconds: settings.showsSeconds)
        case .prayer: PrayerStandbyPage(now: now)
        }
    }
}

/// Time parts in the user's 12/24-hour setting.
enum ClockText {
    static var uses24Hour: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "H"
        return !format.contains("a")
    }

    static func parts(_ date: Date, timeZone: TimeZone = .current) -> (hours: String, minutes: String, seconds: String, period: String?) {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        var hour = c.hour ?? 0
        var period: String?
        if !uses24Hour {
            period = hour < 12 ? "AM" : "PM"
            hour = hour % 12 == 0 ? 12 : hour % 12
        }
        return (String(format: uses24Hour ? "%02d" : "%d", hour), String(format: "%02d", c.minute ?? 0),
                String(format: "%02d", c.second ?? 0), period)
    }

    static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
        let p = parts(date, timeZone: timeZone)
        return "\(p.hours):\(p.minutes)" + (p.period.map { " \($0)" } ?? "")
    }
}

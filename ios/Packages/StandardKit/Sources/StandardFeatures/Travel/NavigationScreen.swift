import AVFoundation
import MapKit
import SwiftUI
import UIKit
import StandardCore
import StandardDesign
import StandardIntegrations

/// Directions under way: the steps, how they are travelled and where they lead.
struct NavigationSession: Identifiable {
    enum Mode { case walking, driving, transit }

    let id = UUID()
    var mode: Mode
    var steps: [NavStep]
    var destinationName: String
    /// For a trip by public transport: when it arrives, as planned with the delays known then.
    var arrival: Date?
}

/// Step-by-step directions: the map follows you, the banner says what to do next and moves on
/// as you go. Leaving the way on foot or by car finds a new route; on a bus or train it counts
/// the stops and says when to get off. The screen stays on while it is open.
struct NavigationScreen: View {
    let session: NavigationSession
    let location: LocationProvider
    let theme: MapTheme

    @Environment(\.dismiss) private var dismiss
    @State private var progress: NavigationProgress
    @State private var camera: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @State private var offRouteFixes = 0
    @State private var lastReroute = Date.distantPast
    @State private var rerouting = false
    @State private var voiceOn = false
    @State private var voice = VoiceGuide()
    @State private var warnedBeforeStop: Int?

    init(session: NavigationSession, location: LocationProvider, theme: MapTheme) {
        self.session = session
        self.location = location
        self.theme = theme
        _progress = State(initialValue: NavigationProgress(steps: session.steps))
    }

    var body: some View {
        let here = location.location.map { GeoPoint($0.coordinate) }
        Map(position: $camera) {
            UserAnnotation()
            RouteOverlay(steps: Array(progress.steps.dropFirst(progress.index)))
            if let last = progress.steps.last {
                Marker(session.destinationName, systemImage: "flag.checkered", coordinate: last.end.coordinate)
                    .tint(StandardColor.accent)
            }
        }
        .mapStyle(theme.mapStyle)
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .environment(\.colorScheme, theme.dark ? .dark : .light)
        .mapTreatment(theme)
        .ignoresSafeArea()
        .safeAreaInset(edge: .top) { banner(here) }
        .safeAreaInset(edge: .bottom) { statusBar(here) }
        .overlay(alignment: .trailing) { sideButtons }
        .onAppear { start() }
        .onDisappear { stop() }
        .onChange(of: location.location) { _, fix in handle(fix) }
        .sensoryFeedback(.selection, trigger: progress.index)
        .sensoryFeedback(.warning, trigger: warnedBeforeStop)
    }

    // MARK: Banner and status

    @ViewBuilder
    private func banner(_ here: GeoPoint?) -> some View {
        Group {
            if let step = progress.current {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    InstructionBanner(step: step, next: progress.next, distance: here.map { progress.distanceToStepEnd(from: $0) },
                                      stopsLeft: here.flatMap { step.stopsLeft(from: $0) }, rerouting: rerouting, now: context.date)
                }
            } else {
                ArrivedCard(name: session.destinationName) { dismiss() }
            }
        }
        .padding(.horizontal, StandardSpacing.s)
        .padding(.top, StandardSpacing.xs)
    }

    private func statusBar(_ here: GeoPoint?) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let left = remaining(here, now: context.date)
            HStack(spacing: StandardSpacing.m) {
                stat(left.arrival.formatted(date: .omitted, time: .shortened), "arrival")
                stat(DurationText.hoursMinutes(left.time), "left")
                if let distance = left.distance { stat(MapScreen.meters(distance), "to go") }
                Spacer(minLength: 0)
                Button("End") { dismiss() }
                    .font(StandardFont.headline)
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, StandardSpacing.l)
                    .frame(minHeight: 44)
                    .background(StandardColor.destructive, in: Capsule())
                    .accessibilityLabel("End directions")
                    .accessibilityIdentifier("navigation.end")
            }
            .padding(StandardSpacing.m)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: StandardRadius.sheet, style: .continuous))
            .padding(.horizontal, StandardSpacing.s)
            .padding(.bottom, StandardSpacing.xs)
        }
    }

    private func stat(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(StandardFont.headline.monospacedDigit()).foregroundStyle(StandardColor.textPrimary)
            Text(caption).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var sideButtons: some View {
        VStack(spacing: StandardSpacing.s) {
            Button {
                voiceOn.toggle()
                if voiceOn, let step = progress.current {
                    voice.say(spoken(step, from: location.location.map { GeoPoint($0.coordinate) }))
                } else {
                    voice.stop()
                }
            } label: {
                Image(systemName: voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
            }
            .accessibilityLabel(voiceOn ? "Spoken directions on" : "Spoken directions off")
            .accessibilityIdentifier("navigation.voice")
            if !camera.followsUserLocation {
                Button {
                    camera = .userLocation(followsHeading: true, fallback: .automatic)
                } label: {
                    Image(systemName: "location.north.line.fill")
                }
                .accessibilityLabel("Follow my location")
            }
        }
        .font(StandardFont.headline)
        .buttonStyle(RoundMapButtonStyle())
        .padding(.trailing, StandardSpacing.s)
    }

    private func remaining(_ here: GeoPoint?, now: Date) -> (time: TimeInterval, distance: Double?, arrival: Date) {
        if let arrival = session.arrival {
            return (max(0, arrival.timeIntervalSince(now)), nil, arrival)
        }
        guard let here else {
            let time = progress.steps.dropFirst(progress.index).reduce(0) { $0 + $1.duration }
            return (time, nil, now.addingTimeInterval(time))
        }
        let time = progress.remainingTime(from: here)
        return (time, progress.remainingDistance(from: here), now.addingTimeInterval(time))
    }

    // MARK: Following the way

    private func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        let activity: CLActivityType = switch session.mode {
        case .walking: .fitness
        case .driving: .automotiveNavigation
        case .transit: .otherNavigation
        }
        location.startFollowing(activity: activity)
        handle(location.location)
    }

    private func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        location.stopFollowing()
        voice.stop()
    }

    private func handle(_ fix: CLLocation?) {
        guard let fix, fix.horizontalAccuracy >= 0, !progress.isFinished else { return }
        let point = GeoPoint(fix.coordinate)
        let accuracy = fix.horizontalAccuracy
        if progress.update(location: point, accuracy: accuracy) {
            offRouteFixes = 0
            if let step = progress.current {
                announce(spoken(step, from: point))
            } else {
                announce("You have arrived at \(session.destinationName).")
                return
            }
        }
        if let step = progress.current, step.stopsLeft(from: point) == 1, warnedBeforeStop != step.id {
            warnedBeforeStop = step.id
            announce(step.place.map { "Get off at the next stop, \($0)." } ?? "Get off at the next stop.")
        }
        offRouteFixes = progress.isOffRoute(location: point, accuracy: accuracy) ? offRouteFixes + 1 : 0
        if offRouteFixes >= 3, !rerouting, Date().timeIntervalSince(lastReroute) > 15 {
            let coordinate = fix.coordinate
            Task { await reroute(from: coordinate) }
        }
    }

    /// A new route from where you are to the end of the stretch you left: the next stop, or
    /// the destination.
    private func reroute(from origin: CLLocationCoordinate2D) async {
        guard let range = progress.streetStretch, let current = progress.current else { return }
        let target = progress.steps[range.upperBound - 1]
        let startedAt = progress.index
        rerouting = true
        lastReroute = Date()
        defer {
            rerouting = false
            offRouteFixes = 0
        }
        guard let route = try? await Directions.route(from: origin, to: target.end.coordinate, driving: current.kind == .drive),
              progress.index == startedAt else { return }
        let steps = StreetSteps.steps(route.stretches, kind: current.kind, arrival: target.instruction, lastKind: target.kind,
                                      travelTime: route.expectedTravelTime)
        progress.reroute(steps)
        if let step = progress.current { announce(spoken(step, from: GeoPoint(origin))) }
    }

    private func announce(_ text: String) {
        if voiceOn { voice.say(text) }
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: text) }
    }

    /// What is said for a step: "In 200 metres, turn right onto …", the ride and its platform.
    private func spoken(_ step: NavStep, from point: GeoPoint?) -> String {
        switch step.kind {
        case .ride:
            return [step.instruction, step.detail].compactMap { $0 }.joined(separator: ". ")
        case .arrive:
            return step.instruction
        case .walk, .drive:
            guard let point, point.distance(to: step.end) >= 30 else { return step.instruction }
            let distance = Measurement(value: point.distance(to: step.end), unit: UnitLength.meters)
            return "In \(distance.formatted(.measurement(width: .wide, usage: .road))), \(step.instruction)"
        }
    }
}

/// What to do next, large enough to read at arm's length.
private struct InstructionBanner: View {
    let step: NavStep
    let next: NavStep?
    let distance: Double?
    let stopsLeft: Int?
    let rerouting: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            HStack(alignment: .top, spacing: StandardSpacing.s) {
                Image(systemName: step.symbol)
                    .font(StandardFont.title)
                    .foregroundStyle(Color.white)
                    .frame(width: 52, height: 52)
                    .background(iconBackground, in: RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let headline {
                        Text(headline).font(StandardFont.title.monospacedDigit())
                    }
                    Text(step.instruction)
                        .font(StandardFont.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subline {
                        Text(subline).font(StandardFont.callout).foregroundStyle(Color.white.opacity(0.78))
                    }
                }
                Spacer(minLength: 0)
            }
            if rerouting {
                Label("Finding a new route…", systemImage: "arrow.triangle.2.circlepath")
                    .font(StandardFont.callout)
                    .foregroundStyle(Color.white.opacity(0.85))
            } else if let next {
                Divider().overlay(Color.white.opacity(0.25))
                Label {
                    Text("Then: \(next.instruction)").lineLimit(2)
                } icon: {
                    Image(systemName: next.symbol)
                }
                .font(StandardFont.callout)
                .foregroundStyle(Color.white.opacity(0.85))
            }
        }
        .foregroundStyle(Color.white)
        .padding(StandardSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.09).opacity(0.94), in: RoundedRectangle(cornerRadius: StandardRadius.sheet, style: .continuous))
        .shadow(color: Color.black.opacity(0.25), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("navigation.banner")
    }

    private var iconBackground: Color {
        step.kind == .ride ? Directions.lineColor(category: step.category) : Color.white.opacity(0.14)
    }

    private var isBeforeDeparture: Bool {
        guard let departure = step.departure else { return false }
        return departure.best > now.addingTimeInterval(30)
    }

    private var headline: String? {
        switch step.kind {
        case .walk, .drive:
            guard let distance else { return nil }
            return distance < 15 ? "Now" : MapScreen.meters(distance)
        case .ride:
            if isBeforeDeparture, let departure = step.departure {
                let minutes = TransitPlanner.minutesUntil(departure.best, now: now)
                return minutes <= 0 ? "Departs now" : "Departs in \(minutes) min"
            }
            guard let stopsLeft else { return "On board" }
            return stopsLeft <= 1 ? "Next stop: get off" : "\(stopsLeft) stops to go"
        case .arrive:
            return distance.map { $0 < 15 ? "Here" : MapScreen.meters($0) }
        }
    }

    private var subline: String? {
        guard step.kind == .ride else { return step.detail }
        if isBeforeDeparture, let departure = step.departure {
            var time = departure.best.formatted(date: .omitted, time: .shortened)
            if let delay = departure.delayMinutes, delay > 0 { time += " (+\(delay))" }
            return [time, step.detail].compactMap { $0 }.joined(separator: " · ")
        }
        return step.place.map { "Get off at \($0)" }
    }
}

private struct ArrivedCard: View {
    let name: String
    let done: () -> Void

    var body: some View {
        HStack(spacing: StandardSpacing.s) {
            Image(systemName: "flag.checkered")
                .font(StandardFont.title)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("You have arrived").font(StandardFont.headline)
                Text(name).font(StandardFont.callout).foregroundStyle(Color.white.opacity(0.78)).lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Done", action: done)
                .font(StandardFont.headline)
                .foregroundStyle(Color.black)
                .padding(.horizontal, StandardSpacing.l)
                .frame(minHeight: 44)
                .background(Color.white, in: Capsule())
                .accessibilityIdentifier("navigation.done")
        }
        .foregroundStyle(Color.white)
        .padding(StandardSpacing.m)
        .background(Color(white: 0.09).opacity(0.94), in: RoundedRectangle(cornerRadius: StandardRadius.sheet, style: .continuous))
    }
}

private struct RoundMapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(StandardColor.textPrimary)
            .frame(width: 48, height: 48)
            .background(.regularMaterial, in: Circle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Spoken directions on the device (no audio leaves it). Other audio is lowered while it speaks.
@MainActor
final class VoiceGuide: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func say(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .word) }
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        release()
    }

    private func release() {
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.release() }
    }
}

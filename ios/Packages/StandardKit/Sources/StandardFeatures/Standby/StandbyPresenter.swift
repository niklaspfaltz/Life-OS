import Observation
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import StandardShared

/// Shows standby above everything on screen, open sheets and editors included, so nothing
/// the user had open is closed or lost: closing standby returns to it. Home, Settings, links
/// (`standard://standby/...`), the Open Standby shortcut action and the charger all go
/// through the one instance, so standby is never shown twice.
@MainActor
final class StandbyPresenter {
    static let shared = StandbyPresenter()

    private weak var host: StandbyHostingController?
    private weak var app: AppModel?
    private let route = StandbyRoute()
    /// Runs once standby has gone (a link that arrived while it showed).
    private var afterClose: (() -> Void)?
    /// Standby was opened over a sheet; that sheet is still there when it closes.
    private var coversOtherScreen = false
    /// The presentation under way, until standby closes.
    private var presentation: UUID?

    var isShowing: Bool { host != nil }

    /// Opens standby at `page` (nil: the first page). When it is open already it switches to
    /// the page instead. With `overOtherScreens` false it only opens over the main screen
    /// (plugging in should not cover an editor the user is typing in).
    func show(page: StandbyPage?, app: AppModel, overOtherScreens: Bool = true) {
        if isShowing {
            if let page { route.requested = page }
            return
        }
        present(page: page, app: app, overOtherScreens: overOtherScreens, attempt: 0)
    }

    /// Closes standby (and its settings sheet, if open), then runs `then`.
    func close(then: (() -> Void)? = nil) {
        guard let host else { then?(); return }
        afterClose = then
        // Asked of the screen below, a dismissal takes standby and everything above it away.
        if let below = host.presentingViewController { below.dismiss(animated: true) } else { host.dismiss(animated: true) }
    }

    private func present(page: StandbyPage?, app: AppModel, overOtherScreens: Bool, attempt: Int) {
        guard !isShowing else { return }
        guard let presenter = Self.topViewController(), presenter.viewIfLoaded?.window != nil else {
            // Right at launch, or while a sheet is closing, there is nothing to present from
            // yet; try again shortly.
            guard attempt < 8 else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.present(page: page, app: app, overOtherScreens: overOtherScreens, attempt: attempt + 1)
            }
            return
        }
        let overOther = presenter.presentingViewController != nil
        guard overOtherScreens || !overOther else { return }
        route.requested = nil
        let first = app.preferences.standby.shownPages(requested: nil)[0]
        let view = StandbyView(start: page, firstPage: first, route: route, onClose: { [weak self] in self?.close() })
            .environment(app)
            .environment(\.standardDensity, app.preferences.density)
            .toggleStyle(StandardToggleStyle())
            .tint(StandardColor.textPrimary)
        // Set before presenting, so the screen turns as it appears (StandbyView keeps it).
        OrientationPolicy.allowsLandscape = true
        OrientationPolicy.landscapeOnly = app.preferences.standby.alwaysLandscape
        let host = StandbyHostingController(rootView: AnyView(view))
        host.modalPresentationStyle = .fullScreen
        host.modalTransitionStyle = .crossDissolve
        host.onGone = { [weak self] in self?.didClose() }
        let id = UUID()
        presentation = id
        self.host = host
        self.app = app
        coversOtherScreen = overOther
        app.isStandbyShowing = true
        presenter.present(host, animated: true)
        // If UIKit refused the presentation (another one was starting), nothing holds standby
        // and it is gone without having closed: try again.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.presentation == id, self.host == nil else { return }
            self.presentation = nil
            app.isStandbyShowing = false
            // Not showing after all: the app must not stay sideways.
            Self.resetOrientation()
            if attempt < 8 { self.present(page: page, app: app, overOtherScreens: overOtherScreens, attempt: attempt + 1) }
        }
    }

    private func didClose() {
        let next = afterClose
        afterClose = nil
        presentation = nil
        host?.onGone = nil
        host = nil
        Self.resetOrientation()
        // The app's own appearance again, in case anything carried standby's dark over.
        app?.preferences.appearance.applyToWindows(animated: false)
        app?.standbyDidClose(openDue: next == nil && !coversOtherScreen)
        next?()
    }

    /// Upright again (StandbyView does the same when it goes; this covers a standby that never appeared).
    private static func resetOrientation() {
        guard OrientationPolicy.allowsLandscape || OrientationPolicy.landscapeOnly else { return }
        OrientationPolicy.allowsLandscape = false
        OrientationPolicy.landscapeOnly = false
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if UIDevice.current.userInterfaceIdiom == .phone {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }
    }

    /// The view controller at the top of the foreground window's presentation chain, or nil
    /// while one in the chain is coming or going.
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.keyWindow ?? scene?.windows.first, var top = window.rootViewController else { return nil }
        while let presented = top.presentedViewController {
            if presented.isBeingDismissed || presented.isBeingPresented { return nil }
            top = presented
        }
        return top
    }
}

/// Lets a running standby switch pages (a second Open Standby action, or a link).
@MainActor @Observable
final class StandbyRoute {
    var requested: StandbyPage?
}

/// Hosts standby. It reports once when it has gone, however it was closed (including when
/// the sheet it was shown over is closed underneath it).
final class StandbyHostingController: UIHostingController<AnyView> {
    var onGone: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        // Dark whatever the app's appearance, which is set on the window.
        overrideUserInterfaceStyle = .dark
    }

    // Sideways from the moment it appears when standby is set to always landscape.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { OrientationPolicy.mask }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        OrientationPolicy.landscapeOnly ? .landscapeRight : super.preferredInterfaceOrientationForPresentation
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil || presentingViewController?.isBeingDismissed == true
        else { return }
        let gone = onGone
        onGone = nil
        gone?()
    }
}

extension PowerState {
    init(_ state: UIDevice.BatteryState) {
        switch state {
        case .unplugged: self = .unplugged
        case .charging: self = .charging
        case .full: self = .full
        case .unknown: self = .unknown
        @unknown default: self = .unknown
        }
    }

    /// The current state; `unknown` unless battery monitoring is on.
    @MainActor static var current: PowerState { PowerState(UIDevice.current.batteryState) }
}

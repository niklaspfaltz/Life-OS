import UIKit
import XCTest

/// Shared helpers for the UI tests: launch with in-memory data and move between screens.
extension XCTestCase {
    /// The tab bar's tabs and the modules listed under More, in the order the app shows them.
    static let tabs = ["Home", "Planner", "Tasks", "Journal"]
    static let moreModules = ["Health", "Habits", "Collector", "Knowledge", "Goals", "Focus", "Free time", "Insights", "My modules", "Travel", "Screen time", "Settings"]

    @MainActor
    func launchForUITests(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"] + arguments
        // Nothing here should ask for a permission; decline if something does.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Don’t Allow", "Don't Allow", "Not Now", "Cancel"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launch()
        return app
    }

    @MainActor
    func open(_ app: XCUIApplication, _ element: XCUIElement, expecting title: String, name: String? = nil) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing row for \(title)")
        element.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(title) did not open")
        if let name { capture(app, name) }
    }

    /// Waits until no element moves between two looks a moment apart (push and tab
    /// transitions have finished), for at most `timeout` seconds.
    @MainActor
    func waitForSettledScreen(_ app: XCUIApplication, timeout: TimeInterval = 4) {
        let deadline = Date().addingTimeInterval(timeout)
        var previous = layoutFrames(app)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
            let current = layoutFrames(app)
            if current == previous, !current.isEmpty { return }
            previous = current
        }
    }

    @MainActor
    private func layoutFrames(_ app: XCUIApplication) -> [CGRect] {
        guard let root = try? app.snapshot() else { return [] }
        var frames: [CGRect] = []
        var pending: [XCUIElementSnapshot] = [root]
        while let node = pending.popLast() {
            frames.append(node.frame)
            pending.append(contentsOf: node.children)
        }
        return frames
    }

    /// Scrolls until the element is on screen: rows of a lazy list exist only once scrolled to.
    @MainActor
    func reveal(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeDown() }
    }

    @MainActor
    func goBack(_ app: XCUIApplication, to title: String) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "Did not return to \(title)")
    }

    /// Prints a reduced JPEG of the screen to the test log in base64 lines prefixed
    /// "SCREENSHOT [name] index/count", for CI runs whose result bundle cannot be downloaded.
    @MainActor
    func printScreenshot(_ app: XCUIApplication, _ name: String, width: CGFloat = 402) {
        let image = app.screenshot().image
        guard image.size.width > 0 else { return }
        let size = CGSize(width: width, height: (image.size.height * width / image.size.width).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let reduced = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = reduced.jpegData(compressionQuality: 0.6) else { return }
        let encoded = Array(data.base64EncodedString().utf8)
        let lineLength = 3000
        let count = (encoded.count + lineLength - 1) / lineLength
        for index in 0..<count {
            let chunk = encoded[(index * lineLength)..<min((index + 1) * lineLength, encoded.count)]
            print("SCREENSHOT [\(name)] \(index + 1)/\(count) \(String(decoding: chunk, as: UTF8.self))")
        }
    }

    /// Prints what was on screen when a step failed: a screenshot, then each app's element tree
    /// as "DIAGNOSTIC [name] …" lines, for CI runs whose result bundle cannot be downloaded.
    @MainActor
    func printDiagnostics(_ apps: [XCUIApplication], _ name: String, maxLines: Int = 200) {
        if let first = apps.first { printScreenshot(first, "\(name), failure") }
        for app in apps {
            print("DIAGNOSTIC [\(name)] state \(app.state.rawValue) (4 = running in the foreground)")
            let lines = app.debugDescription.split(separator: "\n")
            for line in lines.prefix(maxLines) { print("DIAGNOSTIC [\(name)] \(line)") }
            if lines.count > maxLines { print("DIAGNOSTIC [\(name)] … \(lines.count - maxLines) more lines") }
        }
    }

    @MainActor
    func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

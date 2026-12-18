import Foundation

/// Lets App Intents that run inside the app's process apply queued widget actions at once.
/// The app sets `drainNow` at launch; in the widget extension it stays nil, and the app
/// applies the queue the next time it becomes active.
@MainActor
public enum WidgetActionSink {
    public static var drainNow: (() -> Void)?
}

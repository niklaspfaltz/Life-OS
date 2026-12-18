import Foundation

/// The notification switches of the features added in December 2026 (Clean up and the ones
/// after it). Each kind of notification has its own switch, and every switch is off until the
/// user turns it on. Stored under its own preferences key; a field missing from what an older
/// build stored reads as its default, so adding a field never resets the others.
public struct FeatureReminders: Codable, Hashable, Sendable {
    /// On the 1st of the month at 10:00, when Clean up lists something.
    public var monthlyCleanUp = false
    public var daily = DailyReminderOptions()

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        monthlyCleanUp = try container.decodeIfPresent(Bool.self, forKey: .monthlyCleanUp) ?? false
        daily = (try? container.decodeIfPresent(DailyReminderOptions.self, forKey: .daily)) ?? DailyReminderOptions()
    }
}

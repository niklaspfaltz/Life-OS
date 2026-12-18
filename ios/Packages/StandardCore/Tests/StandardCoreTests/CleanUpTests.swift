import Foundation
import Testing
@testable import StandardCore

@Suite struct FeatureRemindersTests {
    @Test func missingFieldsDecodeAsOff() throws {
        let decoder = JSONDecoder()
        let empty = try decoder.decode(FeatureReminders.self, from: Data("{}".utf8))
        #expect(empty.monthlyCleanUp == false)
        #expect(empty == FeatureReminders())

        // A value written by a newer build keeps what this build knows.
        let newer = try decoder.decode(FeatureReminders.self, from: Data(#"{"monthlyCleanUp":true,"fromANewerBuild":1}"#.utf8))
        #expect(newer.monthlyCleanUp)

        var on = FeatureReminders()
        on.monthlyCleanUp = true
        let roundTrip = try decoder.decode(FeatureReminders.self, from: JSONEncoder().encode(on))
        #expect(roundTrip == on)
    }
}

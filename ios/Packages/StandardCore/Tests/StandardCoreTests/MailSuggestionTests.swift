import Foundation
import Testing
@testable import StandardCore

private func message(_ name: String, _ email: String, uid: UInt32, received: Date) -> MailWaitingMessage {
    MailWaitingMessage(accountID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, uid: uid,
                       from: MailAddress(name: name, email: email), subject: "Subject \(uid)", received: received,
                       isUnread: true, isDirect: true, messageID: nil)
}

@Suite struct MailSuggestionTests {
    let today = date(2026, 6, 10)
    let now = date(2026, 6, 10, 8)

    @Test func whoIsWaitingAndHowLongItTakes() {
        let anna = message("Anna Keller", "anna@example.com", uid: 1, received: date(2026, 6, 9, 18))
        let annaAgain = message(" anna keller ", "anna@example.com", uid: 2, received: date(2026, 6, 9, 12))
        let ben = message("", "ben@example.com", uid: 3, received: date(2026, 6, 8, 9))
        let cleo = message("Cleo", "cleo@example.com", uid: 4, received: date(2026, 6, 7, 9))
        let dan = message("Dan", "dan@example.com", uid: 5, received: date(2026, 6, 6, 9))

        let one = MailReplies([anna])
        #expect(one.count == 1 && one.minutes == 10 && one.reason == "Anna Keller is waiting for your reply")
        // The same person twice is named once; an address stands in for a missing name.
        let two = MailReplies([anna, annaAgain, ben])
        #expect(two.senders == ["Anna Keller", "ben@example.com"] && two.minutes == 20)
        #expect(two.reason == "Anna Keller and ben@example.com are waiting for your reply")
        let many = MailReplies([anna, annaAgain, ben, cleo, dan, message("Eve", "eve@example.com", uid: 6, received: date(2026, 6, 5))])
        #expect(many.minutes == 30 && many.reason == "Anna Keller, ben@example.com and 3 more are waiting for your reply")
        #expect(MailReplies([]).isEmpty && MailReplies(count: 2, senders: []).reason == "2 messages are waiting for your reply")
    }

    @Test func mailWaitingBecomesTimeToAnswerItToday() throws {
        let mail = MailReplies([message("Anna", "anna@example.com", uid: 1, received: date(2026, 6, 9, 18))])
        let days = DayOutlookBuilder.build(from: today, days: 2, input: DayOutlookInput(mail: mail), suggestionDays: 2, now: now,
                                           calendar: testCalendar)
        let suggestion = try #require(days[0].suggestions?.first { $0.kind == .mail })
        #expect(suggestion.id == "mail:replies" && suggestion.title == "Answer your mail" && suggestion.symbol == "envelope")
        #expect(suggestion.minutes == 10 && suggestion.reason == "Anna is waiting for your reply" && !suggestion.canMarkNotInterested)
        #expect(suggestion.interval.start >= now)
        // Tomorrow the mail may be answered already: only today gets it.
        #expect(days[1].suggestions?.contains { $0.kind == .mail } == false)
        // Planned, it becomes a block of the plan and is not suggested again.
        let block = DayOutlookBuilder.block(for: suggestion)
        #expect(block.title == "Answer your mail" && block.kind == .task && block.taskID == nil)
        let planned = DayOutlookBuilder.build(from: today, days: 1, input: DayOutlookInput(plannedBlocks: [block], mail: mail),
                                              suggestionDays: 1, now: now, calendar: testCalendar)
        #expect(planned[0].suggestions?.contains { $0.kind == .mail } == false)
    }

    @Test func noMailNoSuggestionAndTheUserCanTurnItOff() {
        func hasMail(_ profile: PlanningProfile, _ mail: MailReplies?) -> Bool {
            DayOutlookBuilder.build(from: today, days: 1, input: DayOutlookInput(profile: profile, mail: mail), suggestionDays: 1, now: now,
                                    calendar: testCalendar)[0].suggestions?.contains { $0.kind == .mail } ?? false
        }
        let mail = MailReplies(count: 1, senders: ["Anna"])
        #expect(hasMail(PlanningProfile(), mail))
        #expect(!hasMail(PlanningProfile(), nil) && !hasMail(PlanningProfile(), MailReplies(count: 0, senders: [])))
        #expect(!hasMail(PlanningProfile(suggestMail: false), mail))
        // "Not today" holds while messages come and go.
        var skipped = PlanningProfile()
        skipped.notToday["mail:replies"] = DayMath.dayKey(today, calendar: testCalendar)
        #expect(!hasMail(skipped, MailReplies(count: 3, senders: ["Anna", "Ben"])))
    }

    @Test func theSettingIsStoredAndOlderProfilesKeepItOn() throws {
        let off = try JSONDecoder().decode(PlanningProfile.self, from: JSONEncoder().encode(PlanningProfile(suggestMail: false)))
        #expect(!off.suggestMail)
        let older = try JSONDecoder().decode(PlanningProfile.self, from: Data(#"{"suggestTasks": false}"#.utf8))
        #expect(older.suggestMail && !older.suggestTasks)
    }

    @Test func claudeNeverSeesTheMailSuggestion() throws {
        let day = AvailabilityCalculator.day(today, events: [], rules: [], now: now, calendar: testCalendar)
        let suggestions = DaySuggestionEngine.suggest(for: day, profile: PlanningProfile(), mail: MailReplies(count: 2, senders: ["Anna"]),
                                                      calendar: testCalendar)
        #expect(suggestions.contains { $0.kind == .mail })
        let record = BridgePayloadBuilder(calendar: testCalendar).dayContext(day, suggestions: suggestions, includeTitles: true,
                                                                             activeHours: .standard, updatedAt: now)
        let shared = try #require(record.payload["suggestions"]?.arrayValue)
        #expect(shared.count == suggestions.count - 1)
        #expect(!shared.contains { $0["kind"] == "mail" })
        #expect(!(String(data: try JSONEncoder().encode(record.payload), encoding: .utf8) ?? "").contains("Anna"))
        // Nor does the profile say anything about mail.
        let profile = BridgePayloadBuilder(calendar: testCalendar).planningProfile(PlanningProfile(suggestMail: false), updatedAt: now)
        #expect(profile.payload["suggestMail"] == nil)
    }
}

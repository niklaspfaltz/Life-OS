import Foundation

/// A structure for an entry, put into the text with one tap ("Templates" in the editor): three
/// good things, highs and lows, a brain dump and more, so writing does not start from a blank page.
public struct JournalTemplate: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let symbol: String
    /// When it fits; empty for any time.
    public let moments: Set<JournalMoment>
    /// What is put into the entry.
    public let text: String

    public init(id: String, title: String, symbol: String, moments: Set<JournalMoment> = [], text: String) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.moments = moments
        self.text = text
    }

    public static let all: [JournalTemplate] = [
        JournalTemplate(id: "intentions", title: "Intentions", symbol: "scope", moments: [.morning],
                        text: "Today I want to\n- \n- \n\nI'll know today went well if "),
        JournalTemplate(id: "top-three", title: "Top three", symbol: "list.number", moments: [.morning],
                        text: "The three things that matter today\n1. \n2. \n3. \n\nWhat I'll say no to: "),
        JournalTemplate(id: "three-good-things", title: "Three good things", symbol: "sparkles", moments: [.evening],
                        text: "Three good things today\n1. \n2. \n3. \n\nWhy they went well: "),
        JournalTemplate(id: "highs-lows", title: "Highs and lows", symbol: "chart.line.uptrend.xyaxis", moments: [.evening],
                        text: "High: \nLow: \nWhat I take into tomorrow: "),
        JournalTemplate(id: "rose-bud-thorn", title: "Rose, bud, thorn", symbol: "leaf", moments: [.evening],
                        text: "Rose – what went well: \nBud – what is starting to grow: \nThorn – what was hard: "),
        JournalTemplate(id: "wins-lessons", title: "Wins and lessons", symbol: "trophy", moments: [.evening],
                        text: "Wins\n- \n\nLessons\n- "),
        JournalTemplate(id: "week", title: "Week in review", symbol: "calendar", moments: [.evening],
                        text: "This week\nBest moment: \nHardest moment: \nWhat I learned: \nNext week I'll "),
        JournalTemplate(id: "brain-dump", title: "Brain dump", symbol: "brain.head.profile",
                        text: "Everything on my mind\n- \n- \n- \n\nThe one thing that really matters: "),
        JournalTemplate(id: "worry", title: "Worry check", symbol: "cloud.rain",
                        text: "What worries me: \nWhat I can control: \nWhat I'll let go of: "),
        JournalTemplate(id: "energy", title: "Energy check", symbol: "bolt.heart",
                        text: "Energy (1–10): \nWhat gave me energy: \nWhat took it: \nWhat I need now: "),
        JournalTemplate(id: "thanks", title: "Someone to thank", symbol: "heart",
                        text: "Someone I'm grateful for: \nWhy: \nHow I could tell them: "),
        JournalTemplate(id: "letter", title: "Letter to future me", symbol: "envelope",
                        text: "Dear future me,\n\n"),
    ]

    /// The templates for writing at `moment`: the ones made for it first, then those for any time.
    public static func templates(for moment: JournalMoment) -> [JournalTemplate] {
        all.filter { $0.moments.contains(moment) } + all.filter(\.moments.isEmpty)
    }

    /// The entry's text with the template added: on its own when the entry is empty, otherwise
    /// after what is already written.
    public static func insert(_ template: JournalTemplate, into text: String) -> String {
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return written.isEmpty ? template.text : written + "\n\n" + template.text
    }
}

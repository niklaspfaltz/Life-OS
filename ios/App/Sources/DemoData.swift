import Foundation
import StandardCore
import StandardData

/// Sample content for screenshots and screen recordings of the Simulator build. Used only
/// when the app is launched with both `--uitesting` (in-memory store) and `--demo-data`;
/// it never touches a real store.
@MainActor
enum DemoData {
    static let argument = "--demo-data"

    static func seed(_ store: DataStore, preferences: PreferencesStore) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day(offset)) ?? day(offset)
        }

        preferences.displayName = "Alex"
        store.prepare()
        do {
            // Tasks
            let tasks: [TaskDraft] = [
                TaskDraft(title: "Review quarterly budget", dueDate: at(0, 10), dueHasTime: true, priority: .high, estimatedMinutes: 45, listName: "Work"),
                TaskDraft(title: "Call Mum", dueDate: day(0), dueHasTime: false, priority: .medium, listName: "Personal"),
                TaskDraft(title: "Reply to Lena about the trip", dueDate: day(-1), dueHasTime: false, priority: .medium, listName: "Personal"),
                TaskDraft(title: "Prepare slides for Monday", dueDate: day(2), dueHasTime: false, priority: .high, estimatedMinutes: 90, listName: "Work"),
                TaskDraft(title: "Book dentist appointment", dueDate: day(1), dueHasTime: false, priority: .low, listName: "Personal"),
                TaskDraft(title: "Renew passport", dueDate: day(10), dueHasTime: false, priority: .medium, listName: "Personal"),
                TaskDraft(title: "Buy running shoes", dueHasTime: false, priority: .low, listName: "Personal", tags: ["errands"]),
            ]
            for draft in tasks { _ = try store.tasks.create(draft) }
            _ = try store.tasks.create(TaskDraft(title: "Plan weekend hike", dueDate: day(3), dueHasTime: false, priority: .none, listName: "Personal"),
                                       subtasks: ["Check weather", "Pack snacks", "Charge headlamp"])
            let paid = try store.tasks.create(TaskDraft(title: "Pay rent", dueDate: day(0), dueHasTime: false, priority: .high, listName: "Personal"))
            _ = try store.tasks.setCompleted(paid, true)

            // Events
            let events: [EventDraft] = [
                EventDraft(title: "Team stand-up", start: at(0, 9, 30), end: at(0, 9, 45), isAllDay: false, destination: .standard),
                EventDraft(title: "Lunch with Jonas", start: at(0, 12, 30), end: at(0, 13, 30), isAllDay: false, location: "Café Luise", destination: .standard),
                EventDraft(title: "Gym", start: at(0, 18), end: at(0, 19), isAllDay: false, destination: .standard),
                EventDraft(title: "Design review", start: at(1, 14), end: at(1, 15), isAllDay: false, destination: .standard),
                EventDraft(title: "Dinner at Sophie's", start: at(2, 19, 30), end: at(2, 22), isAllDay: false, destination: .standard),
            ]
            for draft in events { _ = try store.planner.createEvent(draft) }

            // Habits with two weeks of history
            let walk = try store.habits.create(HabitDraft(name: "Morning walk", schedule: .daily, routine: .morning), symbol: "figure.walk")
            let meditate = try store.habits.create(HabitDraft(name: "Meditate 10 min", schedule: .daily, routine: .morning), symbol: "leaf")
            let read = try store.habits.create(HabitDraft(name: "Read 20 pages", schedule: .daily, routine: .evening), symbol: "book")
            let strength = try store.habits.create(HabitDraft(name: "Strength training", schedule: .timesPerWeek(3), routine: .anytime), symbol: "dumbbell")
            for offset in -13...(-1) {
                if offset % 5 != 0 { try store.habits.setDone(walk, true, on: day(offset)) }
                if offset % 3 != 0 { try store.habits.setDone(meditate, true, on: day(offset)) }
                if offset % 4 != -1 { try store.habits.setDone(read, true, on: day(offset)) }
                if offset % 2 == 0 { try store.habits.setDone(strength, true, on: day(offset)) }
            }
            try store.habits.setDone(walk, true, on: today)
            try store.habits.setDone(meditate, true, on: today)

            // Journal
            let entries: [JournalDraft] = [
                JournalDraft(day: day(-1), title: "A slow Sunday", body: "Long walk by the river, then coffee and the last chapters of my book. Felt rested for the first time in weeks.",
                             mood: .great, gratitude: ["Sunshine", "A quiet morning", "Good coffee"], tags: ["weekend"]),
                JournalDraft(day: day(-2), title: "Busy but good", body: "Finished the budget draft. Dinner with friends ran late, worth it.",
                             mood: .good, gratitude: ["Friends", "Getting the draft done"]),
                JournalDraft(day: day(-3), body: "Tired today. Skipped the gym and went to bed early.", mood: .neutral),
                JournalDraft(day: day(-5), title: "New routine", body: "Started meditating before breakfast. Ten minutes is enough to notice a difference.",
                             mood: .good, gratitude: ["Health"], tags: ["habits"]),
            ]
            for draft in entries { _ = try store.journal.create(draft) }

            // Goals
            let marathon = try store.goals.create(GoalDraft(title: "Run a half marathon", details: "Finish under two hours.", horizon: .long,
                                                            deadline: day(120), milestones: ["Run 10 km", "Run 15 km", "Sign up for a race", "Run 21 km"]))
            if let first = marathon.milestones?.first(where: { $0.title == "Run 10 km" }) { try store.goals.toggleMilestone(first) }
            _ = try store.goals.create(GoalDraft(title: "Learn Spanish basics", horizon: .short, deadline: day(60),
                                                 milestones: ["Finish course unit 1", "Hold a five-minute conversation"]))

            // Knowledge
            _ = try store.knowledge.create(NoteDraft(title: "We are what we repeatedly do", body: "Excellence, then, is not an act, but a habit.", kind: .quote),
                                           author: "Will Durant")
            _ = try store.knowledge.create(NoteDraft(title: "Atomic Habits", body: "Make it obvious, attractive, easy and satisfying. Systems beat goals.",
                                                     kind: .bookSummary, tags: ["habits"]), author: "James Clear")
            _ = try store.knowledge.create(NoteDraft(title: "Weekly review", body: "Every Sunday: clear inboxes, review [[Atomic Habits]] notes, plan the week.",
                                                     kind: .idea))

            // Collector
            _ = try store.collector.create(CollectionItemDraft(name: "Prospex Alpinist", brand: "Seiko", category: "Watches", purchaseDate: day(-200),
                                                               purchasePrice: MoneyAmount(minorUnits: 72_000, currencyCode: "EUR"), rating: 5, isWishlist: false))
            _ = try store.collector.create(CollectionItemDraft(name: "Santal 33", brand: "Le Labo", category: "Perfumes", purchaseDate: day(-90),
                                                               purchasePrice: MoneyAmount(minorUnits: 21_500, currencyCode: "EUR"), rating: 4, isWishlist: false))
            _ = try store.collector.create(CollectionItemDraft(name: "The Overstory", brand: "Richard Powers", category: "Books", isWishlist: false))
            _ = try store.collector.create(CollectionItemDraft(name: "Q3", brand: "Leica", category: "Electronics", isWishlist: true))

            // Focus sessions over the last week
            for offset in -6...0 {
                let start = at(offset, 9)
                let minutes = Double(25 * (1 + (offset + 7) % 3))
                let session = FocusSession(startedAt: start, endedAt: start.addingTimeInterval(minutes * 60))
                session.plannedSeconds = minutes * 60
                session.focusedSeconds = minutes * 60
                session.category = offset % 2 == 0 ? "Deep work" : "Study"
                session.wasCompleted = true
                store.context.insert(session)
            }
            try store.changes.commit(.focus)

            // The user's own modules: water with a daily goal, mood as a line
            let water = try store.custom.create(CustomModuleDefinition.make(
                name: "Water", symbol: "drop.fill",
                fields: [CustomField(id: "amount_ml", name: "Amount", type: .number, unit: "ml", isRequired: true, minimum: 0)],
                dailyGoal: 2000), source: .user)
            for offset in -13...0 {
                let glasses = offset == 0 ? 3 : 5 + (offset + 14) % 4
                for glass in 0..<glasses {
                    _ = try store.custom.addEntry(to: water, date: at(offset, 8 + glass * 2), values: ["amount_ml": .number(offset == 0 ? 250 : 350)], note: "")
                }
            }
            let mood = try store.custom.create(CustomModuleDefinition.make(
                name: "Mood", symbol: "face.smiling",
                fields: [CustomField(id: "mood", name: "Mood", type: .rating),
                         CustomField(id: "energy", name: "Energy", type: .choice, choices: ["Low", "OK", "High"])],
                chart: .line, showOnHome: false), source: .claude)
            for offset in -13...(-1) {
                let rating = 3 + (offset + 14) % 3
                _ = try store.custom.addEntry(to: mood, date: at(offset, 21), values: ["mood": .number(Double(min(rating, 5))),
                                                                                    "energy": .string(rating >= 4 ? "High" : "OK")], note: "")
            }
        } catch {
            print("Demo data could not be created: \(error)")
        }
    }
}

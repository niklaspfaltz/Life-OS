import Foundation

/// The app guide: what STANDARD can do, chapter by chapter. Shown after the first launch
/// (with choices for the look, the journal and the day planner along the way) and at any
/// time from Settings → Help → App guide. Every module is explained in a chapter (tested).
/// After the first launch the hands-on tour (`HandsOnTour`) shows the gestures on the real screens.
public enum AppGuide {
    /// Raised when the guide gains something worth showing to people who already saw it:
    /// Home then offers "What's new" once.
    public static let version = 14

    public struct Feature: Hashable, Sendable {
        public let title: String
        public let detail: String
    }

    /// What the user can choose on a chapter's page, right there in the guide.
    public enum Choice: String, Hashable, Sendable {
        case look, journal, dayPlanner, connections, claude
    }

    public struct Chapter: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        public let symbol: String
        public let summary: String
        public let modules: [AppModule]
        public let features: [Feature]
        public let choice: Choice?
        /// The settings page where this can be changed later.
        public let settingsPath: String
    }

    public static let chapters: [Chapter] = [
        Chapter(id: "look", title: "Make it yours", symbol: "paintpalette",
                summary: "Pick a look now. You can change it any time.",
                modules: [.settings],
                features: [
                    Feature(title: "Appearance", detail: "Light, dark or the same as your iPhone."),
                    Feature(title: "Accent colour", detail: "Six calm colours for buttons, rings and widgets."),
                    Feature(title: "Spacing", detail: "Comfortable or compact, for more on one screen."),
                    Feature(title: "App icon", detail: "Eight icons for the Home Screen, each with its own dark and tinted look."),
                ],
                choice: .look, settingsPath: "Settings → Look"),
        Chapter(id: "home", title: "Home", symbol: AppModule.home.symbol,
                summary: "Your day at a glance: what's next, open tasks, habits, ideas for free time and your journal prompt.",
                modules: [.home],
                features: [
                    Feature(title: "Calm mode", detail: "Tap the leaf to see your next appointment, up to three tasks and your habits. Tap again to restore your layout."),
                    Feature(title: "Widgets you arrange", detail: "Touch and hold a card and tap Edit Home: drag cards, remove them with −, add widgets like sleep, screen time, a focus timer or a flip clock with +, small or wide."),
                    Feature(title: "Weather", detail: "The weather where you are, now and for the next hours, with rain on the way. Tap it for a full-screen forecast. Your position is rounded to about a kilometre before it is used."),
                    Feature(title: "Tab bar", detail: "Pick the three modules next to Home; the rest live under More."),
                    Feature(title: "Widgets and Siri", detail: "Today, tasks, habits, focus and journal on the Home Screen, plus shortcuts like “Add a task”."),
                ],
                choice: nil, settingsPath: "Settings → Home & tab bar"),
        Chapter(id: "day", title: "Plan your day", symbol: "sun.horizon",
                summary: "Life OS reads your calendars, knows when you work or have school, and suggests what fits your free time.",
                modules: [.planner, .tasks],
                features: [
                    Feature(title: "Planner", detail: "Day, week and month with your calendars (iCloud, Google, Outlook, Exchange, CalDAV or any link) and time blocks."),
                    Feature(title: "Morning briefing", detail: "Turn on one daily alert with the forecast, first appointment and up to three tasks in Settings → Notifications."),
                    Feature(title: "Bedtime helper", detail: "Use your sleep goal and time to get ready to plan for tomorrow’s first appointment. The reminder is optional."),
                    Feature(title: "Day planner", detail: "Free and busy time, the kind of day (workday, weekend, holiday) and ideas for the gaps that fit your focus and the weather. Plan one, or put it straight into your calendar. Tap an entry to say what it means."),
                    Feature(title: "Tasks", detail: "Lists, due dates, priorities, subtasks, repeats and smart views."),
                    Feature(title: "Faith (optional)", detail: "Choose a faith, none, or prefer not to say. Prayer times, reminders and a moment in the morning plan. Kept on this device only. Settings → Faith."),
                    Feature(title: "Waiting for your reply", detail: "Connect iCloud, Gmail, Yahoo, GMX, WEB.DE, T-Online, Bluewin, Sunrise and other mailboxes on Home or in Settings → Mail. Home lists the mail from people you have not answered yet, without spam, newsletters or advertising, and the day planner finds time to answer it."),
                    Feature(title: "Answer and write", detail: "Tap a mail on Home to answer it, or tap New message. Send it from Life OS, or save it to your mailbox's Drafts and finish it in your mail app. With several mailboxes, choose the one new mail goes out from in Settings → Mail."),
                    Feature(title: "Connections", detail: "Settings → Connections shows everything Life OS can connect to (calendars, reminders, mail, Apple Health, Screen Time, location, notifications and Claude), how each stands, and connects it with a tap."),
                ],
                choice: .dayPlanner, settingsPath: "Settings → Planner & calendars"),
        Chapter(id: "journal", title: "Journal", symbol: AppModule.journal.symbol,
                summary: "A private place to write: a morning page to look ahead, an evening reflection to look back.",
                modules: [.journal],
                features: [
                    Feature(title: "Your rhythm", detail: "Write whenever, in the morning, in the evening or both, with reminders if you like."),
                    Feature(title: "Questions and templates", detail: "A new question every day and another one with a tap, plus templates like three good things, highs and lows or a brain dump."),
                    Feature(title: "Evening reflection", detail: "Walk through your plan, your habits and what you did with your free time, then note the highlight."),
                    Feature(title: "Photo of the day", detail: "Take or pick one picture a day. The photo album shows one per day, and in December your year plays back in photos."),
                    Feature(title: "Designs", detail: "Seven paper styles, from classic to a ruled notebook or a typewriter page."),
                    Feature(title: "Lock", detail: "Open the journal with Face ID; Claude sees it only if you allow it separately."),
                ],
                choice: .journal, settingsPath: "Settings → Journal"),
        Chapter(id: "habits", title: "Habits, goals and focus", symbol: AppModule.habits.symbol,
                summary: "Build routines, work toward goals and protect time to concentrate.",
                modules: [.habits, .goals, .focus],
                features: [
                    Feature(title: "Habits", detail: "Daily, on some weekdays or a few times a week, with streaks and reminders."),
                    Feature(title: "Goals", detail: "Milestones, linked tasks and whether you are on pace."),
                    Feature(title: "Focus", detail: "Timer or pomodoro with a Live Activity on the Lock Screen."),
                    Feature(title: "Clean up", detail: "Settings → Clean up lists tasks, habits and goals that look forgotten. Mark them done, archive them or keep them. Nothing is deleted."),
                ],
                choice: nil, settingsPath: "Settings → Notifications"),
        Chapter(id: "collect", title: "Collect and learn", symbol: AppModule.knowledge.symbol,
                summary: "Keep what matters to you: things you own or want, notes and your own trackers.",
                modules: [.collector, .knowledge, .modules],
                features: [
                    Feature(title: "Collector", detail: "Collections with photos, a wishlist and totals."),
                    Feature(title: "Knowledge", detail: "Notes, ideas, quotes and book notes with tags."),
                    Feature(title: "Handwriting", detail: "Write with Apple Pencil or your finger on blank, lined, grid or dotted paper. The text is recognised on your device, so search finds it."),
                    Feature(title: "My modules", detail: "Track anything (water, reading, spending) with your own fields, charts and goals."),
                ],
                choice: nil, settingsPath: "More → My modules"),
        Chapter(id: "insights", title: "Health and insights", symbol: AppModule.insights.symbol,
                summary: "See how sleep, activity, habits and focus go together over weeks and months.",
                modules: [.health, .insights],
                features: [
                    Feature(title: "Apple Health", detail: "Sleep, steps, heart rate and workouts, read only and never uploaded."),
                    Feature(title: "Insights", detail: "Week and month summaries of everything you track."),
                ],
                choice: .connections, settingsPath: "Settings → Apple Health"),
        Chapter(id: "travel", title: "Get around", symbol: AppModule.travel.symbol,
                summary: "Find a place, see which bus or train to take with live delays, and follow the way step by step on foot, by car or by public transport.",
                modules: [.travel],
                features: [
                    Feature(title: "Map and directions", detail: "Search a place, compare walking, driving and public transport, pick a connection and tap Go: the screen stays on, says when to turn or get off, and finds a new way if you leave it. Map designs from Calm to Arcade neon."),
                    Feature(title: "Trips", detail: "From one stop to another, any time, or tied to calendar entries like “Fussball”: after it ends, or to get there in time."),
                    Feature(title: "Live delays", detail: "Departures, platforms and delays for all Swiss operators, refreshed while you look. Your next ride also shows on Home."),
                    Feature(title: "Standby", detail: "Flip clock, weather, today's calendar and more as fullscreen pages to leave open on a stand. A Shortcuts automation opens it when you plug in."),
                ],
                choice: nil, settingsPath: "More → Travel"),
        Chapter(id: "screenTime", title: "Screen time", symbol: AppModule.screenTime.symbol,
                summary: "See your daily screen time against a goal and pick the ways that help you use the phone less.",
                modules: [.screenTime],
                features: [
                    Feature(title: "Daily limit", detail: "Log the total from iOS Screen Time in seconds; Life OS shows the week, the trend and days within your goal."),
                    Feature(title: "Mindful pause", detail: "A Shortcuts automation shows a short breathing pause before apps you choose, then you decide."),
                    Feature(title: "Phone-free times and bedtime", detail: "Reminders for dinner, homework or the night, plus a weekly check-in."),
                ],
                choice: nil, settingsPath: "More → Screen time"),
        Chapter(id: "freeTime", title: "Free time", symbol: AppModule.freeTime.symbol,
                summary: "Say in the evening what you did in your free time and for how long; the weekly review shows how much of it was unproductive.",
                modules: [.freeTime],
                features: [
                    Feature(title: "In the evening", detail: "The evening reflection asks what you did and for how long. You can also add it any time under Free time."),
                    Feature(title: "Only your free time", detail: "Calendar entries that concern you and focus sessions count by themselves, so you log only the rest of the day. The evening reflection and Free time show the split."),
                    Feature(title: "Weekly review", detail: "Each week by day and activity: productive, neutral or unproductive, and how it compares with the week before."),
                    Feature(title: "Your Claude decides", detail: "Allow Free time in Settings → Claude and ask Claude to rate your activities, or tell Claude what you did and it logs it. You can change both."),
                ],
                choice: nil, settingsPath: "More → Free time"),
        Chapter(id: "claude", title: "Your own Claude", symbol: "sparkle",
                summary: "Life OS has no AI of its own. Connect your Claude and it can plan, add and sort things for you, within what you allow.",
                modules: [],
                features: [
                    Feature(title: "Connect Claude", detail: "In Settings → Claude → Claude apps, sign in or create an account, turn on access and copy the address into a custom connector in Claude. Tap Allow in Life OS or scan the QR code, choose permissions and return to Claude."),
                    Feature(title: "Ready-made requests", detail: "In Claude, tap + → Connectors → Life OS and pick Plan my day, Plan tomorrow, Weekly review, Save to Life OS or Draft replies. Each one shows up only when its modules are on."),
                    Feature(title: "You decide", detail: "Turn access on per module. Journal, Health and Mail stay off unless you turn them on."),
                    Feature(title: "Drafts for you", detail: "With Mail on, ask Claude to answer a mail or write one. The draft waits on Home under Drafts to check; you change it if you like and send it. Claude never sends mail and never sees what a mail says."),
                    Feature(title: "Twice a day on its own", detail: "In Settings → Claude → Claude apps → Automatic routine, choose times and what Claude does, then copy the message into Claude. Claude sets up scheduled tasks that plan your day, draft replies and rate your free time; you approve and send."),
                    Feature(title: "Nothing silent", detail: "Claude never deletes without your approval, and every action is in the activity log."),
                    Feature(title: "Look and layout", detail: "Claude can suggest a new look or Home layout; it changes only after you approve, and you can undo it."),
                ],
                choice: .claude, settingsPath: "Settings → Claude"),
    ]

    /// Modules the guide explains (all of them but Settings, which every chapter points into).
    public static var coveredModules: Set<AppModule> { Set(chapters.flatMap(\.modules)) }

    /// Whether Home should offer the guide to someone who finished onboarding earlier.
    public static func offersWhatsNew(seenVersion: Int, onboardingCompleted: Bool) -> Bool {
        onboardingCompleted && seenVersion < version
    }
}

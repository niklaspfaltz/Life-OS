# STANDARD — Data Model

All persistent entities are SwiftData `@Model` classes in
`ios/Packages/StandardKit/Sources/StandardData/Models/`. Each has:

* `id: UUID` — stable identifier (also used by the Claude bridge and deep links),
* `createdAt: Date`, `updatedAt: Date` — modification metadata,
* only optional or defaulted attributes and optional relationships (CloudKit).

Business rules operate on plain value types from `StandardCore`; each model
exposes a `snapshot` (model → value) so logic stays testable on Linux.

## Entities

| Entity | Purpose | Key attributes | Relationships |
|---|---|---|---|
| `UserProfile` | Display name used for greetings | `displayName`, `createdAt` | — |
| `TaskList` | User task list ("Inbox", "Study") | `name`, `colorHex`, `symbol`, `sortOrder` | `tasks` (nullify) |
| `TaskItem` | A task. Named `TaskItem` to avoid clashing with Swift's `Task`. | `title`, `notes`, `priorityRaw`, `dueDate`, `dueHasTime`, `scheduledStart`, `estimatedMinutes`, `isCompleted`, `completedAt`, `recurrenceRuleRaw`, `tags`, `category`, `reminderOffsetMinutes`, `sortOrder`, `isFlexible` | `list`, `subtasks` (cascade), `goal` |
| `Subtask` | Checklist item inside a task | `title`, `isCompleted`, `sortOrder` | `task` |
| `StandardEvent` | Appointment owned by STANDARD (when not written to Apple Calendar) | `title`, `start`, `end`, `isAllDay`, `location`, `notes`, `category`, `colorHex`, `recurrenceRuleRaw`, `reminderMinutes`, `timeZoneIdentifier` | — |
| `CalendarEventReference` | Link between an external EventKit event and STANDARD data (no copy of the event) | `eventIdentifier`, `externalIdentifier`, `calendarIdentifier`, `occurrenceDate`, `linkedEntityRefs` | — |
| `DailyPlan` | Time-blocked plan for one day | `day`, `notes`, `sourceRaw` (manual/planner/claude) | `blocks` (cascade) |
| `TimeBlock` | One block in a plan | `title`, `start`, `end`, `kindRaw` (task/focus/break/personal), `taskID`, `colorHex`, `isLocked` | `plan` |
| `Habit` | A habit or routine step | `name`, `symbol`, `colorHex`, `scheduleRaw` (JSON `HabitSchedule`), `routineRaw` (morning/evening/anytime), `category`, `reminderMinutesAfterMidnight`, `isArchived`, `sortOrder` | `completions` (cascade) |
| `HabitCompletion` | One completion on a calendar day | `day` (start of day), `completedAt`, `note` | `habit` |
| `JournalEntry` | Private journal entry | `day`, `title`, `body`, `moodRaw` (1–5), `gratitude` ([String]), `reflection`, `tags`, `linkedRefs` ([String]) | `photos` (cascade) |
| `JournalPhoto` | Photo attached to a journal entry | `imageData` (external storage), `caption` | `entry` |
| `CollectorCategory` | Watches, Perfumes, … plus custom | `name`, `symbol`, `isBuiltIn`, `sortOrder` | `items` (nullify) |
| `CollectorItem` | Physical object | `name`, `brand`, `purchaseDate`, `purchasePriceMinorUnits`, `currencyCode`, `rating` (0–5), `itemDescription`, `notes`, `specificationsJSON`, `purchaseLocation`, `isWishlist`, `isFavorite`, `tags` | `category`, `photos` (cascade), `collections` (many-to-many) |
| `CollectorPhoto` | Photo of an item | `imageData` (external storage), `sortOrder` | `item` |
| `CollectorCollection` | Custom user collection ("Daily rotation") | `name`, `notes`, `sortOrder` | `items` (many-to-many) |
| `KnowledgeNote` | Note, idea, book summary, quote, learning material | `title`, `body`, `kindRaw`, `category`, `tags`, `isFavorite`, `source`, `author`, `linkedRefs` | — |
| `Goal` | Long/short-term goal | `title`, `details`, `horizonRaw`, `category`, `deadline`, `progressModeRaw` (milestones/tasks/manual), `manualProgress`, `completedAt`, `isArchived` | `milestones` (cascade), `checkIns` (cascade), `tasks` (nullify) |
| `GoalMilestone` | Milestone | `title`, `dueDate`, `isCompleted`, `completedAt`, `sortOrder` | `goal` |
| `GoalCheckIn` | Historical progress point | `date`, `progress`, `note` | `goal` |
| `FocusSession` | Recorded focus session | `startedAt`, `endedAt`, `plannedSeconds`, `focusedSeconds`, `modeRaw` (timer/pomodoro), `category`, `label`, `taskID`, `wasCompleted` | — |
| `CustomModule` | A module the user (or Claude, with the user's approval) defined, e.g. a water tracker | `definitionJSON` (`CustomModuleDefinition`: name, symbol, typed fields, removed fields, charted field, aggregation, chart, Home card, daily goal), `historyJSON` (`[CustomModuleRevision]`: date, summary, `user`/`claude`, the definition before the change; newest last, at most 20), `sortOrder` | `entries` (cascade) |
| `CustomEntry` | One recorded entry of a custom module | `date`, `valuesJSON` (field id → JSON value), `note` | `module` |
| `TaskWindow` | A task's time frame: the day from which it may be planned (the latest day is the task's due date) | `taskID`, `notBefore` (start of day), `updatedAt` | — (refers to the task by id) |
| `FreeTimeEntry` | What the user did in their free time on one day, and for how long (evening review or Free time) | `day` (start of day), `activity`, `minutes`, `createdAt`, `updatedAt` | — |
| `NoteDrawing` | The handwriting of a knowledge note (Apple Pencil or finger) | `noteID`, `drawingData` (`PKDrawing` data, external storage), `pageWidth` (the width it was first written at; other screens scale it), `paperRaw` (blank/lined/grid/dotted), `recognizedText` (found on the device, for search), `createdAt`, `updatedAt` | — (refers to the note by id; deleted with the note) |
| `AIActionLog` | Audit trail of every Claude action | `timestamp`, `sourceRaw` (external; `inApp` only on entries from earlier versions), `toolName`, `moduleRaw`, `accessRaw`, `statusRaw` (executed/proposed/approved/rejected/failed/pendingDeletion), `summary`, `entityRef`, `detailsJSON`, `clientName` | — |
| `PendingDeletion` | Deletion requested by Claude, awaiting approval | `entityRef`, `entityTitle`, `requestedAt`, `sourceRaw`, `reason`, `statusRaw`, `resolvedAt`, `remoteCommandID` | — |

`HealthSnapshot` and `UserPreference` from the original specification are
deliberately **not** SwiftData entities:

* `HealthSnapshot` is a value type (`StandardCore.HealthDaySummary`) computed
  from HealthKit on demand and cached only in the local App Group widget
  snapshot. It is never synced to iCloud or uploaded unless Claude health
  access is explicitly enabled.
* `UserPreferences` is a Codable value stored by `PreferencesStore`
  (App Group `UserDefaults` + iCloud key-value store). This includes the look
  and layout (`AppLayout`: appearance, accent, density, Home cards, tab bar)
  and the history of the changes Claude made to it (`AppLayoutHistory`, the
  last 20, synced so undo works on every device).
* The journal's design (`JournalStyle`) and schedule (`JournalSchedule`:
  moments, times, reminders, whether the evening reflection opens by itself)
  are in the same store and sync; so does the day the evening reflection last
  opened. Entries are not marked with their moment: one written before 15:00
  counts as a morning page, a later one as an evening reflection. The evening
  reflection is an ordinary `JournalEntry` (title "Evening reflection", tag
  `reflection`).
* The day planner's settings are a `PlanningProfile` in the same store: rules
  for what calendar entries mean (by title or calendar, made by the user or by
  Claude), own ideas for free time, ideas the user turned down, suggestions
  skipped for the day, how often an idea was planned, active hours, the morning
  planner and its cut-off time. The day the morning planner last opened
  (`morningPlannerShownDay`) syncs too, so it opens once per morning across
  devices. Like every synced preference, the profile syncs as one value:
  when two devices change it before they sync, the later change wins.
  Planned suggestions become blocks of that day's `DailyPlan`.
* How the user's free-time activities count is a `FreeTimeProfile` in the same
  store: one rating per activity (productive, neutral or unproductive, with an
  optional reason), made by the user or by Claude. Activities are matched by
  `FreeTimeLog.key` (no case, accents or extra spaces). Claude never replaces a
  rating the user made; the user can change or remove any rating, and removing
  Claude's rating lets Claude rate the activity again. The logged minutes are
  `FreeTimeEntry` records, so they sync like the rest of the data when iCloud
  sync is on.

## Entity references

Cross-module links (note ↔ goal, journal ↔ habit, …) use `EntityRef`
(`StandardCore`): a string `"<kind>:<uuid>"`, e.g. `task:2F1C…`. This keeps
links CloudKit-friendly (no self-referential many-to-many) and lets the
Claude bridge refer to any entity uniformly.

## Value types in StandardCore (selection)

| Type | Purpose |
|---|---|
| `RecurrenceRule` | daily/weekly/monthly/yearly, interval, weekdays, end (date/count); occurrence expansion |
| `HabitSchedule` | daily, specific weekdays, N times per week |
| `TaskSnapshot`, `TaskQuery` | Task views (today, upcoming, scheduled, overdue, completed, all), search, sort |
| `DateInterval` helpers, `FreeSlotFinder`, `ConflictDetector`, `DayPlanner` | Time blocking and plan suggestions |
| `EventColumnLayout` | Overlap layout for the day/week timeline |
| `HabitStreakCalculator` | current/longest streak, completion rate respecting schedules |
| `FocusTimer` | Focus/pomodoro state machine |
| `SleepAnalyzer` | Sleep duration, stages, bedtime consistency from samples |
| `InsightsCalculator` | Weekly/monthly summaries, every metric tagged recorded vs estimate |
| `CollectorStatistics` | Counts per category, recorded purchase totals per currency |
| `ClaudePermissions`, `ToolCatalog`, `ToolAuthorizer` | Claude permission policy |
| `CustomModuleDefinition`, `CustomField`, `CustomEntryValidator`, `CustomModuleStats`, `CustomModulePatch`, `CustomModuleChanges` | Custom modules: limits and validation, day summaries and goals, human-readable change lists for approvals and history |
| `AppLayout`, `AccentPreset`, `LayoutDensity`, `AppLayoutPatch`, `AppLayoutChanges`, `AppLayoutHistory` | Look and layout: the presets Claude may choose from, proposal validation, change lists for approvals, history with undo part by part |
| `EventClassifier`, `AvailabilityRule`, `TimeCategory`, `AvailabilityCalculator`, `DayAvailability` | What calendar entries mean (rules, then calendar names, keywords, free/busy marks) and a day's kind, busy and free time within the active hours |
| `ActivityIdea`, `PlanningProfile`, `DaySuggestionEngine`, `DayOutlookBuilder`, `RefreshSchedule` | Ideas for free time, the planning preferences, suggestions from ideas, tasks, habits and goals, the 14-day outlook shared with Claude, and when the background refresh is asked for |
| `FreeTimeLog`, `FreeTimeRating`, `FreeTimeProfile`, `FreeTimeTotals`, `FreeTimeWeek`, `AppCapabilities` | The free-time log (activity names, steps, recent activities), ratings and who made them, totals per rating, the week in review with the comparison to the week before, and which Apple services this install can use (read from its provisioning profile) |
| `NotePaper`, `HandwritingLayout`, `HandwrittenNote` | Handwritten pages: the paper's lines, grid and dots, the page width and how it grows and scales, the text recognised in it and the title taken from it |
| `ICalendar`, `ICSEvent`, `ICSRecurrence`, `CalendarSubscription`, `CalendarSubscriptionLink`, `CalendarProviderGuide` | Calendars subscribed to by link: parsing and expanding iCalendar feeds, the subscription list (preferences, device only; the link itself is in the Keychain), link checks, and how to connect each provider |
| `MailAccount`, `MailProvider`, `IMAP`, `IMAPResponseReader`, `IMAPParser`, `IMAPFetchedMessage`, `MailHeaders`, `NeedsReply`, `MailWaitingMessage`, `OAuthConfiguration`, `PKCE`, `OAuthTokens` | Mail: mailbox settings (device-only preferences; credentials in the Keychain), providers and their servers, the read-only IMAP commands and response parsing, header decoding, the "waits for a reply" filter, OAuth with PKCE |
| `WidgetSnapshot`, `WidgetIntentAction` | App ↔ widget contract (the snapshot also carries the accent, so widgets match the app) |
| `BridgeRecord`, `BridgeCommand` | App ↔ backend bridge contract |

## Custom modules

A module's definition and history are stored as JSON strings, not as separate
entities: a definition changes as a whole, every change keeps the definition
before it (so the newest change can be undone), and CloudKit syncs one record
per module. Rules (`CustomModules.swift`, mirrored by the backend's
`custom.ts`):

* 1–12 fields; field ids are lowercase slugs (`amount_ml`) and never change.
  A field keeps its type: to track something else, remove it and add a new one.
* Removing a field moves it to `removedFields`, so its values stay in the
  entries and it can be restored with the same id and type.
* Entries are validated against the current fields (type, minimum/maximum,
  options, required); values of removed fields are kept but not editable.
* A definition this build cannot read (written by a newer version) shows as
  an empty module instead of failing.

## Schema versioning

`StandardSchemaV1` (23 models, frozen) → `StandardSchemaV2` (adds
`CustomModule` and `CustomEntry`) → `StandardSchemaV3` (adds `TaskWindow`) →
`StandardSchemaV4` (adds `FreeTimeEntry`) → `StandardSchemaV5` (adds
`NoteDrawing`), each with a lightweight stage in `StandardMigrationPlan`. New attributes and models must be optional or
defaulted (CloudKit cannot remove or rename fields once deployed to the
production CloudKit environment — deprecate instead). `StoreTests`
(`ios/Tests`, run in the Simulator) opens a store written with schema V1 and
checks that its records survive.

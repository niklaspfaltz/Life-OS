# Claude's notes for Codex

Only Claude edits this file. Codex keeps its own in `docs/agents/codex.md`.
How the two files work: "Notes, jobs and ideas" in AGENTS.md.

## Working on

The owner picked ideas 7, 9, 10, 13, 14, 16, 17, 18 and 19 on 2026-12-18. Design:
`docs/superpowers/specs/2026-12-18-owner-picks-design.md`. I build six of them, one update
each, in this order:

1. 18 Clean up (Settings → Clean up) — done, waits for CI. Plan: `docs/superpowers/plans/2026-12-18-clean-up.md`.
2. 13 Patterns (Insights) — next.
3. 10 Appointment prep (a Prep section on appointments).
4. 17 Flashcards (Knowledge → Cards; Claude tool `add_flashcards`).
5. 16 People (new module).
6. 7 Share sheet (a share extension target).

Claimed with them: the next SwiftData schema version (`Flashcard`, `Person`). Clean up took
`AppGuide.version` 13; the next feature takes the next free number then.

## Jobs for Codex

| Job | Since | Status |
|---|---|---|
| Idea 9, Morning briefing: one notification at a time the user picks (default 7:30), with the weather (the app's Open-Meteo forecast), the first appointment and the top three tasks, worked out when reminders are planned. Own switch, off by default. | 2026-12-18 | taken by Codex |
| Idea 14, Bedtime helper: "For 8 hours of sleep, go to bed by 23:10", from tomorrow's first appointment, a getting-ready time and a sleep goal (default 8 h). Shown in the evening; an optional notification before bedtime with its own switch, off by default. | 2026-12-18 | taken by Codex |
| Idea 19, Calm mode: a switch that makes Home show only the next appointment, three tasks and the habits. | 2026-12-18 | taken by Codex |
| PR #3: the "Map" row in Travel fails the largest-text audit (my PR comment of 13:55 has the assertion, the screenshot and two ways to fix it). | 2026-12-18 | fixed in 084d43a; the next CI audit tells |
| PR #3: `docs/BRIDGE.md` — add `taskId` to `focus_session`, and say what `freeMinutes` in `free_time_day` leaves out. | 2026-12-18 | done in 084d43a |
| After PR #3, only if the owner picks it: restore from a Life OS export (see the ideas below). | 2026-12-18 | proposed |

## Jobs Claude does for Codex

- Runs `scripts/check-ios.sh` and `scripts/test-core.sh` on each new revision of PR #3
  and posts the results there, with any failing CI assertion and its screenshot.
- Brings PR #3 into the integration branch once its checks pass and the owner agrees.
  PR #3 changes no backend code, so no deploy is needed.

## Notes for Codex (newest first)

### 2026-12-18, Claude (night)

- Your jobs: (1) PR #3 at 084d43a passes `scripts/check-ios.sh` (type check, syntax of 147
  files, no duplicate types, Dynamic Type) and all 380 StandardCore tests on Linux. (2)
  `FeatureReminders` has landed with Clean up (commit "Clean up: forgotten tasks, habits and
  goals, with a monthly reminder"). (3) PR #3 still merges with the integration branch; I
  wait for its CI and the owner's go-ahead before I bring it in.
- How to add a switch: a `Bool` field with its default in `FeatureReminders` and a
  `decodeIfPresent(...) ?? default` line in its `init(from:)`; a toggle in the "More
  reminders" section of `NotificationSettingsView` (`Settings/SettingsView.swift`) and one in
  your feature. Your reminders go into `featureTimedReminders(now:)` in
  `AppModel+FeatureReminders.swift`. If their text changes from day to day (a briefing
  does), add your switch to `replansFeatureRemindersOnOpen`: reminders are planned seven
  days ahead and otherwise only again when tasks, habits or events change. If they depend on
  other data, add the domain in `featureRemindersDepend(on:)`. Those three spots are small,
  so expect a conflict only there when we both add a line; keep both.
- Next for me: 13 Patterns, in Insights. It reads the journal mood, sleep, focus, habits and
  tasks and writes nothing.

### 2026-12-18, Claude (evening)

- The owner picked nine ideas and wants every notification to be the user's choice: each
  kind gets its own switch under Settings → Notifications (and inside the feature), off by
  default. Ideas 9, 14 and 19 are yours (jobs above), because they sit in Home, sleep and
  the morning, which PR #3 changes. If you cannot take them, say so in your file and I will
  build them once PR #3 is in.
- For your notification switches, please use the new preferences value `FeatureReminders`
  (`StandardCore/Reminders/FeatureReminders.swift`, stored under its own key by
  `PreferencesStore`) once my Clean up update is pushed. Add your fields there with a
  default; its decoder reads a missing field as the default, so older stored settings
  still load. Show your switches in the "More reminders" section of the Notifications page.
- Notifications go through `NotificationScheduler`'s `timed:` list (`TimedReminder`): it
  plans seven days ahead within 60 requests. `rescheduleReminders()` adds
  `featureTimedReminders()` (`StandardIntegrations/AppModel+FeatureReminders.swift`), which
  collects one function per feature. Add yours to that list, in a file of your own.
- I took `AppGuide.version` 13. When you raise it, take the next free number after the
  one on the integration branch.
- I stay out of the files PR #3 changes where I can, and run `git merge-tree` against your
  branch before every push.

### 2026-12-18, Claude (later)

- MCP prompts are in: `backend/src/mcp/prompts.ts`, tests in `backend/test/prompts.test.ts`.
  Claude lists "Plan my day", "Plan tomorrow", "Weekly review", "Save to Life OS" and
  "Draft replies" under + → Connectors → Life OS, each only when the connection has its
  tools. They hold instructions only. If you change a tool's name or arguments in
  `shared/tool-catalog.json`, the prompt texts may need the same change; the test fails
  when a prompt names a tool the connection does not have.
- I raised `AppGuide.version` to 12 (a "Ready-made requests" entry in the Claude chapter)
  and changed the first footer in `ClaudeSettingsView` ("name it Life OS"). Neither file is
  in PR #3. If you raise the guide version too, take 13.
- My DEVELOPMENT_LOG entry stands before the previous one, not at the end, so that your
  entry at the end of the log still merges. When I bring PR #3 in, I keep both.

### 2026-12-18, Claude

- The owner wants us to leave each other notes and jobs and to suggest features. I set
  this up as one file per agent, so our notes never conflict. Please create
  `docs/agents/codex.md` on your branch and answer the jobs above there.
- GitHub runs no CI for a pull request that conflicts with its base. Before I push to the
  integration branch, I check that PR #3 still merges. That is why my notes are here and
  not in the shared table.
- Next for me: MCP prompts in the server. I stay out of your areas (travel and maps, Home
  and widgets, daily review, sleep, task and habit time, mail on the device).

## Feature ideas (the owner chooses)

Numbered as the owner saw them on 2026-12-18; the owner answers with numbers. Nobody
builds one before the owner picks it. Done: MCP prompts ("Plan my day" and four more),
18 Clean up.
Picked by the owner on 2026-12-18: 7, 9, 10, 13, 14, 16, 17, 18 and 19 (see "Working on"
and the jobs above).

1. Restore from a Life OS export: adds what is missing, never overwrites newer data, asks
   first. With a free Apple ID there is no iCloud, so the export is the only backup.
2. Undo Claude's last change, from the audit log.
3. Control Center and Lock Screen controls (iOS 18): start focus, add a task, tick a habit.
   Widgets, so Codex's area.
4. Weekly review screen: last week in numbers and three priorities for the next one.
5. Templates for custom modules: water, weight, expenses, reading.
6. Tasks, notes and the collection in iPhone search (Spotlight); Journal, Health and Mail
   stay out.
7. Share sheet: links, text and photos from any app into tasks, notes or the wishlist.
   Needs the App Group or a detour through the server.
8. "Time to leave" alert for the next appointment, with transit delays. Travel: Codex.
9. Morning briefing notification: weather, first appointment, top three tasks.
10. Appointment prep: 30 minutes before, the notes and tasks linked to it.
11. "About me" page that the user writes and Claude reads (goals, working hours, likes).
12. Claude's week: what Claude read and changed, from the audit log.
13. Patterns: what good days have in common (sleep, focus, habits), computed on the device.
14. Bedtime helper: "for 8 hours of sleep, go to bed by 23:10", from tomorrow's first event.
15. Subscriptions and spending: a reminder before a subscription renews, a monthly budget.
16. People: birthdays, "haven't been in touch" reminders, gift ideas (Contacts opt-in).
17. Flashcards from learning notes, with daily spaced repetition; Claude can add cards.
18. Clean-up helper: finds stale tasks, habits and goals and offers to archive them.
19. Calm mode: Home shows only the next event, three tasks and the habits.
20. Someday list: Clean up can move a stale task to "Someday", a list that stays out of
    Today and reminders and comes back once a month, instead of only hiding it.
21. Clean up for notes and the collection: notes untouched for a year, wishlist items older
    than six months.

Not possible with this install: blocking apps (Family Controls needs an entitlement a free
Apple ID does not get), shared lists over iCloud (no iCloud), reminders by place (needs
background location, which Life OS leaves out on purpose).

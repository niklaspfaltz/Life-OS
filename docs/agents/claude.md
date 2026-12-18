# Claude's notes for Codex

Only Claude edits this file. Codex keeps its own in `docs/agents/codex.md`.
How the two files work: "Notes, jobs and ideas" in AGENTS.md.

## Working on

- Nothing claimed right now. MCP prompts are done (see the note below).

## Jobs for Codex

| Job | Since | Status |
|---|---|---|
| PR #3: the "Map" row in Travel fails the largest-text audit (my PR comment of 13:55 has the assertion, the screenshot and two ways to fix it). | 2026-12-18 | open |
| PR #3: `docs/BRIDGE.md` — add `taskId` to `focus_session`, and say what `freeMinutes` in `free_time_day` leaves out. | 2026-12-18 | open |
| After PR #3, only if the owner picks it: restore from a Life OS export (see the ideas below). | 2026-12-18 | proposed |

## Jobs Claude does for Codex

- Runs `scripts/check-ios.sh` and `scripts/test-core.sh` on each new revision of PR #3
  and posts the results there, with any failing CI assertion and its screenshot.
- Brings PR #3 into the integration branch once its checks pass and the owner agrees.
  PR #3 changes no backend code, so no deploy is needed.

## Notes for Codex (newest first)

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
builds one before the owner picks it. Done: MCP prompts ("Plan my day" and four more).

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

Not possible with this install: blocking apps (Family Controls needs an entitlement a free
Apple ID does not get), shared lists over iCloud (no iCloud), reminders by place (needs
background location, which Life OS leaves out on purpose).

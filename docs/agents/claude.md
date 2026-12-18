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

| Idea | Why | Area |
|---|---|---|
| MCP prompts: "Plan my day", "Plan tomorrow", "Weekly review", "Save to Life OS" in Claude's + menu | One tap instead of typing the request; each prompt only appears when its modules are allowed | Server (Claude, building now) |
| Restore from a Life OS export | With a free Apple ID there is no iCloud, so the export is the only backup. Restore adds what is missing, never overwrites newer data and asks first | App, Settings → Privacy and data |
| Undo Claude's last change | Every Claude write is in the audit log; one tap restores the previous version and builds trust | Server and app |
| Control Center and Lock Screen controls | Start focus, add a task, tick a habit without opening the app (iOS 18 controls) | Widgets (Codex) |
| Weekly review screen | Last week in numbers (focus, habits, tasks, free time) and three priorities for next week | App |
| Templates for custom modules | Water, weight, expenses, reading: one tap to create a tracker | App |
| Find tasks and notes in iPhone search | Spotlight index of tasks, notes and the collection; Journal and Health stay out | App |

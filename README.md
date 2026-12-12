# Life OS

A personal life operating system for iPhone: planner, tasks, habits, journal,
health, goals, focus, collection, knowledge, insights and modules you define
yourself (a water or mood tracker, for example) in one native app.
Life OS has no AI of its own: you connect your own Claude (claude.ai, the Claude
apps or Claude Code) through the app's MCP server, and it only sees what you allow.

The code still uses the working name STANDARD (Xcode project, targets, packages
such as `StandardCore`, the data store); only the name people see is Life OS.

| Part | Where | Status |
|---|---|---|
| iOS app + widgets (SwiftUI, SwiftData + CloudKit, EventKit, HealthKit, WidgetKit, ActivityKit, App Intents) | [`ios/`](ios/README.md) | Written; built by CI on macOS, not yet run on a device |
| Domain logic (scheduling, recurrence, habits, focus, insights, Claude policy) | `ios/Packages/StandardCore` | Tested on Linux |
| Backend: encrypted bridge, remote MCP server with OAuth 2.1 | [`backend/`](backend/README.md) | Tested |

## Start here

* Build the app: [`ios/README.md`](ios/README.md)
* Run the backend and connect Claude: [`backend/README.md`](backend/README.md)
* How it fits together: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)
* Security and privacy model: [`docs/SECURITY.md`](docs/SECURITY.md)
* What is done and what is next: [`docs/PROJECT_PLAN.md`](docs/PROJECT_PLAN.md),
  [`docs/DEVELOPMENT_LOG.md`](docs/DEVELOPMENT_LOG.md)

## Privacy in one paragraph

Your data lives on your devices and in your private iCloud database. STANDARD
holds no Anthropic API key and runs no model; the Claude you connect reaches a module
only if you allow it (journal and health are off until you turn them on),
deletions always wait for your approval, Apple Calendar changes need your
confirmation, a module Claude proposes or changes exists only after you approve it
(and every change can be undone), and every Claude action is logged on the device
and on the server. You can revoke any connected Claude app, or all of them, at any time.

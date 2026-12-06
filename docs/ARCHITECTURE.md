# STANDARD — Architecture

> YOUR LIFE. ORGANIZED.

This document describes how STANDARD is structured, why, and where each
responsibility lives. It is the reference for every implementation decision.

## 1. System overview

```
┌──────────────────────────────── Apple devices (iPhone first) ───────────────────────────────┐
│                                                                                              │
│  STANDARD app (SwiftUI)                         Widget extension (WidgetKit + App Intents)   │
│  ├─ Feature modules (Home, Planner, Tasks, …)    ├─ Home/Lock Screen widgets                   │
│  ├─ StandardData (SwiftData + repositories)     ├─ Interactive intents (complete/check/start) │
│  ├─ StandardIntegrations (EventKit, HealthKit,  └─ Focus Live Activity (ActivityKit)          │
│  │   Notifications, Keychain, Backend client)          ▲                                     │
│  └─ StandardCore (pure Swift domain logic)             │ App Group: snapshot + intent queue  │
│            │                                           ▼                                     │
│            │  SwiftData ⇄ CloudKit private DB (iCloud sync between the user's devices)       │
└────────────┼─────────────────────────────────────────────────────────────────────────────────┘
             │ HTTPS (session token in Keychain)
             ▼
┌──────────────────────────── STANDARD backend (TypeScript / Node) ───────────────────────────┐
│  /v1/auth       Sign in with Apple → session tokens                                          │
│  /v1/assistant  In-app Claude: stateless tool loop, server-held conversation, Anthropic API  │
│  /v1/bridge     Authorised mirror upload, command queue, pending deletions, audit log        │
│  /mcp           Remote MCP server (Streamable HTTP) protected by OAuth 2.1 + PKCE            │
│  /authorize, /token, /register, /.well-known/*   OAuth authorization server                  │
│  SQLite (node:sqlite) — users, tokens, permissions, encrypted mirror, commands, audit        │
└──────────────────────────────────────────────────────────────────────────────────────────────┘
             │                                              ▲
             ▼                                              │ OAuth 2.1 + MCP
      Anthropic Messages API                  Claude Desktop / claude.ai custom connector
```

Key principle: **the device is the source of truth.** STANDARD works fully
offline and without the backend. The backend only exists for things that need a
server: keeping the Anthropic API key secret, and letting external Claude
clients reach STANDARD while the phone is in someone's pocket.

## 2. Repository layout

```
docs/                         Architecture, data model, design system, security, plan, log
shared/tool-catalog.json      Single source of truth for every Claude tool (name, module, access, schema)
ios/
  project.yml                 XcodeGen spec → STANDARD.xcodeproj (app + widget extension,
                              Info.plist keys and entitlements are generated from it)
  Config/                     Base.xcconfig (team, bundle prefix, App Group, CloudKit, backend URL)
  App/                        App target: entry point (composition root), notification delegate,
                              Siri/Shortcuts intents, assets, privacy manifest
  Widgets/                    Widget extension: 12 widgets, focus Live Activity + Dynamic Island
  Shared/                     Intents compiled into both targets (widget buttons, focus start/stop)
  Packages/StandardCore/      Pure Swift domain logic. No Apple-only frameworks. Builds and tests on Linux.
  Packages/StandardKit/       Apple-only modules:
     StandardDesign           Design system (tokens, typography, components)
     StandardShared           App Group files (widget snapshot, intent queue, focus state), deep links,
                              Live Activity attributes; used by the app and the widget extension
     StandardData             SwiftData models, repositories, container factory, preferences
     StandardIntegrations     AppModel (composition), EventKit, HealthKit, notifications, Keychain,
                              WidgetKit/ActivityKit adapters, backend client, assistant, bridge sync
     StandardFeatures         Feature UIs (one folder per module), settings, onboarding
backend/                      TypeScript backend (assistant proxy, bridge, MCP, OAuth)
scripts/                      Tooling (catalog sync, Linux Swift test runner, iOS type/syntax check)
.github/workflows/ci.yml      CI: StandardCore tests, backend tests, unsigned iOS build on macOS
```

### Why two Swift packages

`StandardCore` contains every rule that can be expressed without UI or Apple
frameworks: recurrence, scheduling and time-blocking, conflict detection,
habit streaks, task queries, insights maths, sleep analysis, focus timer state
machine, calendar layout, Claude permission policy and the tool catalog. It is
compiled and unit-tested on Linux (Docker `swift:latest`) in CI-like fashion,
which matters because the cloud development environment has no Xcode.

`StandardKit` depends on `StandardCore` and contains everything that needs
SwiftUI, SwiftData, EventKit, HealthKit, WidgetKit, ActivityKit or App Intents.

## 3. App layering

```
Feature views (SwiftUI)          ── read through repositories, write only through repositories
   │
AppModel (@Observable)           ── composition root: store, preferences, services, side effects
   │
Repositories (DataStore)         ── TaskRepository, HabitRepository, JournalRepository, … (concrete
   │                                @MainActor classes over one SwiftData ModelContext)
Providers (protocols)            ── CalendarProviding (EventKit), HealthProviding (HealthKit),
   │                                ReminderScheduling, WidgetReloading, FocusActivityPresenting,
   │                                SecretStore (Keychain), KeyValueMirror (iCloud key-value)
StandardCore                     ── pure domain logic used by all layers above
```

* **Dependency injection.** `AppLaunch.make()` (in `App/Sources`) builds the
  `AppModel` once with the Apple adapters and injects it with
  `.environment(model)`; App Intents get it through `AppDependencyManager`.
  The protocols have stand-ins (`Providers.swift`) for previews and tests.
* **Repositories are concrete classes.** They are the only write path and
  hide SwiftData from features; Apple frameworks are behind the provider
  protocols, which is where the seams are needed.
* **Views re-render on a data revision.** Every committed change increments
  `ChangeCoordinator.revision`; views read it and then query repositories,
  so side effects (widget snapshot, reminders, Claude mirror, audit log) are
  applied in one place.

### 3.1 Change propagation

Every repository mutation ends with `ChangeCoordinator.commit(_ domains:)`,
which saves the `ModelContext`, increments `revision` and notifies
`AppModel.dataDidChange`, which:

1. rebuilds the widget snapshot (debounced) and reloads widget timelines,
2. reschedules local notifications when tasks, habits or events changed,
3. marks the Claude mirror dirty (uploaded a few seconds later if, and only
   if, the module is authorised and this device handles Claude's requests).

## 4. Navigation

`RootView` uses a `TabView` with five tabs: **Home, Planner, Tasks, Journal,
More**. More is a `NavigationStack` list of: Health, Habits, Collector,
Knowledge, Goals, Focus, Insights, Assistant, Settings (plus Claude requests
when something waits for approval).

Customisation: the user can choose which three modules occupy the tab slots
between Home and More (`TabConfiguration` in `StandardCore`, Settings → Tab
bar). Every other module is reachable through More.

Deep links (`standard://tasks/new`, `standard://focus/start?minutes=25`,
`standard://journal/new`, `standard://claude/requests`, …) are parsed by
`DeepLink` (StandardShared) and routed by `RootView`; widgets, notifications
and App Intents use them.

## 5. Data and synchronisation

See `DATA_MODEL.md` for the entity list.

### 5.1 Local persistence

SwiftData with a single schema (`StandardSchemaV1`) and a versioned migration
plan. The store lives in the App Group container so the widget extension can
locate shared files.

### 5.2 iCloud

`ModelConfiguration(cloudKitDatabase: .private("iCloud.<prefix>.standard"))`.
The schema obeys CloudKit's rules:

* no `@Attribute(.unique)`,
* every attribute optional or defaulted,
* every relationship optional, no `.deny` delete rules,
* enums persisted as raw strings / ints,
* images as `@Attribute(.externalStorage)` (become `CKAsset`s).

Conflicts: CloudKit mirroring uses last-writer-wins per record. To avoid lost
work we keep entities granular (subtasks, milestones and habit completions are
separate records) so concurrent edits on different devices rarely touch the
same record. Habit completions are de-duplicated by `(habitID, day)` in the
repository (`HabitRepository.normalizeCompletions`) because CloudKit cannot
enforce uniqueness.

Sync status is surfaced from `NSPersistentCloudKitContainer` event
notifications (`CloudSyncMonitor`) in Settings → iCloud.

Fallback: if the user is not signed into iCloud, the container is created with
`cloudKitDatabase: .none` and everything stays local; Settings explains this.

### 5.3 Data that is deliberately *not* stored in SwiftData

| Data | Where | Why |
|---|---|---|
| Apple Calendar events | Read live from EventKit | Never duplicate external calendar data |
| Apple Health samples | Read live from HealthKit | HealthKit is the store; only today's aggregates are cached in the App Group snapshot for widgets, never synced to iCloud |
| Preferences (appearance, dashboard layout, tab layout) | `PreferencesStore` (App Group `UserDefaults`, mirrored to `NSUbiquitousKeyValueStore`) | Small, synced key-value data |
| Claude permissions | `PreferencesStore` + backend | Security-relevant; synced to the backend so it can enforce them |
| Backend session token | Keychain (this device only, not synced) | Secret; the widget extension never needs it |

### 5.4 Widgets and the App Group

* The app writes `WidgetSnapshot` (JSON, `StandardCore`) to the App Group after
  each relevant change. Widgets render only from the snapshot → fast, no
  CloudKit in the extension, no HealthKit in the extension.
* Interactive widget buttons run App Intents in the extension. They append a
  `WidgetIntentAction` to the App Group action queue and optimistically update
  the snapshot. The app drains the queue into SwiftData on launch and whenever
  it becomes active (`IntentActionProcessor`), which then syncs via CloudKit.
  This avoids two processes mirroring the same CloudKit store.
* When an intent runs in the app's process (focus start/stop are
  `LiveActivityIntent`s, so they always do), `WidgetActionSink.drainNow`
  applies the queue immediately, which also starts or ends the Live Activity.
  A task completed or habit checked in a widget reaches the database (and
  its reminders are cancelled) the next time the app becomes active.

## 6. Claude integration

There are two integrations that share one tool catalog
(`shared/tool-catalog.json`) and one permission model.

### 6.1 Permission model (enforced in three places)

```
ClaudePermissions (per module): enabled? → read / create / update allowed.
delete → never executed; always becomes a PendingDeletion awaiting approval in the app.
health → requires explicit authorisation in addition to the module toggle.
journal → independent toggle, off by default.
```

Enforcement points:

1. **App** (`ToolAuthorizer` in `StandardCore`) before executing any in-app tool.
2. **Backend assistant** only offers Claude the tools whose module is enabled.
3. **Backend MCP** registers only tools allowed by *both* the OAuth scopes the
   user granted and the current in-app permissions; it re-checks on every call
   because permissions can be revoked at any time.

### 6.2 In-app assistant (Claude inside STANDARD)

```
App ──POST /v1/assistant/conversations/:id/turns { user text | tool results }──▶ Backend
Backend: append to server-held conversation → Anthropic Messages API (manual tool loop)
Backend ◀── assistant content (may contain tool_use)
App ◀── { text, toolCalls[] }
App executes read tools locally (it has EventKit/HealthKit/SwiftData),
shows create/update calls as a proposal the user approves, turns delete into a
PendingDeletion, logs every call to AIActionLog, then sends tool results back.
```

* Manual tool loop (not the SDK tool runner) because write actions need human
  approval on the device.
* The conversation is stored server-side and assistant content is appended
  verbatim (thinking blocks included) — the client never edits history.
* Model `claude-opus-5-5`, adaptive thinking, explicit effort, server-side
  refusal fallback enabled. See `backend/src/assistant/`.
* Data leaves the device only as tool results for modules the user enabled.

### 6.3 External Claude via remote MCP

CloudKit private data is not readable by our server, so external access works
through a **controlled bridge**, not a second independent database:

* **Authorised mirror.** For modules the user enabled for external Claude
  access, the app uploads compact records (`BridgeRecord`) to the backend,
  encrypted at rest (AES-256-GCM). Disabling a module purges its mirror
  immediately. Health and journal are never uploaded unless explicitly enabled.
* **Command queue.** MCP write tools do not mutate the device data directly.
  They validate input, update the mirror optimistically (so Claude sees a
  consistent state) and enqueue a `BridgeCommand`. The app pulls commands,
  re-validates them with the same `ToolAuthorizer`, applies them through the
  repositories, logs them in `AIActionLog` and acknowledges them.
* **Deletes** become `PendingDeletion` commands that the user must approve
  inside STANDARD; nothing is deleted on the server's say-so.
* **Calendar writes to external (Apple) calendars** always arrive as proposals
  that the user confirms in the app.
* **One device answers.** Uploading the mirror and applying commands runs only
  on the device where "This device answers Claude" is on (Settings → Claude →
  Claude apps; set when the user turns external access on). The result reaches
  the user's other devices through iCloud. Two devices answering at once could
  apply the same command twice, so the switch is per device and not synced.
* **Background push.** When a Claude app queues a command, the backend sends a
  background push (no alert, no content) to the answering device, at most one
  per burst of commands. The app wakes, syncs and, for changes that need
  approval, posts its own local notification. Only the answering device
  registers its APNs token; turning the role or external access off removes it.
  Without APNs settings on the server, or when iOS defers the push (Low Power
  Mode, app force-quit), commands are picked up when STANDARD next becomes
  active.

Wire contract, payload shapes per kind and ack semantics: [`BRIDGE.md`](BRIDGE.md).
Reads are answered from the mirror: health questions from app-computed
`health_day` records, weekly/monthly summaries from `period_summary` records
(`InsightsCalculator` runs on the device), so the server never derives health
or insight numbers itself.

The MCP server uses the official TypeScript SDK with Streamable HTTP transport
(stateless, JSON responses; a fresh server per request lists only the tools the
connection may use right now).
Authentication is OAuth 2.1 with PKCE (S256), dynamic client registration and
protected-resource metadata. The user approves a client on a consent page by
entering a short-lived pairing code generated in STANDARD → Settings → Claude →
Claude apps.

## 7. Backend

TypeScript on Node ≥ 22.13, Express 5, `@modelcontextprotocol/sdk`,
`@anthropic-ai/sdk`, `zod`, `jose`, built-in `node:sqlite`. Single process,
single SQLite file on a persistent volume — intentionally small. All secrets
come from environment variables (`backend/.env.example`). See
`backend/README.md` for configuration and deployment (`backend/Dockerfile`,
built from the repository root so `shared/tool-catalog.json` is included).

```
backend/src
├── index.ts, app.ts, config.ts, db.ts, store.ts
├── lib/        permissions, catalog, validator, authorizer (ports of StandardCore),
│               scopes, time (Intl-based, DST-safe), text, crypto, rateLimit
├── auth/       Sign in with Apple → device sessions; dev sign-in (non-production)
├── bridge/     mirror + command queue, /v1/bridge routes
├── mcp/        reads (17 read tools over the mirror), writes (queued), executor, server
├── oauth/      OAuth 2.1 provider for the SDK's auth router, consent page
└── assistant/  system prompt, conversation service (manual tool loop), routes
```

## 8. Testing strategy

| Layer | How |
|---|---|
| StandardCore | XCTest, runs on Linux in Docker (`scripts/test-core.sh`) and in Xcode |
| StandardKit (non-UI) | `scripts/check-ios.sh`: type-checks every StandardKit file that does not import an Apple-only framework against Linux shims of SwiftData/SwiftUI/Observation (Docker) |
| All Swift files | `scripts/check-ios.sh`: `swiftc -parse` syntax check of everything under `ios/` |
| App, widgets, UI | CI job `ios` (`.github/workflows/ci.yml`): XcodeGen + unsigned `xcodebuild` for the Simulator on macOS. No UI tests yet |
| Backend | Vitest: permissions, OAuth + PKCE flow, MCP tool authorisation, deletions, bridge, encryption, assistant loop with a fake Anthropic client |
| Catalog drift | Backend test asserts the Swift resource copy equals `shared/tool-catalog.json` |

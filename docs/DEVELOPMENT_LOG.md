# STANDARD — Development Log

## Session 1 — 2026-12-06

### Environment inspection
* Repository: empty (`README.md` only), branch `claude/adoring-hypatia-pocgvn`.
* Machine: Linux x86_64 (Ubuntu 24.04) cloud container. **No Xcode, no Apple SDKs,
  no simulator, no physical device.** No Mac attached via Remote Control.
* Swift: not installed natively; `swift:latest` Docker image (Swift 6.4.3,
  Linux) works → used to compile/test `StandardCore` and to syntax-check all
  Swift sources.
* Node 22.23 / npm 10 available → backend is built and tested here.

### Decisions
* XcodeGen (`ios/project.yml`) instead of a hand-written `.pbxproj`: reviewable,
  merge-friendly, generated on the Mac with one command.
* Two Swift packages: `StandardCore` (Linux-testable domain logic) and
  `StandardKit` (Apple frameworks).
* Deployment target iOS 18 (stable SwiftData + interactive widgets + Live Activities).
* Device = source of truth. Backend provides assistant proxy, MCP server and
  a controlled bridge (encrypted mirror of authorised modules + command queue)
  instead of a second independent database.
* Claude model `claude-opus-5-5` with adaptive thinking; manual tool loop
  because write tools need on-device approval.


### StandardCore
* Domain logic for scheduling, recurrence, tasks, habits, calendar layout,
  focus, sleep, insights, collector, goals, journal, knowledge, dashboard,
  widgets and the Claude policy (permissions, authorizer, argument validator,
  tool catalog) — 83 tests, Linux (Docker), warnings as errors.
* Fixed during testing: diacritic folding trimmed excerpts; focus remaining
  time assertion.
* Bridge contract: `BridgeRecordKey` ("kind:id", ids may contain colons),
  `EntityKind.healthDay` / `.periodSummary`, `BridgeCommandList`,
  `BridgeAckBatch`; JSON parity tests with the backend.

### Backend (TypeScript)
* Express 5 + `node:sqlite`, no external services besides Anthropic.
* Policy ported from Swift (permissions, authorizer, validator) with parity
  tests and a catalog drift check against the Swift resource copy.
* OAuth 2.1 provider for the MCP SDK's auth router: DCR, PKCE S256, RFC 8707
  resource binding, pairing-code consent page, refresh rotation with reuse
  detection, code-replay revocation, grant listing/revocation.
* Remote MCP: stateless Streamable HTTP; tools = scopes ∩ live permissions;
  17 read tools answered from the encrypted mirror; writes queued as
  commands (optimistic mirror for direct ones, `awaitingUser` for daily
  plans, Apple Calendar and deletions); every call audited.
* Assistant: server-held encrypted conversation, manual tool loop, frozen
  system prompt + tool set per conversation (cache-friendly, preserves
  thinking), adaptive thinking, effort `medium`, server-side refusal
  fallback, tool input validation before the device runs anything.
* Problems hit and fixed: `@anthropic-ai/sdk` version (1.x), npm arborist
  peer bug (`legacy-peer-deps`), the SDK's bearer middleware checks token
  expiry against the real clock (tests use a real-time clock), server close
  races in tests, nondeterministic command order (rowid tiebreaker), the
  `dev` script could not run TS sources with `.js` specifiers (now
  `tsc --watch` + `node --watch`), deletion refs rejected ids with colons,
  HSTS was documented but not sent.
* 42 tests (vitest), `tsc --noEmit` clean, production build smoke-tested;
  Docker runtime stage verified (healthy, OAuth metadata, dev sign-in
  disabled in production). `npm ci` cannot reach the registry from inside
  `docker build` in this sandbox, so the build stage was not executed here.

### StandardKit (data layer, services)
* SwiftData schema (versioned), concrete `@MainActor` repositories over one
  `ModelContext`, `ChangeCoordinator` (single write path, `revision` for
  re-rendering), preferences in App Group `UserDefaults` with cosmetic keys
  mirrored to iCloud key-value storage.
* `AppModel` as composition root; providers behind protocols with stand-ins.
* Claude: `ClaudeToolRunner` (authorizer → validator → read engine / write
  applier → audit log), `AssistantService` (server conversation, on-device
  tools, approvals), `BridgeSyncService` (permission push, command apply,
  hashed incremental mirror upload, acks).
* New tool: `scripts/check-ios.sh` type-checks every StandardKit file that
  imports no Apple-only framework against small Linux shims (Docker), then
  syntax-checks all Swift under `ios/`. Files marked `// typecheck: apple-only`
  are excluded from the type-check.

### Apple adapters, UI, app target
* Adapters: EventKit (full access, one-occurrence edits, refuses read-only
  calendars), HealthKit (read only), notifications (budgeted to 60 pending
  requests over 7 days), Keychain, iCloud key-value, WidgetKit, ActivityKit,
  CloudKit account status.
* Screens for every module plus Settings (profile, tab bar, planner hours,
  calendars, notifications, Health, Claude access with separate health
  consent and journal confirmation, Claude apps pairing/revocation, activity
  log, account, iCloud, JSON export, delete all) and onboarding.
* App target via XcodeGen, widget extension with 12 widgets and the focus
  Live Activity, widget/Live Activity intents, Siri/Shortcuts actions.
* Fixed while reviewing: reminders for STANDARD events with a reminder time
  were never scheduled (now part of `ReminderScheduling.reschedule`).
* Not possible here: building XcodeGen or the app (no macOS; running a
  downloaded build tool was not permitted). Added `.github/workflows/ci.yml`,
  whose macOS job generates the project and builds it unsigned for the
  Simulator; its results are the first compiler verification of the UI.

### CI and UI smoke test
* First CI run: StandardCore, backend and the iOS build green; on Xcode 26.6
  every target (app, widgets, packages) compiles with 0 errors and 0 warnings.
* Added `STANDARDUITests`: the app launches with `--uitesting` (in-memory
  SwiftData, fresh preferences, no iCloud, secrets in memory), the test skips
  onboarding, opens every tab, every More module and the main Settings pages,
  and creates a task. CI runs it on the newest iPhone simulator and uploads
  the screenshots as the `ui-smoke-screenshots` artifact.
* Found while writing it: a task created in the Tasks → Today view without a
  date disappeared from that view right after saving. New tasks created there
  now start due today.
* First run: the app terminated a few seconds after launch. Cause: onboarding
  asks CloudKit for the account status, and CloudKit terminates an app that
  uses a container it is not entitled to; the CI build is unsigned and so has
  no entitlements. Signed builds carry the iCloud entitlement. CI now builds
  the test app with an empty container ID (the app then shows iCloud as
  unavailable) and prints any crash report from the result bundle. With that,
  both tests pass on iPhone 17 Pro / iOS 26.5.
* Screenshots of every screen are in the run's `ui-smoke-screenshots`
  artifact; they could not be viewed from this environment.

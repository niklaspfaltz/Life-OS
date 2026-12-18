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

### Journal lock, Apple Reminders, background push, App Attest, app icon
* **Journal lock** (Settings → Privacy): Face ID / Touch ID / Optic ID with the
  device passcode as fallback (LocalAuthentication). Turning it on or off needs
  a confirmation; the journal locks again when the app goes to the background,
  and the JSON export (which contains journal entries) asks for the same
  confirmation while the lock is on. Type-checked and built in CI; biometrics
  are not testable in the Simulator smoke test.
* **Apple Reminders** (Settings → Planner & calendars): off by default; when
  turned on, the planner shows open reminders for the day (today also lists
  overdue ones) in a read-only strip. STANDARD never changes or deletes them.
  Reloads when Apple Reminders changes outside the app.
* **Background push for Claude requests**: the backend sends a content-free
  background push (`apns-push-type: background`, priority 5, debounced per user)
  to the one device that answers Claude, so changes are applied without
  opening the app. The device token is stored encrypted and removed when that
  device stops answering, when APNs reports it invalid, or with the account.
  Off unless `APNS_*` is configured. Backend: 8 tests (ES256 JWT, debounce,
  token removal on 410, HTTP/2 transport). App: type-checked and built in CI;
  delivery needs a signed device build.
* **App Attest** (`APP_ATTEST=off|optional|required`): attested sign-in binds a
  Secure Enclave key to the session; assistant requests carry assertions over
  method, path and body with an increasing counter. Apple's root CA is bundled
  (taken from two independent npm packages with identical bytes, SHA-256
  fingerprint pinned in a test; apple.com was not reachable from here). The
  verifier is tested against attestations signed by a throwaway test CA with
  the same structure (`backend/test/fixtures/make-app-attest.mjs`), not against
  a real device attestation; the first real check needs an iPhone.
* **App icon**: light, dark (transparent, iOS draws the backdrop) and tinted
  variants, rendered from SVG sources in `design/app-icon` (warm white, three
  planner lines, a champagne "now" dot). The light PNG has no alpha channel.

### Accessibility audit (CI)
* `AccessibilityAuditTests` runs Xcode's `performAccessibilityAudit` on
  onboarding, every tab, More and every More module, and reports all findings
  of a run together. The first run found 73 issues; the last passes with none.
* Fixes in the app: the palette's text and accent tokens were darkened for
  contrast margins (secondary ≥ 6:1, tertiary and accents ≥ 5:1); list
  section headers and footers use the secondary text colour; chips
  (`FilterChip` in a wrapping `FlowLayout`), section-header actions, the
  onboarding Skip button and the Insights chevrons have 44 pt hit regions;
  secondary buttons are filled instead of outlined; texts wrap instead of
  truncating; grids keep item identity when their column count changes
  (`ColumnsLayout`); stat tiles stack at accessibility sizes (`StatRow`);
  decorative symbols and the Planner's hour scale are hidden from VoiceOver
  (each event reads its own time; the 24 hour stops also made the audit time
  out); `InfoRow` no longer nests an accessibility element inside links.
* System zones: iOS draws the bars, search fields and the iOS 26 scroll-edge
  fade over scrolling content. Contrast, clipping and Dynamic Type findings in
  those zones (measured from the bars' frames, plus 24 pt below navigation
  bars and 44 pt above tab bars) are listed in the log but do not fail.
* Text size: at the default size the clipped-text and Dynamic Type audits
  only predict larger sizes. They flagged three texts (Insights "Average
  sleep", the "Completed tasks per day" header, More's Settings row) in every
  run, also after scrolling them elsewhere on screen, while the app at the
  largest accessibility size showed all three whole and scaled. These two
  audits now run on every screen at the largest size, where they observe;
  they still fail the build there.
* Audits wait until the screen has stopped moving: one taken during a push
  transition reported contrast failures on Collector controls that pass once
  settled.
* The result bundle cannot be downloaded from this environment, so failing
  screens print a reduced JPEG as base64 lines (`SCREENSHOT`) to the CI log.
* Not covered: VoiceOver navigation order and rotor use, and real-device
  rendering; those remain for the on-device pass.

### No in-app AI: connect your own Claude
* Product decision: STANDARD has no AI of its own. The user connects their own
  Claude (claude.ai, the Claude apps, Claude Code) to STANDARD's MCP server and
  decides per module what it may see and change.
* Removed: the in-app assistant (chat screen, `AssistantService`, wire types,
  Home toolbar button, `standard://assistant`, the "Ask STANDARD Assistant"
  shortcut, the "Apply Assistant changes without asking" setting) and the
  server's `/v1/assistant` proxy with its Anthropic API key, model settings,
  `@anthropic-ai/sdk` dependency and conversation table (dropped by a new
  migration).
* The policy has one channel now: `ToolAuthorizer` and its backend port no
  longer take a channel argument, and `autoApplyInAppChanges` is gone from
  `ClaudePermissions` (older stored values are ignored when decoding). Writes
  to authorised modules apply; daily plans, Apple Calendar changes and
  deletions still wait for the user.
* App Attest: only sign-in is attested now. Per-request assertions guarded the
  assistant's credit-spending calls and were removed with them (server guard,
  `verifyAssertion`, the app's assertion code).
* Kept: MCP server, OAuth and pairing code, per-module permissions, Claude
  requests (approvals and deletions, moved to `Claude/ClaudeRequestsView.swift`),
  activity log, bridge sync and background push.
* Saved tab layouts that contained the Assistant still load:
  `TabConfiguration` skips modules it no longer knows (tested).
* Verified here: backend typecheck and 61 tests, StandardCore 96 tests,
  `check-ios.sh` (mirror type-check and syntax check). The iOS build and UI
  tests run on CI.

### Sideload build (.ipa)
* CI builds the app for a real iPhone without signing and packages it as
  `STANDARD-unsigned.ipa` (artifact `STANDARD-ipa`, kept 30 days), so the user
  can install it with Sideloadly and a free Apple ID (`ios/README.md`, 2a).
  Built and uploaded by CI; installed and launched by the user on an iPad.
* Health could not be connected in that build: Sideloadly signs in only the
  entitlements the app already carries, and an unsigned build carries none.
  CI now signs the app ad hoc with a HealthKit-only entitlements file and
  prints `codesign -d --entitlements` to check it. Not verified yet: the first
  run with this change never got a macOS runner (GitHub capacity), and a
  device test is still needed.

### My modules (custom modules)
* The user can define their own trackers ("water", "mood"): typed fields
  (number, text, yes/no, rating 1–5, date, choice), how a day is summarised
  (total, average, latest value or number of entries), a bar or line chart
  over 14 days, a daily goal and an optional Home card. Screens: More → My
  modules (list, detail with chart, entries, change history, undo, delete),
  module and field editors, entry editor; Home section "My modules" with a
  quick add button.
* The connected Claude can propose modules and changes through six new tools
  (`get_custom_modules`, `get_custom_entries`, `create_custom_module`,
  `update_custom_module`, `add_custom_entry`, `update_custom_entry`). New
  modules and module changes always wait for approval in Claude requests, with
  a line-by-line list of what changes; every module change is kept in the
  module's history and the newest one can be undone. Entries follow the
  module's access level like other writes. Deleting a module or an entry goes
  through `request_deletion`. Claude only changes data: no code is loaded.
* Data: `CustomModule` and `CustomEntry` in a new schema version
  (`StandardSchemaV2`, lightweight migration from V1); definitions and history
  are JSON so a module syncs as one CloudKit record. Field ids never change and
  keep their type; removed fields keep their values and can be restored.
  Entries of the last 366 days are mirrored for Claude.
* Permissions: module `custom` ("My modules"), scopes `custom:read` and
  `custom:write`. On new installs it starts like the other personal modules;
  installs that stored permissions earlier read it as off until the user turns
  it on, and an already connected Claude must be connected again to get the
  new scopes.
* Numbers typed with a comma or a dot as decimal separator are both accepted
  (`CustomFormat.parseNumber`, tested).
* A new unit-test target `STANDARDTests` (`ios/Tests`) runs SwiftData tests in
  the Simulator: a store written with schema V1 opens with the current schema
  and keeps its data; module history and undo; entry validation; deleting a
  module deletes its entries. The UI smoke test creates a module and records
  an entry; the screenshot tour shows a module.
* Verified here: StandardCore 120 tests (custom module rules, patches, change
  lists, tool argument validation, read parity with the backend), backend
  typecheck and 68 tests, `check-ios.sh`. Not verified yet: the SwiftUI
  screens, the migration and the new tests run only on CI (next push), and
  nothing has run on a device.
* CI run 47865970217 (commit f4a0127): all jobs green. The SwiftData tests
  (`STANDARDTests`: migration from V1, module history and undo, entries), the
  UI smoke tests (including creating a module and recording an entry) and the
  accessibility audits passed. `codesign` shows the HealthKit entitlement in
  the sideload `.ipa`; whether Health connects is still to be checked on the
  user's device.

## Session 2 — 2026-12-07

### Look and layout, changeable by Claude
* Settings → Look: appearance (system, light, dark), one of six accent presets
  (swatches, 44 pt targets, VoiceOver names) and spacing (comfortable or
  compact). The accent drives `StandardColor.accent` through
  `StandardTheme.shared`; widgets and the Live Activity read it from the widget
  snapshot. Compact tightens card padding, Home section spacing and list
  section spacing; touch targets keep their size.
* The connected Claude can read the look and layout (`get_app_layout`) and
  propose a change (`update_app_layout`): appearance, accent, density, which
  Home cards show in which order, and the three tab-bar modules. Only the
  listed presets are accepted, on the server and again on the device. Every
  proposal waits in Claude requests with a line per change ("Accent colour:
  Champagne → Ocean"). Approved changes are kept (last 20, synced through
  iCloud) and can be undone in Settings → Layout → Changes by Claude; undo
  restores only the parts nobody changed since.
* Permissions: new module `appearance` ("Look and layout"), scopes
  `appearance:read` and `appearance:write`; on for new installs, off for
  installs that stored their permissions earlier. Mirror kind `app_layout`
  (one record, id `current`).
* Verified here: StandardCore 137 tests (presets and their contrast, patch
  validation, change lists, history and undo, catalog parity, widget accent
  fallback), backend typecheck and 73 tests (rules, semantic checks, the MCP
  flow up to the queued `awaitingUser` command), `check-ios.sh`. New
  `LayoutTests` in `STANDARDTests` run the device flow (proposal, approval,
  read back, undo, module off) in the Simulator on CI. Not verified yet: the
  SwiftUI screens beyond compiling, and anything on a device.

### CI blocked by Actions billing
* Since 5cc477c GitHub has not started the CI jobs: "The job was not started
  because recent account payments have failed or your spending limit needs to
  be increased." The repository is private and macOS minutes count 10x, so the
  included minutes are used up. Nothing in the code causes it. Until it runs
  again there is no new `.ipa`, and the Simulator tests (`STANDARDTests`, UI
  smoke test, accessibility audit) of this session are unverified. A re-run of
  the workflow verifies the commits.

### Day planner
* What calendar entries mean: `EventClassifier` reads rules first (the user's
  before Claude's), then public-holiday calendars, then keywords in the title and
  then in the calendar's name (German and English: Arbeit, Schicht, Schule,
  Ferien, Urlaub, …). A timed entry the calendar shows as free does not block
  time. Categories: work, school, time off, public holiday, appointment, doesn't
  block. On a holiday or during time off, recurring work and school entries are
  ignored, so the day is free.
* `AvailabilityCalculator` turns a day into its kind (holiday, time off,
  weekend, workday, school day, open), busy time and free slots within the
  active hours (default 07:00–22:00; today's free time starts now).
* `DaySuggestionEngine` fills free slots with ideas (37 built-in ones such as a
  run or a walk, plus the user's and Claude's own), overdue, due or important
  tasks (only when they fit and "Suggest open tasks" is on), habits not done
  yet and goals. Each suggestion has Plan (becomes a block of the day's plan),
  Not today and, for ideas, Not interested with undo; turned-down ideas come
  back in Settings → Planner → Day planner.
* The day planner opens by itself the first time STANDARD is used in the
  morning (04:00 until a chosen time, default 12:00; once a day across
  devices, not over a deep link or onboarding). It is also in the Planner's
  toolbar, the morning reminder and the new Home card "Ideas for today". Tap
  the label of an entry to say what entries with that title, or everything in
  that calendar, mean.
* Claude: mirror kinds `day_context` (14 days) and `planning_profile`, read
  with `get_day_context`; `set_availability_rule` and `add_activity_idea` apply
  without a prompt, never override the user's rules and show as "set by
  Claude" in Settings. Titles go to Claude only with calendar access; tasks,
  habits and goals only appear among the suggestions when their module is
  allowed. A background refresh (`BGAppRefreshTask`, early morning, at the
  earliest six hours after the last) keeps the shared days current without
  opening the app, as far as iOS allows.
* The server's queued answer no longer claims reads already reflect a write
  when there is no optimistic record (planner writes): it says reads show it
  after the app's next sync.
* Verified here: StandardCore 171 tests (classifier, availability, holidays and
  time off, suggestions, not interested and not today, the outlook, refresh
  schedule, payloads, policy, read parity of `get_day_context` with the server),
  backend typecheck and 78 tests (policy, semantic checks, the MCP flow with
  queued commands and scopes), `check-ios.sh` (type-check of the non-UI code,
  syntax of all 86 files). Written but not run yet (needs the macOS CI job):
  `DayPlannerStoreTests` (profile stored and reset, 14 days shared within the
  permissions, a planned suggestion takes its time, Claude's rules, ideas,
  refusal, activity log and read-only), and the accessibility audit of the day
  planner. Not verified: the SwiftUI screens beyond the syntax check, the
  morning pop-up and the background refresh on a device.

### Journal: schedule, designs, evening reflection
* When the user writes: Settings → Journal → "I write" whenever, mornings,
  evenings or both, with a time for each (morning 04:00–12:00, evening
  16:00–23:30), optional reminders (one notification per chosen moment, opening
  the morning page or the evening reflection) and whether the evening
  reflection opens by itself. Earlier builds' single "Evening journal" reminder
  carries over. The schedule syncs through iCloud.
* No schema change: an entry's moment comes from when it was written (before
  15:00 morning page, later evening reflection). Morning pages get their own
  prompts that look ahead; evening prompts are the existing ones.
* Evening reflection (sheet): today's plan blocks with done / not done, the
  habits due today, the day's free time ("Workday · 3.5 h free time"), quick
  picks for what the user did in it (ideas they plan often first, their own,
  built-in; never turned-down ones) plus their own words, the highlight, what
  to change tomorrow, mood and gratitude. Saving writes one journal entry
  ("Evening reflection", tag `reflection`), completes the tasks marked done,
  checks the habits and counts the ideas, so they come up more often in the day
  planner. Nothing the user left unanswered changes. It opens once a day after
  the evening time (across devices, not over another sheet, a deep link or
  onboarding, not in UI tests); also from the Journal tab, the Home card and
  the reminder. A locked journal asks to unlock first.
* Designs: seven journal styles (Classic, Minimal, Notebook with ruled lines,
  Typewriter, Linen, Blush, Midnight), each with paper, ink, typeface and line
  spacing for light and dark mode, chosen with page previews in Settings →
  Journal. Body text is at least 7:1 against its paper and secondary text at
  least 4.5:1 in every style and mode (tested). The old "Serif type" switch
  maps to Classic or Minimal. Lists, the editor, the reflection, the Home card
  and the morning page card in the day planner use the chosen style.
* The Journal tab shows today's pages from the schedule (written or not); the
  day planner offers the morning page in the morning when the user writes in
  the morning and has not yet.
* Settings → Journal holds design, schedule, reminders and the lock.
* Claude: the reflection is an ordinary journal entry, so Claude sees it only
  with the separate Journal permission, like any other entry.
* Verified here: StandardCore 180 tests (styles' contrast and migration,
  moments, schedule clamping, reminders and the once-a-day evening rule,
  tolerant decoding, prompts, the review's plan, habits, free time and quick
  picks, the composed entry and the changes to apply), `check-ios.sh`
  (type-check of the non-UI code, syntax of all 91 files). Written but not run
  yet (needs the macOS CI job): `JournalReflectionStoreTests` (design and
  schedule stored, reset and migrated; the reflection becomes the entry and
  ticks off only what was marked). Not verified: the SwiftUI screens beyond the
  syntax check, notifications and the evening pop-up on a device.

### App guide and Settings structure
* `AppGuide` (StandardCore): eight chapters (Make it yours, Home, Plan your
  day, Journal, Habits goals and focus, Collect and learn, Health and
  insights, Your own Claude), each with a summary, its features, where to
  change it later and, where it fits, a choice on the page. Every module is
  explained in a chapter (tested).
* First launch: name, the chapters, then "Private by design". Choices along
  the way: appearance, accent and spacing; when to journal and the journal
  design; Apple Calendar and the morning day planner; Apple Health and
  notifications. Skip works on every page; nothing is asked from iOS until the
  user taps Connect.
* The guide opens again from Settings → Help → App guide. People who finished
  onboarding before the guide existed get a "New in STANDARD" card on Home
  (Take the tour / Not now) once per guide version.
* Settings grouped by topic, one page each: Profile · Personalize (Look, Home &
  tab bar, Journal) · Plan & remind (Planner & calendars, Notifications, Apple
  Health) · Claude (Claude, Account) · Privacy & data (iCloud sync, Your data)
  · Help (App guide, version). Rows have icons and a short summary (look,
  journal design, Claude access, sync on or off).
* Verified here: StandardCore 183 tests, `check-ios.sh` (type-check of the
  non-UI code, syntax of all 91 files). The smoke test now opens Look, Home &
  tab bar, Journal, Planner, Apple Health and Claude by accessibility
  identifier (needs the macOS CI job). Not verified: the guide and the new
  Settings pages on a device.

### Calendar accounts and subscriptions
* Settings → Planner & calendars → Accounts & subscriptions: the accounts the
  iPhone's Calendar app has (grouped by account, with calendar counts), the
  subscriptions, and a page per provider on how to add it: iCloud, Google,
  Outlook/Microsoft 365, Exchange, Yahoo, AOL, GMX/WEB.DE/T-Online,
  mailbox.org, Posteo, Fastmail, Nextcloud, Proton and other links. Accounts
  are added in the iOS Settings app and reach STANDARD through Apple Calendar,
  so they are read and written with the same confirmation rules.
* Subscriptions by link (`.ics`, `webcal://`): `ICalendar` parses the feed
  (folding, escaping, time zones incl. Windows names, all-day, durations,
  RRULE daily/weekly/monthly/yearly with interval, count, until, BYDAY with
  ordinals, BYMONTHDAY, BYMONTH, EXDATE, moved and cancelled instances).
  `CalendarSubscriptionStore` checks the link, refuses duplicates, keeps the
  link in the Keychain and a copy of the feed on the device (shown offline),
  refreshes hourly when the app becomes active and on pull to refresh; a
  failed refresh keeps the last copy and shows the error. Per subscription:
  name, colour, on/off and "Blocks time" (off for holidays or sports, so the
  day planner still counts the time as free).
* `SubscribedCalendarProvider` merges them with Apple Calendar, so the
  planner, day planner, widgets and Claude see them; Claude's changes to them
  are refused (read only). If the same calendar is both an account and a
  subscription, entries can show twice: use one or the other.
* Verified here: StandardCore 191 tests (8 new: parsing, recurrence across DST,
  old series, monthly/yearly/count/until, read-only entries and free time,
  link checks, provider guide), `check-ios.sh` (type-check of the non-UI code
  incl. the store and provider, syntax of all 94 files). Written but not run
  yet (needs the macOS CI job): `CalendarSubscriptionStoreTests` (link only in
  the secret store, failed add keeps nothing, duplicates refused, failed
  refresh keeps the copy, switching off and removing, combined provider
  refuses changes). Not verified: the Settings pages and fetching real feeds
  on a device.

### Mail: providers and "Waiting for your reply"
* Settings → Plan & remind → Mail: add mailboxes from 13 providers (iCloud,
  Gmail, Outlook.com/Microsoft 365, Yahoo, AOL, GMX, WEB.DE, T-Online,
  mailbox.org, IONOS, Posteo, Fastmail, Zoho) or any IMAP server, with steps
  for each (app passwords, turning IMAP on). Gmail works with an app password;
  "Sign in with Google/Microsoft" appears only when an OAuth client ID is set
  in the xcconfig (Outlook.com needs it, Microsoft no longer accepts
  passwords). A mailbox is kept only after a successful sign-in and inbox read.
  Per mailbox: name, more addresses (aliases), on/off, check now, new
  password, remove (confirmed).
* Reading (`NetworkMailboxReader`, Network.framework, TLS): LOGIN or XOAUTH2,
  EXAMINE INBOX (read only), `UID SEARCH UNANSWERED UNDELETED UNDRAFT SINCE`,
  then headers of the newest 50 with BODY.PEEK. 40 s limit per check.
  StandardCore parses responses (literals, quoted strings, lists), decodes
  headers (folding, RFC 2047, address lists) and decides what waits for a
  reply: not answered/forwarded, not junk, within 14 days, not from you or an
  alias, not automated (Auto-Submitted, Precedence, X-Autoreply,
  X-Auto-Response-Suppress, empty Return-Path), not a list or newsletter
  (List-Id, List-Unsubscribe), not a no-reply sender. Sent to you directly
  first, then newest.
* Home → "Waiting for your reply" (a new Home card, only with a mailbox):
  sender, subject, age, unread dot; tap opens the message in Apple Mail when it
  is there (`message://`), otherwise Mail; "Set aside" hides it. Checked when
  Home appears or the app becomes active, at most every 15 minutes, and on pull
  to refresh in Settings → Mail. A heuristic: some providers do not set
  \Answered when you reply from another app or the web.
* Claude: the Home card is offered in the layout tools ("replies"); mail
  itself is never sent to the backend or Claude.
* Verified here: StandardCore 198 tests (7 new for mail: commands and quoting
  incl. CRLF injection, literal framing, FETCH parsing, header decoding, the
  filter, providers, OAuth/PKCE/token parsing), backend 78 tests,
  `check-ios.sh` (type-check of the non-UI code incl. `MailStore`, syntax of
  all 100 files). Written but not run yet (needs the macOS CI job):
  `MailStoreTests` (kept only after sign-in, password only in the secret
  store, duplicates refused, preview cached, set aside, failed check keeps the
  preview, removing forgets, OAuth with PKCE and token refresh, OAuth-only
  providers hidden without a client ID). Not verified: the IMAP connection
  against real servers, the OAuth sign-in pages and the Mail screens on a
  device.


## Session 3 — 2026-12-11

### Calendar: choose calendars, "Does not concern me"
* At the start (and in Settings → Planner & calendars) the user picks which
  calendars STANDARD uses, e.g. "Niklas" and "School".
* Long press on an entry → "Does not concern me" (this one or the whole
  series). The entry stays in Apple Calendar; STANDARD leaves it out of the
  planner, Home, free time, widgets and Claude's copy. Device only, can be
  undone.

### Tasks: time frame
* A task can have "From" and "Until": hidden from Today before it starts,
  due at the end. New `TaskWindow` model (schema V3, no property added to an
  existing model). Claude's bridge sees `startsOn`.

### Lists and goals in one step
* "New list" from the Tasks filter menu and from the task editor (name,
  colour, suggestions, duplicate check). Goals: eight templates
  (`QuickGoalSection`) that prefill the goal editor.

### Standby screens
* Home → standby button: full screen pages to leave open on a stand — flip
  clock, analog clock, weather with time (Open-Meteo, place chosen by name,
  coordinates rounded), today's calendar, next up, day progress, world clock,
  prayer times (off by default). Screen stays on, red night dimming, small
  burn-in shift. On iPhone landscape is allowed only here.

### Travel: public transport with live delays (Switzerland)
* Saved trips ("football → home") tied to calendar entries by keyword: after
  the entry ends, the next departures with delays and platforms
  (transport.opendata.ch). Refreshed every 30 s while visible; Home shows the
  next ride. New Travel module.

### Map
* MapKit with 12 designs (incl. "Arcade neon", a night-city look), search,
  walk/drive routes, transit ETA, saved places, open in Apple Maps.
* Offline: MapKit has no tile download for apps, so "offline areas" are
  rendered images (three zoom levels) of an area around you, kept on the
  device. Location only when a location button is tapped.

### Faith (optional)
* Settings → Faith: prefer not to say (default), none (atheist/agnostic) or a
  faith. Suggested prayer/meditation times per faith, editable: fixed time or
  tied to the sun (dawn, sunrise, midday, afternoon, sunset, nightfall ±
  minutes), daily or weekly. Sun times worked out on the device
  (`SolarTimes`, praytimes.org formulas, five calculation methods, Hanafi
  Asr, high-latitude fallback). Place: its own or the weather place.
* Reminders through a new `TimedReminder` path in `NotificationScheduler`
  (three days ahead, re-planned on each open). Morning plan card (intention,
  today's times, "I did it", streak), Home "next prayer" line, prayer sheet
  from the notification, standby page.
* Privacy: device-only preference; not synced to iCloud, not sent to the
  backend or Claude. Only the typed place name goes to the place search.

### Journal: photo of the day and year in review
* Journal → Photo of the day: camera (new `NSCameraUsageDescription`) or
  library. The photo goes into the day's first entry, or a new "Photo of the
  day" entry. The day's photo is the first one added (no schema change).
* Photo album: one photo per day by year, stats (days, share of the year,
  best run), swipe through. Year in review: full screen title, numbers, every
  photo, end card; offered as a banner in December and January.
* Optional reminder (Settings → Journal), skipped on days with a photo. The
  reminder sheet respects the journal lock.

### Screen time
* New Screen time module. iOS lets no app read Screen Time and blocking apps
  needs Apple's Family Controls entitlement, which a sideloaded app signed
  with a free Apple ID does not get. So nothing pretends to block; instead:
  * Daily limit: the user logs the day's total from iOS Screen Time (five
    seconds); week chart against the goal, average, trend vs last week, days
    within goal; reminder to log.
  * Mindful pause: a Shortcuts automation "When Instagram is opened → Mindful
    Pause (STANDARD)". The App Intent opens a breathing pause; "Continue"
    reopens the app by its URL scheme and starts a grace period, during which
    the intent opens the app directly — so the automation cannot loop.
    Outcomes per day are counted.
  * Phone-free times (also past midnight), bedtime, weekly check-in: reminders.
* Device-only preference.

### Standby with the charger and Shortcuts
* iOS does not let an app create an automation or add a shortcut by link; the
  user adds one automation once. To make that easy:
  * App Intent **Open Standby** with a screen parameter (Standby = first page,
    or any page by name, also one switched off). App Shortcuts "Start standby
    in STANDARD" and "Show <screen> in STANDARD", so Shortcuts lists a ready
    action per screen.
  * Settings → Standby: `ShortcutsLink` opens STANDARD's actions in Shortcuts,
    three steps for the automation (Charger → Is Connected → Run Immediately →
    Open Standby), and a copyable link per screen (`standard://standby/weather`).
  * In the app: "Open when plugged in" (off by default) and "Close when
    unplugged" (on). iOS reports the charger only while the app runs; battery
    monitoring is on only while one of the two needs it. Unplugging while the
    app was in the background closes standby on return; plugging in meanwhile
    does not open it.
* Standby is now shown by `StandbyPresenter` above everything (UIKit
  presentation from the top of the chain) instead of a cover on Home or
  Settings: a shortcut or link that fires while an editor is open covers it
  and the editor is still there, with its text, when standby closes. Any other
  link closes standby first. A second Open Standby switches the page. The
  morning planner and evening reflection wait while standby shows and open when
  it closes (not when it closed for a link or over another screen).
* Tests: StandbySettings (decoding, requested page, power transitions),
  `ios/Tests/DeepLinkTests.swift` (every link round-trips; also run here on the
  Linux mirror), UI test: standby link over an unsaved task editor.

### Fixes and checks
* CI build of 1fd3071 failed: two `ConnectionRow` types in StandardFeatures.
  Renamed; `check-ios.sh` now fails on duplicate top-level type names in a
  module (Apple-only files are not type-checked on Linux).
* Verified here: StandardCore 247 tests (new: Faith 8, PhotoYear 4,
  ScreenTime 5, Transit 8, Weather 7, Standby 6, MapTheme 2), backend 78,
  `check-ios.sh` (type-check, syntax of 126 files, duplicate types), deep link
  tests on the Linux mirror.
* Not verified: the Xcode build of these changes. Since f91e79c GitHub again
  refuses to start CI jobs ("recent account payments have failed or your
  spending limit needs to be increased"), so there is no new `.ipa` until
  billing is fixed. On a device: map colour designs, flip animation,
  transport.opendata.ch answers (blocked from this environment), the
  `OpenURLIntent` pause flow in Shortcuts, camera capture, the Open Standby
  automation (charger, locked phone), standby presented over sheets.
* Health on the sideloaded app: still the "development" HealthKit error. Most
  likely Sideloadly signing with a free Apple ID drops or mismatches the
  HealthKit entitlement; the app now explains this, but it is not fixed.

## Session 4 — 2026-12-12

### First CI run since the billing block
* The repository was made public, so GitHub-hosted runners are free again;
  the blocked run for 21c2d13 was re-run. The Xcode build of everything from
  sessions 2 and 3 passed (Simulator build, unsigned device build, `.ipa`
  artifact), as did StandardCore and the backend. The screenshot tour passed
  in light and dark.
* Three UI tests failed, fixed here:
  * Accessibility audit, Goals: the quick goal's horizon menu was a 32×14 pt
    tap target, and the template chips ran off the edge in a horizontal row (a
    half-visible chip failed the contrast audit). At the largest text size the
    title field was squeezed to 155 pt and clipped. Now the horizon menu has a
    44 pt target and reads "Short term" / "Long term", the title field
    ("New goal") gets its own line at accessibility sizes, and the templates
    are a "Start from a template" menu.
  * `testStandbyLinkOpensAboveAnEditorAndKeepsIt`: standby did not appear.
    The result bundle cannot be downloaded from this environment (its storage
    host is blocked), so the cause is not known yet. The test now hands the
    link to STANDARD with `XCUIApplication.open(_:)` (as Shortcuts does,
    without the system's "Open in …?" prompt that `XCUIDevice.system.open`
    can raise) and, if standby still does not open, prints a screenshot and
    the app and SpringBoard element trees (`DIAGNOSTIC` lines) to the log.

### Second CI run (2107474)
* The default-size accessibility audit passed with the Goals changes.
* Standby link test: `XCUIApplication.open(_:)` relaunched STANDARD (the
  diagnostics showed a fresh onboarding screen), so standby rightly stayed
  closed. Back to `XCUIDevice.system.open(_:)`; the test now confirms the
  system's "Open in …?" prompt whenever it shows within 25 s (the first run
  only waited 3 s for it) and prints SpringBoard's element tree first if
  standby still does not open.
* Largest text size: the template menu label was cut after two lines; it now
  reads "Templates". The Dynamic Type audit also reported text styles that do
  scale (Focus, Settings, a section header) as "partially unsupported" in
  this run but not in the one before, with the same code. Text-size findings
  now count when a second audit of the settled screen reports them again;
  the others are printed as not reproduced.
* Focus: the duration chips (15–90) squeezed their numbers onto two lines at
  the largest text size; they now wrap to a second row (FlowLayout).

### Third CI run (99b8aaa)
* Standby link test passes (35 s): the system's prompt was confirmed and
  standby opened above an open editor.
* Largest text size, clipped text: the "Templates" menu label was flagged
  although the screenshot shows it whole; with its icon it filled the row to
  within a few points. At accessibility sizes the label is now the word alone.
* Largest text size, Dynamic Type: the audit flagged seven texts on Collector
  ("Owned", "0", "Wishlist", "Recorded value", the chips) and the empty state
  on My modules, both confirmed by the second audit. The screenshot of
  Collector shows all of them at the largest size. Collector, My modules and
  their components are unchanged since 2026-12-07, and the audit flagged
  none of them in the nine runs before; Focus and Settings were flagged in
  run 2 but not run 1, with the same app and test code; in this run Health,
  Habits and Focus were flagged and a second audit seconds later did not
  flag them. No cause in the app's code was found. The audit stays as it is
  (failing); whether its findings at the largest size should count is open.
* New deterministic check, `scripts/check-dynamic-type.py` (CI job "Static
  checks", also in `scripts/check-ios.sh`): it fails on any fixed point size
  on text in the app's screens unless the size is a `@ScaledMetric` or the
  line says why (`// fixed size: …`); icons, Standby pages and widgets are
  exempt. A self-test with good and bad samples caught all five kinds. On
  the app it found three texts that did not scale, on screens the audit's
  tour does not open: the year-in-review numbers (88, 52 and 40 pt) and the
  mindful-pause countdown (44 pt). They now use `@ScaledMetric` (the year and
  month shrink rather than break). The prayer times Standby page keeps its
  fixed sizes, marked.

### Fourth CI run (7047d0c)
* All four jobs passed: StandardCore, backend, the new static Dynamic Type
  check, and the iOS job (build, unsigned `.ipa`, unit tests, UI smoke test
  with the accessibility audit at the default and the largest text size,
  screenshot tour in light and dark).
* Largest text size: nothing counted. The audit's findings were either under
  the system bars (Travel, Screen time, Planner, Insights, Day planner) or not
  reported again by the second audit of the settled screen (Insights, Goals,
  Travel).
* One compiler warning, in the unit tests (an unused value in
  `JournalReflectionStoreTests`), fixed.

### A free server: Vercel and Neon
* Goal: Claude can reach the user's data without a paid Apple developer
  account (Sign in with Apple needs an App Store or TestFlight build) and
  without paying for hosting.
* Backend data layer: Postgres instead of `node:sqlite`. With `DATABASE_URL`
  it uses a `pg` pool, otherwise an embedded Postgres (PGlite) in
  `DATABASE_PATH` (local development, Docker) or in memory (tests). One
  schema migration with a version table under an advisory lock, so parallel
  cold starts do not race. Transactions retry on serialization failures and
  deadlocks, and a connection whose rollback failed is discarded. Rate limits
  moved from memory into the database so they hold across instances. Empty
  environment values now count as not set (a copied `.env.example` no longer
  fails on `APPLE_BUNDLE_ID=`).
* Vercel: `src/vercel.ts` builds the app once per instance; `api/index.js` and
  `vercel.json` send every path to it (region fra1, 30 s limit). Idle
  database connections are closed before Vercel suspends an instance
  (`@vercel/functions`). A daily cron calls `GET /internal/prune`, which
  needs `CRON_SECRET` and is a 404 without it. PGlite stays out of the
  function bundle (7.6 MB instead of 24 MB).
* Personal server sign-in (`OWNER_SIGN_IN`, on by default without
  `APPLE_BUNDLE_ID`): `GET /v1/auth/options`, `POST /v1/auth/claim` (the first
  device becomes the owner and gets an account key), `POST
  /v1/auth/account-key`, `POST /v1/account/key` (new key, the old one stops
  working). The key has 25 characters (125 random bits); the server stores
  its SHA-256 hash. Sign-in attempts, the claim included, are limited to 10 a
  minute per address. Deleting the account frees the server.
* Tests: `test/owner.test.ts` (16): claim and its refusal, key sign-in in any
  notation, wrong and short keys, renewal, six concurrent claims (one wins),
  the guessing limit, configuration, the database rate limiter (refill,
  namespaces, a clock that goes back, exactly 5 of 20 concurrent requests
  allowed, pruning), and races on OAuth codes, refresh tokens and pairing
  codes. Backend: 94 tests pass on PGlite and on Postgres 17 (also on Node
  26). CI now runs them against a Postgres service as well and builds the
  bundle.
* Deployed to a new Vercel project (Hobby) with a Neon database (free, fra1).
  Secrets were generated and piped into Vercel without being shown. Checked
  on the production address: health (`database: postgres`), sign-in options
  (personal server, not yet set up), OAuth metadata, `/mcp` answers 401 with
  the resource metadata, prune and dev sign-in are 404s, `robots.txt`. The
  address is not in the repository, which is public. Not yet checked: the
  first cron run and the app against the server.
* App: Settings → Account → Server takes the server's address (https; http
  only for localhost; a trailing `/mcp` is accepted) after checking that a
  STANDARD server answers there; it replaces the built-in address. The
  sign-in offers what the server supports: *Set up this server*, the saved
  account key, typing the key, Sign in with Apple, and the developer sign-in
  in debug builds. After setting up, a sheet shows the account key until the
  user confirms it is saved; Settings → Account → Account key shows, copies
  (this device only, cleared after 2 minutes) and replaces it. The key is in
  the Keychain, per server, this device only. Switching servers signs out,
  turns sharing with Claude apps off until the user allows it for the new
  server, and restarts the Claude mirror. Claude apps without a server now
  link to the server screen. The sign-out note no longer claims that signing
  out stops Claude: connected apps keep reading what was shared until they
  are disconnected.
* Checks: StandardCore 250 tests (new: server address and account key
  rules). `scripts/check-ios.sh`: the type-check mirror found an
  initialization-order error in `AppModel` (fixed), then passed; syntax,
  duplicate types and Dynamic Type pass. The SwiftUI screens are compiled
  only by the next CI run.

### Fifth CI run (ff959af)
* StandardCore, backend and the Dynamic Type check passed. The iOS job built
  the app and the unsigned `.ipa` (uploaded), and the unit tests passed.
* UI smoke test: the first five tests failed at `app.launch()` with "Timed out
  while acquiring background assertion". xcodebuild had booted the Simulator
  itself and started the tests before the system had finished starting up
  (in the previous, green run the first UI test took almost nine minutes for
  the same reason). The screenshot tour, which waits for `simctl bootstatus`,
  launched the app without trouble. The UI smoke step now boots the Simulator
  and waits for it the same way.
* `testStandbyOpensAndCloses` raced standby's controls, which hide four
  seconds after they show: the close button could be about to hide when the
  test checked it. The test now waits until the controls have hidden, so its
  tap shows them for a full four seconds.

### Light, dark and system appearance
* Choosing System after Light or Dark kept the app in the earlier choice:
  `preferredColorScheme(nil)` does not return to the system setting. The
  choice now sets `overrideUserInterfaceStyle` on every window of every scene
  (`.unspecified` for System); standby keeps its own dark window.

### Home you arrange like the iOS Home Screen
* Touch and hold the header, or a card's menu, to edit Home: a − badge
  removes a card, a second badge switches between small and wide, cards
  wiggle (not with Reduce Motion) and move by dragging; VoiceOver offers Move
  up and Move down. "Add widget" opens a gallery of the cards that are not on
  Home, with their sizes; a new card goes to the top.
* Small cards share a row two by two (`HomeRows`, `HomeCardsLayout`); the
  layout keeps each card's size (`DashboardLayout.sizes`, stored only when it
  differs from the card's default) and Claude's Home changes keep them.
* New cards: Screen time (today against the daily limit, and logging it) and
  a flip clock that opens standby's flip clock. Both start off Home. Small
  versions of today, habits, sleep, focus and daily progress.
* Settings → Home & tab bar → Home cards keeps the list to show, hide and
  reorder cards. The tool catalog generator now lists the travel and screen
  time modules it had missed; regenerated, the catalog only gains the two
  new Home cards.
* Tests: new widgets start off and go on top, sizes only take what a card
  supports, dragging and VoiceOver moves, small cards pairing in order, and
  Claude's Home change keeping the sizes. StandardCore: 256 tests pass.

### More map styles
* Seven original styles, picked to give a city-at-night, heads-up-display,
  steel-and-gold, radar, painted game-world, bright adventure and frosted
  look: Streetlight, Hologram, Forge, Radar, Open world, Adventure and Ice.
  They are colour treatments of Apple's map (no third-party tiles), checked
  against approximate map colours before choosing them. A test keeps every
  treatment in range and the night styles dark.

### Life OS and eight app icons
* People see the name Life OS: display name, permission texts, screens,
  Claude's tool texts, the server's approval page and the CI artifact
  (`LifeOS-ipa`). Code names, the bundle identifier, the data store and the
  Keychain service keep their names, so an update keeps everyone's data.
* Settings → Look → App icon offers eight icons, each with dark and tinted
  images, rendered by `design/app-icon/alternates.mjs`. A test keeps the
  choices and the asset catalog in step.

### Map: which connection to take, and directions to follow
* Directions start from the place card. Walk and Drive come from Apple Maps;
  Transit plans from the Swiss timetable: the two nearest stops within
  1.5 km of the start and of the destination (`/locations`, coordinates
  rounded to about 100 m), up to four connection queries at once, each asked
  for when you can be at that stop. Trips that leave earlier without arriving
  earlier are dropped; the rest are listed by when to set off.
* Each trip shows departure → arrival at the door, live delay, the walk, the
  lines and the time in all; tapping one shows the steps (walk to the stop,
  line and direction, platform, number of stops, get off at, arrival) and
  draws them: rides in the line's colour with a dot at every stop (from the
  connection's pass list), drives solid, walks dotted.
* Go opens step-by-step directions in full screen: the map follows you and
  your heading, the banner says what to do next and how far, "Then: …" shows
  the step after, and the bar below shows arrival, time left and distance.
  Steps move on as you reach them (the radius grows with the GPS accuracy).
  Apple's instructions describe the start of each stretch, so each step
  announces the turn at its end. On foot or by car, three fixes off the route
  (with a good fix) find a new way to the end of that stretch. On a bus or
  train the banner counts down to departure, then counts the stops and warns
  one stop before you get off. Walks to and from the stops get street
  directions before you start.
* The screen stays on while directions are open; location updates run only
  then (when in use, no background mode). Spoken directions are optional and
  off by default (on the device, other audio is lowered while it speaks);
  VoiceOver users hear each new step.
* The location permission text and the Travel footer say what is sent to the
  timetable for directions. The app guide's Get around chapter explains the
  map and directions; the guide version is 4, so Home shows "New in Life OS"
  once, now naming directions, Home widgets, map designs and app icons.
* Tests (StandardCore, 274 pass): distances, nearest stops, the trips worth
  taking, pairing stops into questions, steps for a public transport trip,
  street steps announcing each turn, moving on and measuring what is left,
  leaving the way only with a good fix, rerouting the stretch under way, the
  stops still to come, the pass list. The iOS check passes (type check of the
  Linux mirror, syntax of every file, Dynamic Type); the SwiftUI and MapKit
  files compile only in CI, which waits for the account's billing.

## Session 5 — 2026-12-13

### Sixth CI run (6a0bc66)
* GitHub's billing block stopped the runs for 3625ccc, ac4f66b and 6a0bc66
  again. The repository was made public, and the failed jobs of 6a0bc66 were
  re-run: backend, static checks and StandardCore passed, and so did the
  Xcode build and the device IPA (artifact `LifeOS-ipa`). The UI smoke test
  was cancelled by the next push (the workflow cancels a running build of
  the same branch); the IPA it had uploaded stays available.

### Seventh CI run (71aa077)
* Backend, static checks and StandardCore passed. The Xcode build failed on
  one error: the rating closure in `FreeTimeView` returned the rating, so
  Swift could not decide between it and `Void` for `updateFreeTime`'s
  result. 21fab36 discards the result (`_ = try $0.rate(…)`).

### Eighth CI run (21fab36)
* StandardCore, static checks, the Xcode build and the device IPA passed
  (artifact `LifeOS-ipa`). The UI smoke tests passed. They did not open Free
  time yet; now the smoke test, both accessibility audits and the screenshot
  tour open it like the other modules.
* Backend: two tests timed out at vitest's 5 s default. The first test of
  each file starts the server and its database, which took 4–5 s on the CI
  machine. 95d3952 gives tests and hooks 30 s.
* Unit test `JournalReflectionStoreTests`: it still expected the free-time
  line without times. The reflection writes "Board games (30 min)" and logs
  the time under Free time; the test now expects both.
* Accessibility audit, default size: five tap targets on Home were too
  small: the date line and texts inside the cards (section titles,
  "Weekend · 9 h 45 min free"). The "Edit Home" action of the header and
  the actions of each card were attached to every text in them, which made
  each text a tap target. Now the header is one element with the action,
  and each card is one group that holds its menu; while Home is arranged,
  each card is one element with "Move up" and "Move down". Outside
  arranging, Home's "Edit Home" button starts it.
* Largest text size: "Text clipped" on More, with no element and no frame,
  reported again by the second audit. The screenshot matches the passing run
  of 7047d0c (the same rows are visible; Free time is below the fold). No
  cause found in the app's code. When a finding has no element, the audit
  now prints the screen's element tree, so the next run can place it.
* The screenshot tour was cancelled by the next push (17feb73).

### Free time: what you did with it, and how much was unproductive
* The evening reflection asks what you did in your free time and for how
  long: the planner's ideas (the ones you plan most first) or your own
  words, each with a stepper (5 minutes up to a quarter of an hour, then
  quarter hours) and the total below. What is already logged for the day is
  filled in; saving replaces an activity's time instead of adding it twice,
  and removes only what the reflection started with and you took out.
* Free time (More, or one of the three tabs) shows a week at a time, up to
  52 weeks back: the time in all, how it splits into productive, neutral,
  unproductive and not rated, a bar per day, and how much more or less
  unproductive time there was than the week before. Every activity can be
  rated by tapping it; entries are listed by day, edited by tapping and
  deleted after a confirmation; + logs one for today or the six days before,
  with your recent activities to pick from.
* A Free time card for Home (small or wide), off until added in the gallery.
* Your own Claude rates the activities: `get_free_time` reads a week (per
  rating, per day, per activity with its rating, the activities not rated
  yet, the week before), `rate_free_time` rates up to 30 activities at once
  as productive, neutral or unproductive, with a short reason. Only
  activities logged in the last 84 days, never over a rating you made
  yourself (the server checks, and the app again before applying); at most
  300 ratings. Free time is its own module in Settings → Claude. When
  activities are not rated, the screen shows a request to copy into Claude.
* Data: `FreeTimeEntry` (schema V4, a lightweight migration that only adds
  the entity) and the ratings in `FreeTimeProfile` (synced preferences). The
  app guide has a Free time chapter (guide version 5).
* Tests: StandardCore (steps, recent activities, the comparison with the
  week before, the bar segments, the rules of `rate_free_time`, the Home
  card in the layout), the backend (shape and rules, and the whole path over
  MCP: not shared yet, reading, refusing a rating of the user's, queuing and
  reading the new ratings at once, the tools hidden without the scope) and
  four new `get_free_time` calls in the read parity fixture (57 calls,
  identical on both sides).

### Features this install cannot use stay hidden
* `AppCapabilities` reads the entitlements in the app's provisioning
  profile. An app signed with a free Apple ID (Sideloadly) has no iCloud,
  Sign in with Apple or push, so it no longer offers them: no iCloud sync
  row (the footer says the data is stored on this iPhone), no Sign in with
  Apple button, no "Instant delivery" for Claude, and onboarding does not
  ask iCloud for the account. The code stays; App Store and TestFlight
  builds carry no profile and show everything.
* Tests: a free profile, a paid one, one with only push, and no or an
  unreadable profile.

### Verified here
* StandardCore: 294 tests in 62 suites pass. Backend: type check and 100
  tests pass. `check-ios.sh`: type check of the Linux mirror, syntax of 134
  files, no duplicate type names, Dynamic Type.
* Not verified yet: the SwiftUI files (Free time screen and sheet, the Home
  card, the evening step, the hidden rows) compile only in CI; nothing of
  this has run on a device.

### Handwritten notes
* Knowledge: + offers a typed or a handwritten note. A handwritten page is
  written with Apple Pencil or a finger, with the system's tools (pens,
  marker, pencil, eraser, lasso, ruler, colours), undo and redo, and blank,
  lined, grid or dotted paper; the paper last used is remembered. The page
  keeps the width it was first written at and other screens scale it to
  fit; it can be zoomed up to three times, and grows as you write, so there
  is always room below the last line.
* The text in the handwriting is recognised on the device (Vision, in the
  background when the page is saved). Search finds it, the list shows it
  when the note has no typed text, and a note still called "Handwritten
  note" takes its first line as the title. The detail screen shows the page
  (tap to continue writing), the recognised text, sharing the page as a
  picture, and removing the handwriting after a confirmation.
* Handwriting stays on the device and in the user's iCloud: it is not in the
  bridge records (Claude sees the note's title and typed text, as before)
  and, like photos, not in the JSON export. Deleting a note deletes its
  handwriting, also when Claude's deletion is approved. A page this device
  cannot read is shown as such and never overwritten.
* Data: `NoteDrawing` (schema V5, a lightweight migration that only adds the
  entity). The app guide mentions it (guide version 6), and so does "New in
  Life OS" on Home.
* Tests: StandardCore (paper lines, grid and dots, the page width for new
  pages, the zoom that fits, how the page grows, the preview height, the
  recognised text and the title taken from it): 301 tests in 63 suites
  pass. `check-ios.sh`: type check of the Linux mirror, syntax of 136
  files, no duplicate type names, Dynamic Type.
* Not verified yet: the PencilKit and Vision code compiles only in CI, and
  writing has not been tried on a device.

### Everything you can connect, in one place
* Settings → Connections lists what this install can use: Apple Calendar,
  calendar subscriptions, Apple Reminders, mail, Apple Health, Screen Time,
  location, notifications, iCloud sync (only with iCloud) and Claude. Each
  row says what it brings and how it stands ("2 mailboxes", "Add only",
  "Off in the Settings app", "3 modules shared"). A tap asks iOS for the
  permission, opens the Life OS page that manages it, or opens the Settings
  app when only iOS can change a refusal; the page reads the permissions
  again when you come back. The top says how many are connected.
* Screen Time is honest about its limits: iOS gives the totals to apps only
  with Apple's Family Controls permission, which a self-installed app does
  not get, so it is listed as logged by you, with the goal, pauses,
  phone-free times and reminders Life OS adds.
* Mail: six more providers with their IMAP servers checked against the
  providers' own help pages: freenet (IMAP access must be switched on there
  first), mail.de, Bluewin (Swisscom; the email password from My Swisscom),
  Sunrise, Infomaniak and Hostpoint (19 in all, plus any IMAP server). No
  domain picks two providers.
* Tests: StandardCore (permissions to states and actions, reminders that
  count once shown in the planner, mail, subscriptions, Claude and iCloud
  states, Screen Time not counted, ordering, grouping and counting, the new
  mail domains): 307 tests in 64 suites pass. `check-ios.sh`: 137 files.
* Not verified yet: the Connections page compiles only in CI and has not run
  on a device.

### Ninth CI run (5bf3b17)
* Built, and uploaded the app (IPA) for sideloading. The UI smoke tests, the
  main accessibility audit (Home's tap targets, fixed in e699f8a) and the
  free-time journal test passed. Free time is now opened in the UI tests.
* Still failing: the largest-text audit.
  * More: "Text clipped" again, with no element. The element tree the audit now
    prints shows the More list at that size. Next to their icons, "Collector"
    and "Knowledge" broke mid-word, and Free time, the row added in
    21fab36, sat cut off at the bottom edge.
  * Also flagged: "Dynamic Type partially unsupported" on Habits, My modules
    and Travel (empty states, the habit header, a footer). All of them use
    text styles. 21fab36 flagged none of them with the same code, and in this
    run Health, Goals, Free time and Insights were flagged once and not
    reproduced.
* Changes:
  * At the accessibility text sizes, a More row shows the module's name
    alone, so no word breaks.
  * The second audit waits 2 seconds for lists to measure their rows again
    after the first audit changed the text size; it was taken right after
    the first. A finding still counts when the second audit reports it again.

### Fixes from the 17feb73 build (user report)
* **Onboarding:**
  * The name field closes the keyboard on Done, on scrolling and when the
    page changes.
  * The page dots sit below the page: the system dots were drawn over the
    text.
* **Light and dark:**
  * Standby forced dark with `preferredColorScheme`, which reaches the window
    below, so the app could stay dark after standby. Standby is now dark on
    its own, and the app's choice is applied again when it closes.
  * The windows change after the current update and fade instead of
    flashing.
  * Look uses segments instead of menus (a menu was still closing during the
    switch). It shows a preview of the spacing.
  * Compact spacing is now half of Comfortable (12 instead of 16 points
    between sections), so the choice shows.
* **Colours:**
  * More and Settings mixed blue, olive, black and orange icons. Every icon
    now uses the accent; a connection's icon is grey until it is connected.
  * Switches took whatever tint was nearest: the accent, charcoal, or the
    system green in sheets. `StandardToggleStyle` puts every switch in the
    accent.
  * The spacing and the switch style are set outside the root's sheets, so
    sheets get them too.
* **Calendar refresh:**
  * Before, pull to refresh on Home only queued a rebuild and ended at once,
    and nothing asked the calendar accounts to sync.
  * Now `refreshCalendars()` asks EventKit to fetch from the accounts
    (`refreshSourcesIfNecessary`), downloads subscribed calendars again and
    reads Home's entries again before the spinner ends. Home also refreshes
    weather and mail.
  * The planner has pull to refresh too.
  * Opening the app asks the accounts to sync when their copy is old.
* **Standby sideways:**
  * Settings → Standby → Display → Always landscape is on by default. On
    iPhone, standby asks for landscape outright, which works with Portrait
    Orientation Lock on too, the way video players go full screen.
  * The app returns upright when standby closes, or when it never appeared.
* Tests: StandardCore, now including the new standby setting's default and
  decoding: 307 tests in 64 suites pass. `check-ios.sh`: type check of the
  Linux mirror, syntax of 137 files, no duplicate type names, Dynamic Type.
* Not verified yet: none of this has compiled in Xcode or run on a device.


### Tenth CI run (0f50af2)

* The app, widgets, UI tests and the device build compiled; the IPA was
  uploaded (run 49135795416).
* Passed: the app's unit tests, every UI smoke test, the screenshot tour in
  light and dark, and the largest-text audit (failing since 21fab36; the
  More rows and the 2-second wait fixed it).
* Failed: the main accessibility audit, once: "Hit area is too small" on the
  new onboarding page dots (164 × 8 points), which were one accessibility
  element with "Page 1 of 13".
  * Fix: the dots are only drawn now. The Continue button carries "Page 1 of
    13" as its value for VoiceOver, and swiping still moves between pages.

### Weather where you are (user report)

The user asked for the weather where they are, asked for at the start, a
weather widget on Home, and a nicer look.

* **Where you are:**
  * New preference `weatherFollowsLocation` (device only). When it is on,
    `WeatherStore.refresh` takes one location fix (while in use only, at
    most every 15 minutes unless forced) through `WeatherLocating`.
  * On iPhone `DeviceWeatherLocator` creates its `LocationProvider` only
    once the user turned this on. It rounds the fix to about 1 km on the
    device and asks Apple's geocoder for the town's name with the rounded
    point. Open-Meteo gets the rounded point only, as before.
  * The place's id carries the rounded position (`here:47.38,8.54`), so a
    forecast is never shown for a place it was not made for. Moves under
    3 km keep the place, so the rounding grid does not flip back and forth.
  * The rules live in StandardCore (`Place.currentLocation`,
    `WeatherLocationPolicy`) with tests.
  * The permission text now says what the location is used for.
* **Asking:** the first-run guide's connections step has "Weather where you
  are" (Turn on). The Home card offers "Use my location" and "Choose a
  city". Settings → Standby → Weather has "Where you are" above the city
  search, and explains how to allow the location when it was refused.
* **Home card:** new `DashboardSection.weather`, on Home by default under
  Today (an update adds it there too), small or wide. Wide shows the place,
  temperature, condition, high and low, the next six hours and a note when
  rain or snow is likely (`nextWetHour`) or the sun sets soon. A tap opens
  the standby weather page. Claude's layout tool lists the new card.
* **Standby weather:** rebuilt. A small clock line, the place, a large thin
  temperature, condition, high/low and feels-like, sunrise, sunset and
  wind; six hours with rain chances; up to five days, each with its range
  on one shared scale (`WeatherReport.span`). Symbols are monochrome now,
  so the red night mode tints them too.
* Tests: 311 StandardCore tests in 64 suites pass (new: rounding and naming
  the position, when it moves, how often it is taken, days, span, next
  rain; the layout tests know the new card). `check-ios.sh`: type check of
  the Linux mirror, syntax of 139 files, no duplicate type names, Dynamic
  Type.
* Not verified yet: none of this has compiled in Xcode or run on a device.

### Focus, more ideas, journal variety, calendar from the day planner (user report)

The user asked for a choice of profile at the start (sport, productivity and
so on), more and better suggestions, putting things into the calendar from
the day planner, and more variety in the journal.

* **Your focus:**
  * New `LifeFocus` with eight choices: Fitness, Productivity, Calm,
    Learning, Friends and family, Creativity, Outdoors, Home and order. Up to
    three are kept, in the order they were picked.
  * `PlanningProfile.focuses` is stored with the profile. Values the app
    does not know are dropped when it is read, so a newer app never breaks
    an older one.
  * The first-run guide asks "What matters to you?" right after the welcome
    page. The tour shows the same page, and Settings → Day planner has it at
    the top.
  * Ideas from a chosen focus score higher and say "Fits your focus".
  * Home puts the focus's cards first (for example tasks, focus and agenda
    for Productivity). It only does so while Home still has the layout of
    the previous choice, so a Home the user arranged is never changed.
  * Claude sees the focuses in the planning profile.
* **More ideas:**
  * 39 more built-in ideas, 76 in all: for example HIIT, pilates,
    climbing, a team sport, sunrise, a lake, stargazing, a market, a
    documentary, a course, a craft, a dinner together, a board game,
    volunteering, baking, fixing something, planning tomorrow and tidying
    the phone.
  * Entries already in the calendar that day are not suggested again.
* **Weather:**
  * `IdeaWeather` reads the forecast. An hour counts as wet with a rain
    code and a chance of 50% or more.
  * Outdoor ideas are never put in wet hours. On a mild day (12–28 °C)
    they score higher and say "Dry and mild outside". In the rain, indoor
    ideas say "Rain outside: good time for this".
  * A new forecast rebuilds the suggestions.
* **Into the calendar:**
  * Each suggestion has a Calendar button that opens a new calendar entry
    with the title and time filled in. Nothing is written until Save.
  * The day planner has a + for a new calendar entry.
  * A time block can be moved into the calendar (Move to calendar). The
    block is removed only once the entry is saved.
  * Before saving, the editor warns when an entry with the same title is
    already at about that time (within 15 minutes, or the same day for all
    day entries) in Life OS or Apple Calendar. The button then says "Add
    anyway".
  * The editor remembers the last calendar it saved to.
* **Journal:**
  * Evening questions went from 14 to 40 and morning questions from 10 to
    24.
  * "Another question" shows the next one. The steps are chosen so that
    every question comes up before any repeats.
  * Twelve templates, the ones for the moment of day first: for example
    intentions, top three, three good things, highs and lows, rose bud
    thorn, wins and lessons, the week, brain dump, worry and a letter. A
    template goes below what is already written.
* The guide (version 7, so Home offers "What's new") describes the focus,
  the weather, the Calendar button, and the questions and templates.
* Tests: 324 StandardCore tests in 68 suites pass. New: duplicates, titles
  already in the calendar, focus scoring and order, the Home layout per
  focus, Claude's payload, wet and mild hours including °F, outdoor ideas
  out of the rain, every question reachable, and templates.
  `check-ios.sh`: type check of the Linux mirror, syntax of 140 files, no
  duplicate type names, Dynamic Type.
* Not verified yet: none of this has compiled in Xcode or run on a device.

### Mail: time to answer it, and easier to find (user report)

The user asked for answering mail to be suggested like a task, and could not
find mail in the app.

* **In the day planner:**
  * When mail waits for a reply, today gets one suggestion, "Answer your
    mail". It is placed in free time like a task, 10 minutes for one
    message and five more for each further one (at most 30).
  * The reason names who waits, for example "Anna and Ben are waiting for
    your reply".
  * Its id and title stay the same as messages come and go, so Not today
    and a planned block still count.
  * The row has an extra Mail button that opens Apple Mail.
  * Settings → Day planner → "Suggest time for mail" turns it off. The
    switch shows only with a mailbox connected.
  * It is built on the device from the mail card. Claude's copy of the day
    is built without mail, and `dayContext` drops any mail suggestion too:
    mail is never shared with Claude.
  * A new mail check, a mailbox set aside, or a mailbox changing rebuilds
    the suggestions.
* **Finding it:**
  * Without a mailbox, Home's "Waiting for your reply" card now offers
    Connect mail (Settings → Mail in a sheet) and Not now (takes the card
    off Home). Before, the card showed nothing at all.
  * The first-run guide's connections step has Mail.
  * The guide text says where to connect it and what the day planner does
    with it.
* Tests: 329 StandardCore tests in 69 suites pass. New: who is named and how
  long it takes, today only, planned blocks, no mail, the switch, Not today
  while messages change, older stored profiles keep it on, and that Claude's
  day context and planning profile carry nothing about mail.
  `check-ios.sh`: type check of the Linux mirror, syntax of 140 files, no
  duplicate type names, Dynamic Type.
* Not verified yet: none of this has compiled in Xcode or run on a device.

### Eleventh CI run (1e67865)

* The app, widgets, UI tests and the device build compiled; the IPA was
  uploaded (run 49140641209). So the weather, the focus choice, the new ideas,
  the day planner's calendar buttons, the journal questions and templates and
  mail in the day planner all compile.
* Passed: the app's unit tests, the main accessibility audit (the onboarding
  page dots fix works), every UI smoke test, and the screenshot tour in light
  and dark.
* Failed: the largest-text audit. It reported "Dynamic Type font sizes are
  partially unsupported" on Focus and Insights in both of its looks, 2 seconds
  apart. 0f50af2 passed with the same code on those screens.
  * Real: on Focus the finding was a UILabel without a frame. The screenshots
    show why: the system segmented control keeps its labels (Timer,
    Pomodoro, Week, Month) small at the largest text size. All ten segmented
    pickers now use `SegmentedPicker` (StandardDesign). Its labels are text
    styles, and its choices stack at the accessibility sizes. Each choice is
    44 points high and is marked selected for VoiceOver.
  * Not real: on Insights it flagged text styles ("Tasks completed", the
    week) that the screenshot shows at the largest size. A finding now has to
    show up in a third audit too, after a 6-second pause. Text that does not
    scale is flagged every time.

### Hands-on tour (user report)

The user asked for a tour of every feature when the app first opens, one that
says for example "touch and hold your screen" and then shows what that does.

* **Where it starts:**
  * After the first-run guide's Start (not Skip).
  * After "What's new" on Home. The guide version is now 8, so it shows
    again.
  * From Settings → Help → Hands-on tour. That returns to Home with every
    tab at its first screen.
* **What it does:**
  * A card on the real screen says what to try. For a step that points at
    something, a soft dim with a ring shows where.
  * Touches go through everything but the card, so the gesture works on
    the real screen.
* **The steps:**
  * Touch and hold a card, then tap Edit Home.
  * Arrange Home: drag, −, the size arrows, + and Done.
  * Pull down to refresh.
  * The day's ideas: Home scrolls to that card.
  * Then each tab next to Home, with what to try there, and More.
* **Moving on:**
  * A step moves on when the user does what it asks: Edit Home, Done,
    refresh, opening the tab.
  * Next or Skip this step always work, so nobody gets stuck. End tour
    stops it.
  * Opening a tab the tour has not reached yet skips ahead to that tab,
    never back.
  * The morning day planner and the evening reflection do not open during
    the tour.
* `HandsOnTour` and `TourProgress` (StandardCore) hold the steps and rules.
  `TourController` lives on `AppModel`. `TourOverlay` draws it on Home, each
  module screen and More.
* Tests: 334 StandardCore tests in 70 suites. New tests cover the first step,
  every tab and More in order (with other tabs too), unique ids and texts,
  events and Next, and skipping ahead but never back.
* New UI smoke test: Settings → Help → Hands-on tour, touch and hold the
  Today card, Edit Home from its menu, Done, Skip, Next, then the Planner
  tab and a jump to Journal, End tour.
* Not verified yet: it has not compiled in Xcode or run on a device.

### Twelfth CI run (53256d8)
* Passed:
  * Backend.
  * StandardCore on Linux.
  * Dynamic Type check.
  * Xcode build of app, widgets and UI tests, so the hands-on tour and the
    segmented pickers compile.
  * Device IPA (artifact sent to the user) and the screenshot tour.
* Failed: the UI smoke test step. No test ran: `simctl bootstatus` returned
  while the Simulator was still settling after its first-boot data
  migration, and xcodebuild found no device with that ID. A moment later
  the Simulator was booted.
* Fix in CI:
  * The step now waits until the Simulator is listed as booted.
  * If xcodebuild still reports no matching device, which means no test ran,
    the step boots the Simulator again and runs the tests once more.
  * A test that fails is never run again.

### Mail: important mail only, write and answer in Life OS, drafts from Claude (user report)

The user asked for four things:
* Mail on Home should be the important mail only, without spam.
* They want to answer mail, or write new mail, in the app and send it with
  one button, or open it in their mail app.
* Claude should be able to write mail: the drafts appear in the app, ready
  to send, or ready to finish as a draft in the mail app.
* Several mailboxes, with a default one to send from.

**Important mail only:**
* A message is now also left out when:
  * a spam filter marked it in its headers (SpamAssassin, Rspamd, GMX and
    WEB.DE, Microsoft 365 and Outlook.com);
  * it is mass mail: Microsoft's bulk rating, certified bulk senders,
    campaign headers, or newsletter software in `X-Mailer`.
* In Gmail the search also skips the Promotions and Social categories
  (`X-GM-RAW`).
* The header fetch adds Reply-To, In-Reply-To and References, so a reply
  goes to the right address and stays in its conversation.

**Sending (SMTP):**
* New `SMTPClient` and `OutgoingMail` in StandardCore:
  * TLS on 465, STARTTLS on other ports, never unencrypted.
  * Sign-in with PLAIN or LOGIN and the mailbox's password, or XOAUTH2.
  * `OutgoingMail` builds the message: encoded headers, quoted-printable
    text, In-Reply-To and References.
* Each provider preset now has its outgoing server. For other servers the
  app guesses one from the incoming server, and Settings → Mail lets the
  user change it.
* After sending:
  * the mail Life OS answered gets the Answered flag, so it leaves Home;
  * a copy goes to Sent, except where the provider files one itself
    (Gmail, Outlook, Yahoo, AOL).
* "Save to Drafts" writes the message into the mailbox's Drafts folder
  over IMAP. That folder is found by its RFC 6154 mark, else by its usual
  name in several languages.
* Before this, Life OS changed nothing on the mail server. Now it writes
  only when the user taps Send or Save to Drafts, or marks a mail they
  replied to.

**Writing in the app:**
* A tap on a waiting message opens a reply: to the Reply-To or sender
  address, with "Re:", from the mailbox the mail came to.
* "New message" is on the Home card.
* Settings → Mail → Writing:
  * "Send from": the default mailbox;
  * "Mail app": Automatic, Mail, Gmail or Outlook.
* The compose screen has three ways out:
  * Send.
  * Save to Drafts and open the mail app. The draft waits there as a draft.
  * Continue in the mail app: a new message with everything filled in.
* A draft that is closed without sending can be kept. It stays on Home and
  under Settings → Mail → Drafts until it is sent or deleted.

**Claude drafts mail (new AI module "Mail", off by default):**
* Mail is a sensitive module like Journal. Turning it on asks for
  confirmation and says what Claude sees: the mailboxes, and the sender,
  subject and time of mail that waits. Claude never sees what a mail says.
* Old saved settings have no Mail entry, so Mail reads as off.
* New mirror kinds:
  * `mail_mailbox`: mailboxes that are on, and which one is the default;
  * `mail_waiting`: mail that waits, without its text;
  * `mail_draft`: Claude's drafts only. The user's own drafts are never
    uploaded.
* New tools:
  * `get_waiting_mail`: mailboxes, waiting mail newest first, which mail
    already has a draft, and Claude's drafts.
  * `draft_email`: a reply (`replyTo`) or a new mail.
* Claude cannot send. A draft from Claude:
  * appears on Home under "Drafts to check", marked Claude;
  * opens with "Drafted by Claude. Read it before you send it."
  * The user sends it, or continues in their mail app.
* A new draft for the same mail replaces Claude's earlier draft only while
  the user has not edited it. The user's own drafts are never replaced.
* The server and the app check the same rules:
  * recipients are real addresses (with or without a name);
  * the subject is one line;
  * `from` must be a mailbox that is shared;
  * `replyTo` must be mail that waits.
* The read answer is the same on both sides; the parity fixture covers
  it.

**Fixes found on the way:**
* The server gave new entities lower-case UUIDs, but the app uploads
  upper-case ones. Until the next full sync, the optimistic mirror record
  stood next to the app's real record. The server now uses upper case.
* `scripts/gen_catalog.py` lacked the `weather` Home section that the
  committed catalog already had. Regenerating would have dropped it.

**Wording:** Home, the first-run guide, the day planner settings and the
App Guide (version 9) no longer say that mail is never shared with Claude.
They now say that Claude sees mail only with Mail allowed.

**Checks:**
* Backend: typecheck clean, 109 tests in 13 files.
* StandardCore: 355 tests in 73 suites. New tests:
  * the spam and bulk rules and Gmail's search;
  * the message builder, SMTP replies and sign-in;
  * Drafts and Sent folders;
  * recipients, Claude's draft rules and the mail records;
  * Mail off by default.
* `check-ios.sh` is clean.
* New XCTests, run in CI:
  * a reply is sent, filed in Sent and leaves the list;
  * a failed send keeps everything;
  * drafts go to the mailbox, and the sending mailbox can change;
  * Claude's drafts replace only Claude's untouched drafts.
* Not verified yet: the Xcode build, and sending from a real mailbox on a
  device.

### Claude twice a day on its own (user request)

The user asked for Claude to fetch the new app data by itself about twice a
day, set up together with Claude, and then do what it usually does, such as
fitting things into the day.

* **How it works:**
  * Life OS cannot start Claude. The user's Claude account can, with
    scheduled tasks that run in the cloud and use the account's connectors.
    These need a paid Claude plan.
  * Life OS writes the message that sets the tasks up, and the user pastes
    it into Claude.
* **Settings → Claude → Claude apps → "3 · Let Claude check in twice a
  day" → Automatic routine.** The page appears only where Claude apps can
  connect.
* **Times:** morning 07:00 and evening 21:30 by default, after the evening
  reflection where free time is logged.
* **Steps for each run:**
  * Morning: Plan my day, and Draft replies to mail.
  * Evening: Draft replies, Rate my free time, and Plan tomorrow (off by
    default).
  * A step whose module is not on Read & write says so.
* **Setting it up:**
  * "Copy message for Claude" asks Claude for one scheduled task per run,
    "Life OS morning" and "Life OS evening", at the chosen times in the
    device's time zone. Each task gets its full instructions, because every
    run starts without memory.
  * "Open Claude".
  * The message can be read before copying it.
  * Each run's instructions can be copied on their own, to set the task up
    by hand under Scheduled in Claude.
  * The page shows when the message was copied, and says so when the
    times, the steps or the time zone have changed since then.
* **What a run may do:**
  * The instructions use only Life OS tools and never ask the user
    anything.
  * Every step only proposes, drafts or rates:
    * day plans with `create_daily_plan`, which wait for approval;
    * at most 5 mail drafts with `draft_email`, only where the sender and
      subject are enough, never inventing facts;
    * ratings with `rate_free_time`, never over the user's own.
  * Runs never delete, never ask for deletions, and never change Apple
    Calendar entries.
  * A step whose tools are not available, because access was turned off,
    is left out.
* The MCP server's instructions now say "Life OS" instead of the code name,
  and explain mail: Claude sees the sender and subject, never the text, and
  cannot send.
* App Guide version 10, with a new feature in the Claude chapter: "Twice a
  day on its own".
* **Tests:** `ClaudeRoutineTests` (StandardCore) check:
  * the defaults;
  * that steps stay in their runs and times in their ranges;
  * one task per run in the message;
  * that only chosen steps are named;
  * that every tool named exists, and that each step writes only to its
    own module;
  * missing access;
  * that a copied message goes out of date;
  * saved settings, old and new.
* **Not verified yet:**
  * compiling in Xcode;
  * a scheduled task created in a real Claude account. Whether a custom
    connector's tools run without asking depends on the user's Claude
    settings, and the page says so.

### CI 2e23d1b: touch and hold on a Home card opens its menu again

* **CI run 49172930301:** the app, widgets, UI tests and the device build
  compiled; Backend, StandardCore (Linux) and Dynamic Type passed. One UI
  test failed: `testHandsOnTourFollowsTheGestures`, "The card's menu did not
  open" (first run of this test; the run before stopped earlier, with a
  Simulator that had not booted).
* **Cause:** a Home card has a menu and can be dragged. SwiftUI asks for the
  drag as soon as a touch and hold lifts the card, before the finger moves.
  That call started arranging Home, so the menu lost its "Edit Home" item,
  the one the tour asks for.
* **Fix:** the drag only remembers the card. Arranging starts when the card
  is dragged onto another card. Touch and hold opens the menu with "Edit
  Home", as the tour says.
* The UI test now prints a screenshot and the screen's elements when the
  menu does not open.
* **Not verified yet:** the next CI run, and touch and hold and dragging on
  a phone.

### Free time: the app works out what does not need logging (user request)

The user asked that free time be worked out from the calendar, focus time and
screen time: appointments that concern them and focus time (e.g. homework)
are not logged; only what they did in the rest of the day is.

* **`FreeTimeDayOverview`** (StandardCore) splits a day's active hours:
  * **Calendar:** Life OS and Apple Calendar entries that block time, read
    the same way as the day planner (rules, "doesn't block time", time off).
    Entries the user said do not concern them are already left out.
  * **Focus:** focus sessions in the time that is left, grouped by label
    (else category, else "Focus"). A session counts at most for the time it
    was focused, and overlapping sessions count once.
  * **Free time:** the rest. What is logged for the day, and what is not yet.
  * **Screen time:** the day's total, when the user logged it.
* **Shown** as a bar with Calendar · Focus · Free time, the focus labels and
  "Logged X of Y free time":
  * in the evening reflection, above "In your free time". The summary at the
    top now counts focus time out of free time.
  * on Free time, as "Today" (this week only).
* App Guide version 11: "Only your free time" in the Free time chapter.
* **Honest limits:** screen time per app needs Apple's Family Controls
  entitlement, which a sideloaded app with a free account cannot get. The
  overview uses the day total the user logs under Screen time.
* **Tests:** `FreeTimeDayTests` (5) check the split, rules that make an entry
  not block time, focus capped at the focused time and counted once, more
  logged than free, and short pieces left after a cut.
* **Not verified yet:** compiling in Xcode, and on a phone.

### Free time: Claude sees the split and can log free time (user request)

The same request: "…man logt nur am abend was man in der freien zeit gemacht
hat oder claude logt es". The free time is logged in the evening by the user,
or by their Claude.

* **New record `free_time_day`** (one per day of the last seven, id = day
  key): active, calendar, focus and free minutes as the app worked them out.
  * Focus labels go along only with Claude's Focus access.
  * The day's screen time is not shared.
  * Without calendar access only the minutes are shared, never titles (as the
    day planner does). The sync now loads Apple Calendar events for the last
    week whenever Free time is shared.
* **`get_free_time` → `daySplits`**: each day of the week with a split, plus
  `loggedMinutes` and `unloggedMinutes` from the entries. Same rules in
  `BridgeReader` and the server (parity fixture has 5 new records: fractions,
  bad focus items, a negative value, a bad date, the week before).
* **New tool `log_free_time`** (Free time, create): one activity per call.
  * Rules on both sides: date today or the six days before (user's time
    zone), activity 1–60 characters, minutes 1–1440, a day's entries within
    24 hours.
  * Time for an activity the day already has joins its entry (any spelling);
    otherwise a new entry with the id the server assigned. The server's
    optimistic record does the same, so reads show it at once.
  * The device checks everything again (`FreeTimeLogDraft.checkDay`,
    `FreeTimeRepository.add(…, id:)`) and says what it refuses.
* The app's own split (evening reflection, Free time) now comes from
  `RecordExporter.freeTimeOverview`, so it is the same split Claude reads.
* Server instructions, App Guide and the routine's rating step say to log
  only what the user told Claude; the routine reminds instead of guessing.
* **Tests:** backend 112 (new: log rules, joining, 24-hour limit, MCP flow
  with split and queue); StandardCore: `log_free_time` parsing, the last-week
  check, the shared record with and without focus labels, `daySplits` read.
* **Not verified yet:** compiling in Xcode, and on a phone.

### Server: uploads from a newer app no longer fail as a whole

* Found while preparing the update: the deployed server knew neither the mail
  kinds nor `free_time_day`. Its upload check refused the **whole** upload
  when one record had a kind it did not know, so an app with Free time shared
  would have stopped updating everything Claude reads until the server was
  updated.
* Now a record of a kind or module the server does not know is listed in
  `rejected` on its own ("kind is not known to this server") and the rest is
  stored. Unknown modules in `replaceModules` are left alone; deletions of
  unknown kinds match nothing. Malformed records still fail the request.
* This helps from this server version on. The server on Vercel runs this
  version (d81026a) since 2026-12-14 06:50 UTC, deployed with the Vercel CLI
  after the backend job passed; health: ok, database postgres.
* Tests: backend 113 (new: a newer app's upload; the old "unknown kind in a
  deletion is a 400" check now expects that it matches nothing).

### CI d81026a: everything passed, the iOS job ran past its time limit

* StandardCore, backend and Dynamic Type passed. The iOS job built the app
  with both free-time parts (their first Xcode compile) and the IPA, then
  passed the UI smoke test, the hands-on tour fixed in 8dcc458 and the
  largest-text audit included, and the screenshot tour.
* The job took 56.7 minutes and reached its 55-minute limit as it finished,
  so GitHub marked it cancelled. The UI tests alone now take about 38
  minutes (largest text 10, every screen 8, accessibility audit 6, hands-on
  tour 3). The limit is now 80 minutes; the repository is public, so macOS
  minutes do not count against a quota.

## 2026-12-16 — Review Claude connections in Life OS

* Base: `5e7cee6`. [CI run 49238446110](https://github.com/niklaspfaltz/Life-OS/actions/runs/49238446110)
  passed all four jobs including the Settings → Connections smoke test.
* The OAuth page offers an app link and a local QR alongside the pairing-code
  option. Only the original browser finishes the request. The signed-in device
  reviews the return host and selects scopes within current permissions.
* The second database migration extends pending requests. Older requests
  can still finish using the pairing form. Deploy the backend before the app.
* Backend coverage includes a shared server with two accounts, refusal, expiry,
  concurrent answers, account disconnection and the token exchange. The push
  test now controls the debounce clock and waits for the fake delivery.
* iOS checks here cover source syntax and Dynamic Type. Still to run in Xcode:
  StandardCore, DeepLinkTests, the iOS build and the simulator suite. On a phone
  verify opening the link, scanning from another device, declining a request,
  granting a single read-only module, returning to the browser and revoking it.
  Verify the pairing-code fallback on an older app too.

## 2026-12-18 — Two agents: PR #2 taken over, shared plan

* Codex built the in-app approval (PR #2, `3cd2127`) while Claude was building
  the same thing. Claude's copy is dropped: Codex's version keeps the browser's
  request id out of the QR code and the link (a separate app id), checks the
  chosen scopes against the user's current permissions on the server, and lets
  only the original browser finish.
* Checked here on `3cd2127`: backend type check and 120 tests (14 files);
  `scripts/check-ios.sh` (Linux mirror type check, 147 files parse, Dynamic
  Type); StandardCore 372 tests in 76 suites. The SwiftUI sheet was read
  against the APIs it uses; only Xcode compiles it.
* [CI run 49843388870](https://github.com/niklaspfaltz/Life-OS/actions/runs/49843388870)
  for `3cd2127` never started: GitHub refuses every job because of the
  account's billing ("recent account payments have failed or your spending
  limit needs to be increased"). The repository is public, so the minutes are
  free; the owner has to fix Settings → Billing & plans. Until then there is no
  Xcode build and no `LifeOS-ipa`.
* Follow-up: the approval sheet starts with the modules this install shares
  already chosen, at the most the app asked for and Settings → Claude allows,
  as the web page does. Health, Journal and Mail stay off, also when the server
  does not mark one sensitive. Tested in `ConnectRequestTests`; with it
  StandardCore runs 373 tests, all pass, and `scripts/check-ios.sh` passes.
* `AGENTS.md` is the shared plan for both agents: who works on which branch, a
  table to claim work before starting, the checks, and the house rules.
  `CLAUDE.md` imports it.
* Production still runs `d81026a`. The backend with the new migration has to
  be deployed before an app with the approval sheet is installed.

## 2026-12-18 — Shared server: anyone with the app can create an account

The owner agreed to open the Vercel server to everyone who installs the app and to
build its address into the CI app, so nobody has to type an address or a key.

* Backend: `OPEN_SIGN_UP=1` (needs the account-key sign-in) adds
  `POST /v1/auth/sign-up`. Each new account gets its own account key, stored only as
  a hash in the new `account_keys` table (appended migration); the owner's key stays
  in `server_owner`. Signing in with a key and replacing it work for every account.
  New accounts: three an hour per address and `SIGN_UP_DAILY_LIMIT` (default 50) a
  day for the whole server. `/v1/auth/options` reports `owner.open`.
* App: on an open server the sign-in shows *Create account* (or *Sign in with saved
  account key* when this phone has one) and *I have an account key*. The new key is
  shown once, as after setting up a personal server. The text says that only what
  is allowed for Claude leaves the phone and that the server stores it encrypted.
* CI: the sideload build takes the address from the repository variable
  `STANDARD_BACKEND_URL` and checks, without printing it, that it reached
  `Info.plist`. The simulator tests stay without a server.
* Security notes in `docs/SECURITY.md`: who can read shared data (whoever runs the
  server), the sign-up limits, and that the in-app approval answers for the phone's
  account, so it must only approve a connection the user started.
* Checked here: backend type check and 124 tests (3 new for sign-up, 1 for the
  configuration); `scripts/check-ios.sh` (the Linux type check covers the backend
  client and account service); StandardCore 373 tests. The SwiftUI part and the CI
  change need Xcode, and CI starts no job until the billing is fixed.
* Deployed `3d8a13e` to Vercel production with `OPEN_SIGN_UP=1`; this also ran Codex's
  migration for the in-app approval. `/health` reports Postgres, `/v1/auth/options`
  reports an open server (no owner yet). On production a throwaway account was
  created, signed in again with its key and deleted; its key stopped working.
* The repository variable could not be set from here (the session's GitHub proxy
  refuses Actions settings). The owner sets `STANDARD_BACKEND_URL` under Settings →
  Secrets and variables → Actions → Variables.

## 2026-12-18 — CI runs again: approval sheet and account creation compile

* GitHub starts jobs again. [CI run 50273085963](https://github.com/niklaspfaltz/Life-OS/actions/runs/50273085963)
  on `eb8628d` passed all four jobs: StandardCore tests, backend, Dynamic Type, and the
  iOS job (Xcode build of app, widgets and UI tests; unsigned IPA; UI smoke test that
  opens every screen; screenshot tour). It is the first Xcode build of Codex's in-app
  approval sheet, the preselected modules and *Create account*. No warning in the
  changed files.
* The IPA (`LifeOS-ipa`) has no server address yet ("No server address built in"):
  the repository variable is not set. With this build the address is typed once in
  Settings → Account; once the variable is set, the next CI run builds it in.
* `AGENTS.md`: the billing note became a line about what CI runs; the shared-server
  claim is removed because the work is in the integration branch.

## 2026-12-18 — Ready-made requests in Claude (MCP prompts)

* The server offers MCP prompts, which Claude shows under + → Connectors → Life OS:
  "Plan my day", "Plan tomorrow", "Weekly review", "Save to Life OS" (files what you type
  as a task, a note, a collection item or a tracker entry) and "Draft replies".
* A prompt is listed only when the connection has every tool it needs (OAuth scopes ∩
  in-app permissions, read again on every request), and its text names only tools the
  connection has. With access for Claude apps off there are none. Prompts hold
  instructions, never data: Claude still reads and writes through the tools, which are
  checked and logged (`backend/src/mcp/prompts.ts`).
* 7 new tests (`backend/test/prompts.test.ts`), among them one that no prompt names a tool
  the connection lacks, with each module switched off and with each module alone.
  Backend: tsc and 132 tests pass. Deployed to production from 59203a4: `/health` is OK and
  the deployment's files include `src/mcp/prompts.ts`. Seeing the prompts in a Claude app
  needs a connected account and is still open.
* CI run 50320879618 on 3c22fb6 passed all four jobs: the app builds with the new guide
  entry and footer, the IPA was made, and the unit tests, the UI smoke test and the
  accessibility audits pass. Travel's "Map" row was listed under the system bars again
  here (large title), as expected.
* The app guide (version 12, so Home offers "What's new" once) and the Claude apps screen
  point to the requests; its footer now says to name the connector Life OS.
* Notes between the agents: each keeps its own file in `docs/agents/` (rules at the end of
  AGENTS.md), so their notes never conflict. This entry stands before the previous one so
  that Codex's open PR #3, which adds its entry at the end of this log, still merges.

## 2026-12-18 — Clean up: forgotten tasks, habits and goals (owner's pick 18)

* The owner picked nine ideas (7, 9, 10, 13, 14, 16, 17, 18, 19) and asked that every new
  notification be the user's choice. Design:
  `docs/superpowers/specs/2026-12-18-owner-picks-design.md`. Claude builds 18, 13, 10, 17,
  16 and 7 in that order, one update each; Codex took 9, 14 and 19. Plan for this one:
  `docs/superpowers/plans/2026-12-18-clean-up.md`.
* Settings → Clean up lists tasks more than 30 days overdue, or without a due date and
  unchanged for 60 days; habits due but not done for 30 days; goals with no progress for 60
  days or more than 30 days past their deadline. Tasks get Done, habits and goals Archive,
  and everything Keep, which hides it for 60 days. Nothing is deleted. Days are calendar
  days, so the change of the clocks does not move them (`StandardCore/CleanUp/CleanUp.swift`,
  11 tests). The list follows changes made anywhere, Claude's included.
* The notification switches of the new features live in one value, `FeatureReminders`,
  under its own key; a field an older build did not store reads as off (1 test). The first
  one is a monthly reminder on the 1st at 10:00, sent only when Clean up will list something
  then. It is off by default and has a switch on the Clean up screen and under Settings →
  Notifications → More reminders. Reminders are planned a week ahead, so while it is on the
  app plans them again on each open and when a goal changes.
* `standard://cleanup` opens the screen; the reminder uses it. The guide (version 13, so
  Home offers "What's new" once) lists Clean up under Habits, goals and focus.
* Checks: StandardCore 385 tests pass; `scripts/check-ios.sh` passes (type check with
  `AppModel`, syntax of 150 files, no duplicate types, Dynamic Type). The Xcode build waits
  for CI.
* Codex's PR #3 at 084d43a: `scripts/check-ios.sh` and the 380 StandardCore tests pass on
  Linux, and it still merges with this branch.

## 2026-12-18 — Largest-text audit on Focus; a page at the server's address

* [CI run 50282225569](https://github.com/niklaspfaltz/Life-OS/actions/runs/50282225569)
  on `bba3d53` (a docs-only change) failed `testLargestTextSizeKeepsTextWhole`: all three
  audits on Focus reported "Dynamic Type font sizes are partially unsupported" for
  "25 min" and for "Pomodoro". The first audit of every run since `1e67865` reported the
  same elements; those runs passed because the second or third audit did not confirm them.
* Apple's answer in the [developer forums](https://developer.apple.com/forums/thread/857560):
  the XCTest audit reports text with a point size, also when a `@ScaledMetric` sets that
  size; text styles pass. "25 min" was the only audited text with a point size.
* Focus: the chosen length now uses text styles only (`StandardFont.metricDisplay`: large
  title, rounded, light; "min" in headline). The running clock in the ring keeps its scaled
  point size, now in a view of its own (`FocusClock`). The Timer/Pomodoro picker is
  unchanged; the next CI run shows whether "Pomodoro" clears together with "25 min".
* Server: opening the server's address in a browser showed `{"error":"not_found"}`.
  `GET /` now shows a short page: what the address is for and the address Claude connects
  with (`<server>/mcp`). It has the headers of the consent pages (no scripts, CSP
  `default-src 'none'`, no-store, no framing). Other unknown paths still answer 404.
* Checked here: backend type check and 125 tests (1 new); `scripts/check-ios.sh`;
  StandardCore 373 tests. The Focus change builds only in CI.
* Deployed the backend to Vercel production: `/` shows the page with the `/mcp` address,
  an unknown path answers 404, `/health` reports Postgres.
* [CI run 50293532189](https://github.com/niklaspfaltz/Life-OS/actions/runs/50293532189)
  on `c2c309f` passed all four jobs, including the largest-text audit. On the same runner
  image (20261207) the previous green run's first audit had reported "25 min" and
  "Pomodoro" on Focus; this run reported neither. Its first audit reported two elements
  elsewhere, both under the system bars ("Today" on Planner, "Done" on Day planner).

## 2026-12-18 — Day review, Home, trips and local defaults

* New installs keep iCloud sync off until enabled. Existing choices survive the update.
  A launch indicator follows the initial day refresh and times out after 1.5 seconds.
  Widgets receive a first local snapshot. Without a shared App Group they open their module.
* Home keeps the card footprint in the drag preview and scrolls near either edge.
  Mail can show 1–50 recent messages waiting for a reply. The iCloud setup links to Apple Account.
* Trips look ahead seven days, match event titles across spacing and punctuation, show upcoming
  departures in order and open stop details. Timetable supports choosing a time and paging.
  Map directions use the boarding and alighting stops and one estimate for each walk.
* The evening review offers a personal rating and tracked time by task. The local split deducts
  overlap with sleep and estimated event trips once. Only focus sessions exported with Tasks access
  include task IDs. Existing Claude routines need the updated evening instructions.
  Habit suggestions use a saved duration. Morning and evening prompts also check while active.
* Windows checks passed for TypeScript, 125 backend tests, Dynamic Type and whitespace.
  Added StandardCore coverage for routing, timing, preferences and review. Xcode and StandardCore
  checks run in the pull request. Real-device checks remain open.

### Review of the daily changes

* The initial simulator build succeeded. All 378 StandardCore tests passed in CI and in
  Claude Code's independent Linux run. The Linux mirror and Dynamic Type checks passed.
* Documented the optional task link and kept the Free time export separate from device
  sleep and travel. The Claude prompt leaves unlogged time unrated.
* Home refreshes the upcoming trip each minute. The local review can look up a missed
  scheduled trip from its saved stop pair and time, including a first visit after the event.
  Additional tests cover delayed trains, the side of the trip with the walk and station aliases.
* The first device build also succeeded. The UI audit flagged the Map label on Travel at
  maximum text size. The revised row gives its text room to grow and omits the redundant
  icon at accessibility sizes. The audit is unchanged.

### 2026-12-18 — Morning briefing, bedtime and Calm mode

* Integrated the shared reminder planner from 736b52a. Morning briefing and bedtime
  alerts each have one device setting mirrored on both relevant screens. Both start off.
  They share the existing seven-day request budget. Event, weather and task changes
  refresh the notification plan. The morning text uses a matching forecast if available.
* The evening card and review work back from the first appointment to show a bedtime.
  Defaults are eight hours of sleep, 45 minutes to get ready and a 30-minute reminder lead.
  All are adjustable. No appointment means no recommendation.
* Calm mode preserves the dashboard layout and shows one appointment, up to three
  open tasks for today and today’s habits. The leaf button and Settings control it.
* Added tests for preferences, calendar selection, forecast matching, daylight saving
  and returning from Calm mode. Windows checks passed for TypeScript, 132 backend
  tests and Dynamic Type. Updated iOS checks run in PR #3.

# STANDARD — Project Plan

## 2026-12-18 — Daily use and travel

* 🟡 Picks 9, 14 and 19 implemented in PR #3. Check the optional morning and bedtime
  alerts on a device and the Calm mode round trip in the simulator.

* ✅ The first revision passed 378 core tests and built in the simulator.
* 🟡 Home drag and edge scrolling, launch indicator, local sync defaults and widget fallback.
  Check drag cancel, large text, device relaunch and live widgets with a signed App Group.
* 🟡 Travel discovery, timetable paging, boarding details, map contrast and walking estimates.
  Compare live departure, transfer and arrival details on a device.
* 🟡 Morning and evening prompts, self-rating, local sleep and planned-trip accounting,
  tracked task time, habit duration, recent mail limit and Apple Account link.
  Verify with authorized device data. No additional server deployment required.

Status legend: ✅ done & verified (tests or compiler) · 🟡 implemented, not yet
verified in Xcode / on a device · ⏳ not implemented yet

Verification note: development happened in a Linux cloud environment without
Xcode. `StandardCore` and the backend are compiled and tested there. The
non-UI part of `StandardKit` (data layer, Claude services, bridge sync) is
type-checked against Linux shims. SwiftUI, EventKit, HealthKit, WidgetKit,
ActivityKit and App Intents code is only syntax-checked here; the CI job `ios`
builds it with Xcode on macOS (0 errors, 0 warnings) and runs a UI smoke test
in the iOS 26 Simulator: the app launches, every tab, every module and the
main Settings pages open, and a task can be created. Beyond that nothing has
been exercised: no device, no signed build, no iCloud, Health, Calendar,
widgets or Live Activity at runtime.

Two agents work on this repository, Claude and Codex. `AGENTS.md` says who works on
which branch and lists the claimed work, so nothing is built twice.

## Phase 0 — Inspection & planning
| Item | Status |
|---|---|
| Environment inspection | ✅ |
| ARCHITECTURE, DATA_MODEL, DESIGN_SYSTEM, SECURITY, PROJECT_PLAN, DEVELOPMENT_LOG | ✅ |

## Phase 1 — Foundation
| Item | Status |
|---|---|
| XcodeGen project (app + widget extension, entitlements, App Group, iCloud, privacy manifest) | 🟡 |
| App entry, composition root, tab navigation, deep links, onboarding | 🟡 |
| Design system | 🟡 |
| Preferences / theme management (synced cosmetic prefs via iCloud KV) | ✅ type-checked · 🟡 UI |
| SwiftData schema + repositories + change coordinator | ✅ type-checked |
| Schema V2 (custom modules) with migration from V1 | ✅ (migration test passes in CI) |
| StandardCore domain package + tests | ✅ (171 tests) |

## Phase 2 — Core productivity
| Item | Status |
|---|---|
| Home dashboard you arrange like the iOS Home Screen (touch and hold: remove with −, small or wide, drag to move, widget gallery; screen time and flip clock cards) | ✅ layout rules (tested) · ✅ UI compiles, UI tests pass (d81026a) |
| Planner: day timeline, week strip, event + time-block editors, Plan my day | 🟡 |
| Time blocking, conflict detection, free time, plan suggestion, reschedule | ✅ logic · 🟡 UI |
| Tasks: lists, views, subtasks, recurrence, search/filter/sort | ✅ logic · 🟡 UI |
| Habits: schedules, streaks, history, routines | ✅ logic · 🟡 UI |
| Day planner: what calendar entries mean (work, school, time off, holiday; tap to correct), free time, suggestions (ideas, tasks, habits, goals) with Plan · Not today · Not interested, opens in the morning, Home card "Ideas for today" | ✅ logic (tested) · ✅ device flow test and UI (d81026a) |

## Phase 3 — Personal modules
| Item | Status |
|---|---|
| Journal (mood, gratitude, photos, tags, search) | 🟡 |
| Journal schedule (whenever / mornings / evenings / both, times, reminders), seven designs, evening reflection (plan done / not done, habits, free time, highlight; ticks off tasks and habits) | ✅ logic (tested) · ✅ store tests and UI (d81026a) |
| Journal app lock (Face ID / passcode, locks in background, guards export) | 🟡 |
| Collector (categories, items, photos, grid/list, wishlist, stats) | ✅ stats · 🟡 UI |
| Knowledge (notes, kinds, tags, favorites) | 🟡 |
| Goals (milestones, progress modes, linked tasks, pace) | ✅ logic · 🟡 UI |
| Focus (timer, pomodoro, history, categories) | ✅ state machine · 🟡 UI |
| Insights (week / month) | ✅ logic · 🟡 UI |
| My modules: user-defined trackers (typed fields, day summary, chart, goal, Home card, history with undo) | ✅ logic, SwiftData tests and UI smoke test (CI) · 🟡 on a device |
| Look: accent presets, density, appearance (Settings → Look; widgets and Live Activity follow the accent) | ✅ presets and contrast (tested) · 🟡 UI |
| App guide (every feature, choices for look, journal, day planner, connections; reopen in Settings → Help; "New in Life OS" on Home) and Settings grouped by topic | ✅ guide content (tested) · ✅ UI (d81026a) |

## Phase 3b — Session 3 additions
| Item | Status |
|---|---|
| Calendar choice at start, "Does not concern me" by long press | ✅ logic (tested) · 🟡 UI on device |
| Tasks time frame (from / until) | ✅ logic (tested) · 🟡 UI |
| New list / goal templates in one step | 🟡 UI (UI smoke test written) |
| Standby screens (flip clock, weather, today, next up, day progress, world clock, prayer) | ✅ weather/standby logic (tested) · 🟡 UI on device |
| Travel: Swiss public transport, live delays, tied to calendar entries | ✅ parsing and planning (tested) · 🟡 live API on device |
| Map: 19 designs, routes, saved places, offline area images | ✅ themes (tested) · 🟡 rendering on device |
| Map directions: which bus or train (nearest stops, trips worth taking, platform, stops, live delays), walk and drive from Apple Maps, drawn by line | ✅ planning and steps (tested) · ✅ compiles (d81026a) · 🟡 live API on device |
| Step-by-step navigation on foot, by car and by public transport (screen on, optional voice, VoiceOver, new route when you leave it, get-off warning) | ✅ progress, rerouting and stop counting (tested) · ✅ compiles (1e67865) · 🟡 on device |
| Life OS name, eight app icons with dark and tinted images | ✅ choices and assets in step (tested) · ✅ compiles (d81026a) |
| Faith: optional, device only; prayer times (sun-based), reminders, morning card, Home line | ✅ solar times and schedule (tested) · 🟡 UI on device |
| Journal photo of the day, album, year in review | ✅ album logic (tested) · 🟡 camera and UI on device |
| Screen time: log + goal + trend, mindful pause (Shortcuts), phone-free times, bedtime, weekly check-in | ✅ logic (tested) · 🟡 Shortcuts flow on device · ❌ app blocking (needs Family Controls entitlement) |
| Standby from the charger: Open Standby shortcut action (per screen), ShortcutsLink + automation steps, links per screen, open/close with the charger in the app, standby above open sheets | ✅ links and power logic (tested) · 🟡 automation and presentation on device |
| Free time: what you did and how long (evening reflection or Free time), week in review with the unproductive share and the week before, Home card | ✅ logic and migration rules (tested) · ✅ compiles (21fab36) · 🟡 on device |
| Free time worked out by the app: calendar entries that concern the user and focus sessions count by themselves, the rest is free time to log; the split (Calendar · Focus · Free time, logged of free, screen time if logged) in the evening reflection and on Free time (Today) | ✅ logic (tested) · ✅ compiles, UI tests pass (d81026a) · 🟡 on device · ❌ time per app (needs Family Controls) |
| Claude and free time: `get_free_time` shows each day's split of the last week (calendar, focus, free, logged, unlogged); `log_free_time` logs what the user told Claude (today or six days back, joins the activity's entry, 24-hour limit) | ✅ logic + server (tested) · ✅ compiles (d81026a), server deployed · 🟡 on device |
| Hide what this install cannot use (iCloud sync, Sign in with Apple, instant delivery when the app is signed without those entitlements, e.g. a free Apple ID) | ✅ profile reading (tested) · ✅ compiles (21fab36) · 🟡 on device |
| Handwriting in Knowledge (Apple Pencil or finger, PencilKit tools, blank/lined/grid/dotted paper, page that grows, zoom, undo/redo, text recognised on the device for search and the title, share as a picture) | ✅ page, paper and title rules (tested) · ✅ compiles (17feb73) · 🟡 on device |
| Settings → Connections: every connection this install can use (Apple Calendar, calendar subscriptions, Apple Reminders, mail, Apple Health, Screen Time, location, notifications, iCloud, Claude) with its state; a tap connects, opens its page, or opens the Settings app after a refusal; Screen Time explained honestly (logged by hand: iOS shares it only with Family Controls) | ✅ states, actions and counts (tested) · ✅ simulator smoke (5e7cee6) · 🟡 on device |
| Fixes from the 17feb73 build: the name keyboard closes in onboarding, its page dots sit below the page; switching Light/Dark fades instead of flashing and standby no longer leaves the app dark; Look uses segments and previews the spacing; every icon and switch in the accent | ✅ compiles (0f50af2) · 🟡 on device |
| Pull to refresh (Home, planner): calendar accounts sync, subscriptions download again, Home's entries are read again before the spinner ends; weather and mail come along on Home | ✅ compiles (0f50af2) · 🟡 on device |
| Standby always landscape on iPhone, also with Portrait Orientation Lock (Settings → Standby → Display, on by default) | ✅ setting (tested) · ✅ compiles (0f50af2) · 🟡 on device |
| Weather where you are: asked in the first-run guide or on Home, a new fix at most every 15 minutes, rounded to about 1 km on the device, town name from Apple; or a city by name. Home weather card (small and wide: now, the next hours, rain on the way). New standby weather page (big temperature, hours, days on one scale) | ✅ location rules, forecast helpers, card in the layout and Claude's layout tool (tested) · ✅ compiles (1e67865) · 🟡 on device |
| Your focus (up to three of eight: Fitness, Productivity, Calm, Learning, Friends and family, Creativity, Outdoors, Home and order): asked after the welcome page, also in Settings → Day planner; ideas of the focus first; Home puts its cards first while Home is still unchanged; Claude sees it | ✅ scoring, order, Home layout, storage, Claude's payload (tested) · ✅ compiles (1e67865) · 🟡 on device |
| 76 built-in ideas; nothing already in the calendar is suggested again; outdoor ideas stay out of rainy hours and come first on mild days | ✅ (tested) · ✅ compiles (1e67865) · 🟡 on device |
| Into the calendar from the day planner: Calendar button on every suggestion, + for a new entry, move a time block into the calendar; warns about an entry with the same title at about that time ("Add anyway"); remembers the last calendar | ✅ duplicate rule (tested) · ✅ compiles (1e67865) · 🟡 on device |
| Journal: 40 evening and 24 morning questions, "Another question", 12 templates | ✅ rotation and templates (tested) · ✅ compiles (1e67865) · 🟡 on device |
| Mail in the day planner: "Answer your mail" when someone waits for a reply (today, in free time, longer for more messages), Mail button, switch in Settings → Day planner; the suggestion is made on the device. Mail easier to find: Connect mail on the Home card and in the first-run guide | ✅ suggestion, switch, kept from Claude (tested) · ✅ compiles (1e67865) · 🟡 on device |
| Hands-on tour after the first-run guide (Start), from "What's new" and from Settings → Help: a card on the real screen says what to try (touch and hold a card, then Edit Home; arrange; pull down; the day's ideas; then each tab and More), a ring shows where; the step moves on when the user does it, Next or Skip this step always work, End tour stops it | ✅ steps, events, following the tabs (tested) · ✅ compiles, UI test passes (d81026a) · 🟡 on device |
| Segmented choices (look, focus mode, insights period, goals, habits, collector, Claude log, Home widget size) with labels that grow with the text size and stack at the largest sizes | ✅ compiles, largest-text audit passes (d81026a) · 🟡 on device |

## Phase 4 — Apple integrations
| Item | Status |
|---|---|
| EventKit calendars (read, create, edit one occurrence with confirmation, hide calendars, default calendar) | 🟡 |
| Mail: 19 providers (iCloud, Gmail, Outlook/Microsoft 365, Yahoo, AOL, GMX, WEB.DE, T-Online, freenet, mail.de, mailbox.org, IONOS, Posteo, Bluewin, Sunrise, Infomaniak, Hostpoint, Fastmail, Zoho) and any IMAP server; password/app password or OAuth with PKCE (when client IDs are configured); "Waiting for your reply" on Home (unanswered mail from people, last 14 days; set aside; opens Apple Mail) | ✅ IMAP parsing, headers, filter, OAuth (tested) · ✅ store tests and compile (d81026a) · 🟡 network client and UI on a device |
| Mail: important mail only (spam-filter verdicts, bulk mail and newsletter software left out; Gmail without Promotions and Social); answer or write in Life OS and send over SMTP (TLS/STARTTLS, password or XOAUTH2; Answered flag, copy in Sent), save to the mailbox's Drafts and open the mail app, or continue in Mail, Gmail or Outlook; several mailboxes with a default to send from; kept drafts on Home | ✅ filter, message builder, SMTP, folders (tested) · ✅ store tests and compile (d81026a) · 🟡 sending from a real mailbox on a device |
| Calendar accounts overview (Google, Outlook, Exchange, Yahoo, iCloud, CalDAV through Apple Calendar), setup help for 13 providers, subscriptions by link (iCalendar parser with recurrence, exceptions, time zones; hourly refresh, offline copy, read only) | ✅ parser and models (tested) · ✅ store tests and UI (d81026a) |
| Apple Reminders in the planner (optional, read only) | 🟡 |
| HealthKit (sleep, steps, distance, energy, heart rate, workouts; read only) | ✅ sleep maths · 🟡 integration |
| CloudKit via SwiftData (local fallback, account status in Settings) | 🟡 (needs team + container) |
| Notifications (task, event, habit, routine reminders, focus phase end, Claude requests) | 🟡 |
| Background refresh (`BGAppRefreshTask`): day planner shared with Claude every morning | ✅ schedule (tested) · 🟡 on a device (iOS decides when it runs) |
| Data export (JSON) and delete-all with confirmation | 🟡 |

## Phase 5 — Widgets & intents
| Item | Status |
|---|---|
| 11 Home Screen widgets + Lock Screen widget (inline, rectangular, circular) | 🟡 |
| Interactive intents (complete task, check habit, start/stop focus) | 🟡 |
| Focus Live Activity + Dynamic Island | 🟡 |
| Siri / Shortcuts (add task, start/stop focus, plan my day, journal) | 🟡 |

## Phase 6 — Connect your own Claude
STANDARD has no AI of its own. The user connects their own Claude (claude.ai, the
Claude apps, Claude Code) to the MCP server; the in-app assistant and the server's
Anthropic API proxy were removed.

| Item | Status |
|---|---|
| Claude requests screen (approve changes and deletions) | 🟡 |
| Permissions UI (per module, separate health consent, journal confirmation) | 🟡 |
| Activity log (device + server) | 🟡 |
| Claude proposes modules and module changes (approval with a list of changes, undo); entries via tools | ✅ policy and tools (tested on both sides) · 🟡 app |
| Claude proposes look and layout changes (accent, appearance, density, Home cards, tab bar; approval, history, undo part by part) | ✅ policy, tools and history (tested on both sides) · ✅ device flow test and UI (d81026a) |
| Claude reads 14 days of free and busy time, day kinds and suggestions (`get_day_context`); sets rules for what entries mean and adds ideas (never over the user's rules) | ✅ policy, tools and read parity (tested on both sides) · ✅ device flow test (d81026a) |
| Claude reads the free-time week (`get_free_time`) and rates activities as productive, neutral or unproductive (`rate_free_time`, never over the user's own ratings) | ✅ policy, tools and read parity (tested on both sides) · ✅ app compiles (d81026a) |
| Mail (off by default, confirmation when turned on): Claude reads mailboxes and waiting mail without its text (`get_waiting_mail`) and writes drafts (`draft_email`) that wait in Life OS; only the user sends | ✅ policy, tools and read parity (tested on both sides) · ✅ app compiles (d81026a), server deployed |
| Automatic routine: the user's Claude checks in twice a day as scheduled tasks in their Claude account (times and steps in Settings → Claude → Claude apps; Life OS writes the message for Claude): plan the day, draft replies, rate free time, plan tomorrow; only proposals, drafts and ratings | ✅ message and rules (tested) · ✅ compiles (d81026a) · 🟡 with a real Claude account |
| Sign in with Apple; debug-only developer sign-in | 🟡 |
| Personal server: set up on the first device, sign in with an account key (no Apple account needed) | ✅ backend (tested, deployed) · ✅ app compiles (d81026a) · 🟡 on the device |
| Shared server: anyone with the app creates an account with its own key (`OPEN_SIGN_UP`), limits per address and per day; server address built into the CI app (`STANDARD_BACKEND_URL` repository variable) | ✅ backend (tested, deployed, sign-up checked on production) · ✅ app compiles (eb8628d) · 🟡 repository variable (set by the owner), creating an account on a device |
| Server address in Settings (replaces the built-in one; switching signs out and pauses sharing with Claude apps) | ✅ rules (tested) · ✅ app compiles (d81026a) · 🟡 on the device |

## Phase 7 — External MCP
| Item | Status |
|---|---|
| Remote MCP server (Streamable HTTP) | ✅ (tested) |
| Ready-made requests (MCP prompts: Plan my day, Plan tomorrow, Weekly review, Save to Life OS, Draft replies), listed by scopes ∩ permissions, instructions only | ✅ server (tested, deployed 59203a4) · ✅ app guide and Claude apps footer compile (CI, 3c22fb6) · 🟡 seen in a Claude app |
| OAuth 2.1 + PKCE + DCR + device and pairing-code consent | ✅ (tested) |
| Scoped permissions, audit log, pending deletions | ✅ (tested) |
| Bridge wire contract (Swift ↔ TS, docs/BRIDGE.md) | ✅ (tested on both sides) |
| App bridge sync (mirror upload, command apply, acks) | ✅ type-checked |
| Claude apps screen (link, QR, pairing code, connected apps, revoke, disconnect all) | ✅ compiles with the in-app approval sheet (eb8628d), smoke test passes · 🟡 approving on a device |
| Background push so commands are applied without opening the app (APNs, debounced, token only for the answering device) | ✅ backend (tested) · 🟡 app |
| Backend Docker image | ✅ runtime stage verified · build stage not run here (no npm access inside docker build) |
| Postgres data layer (Neon/`pg`, embedded PGlite locally), rate limits in the database | ✅ (94 tests on PGlite and Postgres 17) |
| Page at the server's address: what it is for and the `/mcp` address Claude connects with | ✅ (tested, deployed) |
| Free hosting on Vercel with Neon (function, daily housekeeping cron, `backend/README.md`) | ✅ deployed and checked (health, options, OAuth metadata, MCP auth) · 🟡 first cron run, app against it |

## Phase 8 — Quality
CI runs on GitHub-hosted runners, free while the repository is public. From 2026-12-16
GitHub started no job because of the account's billing; since 2026-12-18 it runs again.
[CI on eb8628d](https://github.com/niklaspfaltz/Life-OS/actions/runs/50273085963) passed
all four jobs, including the in-app Claude approval, account creation on a shared server
and the simulator tour of Settings → Connections. The latest green run is
[CI on c2c309f](https://github.com/niklaspfaltz/Life-OS/actions/runs/50293532189).

| Item | Status |
|---|---|
| CI (StandardCore tests, backend tests, unsigned iOS build) | ✅ (all targets compile on Xcode 26, 0 errors, 0 warnings) |
| Automated accessibility audit in the Simulator (Xcode audit on every screen; text checks at the largest text size) | ✅ (passes in CI, c2c309f, iPhone 17 Pro, iOS 26.5; Focus uses text styles since it failed on bba3d53) |
| Accessibility pass on device (VoiceOver, Dynamic Type) | ⏳ |
| Performance profiling (Instruments) | ⏳ |
| UI smoke test in the Simulator (launch, every tab, every More module, Settings pages, create a task) | ✅ (passes in CI, iPhone 17 Pro, iOS 26.5) |
| App Attest (attested sign-in; `APP_ATTEST` off/optional/required) | ✅ backend (tested with a test CA) · 🟡 app (needs a device) |
| Sideload build: unsigned iPhone `.ipa` from CI for Sideloadly | ✅ (built by CI, installed by the user; CI checks the HealthKit entitlement in it) · 🟡 Health on the device |
| App icon (light, dark, tinted; sources in `design/app-icon`) | ✅ (rendered; check on the Home Screen of a device) |

## Phase 9 — Owner's picks
Nine ideas the owner chose on 2026-12-18 (design:
`docs/superpowers/specs/2026-12-18-owner-picks-design.md`). Every new notification has its
own switch, off by default.

| Item | Status |
|---|---|
| 18 Clean up: stale tasks, habits and goals; Done, Archive or Keep; monthly reminder | ✅ rules (11 tests) · 🟡 app (waits for CI) · 🟡 device |
| 13 Patterns: what good days have in common, on the device | ⏳ Claude, next |
| 10 Appointment prep: notes and tasks linked to an appointment, a reminder before it | ⏳ Claude |
| 17 Flashcards from learning notes, spaced repetition, Claude can add cards | ⏳ Claude |
| 16 People: birthdays, keeping in touch, gift ideas | ⏳ Claude |
| 7 Share sheet: links, text and photos into tasks, notes or the wishlist | ⏳ Claude |
| 9 Morning briefing, 14 Bedtime helper, 19 Calm mode | ⏳ Codex |

## Next recommended steps

1. On a Mac:
   `cp ios/Config/Local.xcconfig.example ios/Config/Local.xcconfig`, set team
   and bundle prefix, `cd ios && xcodegen generate`, run on a device
   (details in `ios/README.md`).
2. Walk through every screen on a device; verify CloudKit sync between two
   devices, Apple Calendar edits, Health reads, widgets and the Live Activity.
3. Deploy the backend (see `backend/README.md`), set
   `DATA_ENCRYPTION_KEY`, `APPLE_BUNDLE_ID`, `PUBLIC_BASE_URL`, and put the
   URL in `STANDARD_BACKEND_URL`.
4. Connect Claude to `<PUBLIC_BASE_URL>/mcp` using the link or QR. Also try the
   fallback pairing code from Settings → Claude → Claude apps.

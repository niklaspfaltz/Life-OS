# STANDARD — Project Plan

Status legend: ✅ done & verified (tests) · 🟡 implemented, not yet verified on device/Xcode · ⏳ not implemented yet

Verification note: development so far happened in a Linux cloud environment
without Xcode. `StandardCore` and the backend are compiled and tested there.
All other Swift code is syntax-checked (`swiftc -parse`) but has **not** been
type-checked or run until it is built in Xcode on macOS.

## Phase 0 — Inspection & planning
| Item | Status |
|---|---|
| Environment inspection | ✅ |
| ARCHITECTURE, DATA_MODEL, DESIGN_SYSTEM, SECURITY, PROJECT_PLAN, DEVELOPMENT_LOG | ✅ |

## Phase 1 — Foundation
| Item | Status |
|---|---|
| XcodeGen project (app + widget extension, entitlements, App Group, iCloud) | ⏳ |
| App entry, dependency container, tab navigation, deep links | ⏳ |
| Design system | ⏳ |
| Preferences / theme management | ⏳ |
| SwiftData schema + repositories | ⏳ |
| StandardCore domain package + tests | ✅ |

## Phase 2 — Core productivity
| Item | Status |
|---|---|
| Home dashboard (customisable sections) | ⏳ |
| Planner: day / week / month / agenda, event editor | ⏳ |
| Time blocking, conflict detection, free time, plan suggestion, reschedule | ✅ logic · ⏳ UI |
| Tasks: lists, views, subtasks, recurrence, search/filter/sort | ✅ logic · ⏳ UI |
| Habits: schedules, streaks, history, routines | ✅ logic · ⏳ UI |

## Phase 3 — Personal modules
| Item | Status |
|---|---|
| Journal (mood, gratitude, photos, tags, search, calendar browsing, lock) | ⏳ |
| Collector (categories, items, photos, grid/list, wishlist, stats) | ✅ stats · ⏳ UI |
| Knowledge (notes, kinds, tags, links, favorites) | ⏳ |
| Goals (milestones, progress, check-ins, linked tasks) | ⏳ |
| Focus (timer, pomodoro, history, categories) | ✅ state machine · ⏳ UI |

## Phase 4 — Apple integrations
| Item | Status |
|---|---|
| EventKit calendars (read, create, edit with confirmation, calendar selection) | ⏳ |
| EventKit reminders (optional display) | ⏳ |
| HealthKit (sleep, steps, heart rate, workouts) | ✅ sleep maths · ⏳ integration |
| CloudKit via SwiftData | ⏳ (needs Apple developer team + container) |
| Notifications (task/habit reminders, focus end) | ⏳ |

## Phase 5 — Widgets
| Item | Status |
|---|---|
| 10 Home Screen widgets, Lock Screen accessories | ⏳ |
| Interactive intents (complete task, check habit, start focus) | ⏳ |
| Focus Live Activity + Dynamic Island | ⏳ |

## Phase 6 — Claude in STANDARD
| Item | Status |
|---|---|
| Backend assistant endpoint (Anthropic SDK, manual tool loop) | ✅ (tested with a fake model client; no live API call made) |
| In-app assistant UI, local tool execution, approvals, audit | ⏳ |
| Permissions UI | ⏳ |

## Phase 7 — External MCP
| Item | Status |
|---|---|
| Remote MCP server (Streamable HTTP) | ✅ (tested) |
| OAuth 2.1 + PKCE + DCR + pairing-code consent | ✅ (tested) |
| Scoped permissions, audit log, pending deletions | ✅ (tested) |
| Bridge wire contract (Swift ↔ TS, docs/BRIDGE.md) | ✅ (tested on both sides) |
| App bridge sync (mirror upload, command apply) | ⏳ |
| Backend Docker image | ✅ runtime stage verified · build stage not run here (no npm access inside docker build) |

## Phase 8 — Quality
| Item | Status |
|---|---|
| Accessibility pass on device | ⏳ |
| Performance profiling (Instruments) | ⏳ |
| UI tests | ⏳ |
| App Attest for backend | ⏳ |

## Next recommended steps

1. On a Mac: `brew install xcodegen && cd ios && xcodegen generate`, set the
   development team and bundle prefix in `ios/Config/Base.xcconfig`, build,
   and fix any compile errors (the Swift UI layer has never been type-checked).
2. Run the app on a device; enable iCloud + HealthKit capabilities in the
   developer portal; verify CloudKit sync between two devices.
3. Deploy the backend (see `backend/README.md`), set `ANTHROPIC_API_KEY`,
   `DATA_ENCRYPTION_KEY`, `APPLE_BUNDLE_ID`, `PUBLIC_BASE_URL`.
4. Connect Claude Desktop / claude.ai to `<PUBLIC_BASE_URL>/mcp`.

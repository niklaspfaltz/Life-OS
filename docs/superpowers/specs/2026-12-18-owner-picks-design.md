# Owner's picks (December 2026): design

Approved by the owner in chat on 2026-12-18 ("ja mach das").

## Intent

The owner chose nine ideas from the list in `docs/agents/claude.md`: 7, 9, 10, 13, 14, 16, 17, 18
and 19. They should make Life OS more useful every day without adding noise. One rule from the
owner applies to all of them: **the user decides whether a feature sends notifications.**

## Who builds what

| Idea | Who | Why |
|---|---|---|
| 18 Clean up, 13 Patterns, 10 Appointment prep, 17 Flashcards, 16 People, 7 Share sheet | Claude, in this order | Mostly new code, little overlap with open work |
| 9 Morning briefing, 14 Bedtime helper, 19 Calm mode | Codex | They sit in Home, sleep and the morning, which Codex's PR #3 changes. If Codex does not start them, Claude takes them once PR #3 is in. |

Each of Claude's features ships as its own update with a CI build (and so a new `LifeOS-ipa`).

## Rules for every feature

- **Notifications:** every new kind has its own switch under Settings → Notifications and the
  same switch inside the feature. All are **off** by default. Times have sensible defaults the
  user can change.
- Notifications go through the existing planner (`NotificationScheduler`, `TimedReminder`):
  seven days ahead, earliest first, inside the 60-request budget iOS allows.
- Their settings live in a new preferences value with its own key, so stored notification
  settings never fail to load because a field was added (`load` falls back to defaults when
  decoding fails).
- Nothing is deleted without the user's confirmation. Archiving is reversible.
- Claude sees a feature only through a module the user allows, and every Claude action is in the
  audit log. Patterns and People stay on the iPhone; Claude does not see them.
- App text is English, short and plain; the design is minimal and works with Dynamic Type.
- Logic goes into StandardCore with tests (Linux); screens into StandardFeatures.
- Existing SwiftData models are not changed: new data gets new models in a new schema version.
- While PR #3 is open: avoid the files it changes where possible, and check
  `git merge-tree --write-tree origin/codex/daily-life-travel HEAD` before every push.

## The features

### 18 Clean up (Settings → Clean up)

- Finds open **tasks** that are more than 30 days overdue, or have no due date and were not
  changed for 60 days; **habits** that were due but not done for 30 days (and are at least 30
  days old); **goals** that are neither done nor archived and had no progress or change for
  60 days, or whose deadline passed more than 30 days ago.
- Each item says why it is listed ("Overdue since 3 Oct", "Not done for 45 days").
- Actions: tasks → Done or Keep; habits and goals → Archive or Keep. Keep hides the item for
  60 days. Nothing is deleted.
- Notification "Monthly clean-up": on the 1st at 10:00, only when something is listed.

### 13 Patterns (Insights)

- A good day is a day whose journal mood is Good or Great; other days are those with a lower
  mood. Days without a mood are left out. Window: the last 90 days.
- Compared: sleep the night before (only when Health is connected), focus minutes, share of
  habits done, tasks completed.
- A pattern is shown only with at least 5 good and 5 other days that have the value, and only
  when the difference is clear (a minimum gap per measure and a medium effect size).
- Wording says patterns, not causes. Computed on the iPhone; no notification; not shared with
  Claude.

### 10 Appointment prep

- Today nothing in the app links notes or tasks to an appointment (the field exists:
  `CalendarEventReference.linkedEntityRefs`). Appointments get a **Prep** section: link an
  existing note or task, or create a new one there.
- Links for calendar events are stored on `CalendarEventReference`; app events use the same
  model with their own identifier, so no model changes.
- Notification "Appointment prep": 30 minutes before (15, 30 or 60), only for appointments with
  prep. It names the appointment and counts notes and open tasks; tapping opens the appointment.

### 17 Flashcards (Knowledge → Cards)

- New model `Flashcard` (front, back, optional note, scheduling fields).
- In a learning note, every line written `Question :: Answer` becomes a card with **Make cards**;
  existing cards are not duplicated. Cards can also be added by hand.
- Claude can add cards with a new tool, `add_flashcards`, only when Knowledge may be changed. It
  is queued like every Claude write and logged; the app applies it. Claude cannot read cards in
  this version.
- Review: front, **Show answer**, then **Again**, **Good** or **Easy**. Intervals grow with each
  right answer (SM-2 style); at most 20 new cards a day.
- Notification "Flashcards": 19:00 (changeable), only on days with due cards.

### 16 People (new module)

- New model `Person`: name, birthday (day and month, year optional), "get in touch every 2, 4, 8
  or 12 weeks", last contact, gift ideas, note.
- Add by hand or pick from Contacts with the system picker: only the picked person's name and
  birthday are copied, and the app asks for no Contacts access.
- **Contacted today** sets the last contact. The list shows upcoming birthdays and who is due.
- Two notifications: "Birthdays" at 9:00 on the day, "Keep in touch" at 18:00 on the day it is
  due.
- Stays on the iPhone. Claude does not see it.

### 7 Share sheet

- "Life OS" in the share sheet. A link or text becomes a task or a note; a link or a photo goes
  to the wishlist (a Collector item marked wishlist, with the photo).
- The share extension writes a small file into the App Group; the app takes it in the next time
  it opens and then removes the file. The extension never opens the database.
- A third app target, like the widgets. Whether Sideloadly signs it with a free Apple ID is a
  check on the iPhone.
- No notification.

## Approaches considered

- **Clean up:** a list the user acts on (chosen) or automatic archiving (rejected: silent
  changes).
- **Patterns:** compare averages with clear thresholds (chosen); correlations across many
  measures (rejected: overclaims with little data); let Claude analyse (rejected: health and
  journal data would leave the device).
- **Appointment prep:** explicit links (chosen); guess related items from shared words
  (rejected: unreliable).
- **Flashcards:** SM-2 style intervals with three answers (chosen); Leitner boxes (simpler,
  cruder); Anki's four buttons (more than this minimal design needs).
- **People:** system contact picker (chosen: no permission); full Contacts access with sync
  (rejected: broad access).
- **Share sheet:** a file inbox in the App Group (chosen); the extension writing SwiftData
  directly (rejected: two processes writing one store); a detour through the server (rejected:
  needs the network and sends data to the server).

## Jobs for Codex

- **9 Morning briefing:** one notification at a time the user picks (default 7:30), off by
  default: the weather (the app's Open-Meteo forecast), the first appointment and the top three
  tasks, worked out when reminders are planned.
- **14 Bedtime helper:** "For 8 hours of sleep, go to bed by 23:10", from tomorrow's first
  appointment, a getting-ready time and a sleep goal (default 8 h). Shown in the evening and, if
  the user turns it on, as a notification before bedtime.
- **19 Calm mode:** a switch that makes Home show only the next appointment, three tasks and
  the habits.

## Left to the builder

The screens' layout and copy within the design system, the exact thresholds for Patterns, the
schema version numbers, and where a feature's switch sits inside its screen.

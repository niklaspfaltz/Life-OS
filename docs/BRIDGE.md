# STANDARD — Device bridge contract

The bridge lets external Claude clients (remote MCP) work with STANDARD data and still
keep the **device as the source of truth**. Three rules hold throughout:

* The app uploads a **mirror** of only the modules the user has allowed for external
  access.
* External write tools never change device data directly. They **queue commands**.
  The app pulls each command, validates it again with `ToolAuthorizer` and
  `ToolArgumentValidator`, applies or rejects it, and acknowledges it.
* The server encrypts everything it stores (AES-256-GCM). The associated data binds
  each record to its user, kind and id.

Code: `backend/src/bridge/*` (server) and `StandardCore/Bridge/BridgeModels.swift`
(app). Both are tested against this contract: `backend/test/bridge.test.ts` and
`StandardCoreTests/BridgeContractTests.swift`.

## Authentication

Every route needs a device session: `Authorization: Bearer <token>`. The app asks
`GET /v1/auth/options` which ways the server offers and gets the token from one of:

* `POST /v1/auth/claim` (personal server, first device only; the answer also carries
  the account key) or `POST /v1/auth/account-key {"accountKey": "XXXXX-…"}`;
* `POST /v1/auth/apple {"identityToken": "<Sign in with Apple JWT>"}`;
* in development, `POST /v1/auth/dev {"deviceId": "..."}`.

## Permissions — `GET/PUT /v1/bridge/permissions`

The body is `ClaudePermissions` as JSON. It is the same shape as the Swift type and
`backend/src/lib/permissions.ts`. Unknown or malformed values make the server fail
closed and treat everything as off. When a `PUT` narrows access, the server does two
things right away:

* it deletes mirrored records of modules that are no longer allowed (`purgedRecords`);
* it rejects open commands for modules that are no longer `readWrite`
  (`rejectedCommands`).

Health is mirrored only when `healthDataAuthorized` is `true` *and* its module level is
not `off`. Journal and Mail are mirrored only when their module level is not `off`. All
three default to `off`, also for saved settings from before a module existed.

## Mirror upload — `POST /v1/bridge/mirror`

```json
{
  "timeZoneIdentifier": "Europe/Berlin",
  "replaceModules": ["tasks"],
  "upserts": [{ "module": "tasks", "kind": "task", "id": "6A3C…", "updatedAt": "2026-06-10T07:00:00Z", "payload": { } }],
  "deletions": ["task:6A3C…", "period_summary:week:2026-06-08"]
}
```

* **`replaceModules`**: the server first deletes every mirrored record of each listed
  module, then applies `upserts`. A full resync of a module is therefore one request.
  Records that still carry an unconfirmed optimistic change, from a command in
  `pending`, are kept.
* **`upserts`**: at most 5000 per request. A record is rejected and listed in
  `rejected` in any of these cases:
  * its `kind` or `module` is not known to this server (a newer app; the rest of the
    upload still goes through, and the server takes the kind once it is updated);
  * its `kind` does not belong to its `module` (see the table below);
  * its module is not currently allowed.
  A record without the shape below (id, date, payload) fails the whole request.
* **`replaceModules`** naming a module the server does not know leaves it alone.
* **`deletions`**: `"kind:id"` strings. The reference is split at the **first** colon,
  so ids may contain colons. A kind the server does not know matches nothing.
* **ids**: must match `[A-Za-z0-9._:-]{1,64}`. App entities use their UUID. Apple
  Calendar events, whose EventKit identifiers are long and differ per occurrence, use
  `ek-` followed by the first 32 hex characters of
  `SHA-256(eventIdentifier + "|" + occurrenceStart ISO)`. The app keeps the reverse map
  locally.
* **`timeZoneIdentifier`**: stored. It is used to answer day-based questions such as
  "today" and "this week".

Response: `{ "upserted": n, "deleted": n, "rejected": [{ "kind", "id", "reason" }] }`.

When to upload: after local changes, debounced; when the app enters the background;
and as a full replace of each allowed module on launch. `DELETE /v1/bridge/mirror`
removes everything.

### Kinds and payloads

The payloads are plain JSON. Dates are ISO 8601 with an offset or `Z`. Day keys are
`YYYY-MM-DD` in the user's time zone. Omit unknown values rather than inventing them.

| kind | module | payload fields |
|---|---|---|
| `task` | tasks | `title`, `notes`, `dueDate` (ISO), `dueHasTime` (bool), `scheduledStart`, `priority` (`none`/`low`/`medium`/`high`), `isCompleted`, `completedAt`, `listName`, `tags` [string], `estimatedMinutes`, `createdAt` |
| `event` | calendar | `title`, `start`, `end`, `isAllDay`, `location`, `notes`, `source: "standard"`, `calendarName` |
| `external_event` | calendar | the same as `event`, plus `source: "apple"`. Changes to these always wait for confirmation in the app. Entries of calendars subscribed to by link are sent the same way (ids start with `ics-`); they are read only and changes to them are refused. |
| `daily_plan` | planner | `date` (day key), `blocks` [{ `title`, `start`, `end`, `kind` (`task`/`focus`/`break`/`personal`), `taskId`? }], `notes` |
| `habit` | habits | `name`, `schedule` { `type`: `daily`/`weekdays`/`timesPerWeek`, `weekdays`? (1 = Sunday … 7), `timesPerWeek`? }, `routine` (`morning`/`evening`/`anytime`), `category`, `isArchived`, `streak`, `isDoneToday`, `completionDays` [day key, last 365 days] |
| `journal_entry` | journal | `day`, `title`, `body`, `mood` (1–5), `gratitude` [string], `tags` |
| `collection_item` | collector | `name`, `brand`, `model`, `category`, `purchaseDate`, `purchasePrice` { `amount`, `currency` }, `rating`, `notes`, `isWishlist`, `isFavorite` |
| `note` | knowledge | `title`, `body`, `kind`, `tags`, `isFavorite`, `updatedAt`, `source` |
| `goal` | goals | `title`, `details`, `horizon` (`short`/`long`), `deadline` (day key), `progress` (0–1), `milestones` [{ `id`, `title`, `isCompleted` }], `completedAt` |
| `focus_session` | focus | `startedAt`, `endedAt`, `focusedSeconds`, `label`, `category`, `wasCompleted`, optional `taskId` when Tasks and Focus are both enabled |
| `custom_module` | custom | `name`, `symbol`, `fields` [{ `id`, `name`, `type` (`number`/`text`/`toggle`/`rating`/`date`/`choice`), `unit`?, `choices` (choice fields only), `required`, `minimum`?, `maximum`? }], `removedFields` (same shape, only when there are any), `primaryFieldId`, `aggregation`, `chart`, `showOnHome`, `dailyGoal`, `createdAt` |
| `custom_entry` | custom | `moduleId`, `date` (ISO), `day`, `values` { field id: value }, `note`. Only entries of the last 366 days are uploaded. |
| `health_day` | health | `day`, `sleep` { `asleepSeconds`, `inBedSeconds`, `bedtime`, `wakeTime`, `stages` { stage: seconds } }, `steps`, `activeEnergyKcal`, `exerciseMinutes`, `standHours`, `workouts` [{ `activity`, `start`, `durationMinutes`, `energyKcal`? }]. The id is the day key. |
| `period_summary` | insights | `period` (`week`/`month`), `start` (day key), plus the fields of `PeriodSummary` from `InsightsCalculator`. Ids: `week:2026-06-08`, `month:2026-06`. |
| `app_layout` | appearance | One record, id `current`: `mode` (`system`/`light`/`dark`), `accent` (preset id), `density` (`comfortable`/`compact`), `homeSections` [the Home cards shown, in order], `hiddenHomeSections`, `tabs` [the three tab-bar modules], `recentChanges` [{ `date`, `summary`, `changes` [string], `undone` }] (newest first, at most 10), `options` (every value `update_app_layout` accepts, with names; accents also with `description`, `light` and `dark` hex). |
| `day_context` | planner | One record per day for today and the next 13 days; the id is the day key. `date`, `weekday`, `kind` (`holiday`/`vacation`/`weekend`/`workday`/`schoolday`/`open`), `isFreeDay`, `freeBecause`, `activeHours` { `start`, `end` } (`HH:mm`), `entries` [{ `eventId`, `title`, `calendarName`, `start`, `end`, `isAllDay`, `isRecurring`, `category` (`work`/`school`/`vacation`/`holiday`/`appointment`/`flexible`), `classifiedBy` (`userRule`/`claudeRule`/`calendarName`/`keyword`/`markedFree`/`standard`), `blocksTime`, `ignoredBecause`? (`freeDay`: a recurring work or school entry on a holiday or during time off) }], `busy` [{ `start`, `end` }] and `free` [{ `start`, `end`, `minutes` }] within the active hours (free time of today from now on, each slot at least 15 minutes), `freeMinutes`. Today and tomorrow also carry `suggestions` [{ `id`, `kind` (`activity`/`task`/`habit`/`goal`), `refId`, `title`, `start`, `end`, `minutes`, `reason`, `category`? }]. `title`, `calendarName` and `freeBecause` only when the calendar module is allowed; task, habit and goal suggestions only when their module is allowed. |
| `planning_profile` | planner | One record, id `current`: `activeHours`, `morningPlanner`, `morningPlannerUntil` (`HH:mm`), `suggestTasks`, `rules` [{ `id`, `match` (`title`/`calendar`), `value`, `category`, `origin` (`user`/`claude`) }], `customIdeas` [{ `id`, `title`, `minutes`, `category`, `times`, `freeDaysOnly`, `origin`, `notInterested` }], `notInterested` [{ `id`, `title` }] (ideas the user turned down), `oftenPlanned` [{ `id`, `title`, `count` }] (at most 10), `options` (`categories`, `ideaCategories`, `timesOfDay`). |
| `free_time_entry` | freeTime | `date` (day key), `activity`, `minutes`, `createdAt`, `updatedAt`. What the user did in their free time, logged in the evening review or in Free time. Only entries of the last 84 days are uploaded. |
| `free_time_profile` | freeTime | One record, id `current`: `ratings` [{ `activity`, `rating` (`productive`/`neutral`/`unproductive`), `reason`?, `ratedBy` (`user`/`claude`), `updatedAt` }] (one per activity, matched without case, accents or extra spaces), `options` (`ratings`). |
| `free_time_day` | freeTime | One record per day of the last seven (id = day key), worked out by the app: `date`, `activeMinutes` (the active hours), `calendarMinutes` (entries that block time and concern the user), `focusMinutes`, `focus` [{ `label`, `minutes` }] (only with Claude's Focus access), `freeMinutes` (the rest). The local review also deducts recorded sleep and estimated event travel. Those intervals and screen time stay out of this record, so the local free time can be lower. `get_free_time` adds `loggedMinutes` and `unloggedMinutes` from the entries. |
| `mail_mailbox` | mail | One per mailbox that is on; the id is the account's UUID. `address`, `name`? (only when it differs from the address), `isDefault` (the mailbox the user sends from by default). |
| `mail_waiting` | mail | Mail that waits for the user's reply, as Life OS shows it (spam, newsletters, advertising and mail the user set aside are left out). Id `<account UUID>-<IMAP UID>`. `from` { `name`?, `email` }, `replyAddress`? (the Reply-To address), `subject`, `receivedAt`, `mailbox` (address), `unread`, `direct` (the user is in To). Never the message text. |
| `mail_draft` | mail | Drafts Claude wrote; the user's own drafts are never uploaded. `mailbox`?, `to` [{ `name`?, `email` }], `cc` (same), `subject`, `body`, `replyTo`? (the id of the `mail_waiting` record it answers), `note`?, `createdAt`, `updatedAt`. |

Health values are what Apple Health recorded. They are uploaded only after the user
has explicitly authorised sharing health data with Claude.

Mail records come from the mailboxes the user added in Life OS. The app reads only
headers (sender, subject, time, flags) and never downloads message text, so none can be
uploaded. They are uploaded only while the user allows Mail under Settings → Claude.

The day planner's records are computed on the device from STANDARD's own events,
Apple Calendar, the daily plans, open tasks, habits, goals and the planning profile.
The app rebuilds them on every upload: when it opens, after changes, and in a
background refresh (`BGAppRefreshTask` `standard.daily-refresh`). The app asks iOS to
run it no earlier than 04:30 the next morning or six hours after the last run,
whichever comes first. iOS decides when it actually runs, and does not run it while
the app is force-quit or Background App Refresh is off.
`get_day_context` tells Claude when the shared days run out instead of guessing.

## Commands — `GET /v1/bridge/commands`

Returns the open commands, oldest first:

```json
{ "commands": [{ "id": "…", "toolName": "create_task", "module": "tasks", "access": "create",
  "arguments": { "title": "Book train" }, "assignedEntityID": "6A3C…", "clientName": "Claude",
  "createdAt": "2026-06-10T10:00:00.123Z", "status": "pending" }] }
```

* `pending`: the user does not need to confirm. The app applies the command when it
  next syncs.
* `awaitingUser`: the app must ask the user first. This covers daily plans, Apple
  Calendar changes, new or changed custom modules (`create_custom_module`,
  `update_custom_module`), look and layout changes (`update_app_layout`) and
  `request_deletion`. These commands get no optimistic
  mirror record; the record appears once the user has approved and the app uploads it.
* For creates, `assignedEntityID` is the id the new entity **must** get. The server has
  already used it for an optimistic mirror record, so Claude can refer to the entity
  straight away. It is an upper-case UUID, the same spelling the app uploads, so the
  app's own record replaces the optimistic one instead of standing next to it.
* The day planner's writes, `set_availability_rule` and `add_activity_idea`, are
  `pending` but get no optimistic mirror record: what they change shows only in the
  days the app computes. The queued answer tells Claude that reads show the change
  after the app's next sync, instead of claiming they already do. On the device, a rule
  from Claude never replaces a rule the user made for the same title or calendar; the
  app rejects such a command and says so.
* `draft_email` is `pending` and gets an optimistic `mail_draft` record with the
  `assignedEntityID`, so `get_waiting_mail` shows the draft at once. Claude cannot send
  mail: the draft waits in Life OS under Drafts, and only the user sends it, from the app
  or after opening it in their mail app. The server and the app both check the
  recipients, that `from` names a shared mailbox and that `replyTo` names mail that waits.
  A reply defaults to the Reply-To or sender address, `Re:` and the mailbox the mail came
  to; a new mail to the default mailbox. A new draft for the same `replyTo` replaces
  Claude's earlier draft only while the user has not edited it.
* `rate_free_time` is `pending` and gets an optimistic `free_time_profile` record, so
  `get_free_time` shows the ratings at once. The server refuses ratings for activities
  not logged in the last 84 days and for activities the user rated themselves; the app
  checks the same again and never replaces a rating the user made.
* `log_free_time` is `pending` and gets an optimistic `free_time_entry` record, so
  `get_free_time` shows the time at once: time for an activity the day already has joins
  that entry (the result's `id` is the entry's), otherwise a new entry with the
  `assignedEntityID`. Only today and the six days before, and a day's entries together stay
  within 24 hours; the app checks the same again.

The app re-checks every command against its own current permissions and validator
before it applies anything.

## Acknowledgements — `POST /v1/bridge/commands/ack`

```json
{ "acks": [{ "commandID": "…", "status": "applied" }, { "commandID": "…", "status": "rejected", "message": "Task not found." }] }
```

* `applied` clears the record's pending marker. The app then uploads the record in its
  real state.
* `rejected` on a create removes the optimistic record. On updates, the app's next
  upload of the affected record corrects the mirror.
* Only `pending` and `awaitingUser` commands can be acknowledged. Repeated acks are
  ignored.

## Status, clients, audit

| Route | Purpose |
|---|---|
| `GET /v1/bridge/status` | `mirrorSyncedAt`, `commandsPulledAt`, `mirroredRecords` per module, `openCommands`, `connectedClients`, `pushEnabled` (APNs configured), `pushRegistered` (a device token is stored) |
| `PUT /v1/bridge/push-token`, `DELETE /v1/bridge/push-token` | `{ "token": "<hex>", "environment": "development" \| "production" }`: the APNs token of the device that answers Claude. When a command is queued the server sends it one background push (`content-available`, payload `{"standard":"commands"}`), debounced per user |
| `GET /v1/bridge/connect-requests/:id` | With the app ID from the QR or link, get `clientName`, `returnHost`, `isClaude`, `expiresAt` and requested modules with read/write flags |
| `POST /v1/bridge/connect-requests/:id` | Answer once with `{"allow":true,"scopes":["tasks:read"]}` or `{"allow":false,"scopes":[]}`. Returns 204. Unknown, answered or expired IDs return 404 |
| `POST /v1/bridge/pairing-code` | A single-use 8-character code (`ABCD-EFGH`), valid for 10 minutes, for the OAuth consent page |
| `GET /v1/bridge/clients`, `DELETE /v1/bridge/clients/:grantId` | List or revoke connected MCP clients |
| `GET /v1/bridge/audit` | Audit entries (tool, module, outcome; never content) and recent commands |
| `POST /v1/bridge/disconnect` | Turns external access off, revokes every grant, purges the mirror and rejects open commands |

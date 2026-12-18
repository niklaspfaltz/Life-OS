# STANDARD — Security & Privacy

Privacy is a product requirement, not a feature. This document lists the
threat model, the controls and where they are implemented.

## Data classification

| Class | Examples | Default exposure |
|---|---|---|
| Highly sensitive | Journal, Health (sleep, heart rate) | Device + user's iCloud only. Claude access **off** by default; health needs an extra explicit authorisation |
| Personal | Tasks, habits, goals, calendar, collection, notes, focus, custom modules | Device + iCloud. Claude access per module, chosen in Settings → Claude |
| Secrets | Backend session tokens, OAuth tokens | Keychain (device) / environment variables (server). Never logged, never sent to Claude |

## Controls

### Device

* Sessions tokens in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
* HealthKit: read-only, only the types listed in `HealthService.readTypes`;
  permission requested when the user opens Health, not at launch.
* EventKit: full access requested only when the user connects calendars;
  STANDARD never edits an external event without an explicit confirmation sheet.
  Google, Outlook, Exchange, Yahoo and CalDAV accounts come in through Apple
  Calendar (added in the iOS Settings app); STANDARD never sees their passwords.
* Calendar subscriptions by link (`.ics`/`webcal://`): HTTPS only (plain `http`
  and links with a user name or password are refused), fetched without cookies
  or cache, at most 5 MB. The link may contain a secret (Google's secret
  address), so it is kept in the Keychain on this device and never synced; the
  preferences hold only its host. Entries are read only: Claude's changes to
  them are refused. Removing a subscription deletes its link and cached copy
  and asks first.
* Mail (Settings → Mail): IMAP over TLS only (port 993 by default), read only —
  the inbox is opened with EXAMINE and headers fetched with BODY.PEEK, so nothing
  is marked read, moved, sent or deleted. Only sender, recipients, subject,
  time and list/automation headers are fetched, never message text. Passwords
  (often app passwords) and OAuth tokens are kept in the Keychain on this
  device and never synced; the mailbox list (server, address) is device-only
  preferences; the "waiting" preview is a file-protected cache on the device.
  None of it is sent to the backend or to Claude. OAuth (Google, Microsoft)
  uses the authorization code flow with PKCE as a public client in an
  ephemeral `ASWebAuthenticationSession`; client IDs come from the xcconfig
  and the providers are hidden when none is set. Removing a mailbox asks first
  and deletes its credentials and preview.
* Handwriting (Knowledge): the PencilKit drawing is stored with the note on
  the device and in the user's iCloud. Its text is recognised on the device
  with Vision; nothing is sent anywhere for that. The drawing and its text are
  not part of the bridge records, so Claude never sees them (Claude sees the
  note's title and typed text, as before), and like photos they are not in the
  JSON export. Sharing a page as a picture happens only from the share sheet.
  A drawing the device cannot read (written with a newer iOS) is shown as
  unreadable and never overwritten.
* Optional app lock with Face ID / passcode for the Journal (`JournalLock`).
* No third-party analytics or tracking SDKs.

### Claude permission model

| Operation | Rule |
|---|---|
| Read | Allowed only for modules the user enabled |
| Create / Update | Allowed only for enabled modules; validated against the tool's schema and domain rules; logged |
| Delete | Never executed directly. Creates a `PendingDeletion` the user approves in STANDARD |
| Health | Requires module toggle **and** explicit "share health data with Claude" authorisation |
| Journal | Independent toggle, off by default. The evening reflection is an ordinary journal entry and follows the same toggle |
| Look and layout | Like custom modules: on for new installs, off for installs that stored their permissions earlier. Claude can only pick from fixed presets (appearance, six accent colours, two densities, which Home cards show in which order, the three tab-bar modules). Every change waits for the user's approval, lists what changes, and can be undone part by part in Settings → Home & tab bar → Changes by Claude. No colours, fonts, code or screens of Claude's own |
| Custom modules | Like the other personal modules on a new install; off on an install that stored its permissions before the module existed, until the user turns it on. New modules and changes to a module always wait for the user's approval, show what changes, and can be undone; entries follow the module's level. A module is data (typed fields, chart, goal): Claude cannot add code, screens or network access |
| Day planning | Shared under the Planner module: for 14 days, which kind of day it is, busy and free times, and what each calendar entry means (work, school, time off, holiday, appointment, doesn't block). Entry titles, calendar names and holiday names go with it only when the Calendar module is allowed too; tasks, habits and goals appear among the suggestions only when their module is allowed. Claude can add rules for what entries mean and ideas for free time; both apply without a prompt, never change calendar entries, never override a rule the user made, and are listed with "set by Claude" in Settings → Planner → Day planner, where the user removes them |
| Free time | Its own module. On for new installs; off for installs that stored their permissions earlier, until the user turns it on. Claude reads the activities and minutes of the last 12 weeks (84 days) and the ratings, nothing else; journal text is not part of it. With read and write, Claude can rate activities as productive, neutral or unproductive, with a short reason. Ratings apply without a prompt, only for activities the user logged, never replace a rating the user made (server and device both refuse), and show "by Claude" next to the rating in Free time, where the user changes or removes them |

Enforced by `ToolAuthorizer` (StandardCore, on device, again before every
command is applied) and the MCP server (OAuth scopes ∩ current
permissions, re-checked per call). Every Claude action is written to
`AIActionLog` (device) and `audit_log` (server) and shown in
Settings → Claude → Activity.

### Backend

* TLS only (deploy behind HTTPS). HSTS is sent when `PUBLIC_BASE_URL` is https;
  `nosniff` and `no-referrer` are always sent.
* STANDARD runs no model and holds no Anthropic API key. Claude runs in the
  user's own Claude account and reaches STANDARD only through the MCP server.
* App authentication, then opaque random session tokens (32 bytes). Only
  SHA-256 hashes of tokens are stored.
  * Personal server (`OWNER_SIGN_IN`, the default without `APPLE_BUNDLE_ID`):
    the first device to call `POST /v1/auth/claim` becomes the owner and
    receives an account key (25 characters from a 32-character alphabet,
    125 random bits). The server keeps only its SHA-256 hash; the app keeps
    the key in the Keychain (this device only) and copies it to the clipboard
    only locally and for 2 minutes. Claiming is atomic (one owner, also under
    concurrent claims), sign-in attempts are limited to 10 per minute per
    address, and a new key invalidates the old one. Until the server is
    claimed, anyone who reaches it can claim it: claim it right after
    deploying (the Vercel address is random). A server someone else claimed
    shows up in the app as already set up; the fix is a new, empty database.
    Owner sign-in has no attestation step, so it cannot be combined with
    `APP_ATTEST=required`.
  * Shared server (`OPEN_SIGN_UP=1`): `POST /v1/auth/sign-up` creates an
    account with its own account key, kept and checked like the owner's. New
    accounts are limited to three an hour per address and
    `SIGN_UP_DAILY_LIMIT` a day for the whole server, so a script cannot fill
    the database. Every query is scoped to the signed-in account, as with Sign
    in with Apple. The person who runs the server holds `DATA_ENCRYPTION_KEY`
    and the database, so other people's shared data is readable to them; the
    app says that the server stores what is allowed for Claude. Approving a
    Claude connection in the app answers for the account signed in on that
    phone: someone could send a link or QR code of their own request, so the
    sheet says to approve only a connection you started, requests expire after
    ten minutes, and every grant shows in Claude apps and the activity log,
    where it can be revoked.
  * Sign in with Apple identity tokens are verified against Apple's JWKS
    (issuer, audience, expiry).
* OAuth 2.1 for MCP clients: authorization code + PKCE S256 mandatory,
  dynamic client registration (https or loopback redirect URIs only), exact
  redirect URI match, tokens bound to the `/mcp` resource (RFC 8707),
  short-lived codes (5 min, single use; a replayed code revokes the tokens it
  issued), access tokens 1 h, refresh tokens 30 days with rotation and reuse
  detection (reuse revokes the whole token family), revocation endpoint.
  The consent page uses a separate random app ID for its link and locally
  generated QR. The link carries no browser secret, account, token or server URL.
  A signed-in device can answer once within 10 minutes. The server checks scopes
  against the request and the user's current module permissions. Only the browser
  holding the original request can finish and receive a redirect. Check the return
  host and never approve a QR or link sent by someone else. The registered display
  name is supplied by the client. Disconnecting cancels uncollected answers.
  The fallback uses a pairing code generated in the app (8 chars,
  10 minutes, single use, rate-limited, at most 5 failed attempts per pending
  request). The consent page forbids framing (CSP `frame-ancestors 'none'`).
* Mirror records, queued commands, OAuth client data and APNs device
  tokens are encrypted at rest with AES-256-GCM (`DATA_ENCRYPTION_KEY`);
  the associated data binds each ciphertext to its user and record, so rows
  cannot be swapped between users. Disabling a module purges its mirror rows
  and rejects its queued commands; "Disconnect Claude" revokes every grant,
  purges the mirror and rejects open commands. `DELETE /v1/account` removes
  everything stored for the user.
* Every query is scoped by `user_id` derived from the token — never from input.
* Rate limits for sign-in, the consent page, the bridge and MCP are kept in
  the database, so they hold across server instances (Vercel functions). The
  OAuth endpoints keep the MCP SDK's own limits, which count per instance. The daily housekeeping
  call `GET /internal/prune` needs `CRON_SECRET` as a bearer token and is a
  404 otherwise. Switching the app to another server turns sharing with
  Claude apps off until the user allows it for the new server.
* Request bodies validated with zod. Tool arguments are validated against the
  catalog JSON schema with a port of the app's `ToolArgumentValidator`
  (unknown fields rejected), then by semantic checks (date formats, ranges,
  non-overlapping plan blocks).
* Rate limiting on sign-in, consent, bridge (60/min) and MCP
  (120/min) endpoints.
* Audit log of MCP tool calls and of permission/connection
  changes (tool, module, outcome, client) — never content.
* MCP prompts (ready-made requests) hold instructions only, never the user's data,
  and name only tools the connection has; data still flows only through tool calls,
  which are checked and logged.

### Data export and disconnection

* Settings → Your data → Export creates a JSON archive of all STANDARD entities
  (share sheet). Health and calendar data are not exported (they belong to
  Apple Health / Calendar).
* Settings → Claude → Disconnect revokes tokens and purges the server mirror.
* Settings → Your data → Delete all data (with confirmation) removes local
  and iCloud records.

## Known limitations / open items

* App Attest is optional and off by default (`APP_ATTEST`). When on, sign-in
  binds a Secure Enclave key verified against Apple's App Attestation root, so in
  `required` mode only the genuine app can open a session. Requests after
  sign-in are not individually asserted: the bridge and MCP endpoints are
  protected by the session and OAuth tokens. Apple's fraud-metric receipts are
  not checked.
* Rate limits live in the database, so every serverless instance counts against
  the same buckets; they are per address, which shared networks (NAT) share.
* Mirror encryption uses a single server key without rotation tooling;
  per-user key wrapping would limit blast radius further.
* Background pushes are best effort: iOS may defer them (Low Power Mode) and
  does not deliver them to a force-quit app; commands then wait until the app
  opens. The push carries no data, only a marker; the APNs device token is
  stored encrypted and only for the device that answers Claude.

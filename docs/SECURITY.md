# STANDARD — Security & Privacy

Privacy is a product requirement, not a feature. This document lists the
threat model, the controls and where they are implemented.

## Data classification

| Class | Examples | Default exposure |
|---|---|---|
| Highly sensitive | Journal, Health (sleep, heart rate) | Device + user's iCloud only. Claude access **off** by default; health needs an extra explicit authorisation |
| Personal | Tasks, habits, goals, calendar, collection, notes, focus | Device + iCloud. Claude access per module, chosen during onboarding of the assistant |
| Secrets | Backend session tokens, OAuth tokens, Anthropic API key | Keychain (device) / environment variables (server). Never logged, never sent to Claude |

## Controls

### Device

* Sessions tokens in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
* HealthKit: read-only, only the types listed in `HealthService.readTypes`;
  permission requested when the user opens Health, not at launch.
* EventKit: full access requested only when the user connects calendars;
  STANDARD never edits an external event without an explicit confirmation sheet.
* Optional app lock with Face ID / passcode for the Journal (`JournalLock`).
* No third-party analytics or tracking SDKs.

### Claude permission model

| Operation | Rule |
|---|---|
| Read | Allowed only for modules the user enabled |
| Create / Update | Allowed only for enabled modules; validated against the tool's schema and domain rules; logged |
| Delete | Never executed directly. Creates a `PendingDeletion` the user approves in STANDARD |
| Health | Requires module toggle **and** explicit "share health data with Claude" authorisation |
| Journal | Independent toggle, off by default |

Enforced by `ToolAuthorizer` (StandardCore, on device), the backend assistant
(tool list filtered per user), and the MCP server (OAuth scopes ∩ current
permissions, re-checked per call). Every Claude action is written to
`AIActionLog` (device) and `audit_log` (server) and shown in
Settings → Claude → Activity.

### Backend

* TLS only (deploy behind HTTPS). HSTS is sent when `PUBLIC_BASE_URL` is https;
  `nosniff` and `no-referrer` are always sent.
* Anthropic API key only in `ANTHROPIC_API_KEY` env var; never returned to clients.
* App authentication: Sign in with Apple identity token verified against
  Apple's JWKS (issuer, audience, expiry), then opaque random session tokens
  (32 bytes). Only SHA-256 hashes of tokens are stored.
* OAuth 2.1 for MCP clients: authorization code + PKCE S256 mandatory,
  dynamic client registration (https or loopback redirect URIs only), exact
  redirect URI match, tokens bound to the `/mcp` resource (RFC 8707),
  short-lived codes (5 min, single use; a replayed code revokes the tokens it
  issued), access tokens 1 h, refresh tokens 30 days with rotation and reuse
  detection (reuse revokes the whole token family), revocation endpoint.
  User consent requires a pairing code generated in the app (8 chars,
  10 minutes, single use, rate-limited, at most 5 failed attempts per pending
  request). The consent page forbids framing (CSP `frame-ancestors 'none'`).
* Mirror records, queued commands, OAuth client data and assistant
  conversations are encrypted at rest with AES-256-GCM (`DATA_ENCRYPTION_KEY`);
  the associated data binds each ciphertext to its user and record, so rows
  cannot be swapped between users. Disabling a module purges its mirror rows
  and rejects its queued commands; "Disconnect Claude" revokes every grant,
  purges the mirror and rejects open commands. `DELETE /v1/account` removes
  everything stored for the user.
* Every query is scoped by `user_id` derived from the token — never from input.
* Request bodies validated with zod. Tool arguments are validated against the
  catalog JSON schema with a port of the app's `ToolArgumentValidator`
  (unknown fields rejected), then by semantic checks (date formats, ranges,
  non-overlapping plan blocks).
* Rate limiting on sign-in, consent, bridge (60/min), assistant and MCP
  (120/min) endpoints.
* Audit log of MCP and assistant tool calls and of permission/connection
  changes (tool, module, outcome, client) — never content.

### Data export and disconnection

* Settings → Data → Export creates a JSON archive of all STANDARD entities
  (share sheet). Health and calendar data are not exported (they belong to
  Apple Health / Calendar).
* Settings → Claude → Disconnect revokes tokens and purges the server mirror.
* Settings → Data → Delete all STANDARD data (with confirmation) removes local
  and iCloud records.

## Known limitations / open items

* App Attest is optional and off by default (`APP_ATTEST`). When on, sign-in
  binds a Secure Enclave key verified against Apple's App Attestation root, and
  assistant requests carry assertions over method, path and body with an
  increasing counter. Apple's fraud-metric receipts are not checked. The bridge
  and MCP endpoints are protected by the session and OAuth tokens only.
* Rate limiting is in-process (single instance). Use a shared store if scaled out.
* Mirror encryption uses a single server key without rotation tooling;
  per-user key wrapping would limit blast radius further.
* Background pushes are best effort: iOS may defer them (Low Power Mode) and
  does not deliver them to a force-quit app; commands then wait until the app
  opens. The push carries no data, only a marker; the APNs device token is
  stored encrypted and only for the device that answers Claude.
* Server-side refusal fallback is enabled for the in-app assistant
  (`fallbacks: "default"`): if the primary model declines, the API may answer
  with its fallback model; the response reports which model answered.

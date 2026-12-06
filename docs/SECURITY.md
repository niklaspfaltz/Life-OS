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

* TLS only (deploy behind HTTPS). HSTS header set.
* Anthropic API key only in `ANTHROPIC_API_KEY` env var; never returned to clients.
* App authentication: Sign in with Apple identity token verified against
  Apple's JWKS (issuer, audience, expiry), then opaque random session tokens
  (32 bytes). Only SHA-256 hashes of tokens are stored.
* OAuth 2.1 for MCP clients: authorization code + PKCE S256 mandatory,
  dynamic client registration, exact redirect URI match, short-lived codes
  (5 min, single use), access tokens 1 h, rotating refresh tokens, revocation.
  User consent requires a pairing code generated in the app (8 chars,
  10 minutes, single use, rate-limited).
* Bridge mirror encrypted at rest with AES-256-GCM (`DATA_ENCRYPTION_KEY`);
  disabling a module purges its mirror rows; "Disconnect Claude" purges all
  mirror data, commands and tokens for the user.
* Every query is scoped by `user_id` derived from the token — never from input.
* Tool inputs validated with Zod; unknown fields rejected.
* Rate limiting on auth, pairing and assistant endpoints.
* Audit log of MCP and assistant tool calls (tool, module, access, outcome, client).

### Data export and disconnection

* Settings → Data → Export creates a JSON archive of all STANDARD entities
  (share sheet). Health and calendar data are not exported (they belong to
  Apple Health / Calendar).
* Settings → Claude → Disconnect revokes tokens and purges the server mirror.
* Settings → Data → Delete all STANDARD data (with confirmation) removes local
  and iCloud records.

## Known limitations / open items

* App Attest / DeviceCheck for backend requests is not yet implemented.
* Rate limiting is in-process (single instance). Use a shared store if scaled out.
* Mirror encryption uses a single server key; per-user key wrapping would
  limit blast radius further.

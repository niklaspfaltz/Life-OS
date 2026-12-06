# STANDARD backend

The server side of STANDARD. It does three things and nothing else:

1. **In-app assistant proxy** (`/v1/assistant`). Holds the Anthropic API key, so the
   key never ships in the app, and runs a manual tool loop. Claude asks for tools, the
   app runs them on the device against local data, and the app sends the results back.
2. **Remote MCP server** (`/mcp`) for Claude Desktop, claude.ai and other MCP clients.
   It uses OAuth 2.1 with PKCE, dynamic client registration, a pairing-code consent
   page, scoped permissions and an audit log.
3. **Device bridge** (`/v1/bridge`). The app uploads an encrypted mirror of the modules
   the user has allowed external Claude clients to see. It then pulls the changes those
   clients requested and applies them on the device. The device stays the source of
   truth. See [`docs/BRIDGE.md`](../docs/BRIDGE.md).

Stack: Node ≥ 22.13, Express 5, built-in `node:sqlite`, zod, jose,
`@modelcontextprotocol/sdk`, `@anthropic-ai/sdk`. There is no external database to run.

## Run locally

```sh
cd backend
npm ci
cp .env.example .env
# fill DATA_ENCRYPTION_KEY (openssl rand -base64 32); set DEV_AUTH=1 for local sign-in
npm run dev          # compiles, watches, restarts; reads .env
npm test             # vitest: OAuth, MCP, bridge, assistant, policy parity, time zones
npm run typecheck
```

`DEV_AUTH=1` enables `POST /v1/auth/dev {"deviceId": "..."}` so the iOS Simulator
can sign in without Sign in with Apple. The server refuses to start with it in
production.

## Configuration

Every setting is an environment variable; [`.env.example`](.env.example) documents
each one. Required:

| Variable | Purpose |
|---|---|
| `PUBLIC_BASE_URL` | Public https origin. The OAuth issuer is this URL and the MCP endpoint is `<url>/mcp`. |
| `DATA_ENCRYPTION_KEY` | 32 random bytes (base64). Encrypts mirrored records, commands, OAuth client data and conversations with AES-256-GCM. |
| `APPLE_BUNDLE_ID` | The app's bundle id. It is the audience checked on Sign in with Apple tokens. Required in production. |
| `ANTHROPIC_API_KEY` | Enables the in-app assistant. Without it `/v1/assistant` answers `503` and everything else works. |

Optional:

| Variable | Purpose |
|---|---|
| `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY` | An APNs auth key (Apple Developer → Keys → Apple Push Notifications service). With it the server wakes the device that answers Claude with a background push when a Claude app queues a change. `APNS_PRIVATE_KEY` is the `.p8` file's contents (newlines as `\n`) or its base64. Set all three or none. |
| `APNS_TOPIC` | Push topic, defaults to `APPLE_BUNDLE_ID`. |
| `APP_ATTEST` | `off` (default), `optional` or `required`. See *App Attest* below. Needs `APPLE_BUNDLE_ID` and `APPLE_TEAM_ID`. |
| `APPLE_TEAM_ID` | Your 10-character Apple Developer Team ID; defaults to `APNS_TEAM_ID`. |
| `APP_ATTEST_ALLOW_DEVELOPMENT` | `1` accepts attestations from development builds (installed from Xcode). Keep `0` for App Store and TestFlight builds. |
| `APP_ATTEST_ROOT_CA` | PEM override of Apple's App Attestation root CA. The bundled one is used otherwise; set this only if Apple publishes a new root. |

### App Attest

With App Attest on, the server checks that requests come from the genuine STANDARD
app on a real Apple device:

1. At sign-in the app asks for a one-time challenge (`POST /v1/auth/attest-challenge`,
   valid 5 minutes), creates a new key in the Secure Enclave and has Apple attest it
   over that challenge. The server verifies the attestation against Apple's App
   Attestation root CA: the certificate chain, the nonce, the key id, the app id
   (`<Team ID>.<bundle id>`), the environment and a zero counter. It then binds the
   key to the new session.
2. Every request that spends assistant credits (`POST /v1/assistant/conversations`
   and `…/turns`) from an attested session carries an assertion
   (`X-Standard-Assertion`) over the method, path and exact body. Its counter must
   increase, so a captured request cannot be replayed or altered.
3. Signing out removes the key; deleting the account removes all of them.

`optional` accepts devices that cannot attest (simulators, some older devices) and
records nothing for them; once a session has a key, its assistant requests must be
asserted. `required` refuses sign-ins without a valid attestation and assistant
requests from sessions without a key. The app needs the *App Attest* capability on
its App ID (Apple Developer → Identifiers). Apple's fraud-metric receipt check is
not used.

The assistant defaults to `ANTHROPIC_MODEL=claude-opus-5-5` with adaptive thinking
and `ASSISTANT_EFFORT=medium`. Requests opt into the server-side refusal fallback
(`fallbacks: "default"`). If the primary model declines a request, the API may
answer with the fallback model, and the response reports which model answered.

## Deploy

Build the image from the **repository root**, so the shared tool catalog is included:

```sh
docker build -f backend/Dockerfile -t standard-backend .
docker run -p 8787:8787 -v standard-data:/data \
  -e PUBLIC_BASE_URL=https://standard.example.com \
  -e APPLE_BUNDLE_ID=com.example.standard \
  -e DATA_ENCRYPTION_KEY=... -e ANTHROPIC_API_KEY=... \
  standard-backend
```

- Put it behind TLS (Caddy, a load balancer, Fly.io, Render, …). Set `TRUST_PROXY=1`
  when there is one proxy in front.
- Keep `/data` on a persistent volume. It holds the SQLite database.
- Run **one** instance. Rate limits are kept in memory, and SQLite expects a single
  writer.
- Back up the volume and keep `DATA_ENCRYPTION_KEY` in a secret store. Without the
  key the stored data cannot be read.

## Connect Claude (remote MCP)

1. In the app, open **Settings → Claude**. Turn on *External Claude access*, choose
   the modules and access levels, then tap **Connect a Claude client**. The app shows
   an 8-character pairing code, valid for 10 minutes.
2. In Claude, add a custom connector with the URL `https://<your-host>/mcp`:
   - **claude.ai / Claude Desktop**: Settings → Connectors → Add custom connector.
   - **Claude Code**: `claude mcp add --transport http standard https://<your-host>/mcp`.
3. Claude opens the STANDARD consent page. Enter the pairing code and review the
   requested modules. Health and journal start unchecked. Then approve.

The tools a client sees are the intersection of the OAuth scopes it was granted and
the app's current permissions, and that intersection is re-read on every request.
Turning a module off in the app hides its tools right away and purges its mirrored
data. **Settings → Claude → Connected clients** revokes one client. *Disconnect all*
revokes every token, clears the mirror and turns external access off.

## Endpoints

| Path | Auth | Purpose |
|---|---|---|
| `GET /health` | – | Liveness |
| `/.well-known/oauth-authorization-server`, `/.well-known/oauth-protected-resource/mcp` | – | OAuth metadata (RFC 8414, RFC 9728) |
| `POST /register`, `GET /authorize`, `POST /token`, `POST /revoke` | OAuth | DCR, authorization code + PKCE, refresh rotation, revocation |
| `GET/POST /oauth/consent` | pending request + pairing code | Consent page |
| `POST /mcp` | Bearer (OAuth) | MCP Streamable HTTP, stateless JSON responses |
| `POST /v1/auth/apple`, `POST /v1/auth/dev`, `POST /v1/auth/logout` | – / session | Device sessions (90 days) |
| `POST /v1/auth/attest-challenge` | – | One-time App Attest challenge (404 when `APP_ATTEST=off`) |
| `/v1/bridge/*` | device session | Permissions, mirror, commands, status, pairing code, clients, audit, disconnect |
| `/v1/assistant/*` | device session | Conversations and turns |
| `DELETE /v1/account` | device session | Deletes the user and everything stored for them |

## Security properties

Each of these is covered by tests in `test/`:

- Authorization codes are single use. Replaying one revokes the tokens issued from it.
  Refresh tokens rotate, and reusing an old one revokes the whole family.
- Tokens are bound to the `/mcp` resource (RFC 8707). Redirect URIs must be https
  or loopback.
- Consent requires a pairing code from the signed-in app. A pending request allows
  at most 5 failed attempts. The consent page sends `frame-ancestors 'none'`.
- Nothing is deleted directly. `request_deletion` waits for approval in the app.
  Daily plans and Apple Calendar changes also wait for the user.
- The server stores only what the user allowed and encrypts it at rest. Health and
  journal data are mirrored only when explicitly authorised.
- The audit log records tool names and outcomes, never content.
- With App Attest on, attestations must chain to Apple's root and match a one-time
  challenge, the app id and the key; assertions must cover the exact request and
  carry an increasing counter (tested with a test CA in `test/fixtures`).

Known limitations: background pushes are best effort (iOS may defer them), so a
command can still wait until the app opens. There is a single encryption key with
no rotation tooling. App Attest is off unless configured, and Apple's fraud-metric
receipts are not checked.

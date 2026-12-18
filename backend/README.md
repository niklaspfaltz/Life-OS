# STANDARD backend

The server side of STANDARD. STANDARD has no AI of its own: you connect **your own
Claude** (claude.ai, the Claude apps, Claude Code or any MCP client) and decide in the
app what it may see and change. The server does two things and nothing else, and it
holds no Anthropic API key:

1. **Remote MCP server** (`/mcp`) for Claude Desktop, claude.ai and other MCP clients.
   It uses OAuth 2.1 with PKCE, dynamic client registration, a pairing-code consent
   page, scoped permissions and an audit log.
2. **Device bridge** (`/v1/bridge`). The app uploads an encrypted mirror of the modules
   the user has allowed external Claude clients to see. It then pulls the changes those
   clients requested and applies them on the device. The device stays the source of
   truth. See [`docs/BRIDGE.md`](../docs/BRIDGE.md).

Stack: Node ≥ 22.13, Express 5, Postgres (`pg`), zod, jose, `@modelcontextprotocol/sdk`.
Without a Postgres server it runs on an embedded Postgres (PGlite) in a local
directory, so local development needs no database server. It runs as a long-lived
Node server (Docker) or as a Vercel function with a free Neon database; see
*Deploy*.

## Run locally

```sh
cd backend
npm ci
cp .env.example .env
# fill DATA_ENCRYPTION_KEY (openssl rand -base64 32); set DEV_AUTH=1 for local sign-in
npm run dev          # compiles, watches, restarts; reads .env
npm test             # vitest on an in-memory PGlite: OAuth, MCP, bridge, sign-in, App Attest, parity
npm run typecheck
TEST_DATABASE_URL=postgres://… npm run test:postgres   # the same tests against a Postgres server
```

`DEV_AUTH=1` enables `POST /v1/auth/dev {"deviceId": "..."}` so the iOS Simulator
can sign in without an account key or Apple. The server refuses to start with it in
production.

## Signing in from the app

The app asks the server which ways it offers (`GET /v1/auth/options`):

- **Personal server (account key)**, on by default when `APPLE_BUNDLE_ID` is not
  set (`OWNER_SIGN_IN`). The first device that taps *Set up this server* becomes its
  owner and receives an **account key** (25 letters and digits, shown once and kept in
  that device's Keychain). Every other device, or the same one after signing out,
  signs in with that key. Settings → Account → Account key shows it and can replace
  it. Works with every build of the app, including one installed with a free Apple ID.
- **Shared server** with `OPEN_SIGN_UP=1` (needs the account-key sign-in): anyone
  with the app taps *Create account* and gets an account of their own with its own
  account key. New accounts are limited to three an hour per address and
  `SIGN_UP_DAILY_LIMIT` (default 50) a day for the whole server. Build the server's
  address into the app (`STANDARD_BACKEND_URL`, in CI the repository variable of
  that name) so nobody has to type it.
- **Sign in with Apple** when `APPLE_BUNDLE_ID` is set. Needs an App Store or
  TestFlight build of the app; each Apple ID gets its own account.
- **Development sign-in** with `DEV_AUTH=1` (never in production).

## Configuration

Every setting is an environment variable; [`.env.example`](.env.example) documents
each one. Empty values count as not set. Required:

| Variable | Purpose |
|---|---|
| `PUBLIC_BASE_URL` | Public https origin. The OAuth issuer is this URL and the MCP endpoint is `<url>/mcp`. On Vercel it defaults to the project's production domain. |
| `DATA_ENCRYPTION_KEY` | 32 random bytes (base64). Encrypts mirrored records, commands, OAuth client data and push tokens with AES-256-GCM. |
| `DATABASE_URL` | A Postgres connection string (on Vercel, Neon's pooled one). Required on Vercel; elsewhere the server uses the embedded database in `DATABASE_PATH` (default `./data/pglite`) without it. |

Optional:

| Variable | Purpose |
|---|---|
| `OWNER_SIGN_IN` | `1` offers the personal-server sign-in with an account key (see *Signing in from the app*). Defaults to `1` when `APPLE_BUNDLE_ID` is not set. |
| `OPEN_SIGN_UP` | `1` makes a shared server: anyone with the app can create an account with its own account key. Needs `OWNER_SIGN_IN`. |
| `SIGN_UP_DAILY_LIMIT` | New accounts per day for the whole server when `OPEN_SIGN_UP=1` (default 50). |
| `APPLE_BUNDLE_ID` | The app's bundle id, the audience checked on Sign in with Apple tokens. Turns on Sign in with Apple. Production needs this or `OWNER_SIGN_IN=1`. |
| `CRON_SECRET` | Secret of the daily housekeeping call `GET /internal/prune` (Vercel Cron sends it as a bearer token). Without it the endpoint does not exist. |
| `TRUST_PROXY` | Number of proxies in front of the server, for client addresses in rate limits. Defaults to 1 on Vercel, otherwise 0. |
| `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY` | An APNs auth key (Apple Developer → Keys → Apple Push Notifications service). With it the server wakes the device that answers Claude with a background push when a Claude app queues a change. `APNS_PRIVATE_KEY` is the `.p8` file's contents (newlines as `\n`) or its base64. Set all three or none. |
| `APNS_TOPIC` | Push topic, defaults to `APPLE_BUNDLE_ID`. |
| `APP_ATTEST` | `off` (default), `optional` or `required`. See *App Attest* below. Needs `APPLE_BUNDLE_ID` and `APPLE_TEAM_ID`. |
| `APPLE_TEAM_ID` | Your 10-character Apple Developer Team ID; defaults to `APNS_TEAM_ID`. |
| `APP_ATTEST_ALLOW_DEVELOPMENT` | `1` accepts attestations from development builds (installed from Xcode). Keep `0` for App Store and TestFlight builds. |
| `APP_ATTEST_ROOT_CA` | PEM override of Apple's App Attestation root CA. The bundled one is used otherwise; set this only if Apple publishes a new root. |

### App Attest

With App Attest on, the server checks that sessions are opened by the genuine
STANDARD app on a real Apple device:

1. At sign-in the app asks for a one-time challenge (`POST /v1/auth/attest-challenge`,
   valid 5 minutes), creates a new key in the Secure Enclave and has Apple attest it
   over that challenge. The server verifies the attestation against Apple's App
   Attestation root CA: the certificate chain, the nonce, the key id, the app id
   (`<Team ID>.<bundle id>`), the environment and a zero counter. It then binds the
   key to the new session.
2. Signing out removes the key; deleting the account removes all of them.

`optional` accepts devices that cannot attest (simulators, some older devices) and
records nothing for them. `required` refuses sign-ins without a valid attestation,
so only the genuine app can open a session. The app needs the *App Attest* capability on
its App ID (Apple Developer → Identifiers). Apple's fraud-metric receipt check is
not used.

## Deploy

### Vercel with Neon (free)

[`vercel.json`](vercel.json) holds the build, one function for every path
(`api/index.js`), the region and a daily cron job.

1. In Vercel, add a project from this repository with **Root Directory** `backend`.
2. Storage → create a **Neon** Postgres database (free plan) and connect it to the
   project. That sets `DATABASE_URL`.
3. Settings → Environment Variables (Production):
   - `DATA_ENCRYPTION_KEY`: `openssl rand -base64 32`, marked sensitive.
   - `CRON_SECRET`: `openssl rand -hex 32`, marked sensitive.
   - `NODEJS_HELPERS=0`: Express parses requests itself, without Vercel's Node.js helpers.
   - `NODE_ENV=production`.
   - `PUBLIC_BASE_URL` only for a custom domain; otherwise the production domain is used.
4. Deploy, then open `https://<project>.vercel.app/health`. It answers
   `{"ok":true,…,"database":"postgres"}`.
5. Right away, in the app: Settings → Account → Server, enter the address, tap
   **Set up this server** and save the account key (see *Security properties*).

Keep Deployment Protection at its default, which protects preview deployments but not
the production domain: Claude has to reach `/mcp`. The schema is created on the first
request. Instances come and go, so everything that must last is in Postgres:
sessions, OAuth state, the mirror, the command queue and rate limits.

### Docker

Build the image from the **repository root**, so the shared tool catalog is included:

```sh
docker build -f backend/Dockerfile -t standard-backend .
docker run -p 8787:8787 -v standard-data:/data \
  -e PUBLIC_BASE_URL=https://standard.example.com \
  -e DATA_ENCRYPTION_KEY=... \
  standard-backend
```

- Put it behind TLS (Caddy, a load balancer, Fly.io, Render, …). Set `TRUST_PROXY=1`
  when there is one proxy in front.
- Without `DATABASE_URL`, keep `/data` on a persistent volume: it holds the embedded
  database, and only **one** instance may use it. With `DATABASE_URL` you can run
  several instances.
- Back up the database and keep `DATA_ENCRYPTION_KEY` in a secret store. Without the
  key the stored data cannot be read.
- Expired sessions, codes and tokens are removed every hour by the server itself.

## Connect Claude (remote MCP)

1. In the app, open **Settings → Claude** and choose the modules and access levels.
   Then open **Claude apps**, sign in if asked, turn on *Allow Claude apps* and copy
   the connector address.
2. In Claude, add a custom connector with the URL `https://<your-host>/mcp`:
   - **claude.ai / Claude Desktop**: Settings → Connectors → Add custom connector.
   - **Claude Code**: `claude mcp add --transport http standard https://<your-host>/mcp`.
3. On the consent page, tap **Allow in Life OS** or scan the QR code with the
   iPhone camera. Only approve a connection you started. Check the return host,
   choose access per module in Life OS and return to the browser within 10 minutes.
   The page finishes automatically, with a Continue button if scripts are disabled.
4. If the link does not open, choose **Use a pairing code instead** on the page.
   Tap **Create pairing code** in Claude apps. Enter the single-use code in the
   browser and review the scopes. Health, Journal and Mail start unchecked.

The tools a client sees are the intersection of the OAuth scopes it was granted and
the app's current permissions, and that intersection is re-read on every request.
Turning a module off in the app hides its tools right away and purges its mirrored
data. In **Settings → Claude → Claude apps**, swiping a connected app disconnects
it. *Disconnect all Claude apps* revokes every token, clears the mirror and turns
access for Claude apps off.

The server also offers ready-made requests (MCP prompts). In claude.ai and Claude
Desktop they are under **+ → Connectors → Life OS**: *Plan my day*, *Plan tomorrow*,
*Weekly review*, *Save to Life OS* (files what you type as a task, a note, a
collection item or a tracker entry) and *Draft replies*. A prompt is listed only
when the connection has every tool it needs, and its text names only tools the
connection has. Prompts hold instructions, never data: Claude still reads and
writes through the tools (`src/mcp/prompts.ts`).

A client keeps the scopes it was granted. When a new module appears in the app
(for example *My modules*, scopes `custom:read` and `custom:write`, or *Look and
layout*, scopes `appearance:read` and `appearance:write`), a client
connected before it does not see its tools: turn the module on in
**Settings → Claude**, then reconnect and approve the new module.

## Endpoints

| Path | Auth | Purpose |
|---|---|---|
| `GET /health` | – | Liveness |
| `/.well-known/oauth-authorization-server`, `/.well-known/oauth-protected-resource/mcp` | – | OAuth metadata (RFC 8414, RFC 9728) |
| `POST /register`, `GET /authorize`, `POST /token`, `POST /revoke` | OAuth | DCR, authorization code + PKCE, refresh rotation, revocation |
| `GET/POST /oauth/consent` | browser request | Consent via device decision or pairing code |
| `POST /oauth/consent/check` | browser request | Check whether the device answered |
| `GET/POST /v1/bridge/connect-requests/:id` | device session + app ID | Review or answer the request |
| `POST /mcp` | Bearer (OAuth) | MCP Streamable HTTP, stateless JSON responses |
| `GET /v1/auth/options` | – | Which sign-in methods the server offers, and whether a personal server is set up |
| `POST /v1/auth/claim` | – | Sets up a personal server: the first caller becomes the owner and gets the account key; 409 afterwards |
| `POST /v1/auth/account-key` | – | Owner sign-in with the account key |
| `POST /v1/auth/apple`, `POST /v1/auth/dev`, `POST /v1/auth/logout` | – / session | Device sessions (90 days) |
| `POST /v1/account/key` | device session (owner) | Replaces the account key |
| `GET /internal/prune` | `CRON_SECRET` | Daily housekeeping; 404 without the secret |
| `POST /v1/auth/attest-challenge` | – | One-time App Attest challenge (404 when `APP_ATTEST=off`) |
| `/v1/bridge/*` | device session | Permissions, mirror, commands, status, pairing code, clients, audit, disconnect |
| `DELETE /v1/account` | device session | Deletes the user and everything stored for them |

## Security properties

Each of these is covered by tests in `test/`:

- Authorization codes are single use. Replaying one revokes the tokens issued from it.
  Refresh tokens rotate, and reusing an old one revokes the whole family.
- Tokens are bound to the `/mcp` resource (RFC 8707). Redirect URIs must be https
  or loopback.
- Consent requires a signed-in device decision or a code from that device.
  A pending request allows at most 5 failed code attempts. The consent page sends `frame-ancestors 'none'`.
- Nothing is deleted directly. `request_deletion` waits for approval in the app.
  Daily plans, Apple Calendar changes and new or changed custom modules also wait
  for the user.
- The server stores only what the user allowed and encrypts it at rest. Health and
  journal data are mirrored only when explicitly authorised.
- The audit log records tool names and outcomes, never content.
- With App Attest on, attestations must chain to Apple's root and match a one-time
  challenge, the app id and the key (tested with a test CA in `test/fixtures`).
- Only one device can set up a personal server, also when several try at once. The
  account key carries 125 random bits, and the server stores only its SHA-256 hash.
  Sign-in attempts (setting up included) are limited to 10 a minute per address, and
  a new key invalidates the old one. Until the server is set up, whoever reaches it
  first becomes its owner: set it up right after deploying. If the app reports a
  server as set up when you did not do it, give the deployment a new, empty database.

Known limitations: background pushes are best effort (iOS may defer them), so a
command can still wait until the app opens. There is a single encryption key with
no rotation tooling. App Attest is off unless configured, and Apple's fraud-metric
receipts are not checked. A personal server has one owner account; anyone with the
account key signs in as that owner.

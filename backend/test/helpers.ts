import { createHash, randomBytes } from 'node:crypto';
import type { AddressInfo } from 'node:net';
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http';
import { createApp, type AppContext } from '../src/app.js';
import type { AppAttestConfig } from '../src/attest/service.js';
import type { AppleTokenVerifier } from '../src/auth/device.js';
import type { ApnsConfig, PushTransport } from '../src/push/notifier.js';
import { openDatabase, type DB } from '../src/db.js';
import { loadCatalog } from '../src/lib/catalog.js';
import { defaultPermissions, type ClaudePermissions } from '../src/lib/permissions.js';

export const TEST_KEY = randomBytes(32).toString('base64');
export const catalog = loadCatalog();

export interface TestServer extends AppContext {
  url: string;
  db: DB;
  close(): Promise<void>;
  clock: { now: number };
}

/**
 * One database per test process, emptied before each server starts (an embedded Postgres takes
 * a second or two to create). TEST_DATABASE_URL runs the suite against a Postgres server instead:
 * `TEST_DATABASE_URL=postgres://… npm run test:postgres` (one file at a time, as they share it).
 */
let shared: Promise<DB> | null = null;

export async function testDatabase(): Promise<DB> {
  shared ??= openDatabase(process.env.TEST_DATABASE_URL ? { url: process.env.TEST_DATABASE_URL } : { path: ':memory:' });
  const db = await shared;
  const tables = await db.all<{ tablename: string }>(
    "SELECT tablename FROM pg_tables WHERE schemaname = current_schema() AND tablename <> 'schema_version'",
  );
  await db.run(`TRUNCATE ${tables.map((t) => `"${t.tablename}"`).join(', ')} RESTART IDENTITY CASCADE`);
  return db;
}

export async function startServer(
  options: {
    apns?: ApnsConfig | null;
    pushTransport?: PushTransport;
    pushDebounceMs?: number;
    apple?: AppleTokenVerifier;
    appAttest?: AppAttestConfig | null;
    ownerSignIn?: boolean;
    /** Shared server (needs ownerSignIn); signUpDailyLimit defaults to 50. */
    openSignUp?: boolean;
    signUpDailyLimit?: number;
    cronSecret?: string;
  } = {},
): Promise<TestServer> {
  // The SDK's bearer middleware checks expiry against the real clock, so tests start at real time.
  const clock = { now: Date.now() };
  const db = await testDatabase();
  let handler: ((req: IncomingMessage, res: ServerResponse) => void) | null = null;
  const server = createServer((req, res) => handler!(req, res));
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const ctx = createApp({
    config: {
      ...config(url, options.ownerSignIn ?? false, options.cronSecret),
      openSignUp: options.openSignUp ?? false,
      ...(options.signUpDailyLimit ? { SIGN_UP_DAILY_LIMIT: options.signUpDailyLimit } : {}),
    },
    db, catalog, now: () => clock.now,
    apns: options.apns ?? null,
    appAttest: options.appAttest ?? null,
    ...(options.apple ? { apple: options.apple } : {}),
    ...(options.pushTransport ? { pushTransport: options.pushTransport } : {}),
    ...(options.pushDebounceMs !== undefined ? { pushDebounceMs: options.pushDebounceMs } : {}),
  });
  handler = ctx.app;
  let closed: Promise<void> | null = null;
  return {
    ...ctx,
    url,
    db,
    clock,
    close: () => {
      if (closed) return closed;
      server.closeAllConnections();
      // The database stays open for the next test of this process.
      closed = new Promise<void>((resolve) => server.close(() => resolve()));
      return closed;
    },
  };
}

function config(base: string, ownerSignIn: boolean, cronSecret?: string) {
  const publicBaseUrl = new URL(base);
  return {
    publicBaseUrl,
    mcpUrl: new URL('/mcp', publicBaseUrl),
    devAuth: true,
    ownerSignIn,
    TRUST_PROXY: 0,
    DATA_ENCRYPTION_KEY: TEST_KEY,
    ...(cronSecret ? { CRON_SECRET: cronSecret } : {}),
  };
}

export async function json(url: string, init: RequestInit & { token?: string } = {}): Promise<{ status: number; body: any; headers: Headers }> {
  const headers = new Headers(init.headers);
  if (init.body && !headers.has('content-type')) headers.set('content-type', 'application/json');
  if (init.token) headers.set('authorization', `Bearer ${init.token}`);
  const response = await fetch(url, { ...init, headers, redirect: 'manual' });
  const text = await response.text();
  let body: unknown = text;
  try { body = text ? JSON.parse(text) : null; } catch { /* html */ }
  return { status: response.status, body, headers: response.headers };
}

export async function devLogin(server: TestServer, deviceId = 'device-0000001'): Promise<string> {
  const res = await json(`${server.url}/v1/auth/dev`, { method: 'POST', body: JSON.stringify({ deviceId }) });
  if (res.status !== 200) throw new Error(`login failed ${res.status}`);
  return res.body.token as string;
}

export function permissions(overrides: Partial<ClaudePermissions> = {}): ClaudePermissions {
  return { ...defaultPermissions(), externalAccessEnabled: true, ...overrides };
}

export async function setPermissions(server: TestServer, token: string, value: ClaudePermissions) {
  return json(`${server.url}/v1/bridge/permissions`, { method: 'PUT', token, body: JSON.stringify(value) });
}

export function pkce() {
  const verifier = randomBytes(32).toString('base64url');
  const challenge = createHash('sha256').update(verifier).digest('base64url');
  return { verifier, challenge };
}

export const REDIRECT = 'https://claude.ai/api/mcp/auth_callback';

/** Runs the full OAuth flow (DCR → authorize → consent with pairing code → token). */
export async function connectClient(server: TestServer, deviceToken: string, scopes: string[], requestScopes = scopes) {
  const registration = await json(`${server.url}/register`, {
    method: 'POST',
    body: JSON.stringify({
      redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none', client_name: 'Claude',
      grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'],
    }),
  });
  if (registration.status !== 201) throw new Error(`registration failed ${registration.status} ${JSON.stringify(registration.body)}`);
  const clientId = registration.body.client_id as string;
  const { verifier, challenge } = pkce();
  const authorize = new URL(`${server.url}/authorize`);
  authorize.search = new URLSearchParams({
    response_type: 'code', client_id: clientId, redirect_uri: REDIRECT, code_challenge: challenge,
    code_challenge_method: 'S256', state: 'state-123', scope: requestScopes.join(' '), resource: `${server.url}/mcp`,
  }).toString();
  const step1 = await json(authorize.href);
  if (step1.status !== 302) throw new Error(`authorize failed ${step1.status} ${JSON.stringify(step1.body)}`);
  const consentUrl = new URL(step1.headers.get('location')!, server.url);
  const requestId = consentUrl.searchParams.get('request')!;
  const pairing = await json(`${server.url}/v1/bridge/pairing-code`, { method: 'POST', token: deviceToken });
  const form = new URLSearchParams({ request: requestId, pairing_code: pairing.body.code, action: 'approve' });
  for (const s of scopes) form.append('scope', s);
  const consent = await fetch(consentUrl, { method: 'POST', body: form, redirect: 'manual' });
  if (consent.status !== 302) throw new Error(`consent failed ${consent.status} ${await consent.text()}`);
  const callback = new URL(consent.headers.get('location')!);
  const code = callback.searchParams.get('code')!;
  const token = await fetch(`${server.url}/token`, {
    method: 'POST',
    body: new URLSearchParams({
      grant_type: 'authorization_code', code, code_verifier: verifier, client_id: clientId, redirect_uri: REDIRECT, resource: `${server.url}/mcp`,
    }),
  });
  const tokens = (await token.json()) as { access_token: string; refresh_token: string; scope: string; expires_in: number };
  if (token.status !== 200) throw new Error(`token failed ${token.status} ${JSON.stringify(tokens)}`);
  return { clientId, tokens, callback, code, verifier };
}

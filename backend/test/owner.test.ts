import { afterEach, describe, expect, it } from 'vitest';
import { loadConfig } from '../src/config.js';
import { RateLimiter } from '../src/lib/rateLimit.js';
import { connectClient, devLogin, json, pkce, REDIRECT, startServer, TEST_KEY, testDatabase, type TestServer } from './helpers.js';

let server: TestServer | null = null;
afterEach(async () => {
  await server?.close();
  server = null;
});

const KEY_FORMAT = /^[A-Z2-9]{5}(-[A-Z2-9]{5}){4}$/;

async function claim(s: TestServer) {
  return json(`${s.url}/v1/auth/claim`, { method: 'POST', body: '{}' });
}

async function signInWithKey(s: TestServer, accountKey: string) {
  return json(`${s.url}/v1/auth/account-key`, { method: 'POST', body: JSON.stringify({ accountKey }) });
}

describe('personal server sign-in (owner)', () => {
  it('lets the first device claim the server and then signs the owner in with the account key', async () => {
    server = await startServer({ ownerSignIn: true });
    const before = await json(`${server.url}/v1/auth/options`);
    expect(before.body).toEqual({ apple: false, owner: { claimed: false, open: false }, dev: true, appAttest: 'off' });

    const claimed = await claim(server);
    expect(claimed.status).toBe(201);
    expect(claimed.body.accountKey).toMatch(KEY_FORMAT);
    expect(claimed.body.attested).toBe(false);
    expect((await json(`${server.url}/v1/bridge/status`, { token: claimed.body.token })).status).toBe(200);
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toEqual({ claimed: true, open: false });

    // A second claim is refused and creates no user.
    const second = await claim(server);
    expect(second.status).toBe(409);
    expect(second.body.error).toBe('already_claimed');
    expect((await server.db.one<{ n: number }>('SELECT COUNT(*)::int AS n FROM users'))!.n).toBe(1);

    // The key works on another device, typed in any case and with or without dashes and spaces.
    const typed = ` ${claimed.body.accountKey.toLowerCase().replaceAll('-', ' ')} `;
    const again = await signInWithKey(server, typed);
    expect(again.status).toBe(200);
    expect(again.body.userId).toBe(claimed.body.userId);
    expect(again.body.token).not.toBe(claimed.body.token);
    expect(again.body.accountKey).toBeUndefined();

    const wrong = await signInWithKey(server, 'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2');
    expect(wrong.status).toBe(401);
    expect(wrong.body.error).toBe('invalid_account_key');
    expect((await signInWithKey(server, 'x'.repeat(10))).status).toBe(400);
  });

  it('renews the account key for the owner only, and the old key stops working', async () => {
    server = await startServer({ ownerSignIn: true });
    const owner = (await claim(server)).body;
    const renewed = await json(`${server.url}/v1/account/key`, { method: 'POST', token: owner.token });
    expect(renewed.status).toBe(200);
    expect(renewed.headers.get('cache-control')).toBe('no-store');
    expect(renewed.body.accountKey).toMatch(KEY_FORMAT);
    expect(renewed.body.accountKey).not.toBe(owner.accountKey);
    expect((await signInWithKey(server, owner.accountKey)).status).toBe(401);
    expect((await signInWithKey(server, renewed.body.accountKey)).status).toBe(200);

    const audit = await json(`${server.url}/v1/bridge/audit`, { token: owner.token });
    expect(audit.body.entries.map((e: { toolName: string }) => e.toolName)).toEqual(['account_key', 'claim_server']);

    // Other users of the server (here a development sign-in) have no account key to renew.
    const other = await devLogin(server);
    const refused = await json(`${server.url}/v1/account/key`, { method: 'POST', token: other });
    expect(refused.status).toBe(404);
    expect(refused.body.error).toBe('not_owner');
  });

  it('gives the server exactly one owner when devices claim it at the same time', async () => {
    server = await startServer({ ownerSignIn: true });
    const results = await Promise.all(Array.from({ length: 6 }, () => claim(server!)));
    expect(results.map((r) => r.status).sort()).toEqual([201, 409, 409, 409, 409, 409]);
    expect((await server.db.one<{ n: number }>('SELECT COUNT(*)::int AS n FROM users'))!.n).toBe(1);
  });

  it('frees the server when the owner deletes the account', async () => {
    server = await startServer({ ownerSignIn: true });
    const owner = (await claim(server)).body;
    expect((await json(`${server.url}/v1/account`, { method: 'DELETE', token: owner.token })).status).toBe(204);
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toEqual({ claimed: false, open: false });
    expect((await signInWithKey(server, owner.accountKey)).status).toBe(401);
    expect((await json(`${server.url}/v1/bridge/status`, { token: owner.token })).status).toBe(401);
    expect((await claim(server)).status).toBe(201);
  });

  it('is off unless configured', async () => {
    server = await startServer();
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toBeNull();
    expect((await claim(server)).status).toBe(404);
    expect((await signInWithKey(server, 'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2')).status).toBe(404);
  });

  it('limits guesses of the account key', async () => {
    server = await startServer({ ownerSignIn: true });
    await claim(server);
    // Ten attempts a minute per address, the claim included.
    const statuses: number[] = [];
    for (let i = 0; i < 9; i++) statuses.push((await signInWithKey(server, 'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2')).status);
    expect(new Set(statuses)).toEqual(new Set([401]));
    expect((await signInWithKey(server, 'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2')).status).toBe(429);
    server.clock.now += 60_000;
    expect((await signInWithKey(server, 'ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ2')).status).toBe(401);
  });
});

async function signUp(s: TestServer) {
  return json(`${s.url}/v1/auth/sign-up`, { method: 'POST', body: '{}' });
}

describe('shared server sign-up (open)', () => {
  it('gives every new account its own account key, and each key signs in only its own account', async () => {
    server = await startServer({ ownerSignIn: true, openSignUp: true });
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toEqual({ claimed: false, open: true });
    const owner = (await claim(server)).body;
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toEqual({ claimed: true, open: true });

    const first = await signUp(server);
    expect(first.status).toBe(201);
    expect(first.headers.get('cache-control')).toBe('no-store');
    expect(first.body.accountKey).toMatch(KEY_FORMAT);
    expect(first.body.attested).toBe(false);
    const second = (await signUp(server)).body;
    expect(new Set([owner.userId, first.body.userId, second.userId]).size).toBe(3);
    expect(new Set([owner.accountKey, first.body.accountKey, second.accountKey]).size).toBe(3);

    for (const account of [owner, first.body, second]) {
      const again = await signInWithKey(server, account.accountKey);
      expect(again.status).toBe(200);
      expect(again.body.userId).toBe(account.userId);
    }
    // Each account sees only its own audit log.
    const audit = await json(`${server.url}/v1/bridge/audit`, { token: second.token });
    expect(audit.body.entries.map((e: { toolName: string }) => e.toolName)).toEqual(['sign_up']);

    // The key of a new account can be renewed; the old one stops working.
    const renewed = await json(`${server.url}/v1/account/key`, { method: 'POST', token: first.body.token });
    expect(renewed.status).toBe(200);
    expect((await signInWithKey(server, first.body.accountKey)).status).toBe(401);
    expect((await signInWithKey(server, renewed.body.accountKey)).body.userId).toBe(first.body.userId);
    expect((await signInWithKey(server, owner.accountKey)).body.userId).toBe(owner.userId);

    // Deleting an account removes its key and nothing of the others.
    expect((await json(`${server.url}/v1/account`, { method: 'DELETE', token: second.token })).status).toBe(204);
    expect((await signInWithKey(server, second.accountKey)).status).toBe(401);
    expect((await server.db.one<{ n: number }>('SELECT COUNT(*)::int AS n FROM account_keys'))!.n).toBe(1);
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toEqual({ claimed: true, open: true });
  });

  it('is off unless configured', async () => {
    server = await startServer({ ownerSignIn: true });
    expect((await signUp(server)).status).toBe(404);
    await server.close();
    server = await startServer({ openSignUp: true });
    // Without owner sign-in there is no account key to sign in with again.
    expect((await json(`${server.url}/v1/auth/options`)).body.owner).toBeNull();
    expect((await signUp(server)).status).toBe(404);
  });

  it('limits new accounts per address and for the whole server', async () => {
    server = await startServer({ ownerSignIn: true, openSignUp: true });
    const statuses: number[] = [];
    for (let i = 0; i < 4; i++) statuses.push((await signUp(server)).status);
    expect(statuses).toEqual([201, 201, 201, 429]);
    server.clock.now += 20 * 60_000; // one more every 20 minutes
    expect((await signUp(server)).status).toBe(201);
    expect((await signUp(server)).status).toBe(429);
    await server.close();

    server = await startServer({ ownerSignIn: true, openSignUp: true, signUpDailyLimit: 2 });
    expect((await signUp(server)).status).toBe(201);
    expect((await signUp(server)).status).toBe(201);
    const full = await signUp(server);
    expect(full.status).toBe(429);
    expect(full.body.error).toBe('server_full');
    expect((await server.db.one<{ n: number }>('SELECT COUNT(*)::int AS n FROM users'))!.n).toBe(2);
    server.clock.now += 12 * 3600_000; // half a day: one more
    expect((await signUp(server)).status).toBe(201);
  });
});

describe('configuration of sign-in', () => {
  const env = { NODE_ENV: 'production', PUBLIC_BASE_URL: 'https://standard.example', DATA_ENCRYPTION_KEY: TEST_KEY } as const;

  it('turns owner sign-in on when Sign in with Apple is not configured', () => {
    expect(loadConfig({ ...env }).ownerSignIn).toBe(true);
    expect(loadConfig({ ...env, APPLE_BUNDLE_ID: 'app.standard' }).ownerSignIn).toBe(false);
    expect(loadConfig({ ...env, APPLE_BUNDLE_ID: 'app.standard', OWNER_SIGN_IN: '1' }).ownerSignIn).toBe(true);
  });

  it('refuses a server nobody can sign in to, and owner sign-in with required attestation', () => {
    expect(() => loadConfig({ ...env, OWNER_SIGN_IN: '0' })).toThrow(/way to sign in/);
    expect(() => loadConfig({
      ...env, APPLE_BUNDLE_ID: 'app.standard', OWNER_SIGN_IN: '1', APP_ATTEST: 'required', APPLE_TEAM_ID: 'ABCDE12345',
    })).toThrow(/APP_ATTEST=required/);
  });

  it('opens sign-up only together with owner sign-in', () => {
    expect(loadConfig({ ...env }).openSignUp).toBe(false);
    const open = loadConfig({ ...env, OPEN_SIGN_UP: '1', SIGN_UP_DAILY_LIMIT: '20' });
    expect(open.openSignUp).toBe(true);
    expect(open.SIGN_UP_DAILY_LIMIT).toBe(20);
    expect(loadConfig({ ...env }).SIGN_UP_DAILY_LIMIT).toBe(50);
    expect(() => loadConfig({ ...env, APPLE_BUNDLE_ID: 'app.standard', OPEN_SIGN_UP: '1' })).toThrow(/OPEN_SIGN_UP=1 needs owner sign-in/);
    expect(() => loadConfig({ ...env, SIGN_UP_DAILY_LIMIT: '0' })).toThrow(/SIGN_UP_DAILY_LIMIT/);
  });

  it('takes the public address and proxy count from Vercel', () => {
    const { PUBLIC_BASE_URL: _unused, ...rest } = env;
    const config = loadConfig({ ...rest, VERCEL: '1', VERCEL_PROJECT_PRODUCTION_URL: 'standard-abc.vercel.app' });
    expect(config.publicBaseUrl.href).toBe('https://standard-abc.vercel.app/');
    expect(config.mcpUrl.href).toBe('https://standard-abc.vercel.app/mcp');
    expect(config.TRUST_PROXY).toBe(1);
    expect(() => loadConfig({ ...rest })).toThrow(/PUBLIC_BASE_URL/);
    expect(() => loadConfig({ ...env, DATABASE_URL: 'mysql://x' })).toThrow(/postgres/);
  });

  it('treats empty values as not set, as in a copied .env.example', () => {
    const config = loadConfig({ ...env, APPLE_BUNDLE_ID: '', OWNER_SIGN_IN: '', DATABASE_URL: '', CRON_SECRET: '' });
    expect(config.APPLE_BUNDLE_ID).toBeUndefined();
    expect(config.ownerSignIn).toBe(true);
    expect(config.DATABASE_URL).toBeUndefined();
    expect(() => loadConfig({ ...env, DATA_ENCRYPTION_KEY: '' })).toThrow(/DATA_ENCRYPTION_KEY/);
  });
});

describe('rate limiter', () => {
  it('refills over time, keeps keys and namespaces apart, and ignores a clock that goes back', async () => {
    const db = await testDatabase();
    const clock = { now: 1_000_000 };
    const limiter = new RateLimiter(db, 'test', { capacity: 3, refillPerMinute: 60 }, () => clock.now);
    const takes = async (n: number, key = 'a') => {
      const out: boolean[] = [];
      for (let i = 0; i < n; i++) out.push(await limiter.take(key));
      return out;
    };
    expect(await takes(4)).toEqual([true, true, true, false]);
    expect(await limiter.take('b')).toBe(true);
    expect(await new RateLimiter(db, 'other', { capacity: 1, refillPerMinute: 1 }, () => clock.now).take('a')).toBe(true);

    clock.now += 1_000; // one token per second
    expect(await takes(2)).toEqual([true, false]);
    clock.now -= 60_000;
    expect(await limiter.take('a')).toBe(false);
    clock.now += 10 * 60_000; // never more than the capacity
    expect(await takes(4)).toEqual([true, true, true, false]);
    expect(await limiter.take('a', 0.5)).toBe(false);
  });

  it('allows exactly the capacity when requests arrive at the same time', async () => {
    const db = await testDatabase();
    const limiter = new RateLimiter(db, 'burst', { capacity: 5, refillPerMinute: 0 }, () => 42);
    const results = await Promise.all(Array.from({ length: 20 }, () => limiter.take('ip')));
    expect(results.filter(Boolean)).toHaveLength(5);
  });

  it('forgets idle buckets when the store is pruned', async () => {
    server = await startServer({ cronSecret: 'a'.repeat(32) });
    await server.db.run("INSERT INTO rate_limits (key, tokens, updated_at, allowed) VALUES ('old', 1, ?, TRUE), ('new', 1, ?, TRUE)", [
      server.clock.now - 2 * 3600_000, server.clock.now,
    ]);
    const prune = (token?: string) => json(`${server!.url}/internal/prune`, token ? { token } : {});
    expect((await prune()).status).toBe(404);
    expect((await prune('b'.repeat(32))).status).toBe(404);
    expect((await prune('a'.repeat(32))).body).toEqual({ ok: true });
    const keys = await server.db.all<{ key: string }>('SELECT key FROM rate_limits ORDER BY key');
    expect(keys.map((k) => k.key)).toEqual(['new']);
  });
});

describe('single use under concurrency', () => {
  it('issues tokens once when an authorization code is redeemed twice at the same time', async () => {
    server = await startServer();
    const device = await devLogin(server);
    const registration = await json(`${server.url}/register`, {
      method: 'POST', body: JSON.stringify({ redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none', client_name: 'Claude' }),
    });
    const clientId = registration.body.client_id as string;
    const { verifier, challenge } = pkce();
    const start = await json(`${server.url}/authorize?${new URLSearchParams({
      response_type: 'code', client_id: clientId, redirect_uri: REDIRECT, code_challenge: challenge, code_challenge_method: 'S256', scope: 'tasks:read',
    })}`);
    const consentUrl = new URL(start.headers.get('location')!, server.url);
    const pairing = await json(`${server.url}/v1/bridge/pairing-code`, { method: 'POST', token: device });
    const consent = await fetch(consentUrl, {
      method: 'POST', redirect: 'manual',
      body: new URLSearchParams({ request: consentUrl.searchParams.get('request')!, pairing_code: pairing.body.code, action: 'approve', scope: 'tasks:read' }),
    });
    const code = new URL(consent.headers.get('location')!).searchParams.get('code')!;
    const exchange = () => fetch(`${server!.url}/token`, {
      method: 'POST',
      body: new URLSearchParams({ grant_type: 'authorization_code', code, code_verifier: verifier, client_id: clientId, redirect_uri: REDIRECT }),
    });
    const results = await Promise.all([exchange(), exchange()]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 400]);
    // The replay revokes what the code issued.
    const issued = (await results.find((r) => r.status === 200)!.json()) as { access_token: string };
    expect((await json(`${server.url}/mcp`, { method: 'POST', token: issued.access_token, body: '{}' })).status).toBe(401);
  });

  it('rotates a refresh token once when it is used twice at the same time', async () => {
    server = await startServer();
    const device = await devLogin(server);
    const { clientId, tokens } = await connectClient(server, device, ['tasks:read']);
    const refresh = () => fetch(`${server!.url}/token`, {
      method: 'POST', body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: tokens.refresh_token, client_id: clientId }),
    });
    const results = await Promise.all([refresh(), refresh(), refresh()]);
    expect(results.map((r) => r.status).filter((s) => s === 200)).toHaveLength(1);
  });

  it('redeems a pairing code once when two consent forms use it at the same time', async () => {
    server = await startServer();
    const device = await devLogin(server);
    const pairing = await json(`${server.url}/v1/bridge/pairing-code`, { method: 'POST', token: device });
    const registration = await json(`${server.url}/register`, {
      method: 'POST', body: JSON.stringify({ redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none', client_name: 'Claude' }),
    });
    const consentFor = async () => {
      const start = await json(`${server!.url}/authorize?${new URLSearchParams({
        response_type: 'code', client_id: registration.body.client_id, redirect_uri: REDIRECT,
        code_challenge: 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM', code_challenge_method: 'S256', scope: 'tasks:read',
      })}`);
      return new URL(start.headers.get('location')!, server!.url);
    };
    const [first, second] = await Promise.all([consentFor(), consentFor()]);
    const approve = (url: URL) => fetch(url, {
      method: 'POST', redirect: 'manual',
      body: new URLSearchParams({ request: url.searchParams.get('request')!, pairing_code: pairing.body.code, action: 'approve', scope: 'tasks:read' }),
    });
    const results = await Promise.all([approve(first), approve(second)]);
    expect(results.map((r) => r.status).sort()).toEqual([302, 400]);
  });
});

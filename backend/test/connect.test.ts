import { createHash } from 'node:crypto';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { devLogin, json, permissions, pkce, REDIRECT, setPermissions, startServer, type TestServer } from './helpers.js';

let server: TestServer, token: string;
beforeEach(async () => {
  server = await startServer();
  token = await devLogin(server);
  await setPermissions(server, token, permissions());
});
afterEach(async () => { await server.close(); });

async function begin(redirect = REDIRECT) {
  const registration = await json(server.url + '/register', {
    method: 'POST', body: JSON.stringify({
      redirect_uris: [redirect], token_endpoint_auth_method: 'none', client_name: 'Claude <test>',
    }),
  });
  const client = registration.body.client_id as string;
  const { verifier, challenge } = pkce();
  const start = await json(server.url + '/authorize?' + new URLSearchParams({
    response_type: 'code', client_id: client, redirect_uri: redirect, code_challenge: challenge,
    code_challenge_method: 'S256', state: 'my-state', scope: 'tasks:read tasks:write health:read',
  }));
  const url = new URL(start.headers.get('location')!, server.url);
  const id = url.searchParams.get('request')!;
  const page = await fetch(url);
  const html = await page.text();
  const appId = html.match(/standard:\/\/claude\/connect\?request=([\w-]{32})"/)?.[1];
  expect(appId).toBeTruthy();
  const endpoint = server.url + '/v1/bridge/connect-requests/' + appId;
  const answer = (scopes: string[], allow = true) => json(endpoint, { token, method: 'POST', body: JSON.stringify({ scopes, allow }) });
  const finish = (request = id) => fetch(url, {
    method: 'POST', redirect: 'manual', body: new URLSearchParams({ request, action: 'finish', scope: 'tasks:write' }),
  });
  const check = () => fetch(server.url + '/oauth/consent/check', { method: 'POST', body: new URLSearchParams({ request: id }) });
  return { id, appId, html, page, endpoint, answer, finish, check, client, verifier, url };
}

describe('Approve in Life OS', () => {
  it('renders a local QR and a separate app link, with a CSP that permits only the polling script', async () => {
    const r = await begin('https://other.example/callback');
    expect(r.html).toContain('<svg');
    expect(r.html).toContain('&lt;test&gt;');
    const script = r.html.match(/<script>([\s\S]+?)<\/script>/)![1]!;
    expect(r.page.headers.get('content-security-policy')).toContain("script-src 'sha256-" + createHash('sha256').update(script).digest('base64') + "'");
    expect(r.id).not.toBe(r.appId);
    expect((await json(r.endpoint)).status).toBe(401);
    expect((await json(r.endpoint, { method: 'POST', body: '{}' })).status).toBe(401);
    const details = await json(r.endpoint, { token });
    expect(details.body).toMatchObject({ id: r.appId, isClaude: false, returnHost: 'other.example',
      modules: [{ module: 'tasks', read: true, write: true }, { module: 'health', sensitive: true, read: true, write: false }] });
    expect(JSON.stringify(details.body)).not.toContain(r.id);
    expect((await r.finish(r.appId)).status).toBe(400);
  });

  it('finishes only in the browser, preserving state, approved scopes and PKCE', async () => {
    const r = await begin();
    expect((await json(r.endpoint, { token })).body.isClaude).toBe(true);
    expect(await (await r.check()).json()).toEqual({ ready: false });
    expect((await r.finish()).status).toBe(200);
    expect((await r.answer(['tasks:read'])).status).toBe(204);
    expect((await json(r.endpoint, { token })).status).toBe(404);
    expect(await (await r.check()).json()).toEqual({ ready: true });
    expect((await r.finish(r.appId)).status).toBe(400);
    const results = await Promise.all([r.finish(), r.finish()]);
    expect(results.map(r => r.status).sort()).toEqual([302, 400]);
    const callback = new URL(results.find(r => r.status === 302)!.headers.get('location')!);
    expect(callback.searchParams.get('state')).toBe('my-state');
    const exchange = (code_verifier: string) => fetch(server.url + '/token', {
      method: 'POST', body: new URLSearchParams({
        grant_type: 'authorization_code', code: callback.searchParams.get('code')!, code_verifier,
        client_id: r.client, redirect_uri: REDIRECT,
      }),
    });
    expect((await exchange(pkce().verifier)).status).toBe(400);
    const result = await exchange(r.verifier);
    expect(result.status).toBe(200);
    expect(await result.json()).toMatchObject({ scope: 'tasks:read' });
    expect((await r.check()).status).toBe(410);
  });

  it('rejects empty, unrequested, sensitive without consent, and locally disabled scopes', async () => {
    const r = await begin();
    for (const scopes of [[], ['mail:read'], ['tasks:read', 'unknown:write']]) {
      expect((await r.answer(scopes)).status).toBe(400);
    }
    const settings = permissions();
    settings.modules.health = 'readOnly';
    settings.modules.tasks = 'readOnly';
    await setPermissions(server, token, settings);
    expect((await r.answer(['health:read'])).status).toBe(403);
    expect((await r.answer(['tasks:write'])).status).toBe(403);
    await setPermissions(server, token, permissions({ externalAccessEnabled: false }));
    expect((await r.answer(['tasks:read'])).status).toBe(403);
  });

  it('returns access_denied after a refusal, without issuing a grant', async () => {
    const r = await begin();
    expect((await r.answer([], false)).status).toBe(204);
    expect((await r.answer(['tasks:read'])).status).toBe(404);
    const callback = new URL((await r.finish()).headers.get('location')!);
    expect(callback.searchParams.get('error')).toBe('access_denied');
    expect(callback.searchParams.has('code')).toBe(false);
    expect((await json(server.url + '/v1/bridge/clients', { token })).body.clients).toEqual([]);
  });

  it('accepts one answer, even if two devices respond at the same time', async () => {
    const r = await begin();
    const answers = await Promise.all([r.answer(['tasks:read']), r.answer([], false)]);
    expect(answers.map(v => v.status).sort()).toEqual([204, 404]);
    const stale = await fetch(r.url, { method: 'POST', redirect: 'manual', body: new URLSearchParams({ request: r.id, action: 'deny' }) });
    expect(stale.status).toBe(400);
    expect((await r.finish()).status).toBe(302);
  });

  it('expires after ten minutes and cancels uncollected approvals on disconnect', async () => {
    const r = await begin();
    server.clock.now += 600_000;
    expect((await r.answer(['tasks:read'])).status).toBe(404);
    expect((await r.finish()).status).toBe(400);
    const second = await begin();
    expect((await second.answer(['tasks:read'])).status).toBe(204);
    await json(server.url + '/v1/bridge/disconnect', { token, method: 'POST' });
    expect((await second.finish()).status).toBe(400);
  });

  it('binds the grant to the answering user on a shared server', async () => {
    const r = await begin();
    const other = await devLogin(server, 'device-0000002');
    await setPermissions(server, other, permissions());
    const otherAnswer = () => json(r.endpoint, {
      token: other, method: 'POST', body: JSON.stringify({ allow: true, scopes: ['tasks:write'] }),
    });
    expect((await otherAnswer()).status).toBe(204);
    expect((await r.answer(['tasks:read'])).status).toBe(404);
    await json(server.url + '/v1/bridge/disconnect', { token, method: 'POST' });
    expect((await r.finish()).status).toBe(302);
    const url = server.url + '/v1/bridge/clients';
    expect((await json(url, { token })).body.clients).toEqual([]);
    expect((await json(url, { token: other })).body.clients).toMatchObject([{ scopes: ['tasks:write'] }]);
  });
});

describe('Server address', () => {
  it('shows a browser which address Claude connects with, instead of an error', async () => {
    const response = await fetch(server.url + '/');
    expect(response.status).toBe(200);
    expect(response.headers.get('content-type')).toContain('text/html');
    expect(response.headers.get('content-security-policy')).toContain("default-src 'none'");
    const html = await response.text();
    expect(html).toContain(`<strong>${server.url}/mcp</strong>`);
    expect(html).not.toContain('<script');
    expect((await json(server.url + '/nothing-here')).status).toBe(404);
  });
});

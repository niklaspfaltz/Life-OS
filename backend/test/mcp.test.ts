import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import {
  connectClient, devLogin, json, permissions, pkce, REDIRECT, setPermissions, startServer, type TestServer,
} from './helpers.js';

const TASK_ID = '6A3C3A64-6B0E-4E64-9C9A-4E1D3B7C1F00';
const EVENT_ID = '9F1C2B3A-1111-4E64-9C9A-4E1D3B7C1F00';
const APPLE_EVENT_ID = 'EK-1234-abcd';

async function uploadMirror(server: TestServer, token: string) {
  return json(`${server.url}/v1/bridge/mirror`, {
    method: 'POST', token,
    body: JSON.stringify({
      timeZoneIdentifier: 'Europe/Berlin',
      replaceModules: ['tasks', 'calendar'],
      upserts: [
        { module: 'tasks', kind: 'task', id: TASK_ID, updatedAt: '2026-06-09T08:00:00Z',
          payload: { title: 'Submit thesis draft', priority: 'high', isCompleted: false, dueDate: '2026-06-09T22:00:00Z', dueHasTime: false, tags: ['uni'] } },
        { module: 'calendar', kind: 'event', id: EVENT_ID, updatedAt: '2026-06-09T08:00:00Z',
          payload: { title: 'Seminar', start: '2026-06-10T09:00:00+02:00', end: '2026-06-10T11:00:00+02:00', isAllDay: false, source: 'standard' } },
        { module: 'calendar', kind: 'external_event', id: APPLE_EVENT_ID, updatedAt: '2026-06-09T08:00:00Z',
          payload: { title: 'Dentist', start: '2026-06-10T14:00:00+02:00', end: '2026-06-10T15:00:00+02:00', isAllDay: false, calendarName: 'Home' } },
        { module: 'journal', kind: 'journal_entry', id: 'J1', updatedAt: '2026-06-09T08:00:00Z', payload: { day: '2026-06-09', body: 'private' } },
        { module: 'health', kind: 'health_day', id: '2026-06-09', updatedAt: '2026-06-09T08:00:00Z', payload: { day: '2026-06-09', steps: 9000 } },
      ],
    }),
  });
}

async function mcpClient(server: TestServer, accessToken: string): Promise<Client> {
  const client = new Client({ name: 'standard-test', version: '1.0.0' });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${server.url}/mcp`), {
    requestInit: { headers: { Authorization: `Bearer ${accessToken}` } },
  }));
  return client;
}

const parse = (result: Awaited<ReturnType<Client['callTool']>>) =>
  JSON.parse((result.content as Array<{ type: string; text: string }>)[0]!.text);

describe('OAuth 2.1 + remote MCP', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
    await setPermissions(server, device, permissions());
  });
  afterEach(async () => server.close());

  it('publishes authorization server and protected resource metadata', async () => {
    const as = await json(`${server.url}/.well-known/oauth-authorization-server`);
    expect(as.status).toBe(200);
    expect(as.body.code_challenge_methods_supported).toContain('S256');
    expect(as.body.registration_endpoint).toBe(`${server.url}/register`);
    expect(as.body.scopes_supported).toContain('tasks:write');
    const rs = await json(`${server.url}/.well-known/oauth-protected-resource/mcp`);
    expect(rs.status).toBe(200);
    expect(rs.body.resource).toBe(`${server.url}/mcp`);
  });

  it('rejects MCP calls without a token and points to the resource metadata', async () => {
    const res = await json(`${server.url}/mcp`, { method: 'POST', body: '{}' });
    expect(res.status).toBe(401);
    expect(res.headers.get('www-authenticate')).toContain('resource_metadata');
  });

  it('rejects non-https redirect URIs at registration', async () => {
    const res = await json(`${server.url}/register`, {
      method: 'POST', body: JSON.stringify({ redirect_uris: ['http://evil.example/cb'], token_endpoint_auth_method: 'none' }),
    });
    expect(res.status).toBe(400);
  });

  it('connects with a pairing code and serves tools filtered by scopes ∩ permissions', async () => {
    await uploadMirror(server, device);
    const { tokens, callback } = await connectClient(server, device, ['tasks:read', 'tasks:write', 'calendar:read', 'journal:read']);
    expect(callback.searchParams.get('state')).toBe('state-123');
    expect(tokens.scope).toBe('calendar:read tasks:read tasks:write journal:read');

    const client = await mcpClient(server, tokens.access_token);
    const names = (await client.listTools()).tools.map((t) => t.name);
    expect(names).toContain('get_tasks');
    expect(names).toContain('create_task');
    expect(names).toContain('get_calendar_events');
    expect(names).not.toContain('create_calendar_event'); // calendar is read-only for this connection
    expect(names).not.toContain('search_journal'); // scope granted, but journal is off in the app
    expect(names).not.toContain('get_sleep_summary');

    const tasks = parse(await client.callTool({ name: 'get_tasks', arguments: { view: 'overdue' } }));
    expect(tasks.tasks.map((t: { title: string }) => t.title)).toEqual(['Submit thesis draft']);

    const free = parse(await client.callTool({ name: 'get_available_time', arguments: { date: '2026-06-10', dayStart: '08:00', dayEnd: '18:00' } }));
    expect(free.busyMinutes).toBe(180);
    expect(free.freeSlots[0]).toEqual({ start: '2026-06-10T08:00:00+02:00', end: '2026-06-10T09:00:00+02:00', minutes: 60 });

    const denied = await client.callTool({ name: 'create_calendar_event', arguments: { title: 'x', start: '2026-06-11T09:00:00+02:00', end: '2026-06-11T10:00:00+02:00' } });
    expect(denied.isError).toBe(true);
    await client.close();
  });

  it('queues writes, updates the mirror optimistically and lets the app apply them', async () => {
    await uploadMirror(server, device);
    const { tokens } = await connectClient(server, device, ['tasks:write', 'calendar:write']);
    const client = await mcpClient(server, tokens.access_token);

    const created = parse(await client.callTool({ name: 'create_task', arguments: { title: 'Book train', dueDate: '2026-06-12', priority: 'medium' } }));
    expect(created.status).toBe('queued');
    const all = parse(await client.callTool({ name: 'get_tasks', arguments: { view: 'all' } }));
    const optimistic = all.tasks.find((t: { id: string }) => t.id === created.id);
    expect(optimistic).toMatchObject({ title: 'Book train', pendingSync: true, dueHasTime: false });

    const completed = parse(await client.callTool({ name: 'complete_task', arguments: { id: TASK_ID } }));
    expect(completed.status).toBe('queued');

    // Apple Calendar edits and daily plans wait for the user; deletions are only requested.
    const apple = parse(await client.callTool({ name: 'update_calendar_event', arguments: { id: APPLE_EVENT_ID, title: 'Dentist (moved)' } }));
    expect(apple.status).toBe('awaiting_user_confirmation');
    const deletion = parse(await client.callTool({ name: 'request_deletion', arguments: { entityType: 'task', id: TASK_ID, reason: 'done' } }));
    expect(deletion.status).toBe('awaiting_user_approval');
    const missing = await client.callTool({ name: 'request_deletion', arguments: { entityType: 'task', id: 'nope' } });
    expect(missing.isError).toBe(true);

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; status: string }) => [c.toolName, c.status])).toEqual([
      ['create_task', 'pending'], ['complete_task', 'pending'], ['update_calendar_event', 'awaitingUser'], ['request_deletion', 'awaitingUser'],
    ]);
    const createCommand = queue.body.commands[0];
    expect(createCommand.assignedEntityID).toBe(created.id);
    expect(createCommand.clientName).toBe('Claude');

    // The app rejects the create → the optimistic record disappears; applying the rest clears the queue.
    const ack = await json(`${server.url}/v1/bridge/commands/ack`, {
      method: 'POST', token: device,
      body: JSON.stringify({ acks: queue.body.commands.map((c: { id: string }, i: number) => ({ commandID: c.id, status: i === 0 ? 'rejected' : 'applied' })) }),
    });
    expect(ack.body.updated).toBe(4);
    const after = parse(await client.callTool({ name: 'get_tasks', arguments: { view: 'all' } }));
    expect(after.tasks.some((t: { id: string }) => t.id === created.id)).toBe(false);
    expect((await json(`${server.url}/v1/bridge/commands`, { token: device })).body.commands).toHaveLength(0);

    const audit = await json(`${server.url}/v1/bridge/audit`, { token: device });
    expect(audit.body.entries.some((e: { toolName: string; outcome: string }) => e.toolName === 'request_deletion' && e.outcome === 'deletion_requested')).toBe(true);
    await client.close();
  });

  it('applies permission changes to live connections immediately', async () => {
    await uploadMirror(server, device);
    const { tokens } = await connectClient(server, device, ['tasks:write']);
    const client = await mcpClient(server, tokens.access_token);
    const readOnly = permissions();
    readOnly.modules.tasks = 'readOnly';
    await setPermissions(server, device, readOnly);
    const denied = await client.callTool({ name: 'create_task', arguments: { title: 'x' } });
    expect(denied.isError).toBe(true);
    expect(parse(denied).error).toBe('Claude may only read Tasks.');

    const off = permissions({ externalAccessEnabled: false });
    const result = await setPermissions(server, device, off);
    expect(result.body.purgedRecords).toBeGreaterThan(0);
    expect((await client.listTools()).tools).toHaveLength(0);
    await client.close();
  });

  it('rotates refresh tokens, detects reuse and honours revocation', async () => {
    const { tokens, clientId } = await connectClient(server, device, ['tasks:read']);
    const refresh = (token: string) => fetch(`${server.url}/token`, {
      method: 'POST', body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: token, client_id: clientId }),
    });
    const first = await refresh(tokens.refresh_token);
    expect(first.status).toBe(200);
    const rotated = (await first.json()) as { access_token: string; refresh_token: string };
    expect(rotated.refresh_token).not.toBe(tokens.refresh_token);

    // Reusing the old refresh token revokes the whole connection.
    expect((await refresh(tokens.refresh_token)).status).toBe(400);
    expect((await json(`${server.url}/mcp`, { method: 'POST', token: rotated.access_token, body: '{}' })).status).toBe(401);
  });

  it('lets the user disconnect a client from the app', async () => {
    const { tokens } = await connectClient(server, device, ['tasks:read']);
    const clients = await json(`${server.url}/v1/bridge/clients`, { token: device });
    expect(clients.body.clients).toHaveLength(1);
    const del = await json(`${server.url}/v1/bridge/clients/${clients.body.clients[0].id}`, { method: 'DELETE', token: device });
    expect(del.status).toBe(204);
    expect((await json(`${server.url}/mcp`, { method: 'POST', token: tokens.access_token, body: '{}' })).status).toBe(401);
  });

  it('protects the consent step: wrong codes, single use, PKCE and expiry', async () => {
    const registration = await json(`${server.url}/register`, {
      method: 'POST', body: JSON.stringify({ redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none', client_name: 'Claude' }),
    });
    const clientId = registration.body.client_id;
    const { verifier, challenge } = pkce();
    const start = await json(`${server.url}/authorize?${new URLSearchParams({
      response_type: 'code', client_id: clientId, redirect_uri: REDIRECT, code_challenge: challenge, code_challenge_method: 'S256', scope: 'tasks:read',
    })}`);
    const consentUrl = new URL(start.headers.get('location')!, server.url);
    const page = await fetch(consentUrl);
    expect(page.headers.get('content-security-policy')).toContain("frame-ancestors 'none'");
    expect(await page.text()).toContain('Pairing code');

    const post = (code: string) => fetch(consentUrl, {
      method: 'POST', redirect: 'manual',
      body: new URLSearchParams({ request: consentUrl.searchParams.get('request')!, pairing_code: code, action: 'approve', scope: 'tasks:read' }),
    });
    expect((await post('WRONG-CODE')).status).toBe(400);
    const pairing = await json(`${server.url}/v1/bridge/pairing-code`, { method: 'POST', token: device });
    const ok = await post(pairing.body.code.toLowerCase());
    expect(ok.status).toBe(302);
    const code = new URL(ok.headers.get('location')!).searchParams.get('code')!;

    const exchange = (codeVerifier: string) => fetch(`${server.url}/token`, {
      method: 'POST',
      body: new URLSearchParams({ grant_type: 'authorization_code', code, code_verifier: codeVerifier, client_id: clientId, redirect_uri: REDIRECT }),
    });
    expect((await exchange(pkce().verifier)).status).toBe(400); // wrong verifier
    expect((await exchange(verifier)).status).toBe(200);
    expect((await exchange(verifier)).status).toBe(400); // codes are single use

    // The pairing code was consumed.
    const again = await json(`${server.url}/authorize?${new URLSearchParams({
      response_type: 'code', client_id: clientId, redirect_uri: REDIRECT, code_challenge: challenge, code_challenge_method: 'S256',
    })}`);
    const secondConsent = new URL(again.headers.get('location')!, server.url);
    const reuse = await fetch(secondConsent, {
      method: 'POST', redirect: 'manual',
      body: new URLSearchParams({ request: secondConsent.searchParams.get('request')!, pairing_code: pairing.body.code, action: 'approve', scope: 'tasks:read' }),
    });
    expect(reuse.status).toBe(400);

    // Pending requests expire.
    server.clock.now += 11 * 60 * 1000;
    expect((await fetch(secondConsent)).status).toBe(400);
  });

  it('refuses tokens for a different resource', async () => {
    const registration = await json(`${server.url}/register`, {
      method: 'POST', body: JSON.stringify({ redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none' }),
    });
    const { challenge } = pkce();
    const res = await json(`${server.url}/authorize?${new URLSearchParams({
      response_type: 'code', client_id: registration.body.client_id, redirect_uri: REDIRECT, code_challenge: challenge,
      code_challenge_method: 'S256', resource: 'https://other.example/mcp',
    })}`);
    expect(res.status).toBe(302);
    expect(new URL(res.headers.get('location')!).searchParams.get('error')).toBe('invalid_target');
  });
});

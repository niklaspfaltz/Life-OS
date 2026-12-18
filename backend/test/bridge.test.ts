import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

describe('bridge', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
  });
  afterEach(async () => server.close());

  const upload = (body: unknown) => json(`${server.url}/v1/bridge/mirror`, { method: 'POST', token: device, body: JSON.stringify(body) });
  const record = (module: string, kind: string, id: string, payload: Record<string, unknown>) =>
    ({ module, kind, id, updatedAt: '2026-06-09T08:00:00Z', payload });

  it('requires a device session', async () => {
    expect((await json(`${server.url}/v1/bridge/permissions`)).status).toBe(401);
    expect((await json(`${server.url}/v1/bridge/permissions`, { token: 'forged' })).status).toBe(401);
  });

  it('starts with everything off and stores nothing until external access is enabled', async () => {
    const initial = await json(`${server.url}/v1/bridge/permissions`, { token: device });
    expect(initial.body.externalAccessEnabled).toBe(false);
    const result = await upload({ timeZoneIdentifier: 'Europe/Berlin', upserts: [record('tasks', 'task', 'T1', { title: 'x' })] });
    expect(result.body.upserted).toBe(0);
    expect(result.body.rejected[0].reason).toContain('not authorised');
  });

  it('never mirrors health or journal unless explicitly authorised', async () => {
    await setPermissions(server, device, permissions());
    const health = record('health', 'health_day', '2026-06-09', { day: '2026-06-09', steps: 1 });
    const journal = record('journal', 'journal_entry', 'J1', { day: '2026-06-09', body: 'private' });
    let result = await upload({ timeZoneIdentifier: 'UTC', upserts: [health, journal] });
    expect(result.body.upserted).toBe(0);

    const p = permissions({ healthDataAuthorized: true });
    p.modules.health = 'readOnly';
    p.modules.journal = 'readOnly';
    await setPermissions(server, device, p);
    result = await upload({ timeZoneIdentifier: 'UTC', upserts: [health, journal] });
    expect(result.body.upserted).toBe(2);

    // Withdrawing access purges the mirror immediately.
    p.modules.journal = 'off';
    const update = await setPermissions(server, device, p);
    expect(update.body.purgedRecords).toBe(1);
    const status = await json(`${server.url}/v1/bridge/status`, { token: device });
    expect(status.body.mirroredRecords).toEqual({ health: 1 });
  });

  it('rejects records whose kind does not belong to the module', async () => {
    await setPermissions(server, device, permissions());
    const result = await upload({ timeZoneIdentifier: 'UTC', upserts: [record('tasks', 'journal_entry', 'J1', { body: 'sneaky' })] });
    expect(result.body.upserted).toBe(0);
  });

  it('replaces whole modules and applies deletions', async () => {
    await setPermissions(server, device, permissions());
    await upload({ timeZoneIdentifier: 'UTC', upserts: [record('tasks', 'task', 'T1', { title: 'a' }), record('tasks', 'task', 'T2', { title: 'b' })] });
    await upload({ timeZoneIdentifier: 'UTC', replaceModules: ['tasks'], upserts: [record('tasks', 'task', 'T3', { title: 'c' })] });
    let status = await json(`${server.url}/v1/bridge/status`, { token: device });
    expect(status.body.mirroredRecords).toEqual({ tasks: 1 });
    await upload({ timeZoneIdentifier: 'UTC', deletions: ['task:T3'] });
    status = await json(`${server.url}/v1/bridge/status`, { token: device });
    expect(status.body.mirroredRecords).toEqual({});

    // Ids may contain colons; the reference splits at the first one.
    await upload({ timeZoneIdentifier: 'UTC', upserts: [record('insights', 'period_summary', 'week:2026-06-08', { period: 'week', start: '2026-06-08' })] });
    const removed = await upload({ timeZoneIdentifier: 'UTC', deletions: ['period_summary:week:2026-06-08'] });
    expect(removed.body.deleted).toBe(1);
    // A kind this server does not know matches nothing; a malformed reference is refused.
    const unknown = await upload({ timeZoneIdentifier: 'UTC', deletions: ['spaceship:1'] });
    expect([unknown.status, unknown.body.deleted]).toEqual([200, 0]);
    expect((await upload({ timeZoneIdentifier: 'UTC', deletions: ['Task T3'] })).status).toBe(400);
  });

  it('takes uploads from a newer app: kinds it does not know are rejected one by one', async () => {
    await setPermissions(server, device, permissions());
    await upload({ timeZoneIdentifier: 'UTC', upserts: [record('tasks', 'task', 'T1', { title: 'a' })] });
    const result = await upload({
      timeZoneIdentifier: 'UTC', replaceModules: ['tasks', 'teleport'],
      upserts: [record('tasks', 'task', 'T2', { title: 'b' }), record('tasks', 'task_hologram', 'H1', {}), record('teleport', 'beam', 'B1', {})],
    });
    expect(result.status).toBe(200);
    expect(result.body.upserted).toBe(1);
    expect(result.body.rejected).toEqual([
      { kind: 'task_hologram', id: 'H1', reason: 'kind is not known to this server' },
      { kind: 'beam', id: 'B1', reason: 'kind is not known to this server' },
    ]);
    const status = await json(`${server.url}/v1/bridge/status`, { token: device });
    expect(status.body.mirroredRecords).toEqual({ tasks: 1 });
    // Records must still have their shape.
    expect((await upload({ timeZoneIdentifier: 'UTC', upserts: [{ module: 'tasks', kind: 'task', id: 'bad id', updatedAt: 'x', payload: {} }] })).status)
      .toBe(400);
  });

  it('encrypts mirrored content at rest', async () => {
    await setPermissions(server, device, permissions());
    await upload({ timeZoneIdentifier: 'UTC', upserts: [record('tasks', 'task', 'T1', { title: 'Call the notary about the inheritance' })] });
    const rows = await server.store.db.all<{ payload_sealed: string }>('SELECT payload_sealed FROM mirror_records');
    expect(rows).toHaveLength(1);
    expect(rows[0]!.payload_sealed).not.toContain('notary');
  });

  it('issues single-use pairing codes and supports full disconnect and account deletion', async () => {
    await setPermissions(server, device, permissions());
    const code = await json(`${server.url}/v1/bridge/pairing-code`, { method: 'POST', token: device });
    expect(code.body.code).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
    const disconnect = await json(`${server.url}/v1/bridge/disconnect`, { method: 'POST', token: device });
    expect(disconnect.status).toBe(200);
    const after = await json(`${server.url}/v1/bridge/permissions`, { token: device });
    expect(after.body.externalAccessEnabled).toBe(false);

    expect((await json(`${server.url}/v1/account`, { method: 'DELETE', token: device })).status).toBe(204);
    expect((await json(`${server.url}/v1/bridge/permissions`, { token: device })).status).toBe(401);
  });

  it('refuses development sign-in payloads that are malformed', async () => {
    expect((await json(`${server.url}/v1/auth/dev`, { method: 'POST', body: JSON.stringify({ deviceId: 'x' }) })).status).toBe(400);
    expect((await json(`${server.url}/v1/auth/apple`, { method: 'POST', body: JSON.stringify({ identityToken: 'x'.repeat(30) }) })).status).toBe(503);
  });
});

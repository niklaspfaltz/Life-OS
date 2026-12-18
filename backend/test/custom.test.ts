import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { applyModulePatch, checkDefinition, definitionFromArgs, normalizeEntryValues } from '../src/mcp/custom.js';
import { authorize } from '../src/lib/authorizer.js';
import { defaultPermissions } from '../src/lib/permissions.js';
import { catalog, connectClient, devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

// These cases mirror CustomModuleTests.swift: the device validates every command again.

const WATER = {
  name: 'Water', symbol: 'drop.fill',
  fields: [{ id: 'amount_ml', name: 'Amount', type: 'number', unit: 'ml', required: true, minimum: 0 }],
  primaryFieldId: 'amount_ml', aggregation: 'sum', chart: 'bar', showOnHome: true, dailyGoal: 2000,
};
const MOOD = {
  name: 'Mood', symbol: 'face.smiling',
  fields: [
    { id: 'mood', name: 'Mood', type: 'rating' },
    { id: 'energy', name: 'Energy', type: 'choice', choices: ['low', 'ok', 'high'] },
    { id: 'slept_well', name: 'Slept well', type: 'toggle' },
  ],
  primaryFieldId: 'mood', aggregation: 'average', chart: 'line', showOnHome: true,
};

const message = (fn: () => unknown) => {
  try {
    fn();
    return null;
  } catch (error) {
    return (error as Error).message;
  }
};

describe('custom module rules', () => {
  it('fills the same defaults as the app', () => {
    const definition = definitionFromArgs({ name: 'Water', fields: WATER.fields });
    expect(definition).toMatchObject({ primaryFieldId: 'amount_ml', aggregation: 'sum', chart: 'bar', showOnHome: true, symbol: 'square.grid.2x2.fill' });
    expect(definitionFromArgs({ name: 'Mood', fields: MOOD.fields })).toMatchObject({ primaryFieldId: 'mood', aggregation: 'average' });
    expect(definitionFromArgs({ name: 'Log', fields: [{ id: 'what', name: 'What', type: 'text' }] })).toMatchObject({ primaryFieldId: null, aggregation: 'count' });
  });

  it('rejects invalid definitions', () => {
    expect(message(() => checkDefinition(WATER))).toBeNull();
    expect(message(() => checkDefinition({ ...WATER, name: ' ' }))).toContain('module name');
    expect(message(() => checkDefinition({ ...WATER, fields: [] }))).toContain('1 to 12 fields');
    expect(message(() => checkDefinition({ ...WATER, fields: [...WATER.fields, { id: 'amount_ml', name: 'X', type: 'number' }] }))).toContain('used twice');
    expect(message(() => checkDefinition({ ...WATER, fields: [{ id: 'pick', name: 'Pick', type: 'choice', choices: ['One', 'one'] }], primaryFieldId: null }))).toContain('twice');
    expect(message(() => checkDefinition({ ...MOOD, primaryFieldId: 'energy' }))).toContain('charted field');
    expect(message(() => checkDefinition({ ...WATER, fields: [{ ...WATER.fields[0], minimum: 5, maximum: 1 }] }))).toContain('above its maximum');
  });

  it('applies patches: removed fields keep their id, re-adding restores them', () => {
    const removed = applyModulePatch(MOOD, { removeFieldIds: ['mood'] });
    expect(removed.primaryFieldId).toBeNull();
    expect((removed.removedFields as Array<{ id: string }>).map((f) => f.id)).toEqual(['mood']);
    const restored = applyModulePatch(removed, { addFields: [{ id: 'mood', name: 'Mood', type: 'rating' }] });
    expect(restored.removedFields).toEqual([]);
    expect(message(() => applyModulePatch(removed, { addFields: [{ id: 'mood', name: 'Mood', type: 'number' }] }))).toContain('removed rating field');
    expect(message(() => applyModulePatch(MOOD, {}))).toBe('The change is empty.');
    expect(message(() => applyModulePatch(MOOD, { updateFields: [{ id: 'nope', name: 'X' }] }))).toContain('nope is not a field');
  });

  it('validates entry values like the app', () => {
    expect(normalizeEntryValues(MOOD, { mood: 4, energy: ' HIGH ', slept_well: true }, null, '')).toEqual({ mood: 4, energy: 'high', slept_well: true });
    const cases: Array<[Record<string, unknown>, string]> = [
      [{ mood: 6 }, '1 to 5'], [{ mood: 2.5 }, '1 to 5'], [{ energy: 'max' }, 'one of'], [{ slept_well: 'yes' }, 'true or false'],
      [{ nope: 1 }, 'Unknown field nope'], [{}, 'at least one value'],
    ];
    for (const [input, fragment] of cases) expect(message(() => normalizeEntryValues(MOOD, input, null, ''))).toContain(fragment);
    expect(message(() => normalizeEntryValues(WATER, { amount_ml: -1 }, null, ''))).toContain('at least 0');
    expect(message(() => normalizeEntryValues(WATER, {}, null, 'only a note'))).toContain('is required');
    expect(normalizeEntryValues(MOOD, { mood: null, slept_well: false }, { mood: 3, energy: 'ok' }, '')).toEqual({ energy: 'ok', slept_well: false });
  });

  it('always asks the user before a module is created or changed', () => {
    const p = { ...defaultPermissions(), externalAccessEnabled: true };
    expect(authorize(catalog, 'create_custom_module', { name: 'Water', fields: WATER.fields }, p)).toEqual({
      kind: 'requireConfirmation', module: 'custom', reason: 'Module changes are applied only after you review them.',
    });
    expect(authorize(catalog, 'add_custom_entry', { moduleId: 'm', values: { amount_ml: 1 } }, p)).toEqual({ kind: 'execute', module: 'custom' });
    expect(authorize(catalog, 'request_deletion', { entityType: 'custom_entry', id: 'e' }, p)).toEqual({ kind: 'pendingDeletion', module: 'custom' });
    expect(authorize(catalog, 'create_custom_module', { name: 'W', symbol: 'rocket', fields: WATER.fields }, p).kind).toBe('denied');
  });
});

const MODULE_ID = '33333333-3333-4333-8333-333333333301';
const ENTRY_ID = '44444444-4444-4444-8444-444444444401';

async function mcpClient(server: TestServer, accessToken: string): Promise<Client> {
  const client = new Client({ name: 'standard-test', version: '1.0.0' });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${server.url}/mcp`), {
    requestInit: { headers: { Authorization: `Bearer ${accessToken}` } },
  }));
  return client;
}

const parse = (result: Awaited<ReturnType<Client['callTool']>>) =>
  JSON.parse((result.content as Array<{ type: string; text: string }>)[0]!.text);

describe('custom modules over MCP', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
    await setPermissions(server, device, permissions());
    await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin', replaceModules: ['custom'],
        upserts: [
          { module: 'custom', kind: 'custom_module', id: MODULE_ID, updatedAt: '2026-06-09T08:00:00Z', payload: { ...WATER, createdAt: '2026-06-01T09:00:00+02:00' } },
          { module: 'custom', kind: 'custom_entry', id: ENTRY_ID, updatedAt: '2026-06-09T08:00:00Z',
            payload: { moduleId: MODULE_ID, date: '2026-06-09T08:00:00+02:00', day: '2026-06-09', values: { amount_ml: 250 } } },
        ],
      }),
    });
  });
  afterEach(async () => server.close());

  it('proposes module changes, records entries and validates them against the module', async () => {
    const { tokens } = await connectClient(server, device, ['custom:write']);
    const client = await mcpClient(server, tokens.access_token);

    const modules = parse(await client.callTool({ name: 'get_custom_modules', arguments: {} }));
    expect(modules.modules[0]).toMatchObject({ id: MODULE_ID, name: 'Water', entryCount: 1 });

    const created = parse(await client.callTool({ name: 'create_custom_module', arguments: { name: 'Mood', fields: MOOD.fields } }));
    expect(created.status).toBe('awaiting_user_confirmation');
    const changed = parse(await client.callTool({ name: 'update_custom_module', arguments: { id: MODULE_ID, dailyGoal: 2500 } }));
    expect(changed.status).toBe('awaiting_user_confirmation');
    const badPatch = await client.callTool({ name: 'update_custom_module', arguments: { id: MODULE_ID, removeFieldIds: ['amount_ml'] } });
    expect(badPatch.isError).toBe(true);

    const added = parse(await client.callTool({ name: 'add_custom_entry', arguments: { moduleId: MODULE_ID, values: { amount_ml: 500 }, date: '2026-06-09' } }));
    expect(added.status).toBe('queued');
    const entries = parse(await client.callTool({ name: 'get_custom_entries', arguments: { moduleId: MODULE_ID, days: 365 } }));
    expect(entries.entries.find((e: { id: string }) => e.id === added.id)).toMatchObject({
      values: { amount_ml: 500 }, day: '2026-06-09', date: '2026-06-09T12:00:00+02:00', pendingSync: true,
    });
    expect(entries.daily.find((d: { day: string }) => d.day === '2026-06-09')).toEqual({ day: '2026-06-09', value: 750, entries: 2 });

    const wrongValue = await client.callTool({ name: 'add_custom_entry', arguments: { moduleId: MODULE_ID, values: { glasses: 2 } } });
    expect(wrongValue.isError).toBe(true);
    expect(parse(wrongValue).error).toContain('Unknown field glasses');
    const noModule = await client.callTool({ name: 'add_custom_entry', arguments: { moduleId: 'nope', values: { amount_ml: 1 } } });
    expect(parse(noModule).error).toContain('No custom module with id nope');

    const edited = parse(await client.callTool({ name: 'update_custom_entry', arguments: { id: ENTRY_ID, values: { amount_ml: 300 }, note: 'after the run' } }));
    expect(edited.status).toBe('queued');
    const deletion = parse(await client.callTool({ name: 'request_deletion', arguments: { entityType: 'custom_module', id: MODULE_ID } }));
    expect(deletion.status).toBe('awaiting_user_approval');

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; status: string }) => [c.toolName, c.status])).toEqual([
      ['create_custom_module', 'awaitingUser'], ['update_custom_module', 'awaitingUser'], ['add_custom_entry', 'pending'],
      ['update_custom_entry', 'pending'], ['request_deletion', 'awaitingUser'],
    ]);
    await client.close();
  });

  it('is unavailable without the custom scope or when the module is off in the app', async () => {
    const { tokens } = await connectClient(server, device, ['tasks:write']);
    const client = await mcpClient(server, tokens.access_token);
    expect((await client.listTools()).tools.map((t) => t.name)).not.toContain('get_custom_modules');
    await client.close();

    const off = permissions();
    off.modules.custom = 'off';
    await setPermissions(server, device, off);
    const second = await connectClient(server, device, ['custom:write']);
    const other = await mcpClient(server, second.tokens.access_token);
    const denied = await other.callTool({ name: 'get_custom_modules', arguments: {} });
    expect(denied.isError).toBe(true);
    await other.close();
  });
});

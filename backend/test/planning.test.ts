import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { authorize } from '../src/lib/authorizer.js';
import { defaultPermissions } from '../src/lib/permissions.js';
import { checkSemantics } from '../src/mcp/writes.js';
import { catalog, connectClient, devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

// These cases mirror DayPlanningClaudeTests in DayPlanningTests.swift: the device checks every write again.

const message = (fn: () => unknown) => {
  try {
    fn();
    return null;
  } catch (error) {
    return (error as Error).message;
  }
};

const day = (date: string, kind: string, extra: Record<string, unknown> = {}) => ({
  module: 'planner', kind: 'day_context', id: date, updatedAt: '2026-06-10T06:00:00Z',
  payload: {
    date, weekday: 'Wednesday', kind, isFreeDay: kind === 'holiday', activeHours: { start: '07:00', end: '22:00' },
    entries: [], busy: [], free: [{ start: `${date}T07:00:00+02:00`, end: `${date}T22:00:00+02:00`, minutes: 900 }], freeMinutes: 900,
    ...extra,
  },
});

const PROFILE = {
  module: 'planner', kind: 'planning_profile', id: 'current', updatedAt: '2026-06-10T06:00:00Z',
  payload: {
    activeHours: { start: '07:00', end: '22:00' }, morningPlanner: true, morningPlannerUntil: '12:00', suggestTasks: true,
    rules: [], customIdeas: [], notInterested: [], oftenPlanned: [],
  },
};

describe('day planning rules', () => {
  it('runs planner writes directly but only with valid values', () => {
    const p = { ...defaultPermissions(), externalAccessEnabled: true };
    expect(p.modules.planner).toBe('readWrite');
    expect(authorize(catalog, 'get_day_context', {}, p)).toEqual({ kind: 'execute', module: 'planner' });
    expect(authorize(catalog, 'get_day_context', { date: '2026-06-10', days: 14 }, p).kind).toBe('execute');
    expect(authorize(catalog, 'get_day_context', { days: 15 }, p).kind).toBe('denied');
    expect(authorize(catalog, 'set_availability_rule', { match: 'title', value: 'Schicht', category: 'work' }, p))
      .toEqual({ kind: 'execute', module: 'planner' });
    expect(authorize(catalog, 'set_availability_rule', { match: 'regex', value: 'Schicht', category: 'work' }, p).kind).toBe('denied');
    expect(authorize(catalog, 'set_availability_rule', { match: 'title', value: 'Schicht', category: 'party' }, p).kind).toBe('denied');
    expect(authorize(catalog, 'set_availability_rule', { match: 'title', value: 'x'.repeat(81), category: 'work' }, p).kind).toBe('denied');
    expect(authorize(catalog, 'add_activity_idea', { title: 'Climbing', minutes: 90, category: 'movement', times: ['afternoon'] }, p))
      .toEqual({ kind: 'execute', module: 'planner' });
    expect(authorize(catalog, 'add_activity_idea', { title: 'Climbing', minutes: 3, category: 'movement' }, p).kind).toBe('denied');
    expect(authorize(catalog, 'add_activity_idea', { title: 'Climbing', minutes: 90, category: 'sport' }, p).kind).toBe('denied');
    expect(authorize(catalog, 'add_activity_idea', { title: 'Climbing', minutes: 90, category: 'movement', times: ['night'] }, p).kind)
      .toBe('denied');

    const readOnly = { ...p, modules: { ...p.modules, planner: 'readOnly' as const } };
    expect(authorize(catalog, 'get_day_context', {}, readOnly).kind).toBe('execute');
    expect(authorize(catalog, 'set_availability_rule', { match: 'calendar', value: 'Schulferien', category: 'vacation' }, readOnly).kind)
      .toBe('denied');
    expect(authorize(catalog, 'add_activity_idea', { title: 'Climbing', minutes: 90, category: 'movement' }, readOnly).kind).toBe('denied');
  });

  it('checks what the schema cannot express', () => {
    expect(message(() => checkSemantics('set_availability_rule', { match: 'title', value: '   ', category: 'work' }))).toBe('value is required.');
    expect(message(() => checkSemantics('set_availability_rule', { match: 'title', value: 'Schicht', category: 'work' }))).toBeNull();
    expect(message(() => checkSemantics('add_activity_idea', { title: ' ', minutes: 30, category: 'mind' }))).toBe('title is required.');
    expect(message(() => checkSemantics('add_activity_idea', { title: 'Chess', minutes: 30, category: 'mind' }))).toBeNull();
  });
});

async function mcpClient(server: TestServer, accessToken: string): Promise<Client> {
  const client = new Client({ name: 'standard-test', version: '1.0.0' });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${server.url}/mcp`), {
    requestInit: { headers: { Authorization: `Bearer ${accessToken}` } },
  }));
  return client;
}

const parse = (result: Awaited<ReturnType<Client['callTool']>>) =>
  JSON.parse((result.content as Array<{ type: string; text: string }>)[0]!.text);

describe('day planning over MCP', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
    await setPermissions(server, device, permissions());
  });
  afterEach(async () => server.close());

  it('reads the days the app shared and queues rules and ideas for the device', async () => {
    const { tokens } = await connectClient(server, device, ['planner:write']);
    const client = await mcpClient(server, tokens.access_token);

    const missing = await client.callTool({ name: 'get_day_context', arguments: {} });
    expect(missing.isError).toBe(true);
    expect(parse(missing).error).toContain('has not shared its day planning');

    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin', replaceModules: ['planner'],
        upserts: [day('2026-06-10', 'workday'), day('2026-06-11', 'holiday', { freeBecause: 'Fronleichnam' }), PROFILE],
      }),
    });
    expect(upload.body.rejected).toEqual([]);

    const two = parse(await client.callTool({ name: 'get_day_context', arguments: { date: '2026-06-10', days: 2 } }));
    expect(two.timeZone).toBe('Europe/Berlin');
    expect(two.days.map((d: { id: string; kind: string }) => [d.id, d.kind])).toEqual([['2026-06-10', 'workday'], ['2026-06-11', 'holiday']]);
    expect(two.days[1].freeBecause).toBe('Fronleichnam');
    expect(two.profile.morningPlannerUntil).toBe('12:00');
    expect(two.note).toBeUndefined();

    const more = parse(await client.callTool({ name: 'get_day_context', arguments: { date: '2026-06-11', days: 4 } }));
    expect(more.to).toBe('2026-06-14');
    expect(more.days).toHaveLength(1);
    expect(more.note).toContain('refreshes it when the app opens');

    const tooMany = await client.callTool({ name: 'get_day_context', arguments: { days: 30 } });
    expect(tooMany.isError).toBe(true);

    const rule = parse(await client.callTool({
      name: 'set_availability_rule', arguments: { match: 'calendar', value: 'Schulferien', category: 'vacation' },
    }));
    expect(rule.status).toBe('queued');
    // The rule is applied on the device; until then reads do not show it.
    expect(rule.message).toContain('reads show it after that');
    const idea = parse(await client.callTool({
      name: 'add_activity_idea', arguments: { title: 'Climbing', minutes: 90, category: 'movement', times: ['afternoon', 'evening'] },
    }));
    expect(idea.status).toBe('queued');

    const blank = await client.callTool({ name: 'set_availability_rule', arguments: { match: 'title', value: '  ', category: 'work' } });
    expect(blank.isError).toBe(true);
    expect(parse(blank).error).toContain('value is required');

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; status: string; module: string }) => [c.toolName, c.status, c.module])).toEqual([
      ['set_availability_rule', 'pending', 'planner'],
      ['add_activity_idea', 'pending', 'planner'],
    ]);
    await client.close();
  });

  it('rejects day records filed under another module', async () => {
    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin',
        upserts: [{ ...day('2026-06-10', 'workday'), module: 'calendar' }, { ...PROFILE, module: 'tasks' }],
      }),
    });
    expect(upload.body.rejected).toHaveLength(2);
  });

  it('needs the planner scope', async () => {
    const { tokens } = await connectClient(server, device, ['calendar:read']);
    const client = await mcpClient(server, tokens.access_token);
    const names = (await client.listTools()).tools.map((t) => t.name);
    expect(names).not.toContain('get_day_context');
    expect(names).not.toContain('set_availability_rule');
    await client.close();

    const { tokens: readOnly } = await connectClient(server, device, ['planner:read']);
    const reader = await mcpClient(server, readOnly.access_token);
    const readable = (await reader.listTools()).tools.map((t) => t.name);
    expect(readable).toContain('get_day_context');
    expect(readable).not.toContain('add_activity_idea');
    await reader.close();
  });
});

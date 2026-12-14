import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import type { MirrorRecord } from '../src/bridge/mirror.js';
import { dayKey } from '../src/lib/time.js';
import { activityKey, duration, logFreeTime, parseRatings, rateFreeTime } from '../src/mcp/freeTime.js';
import { connectClient, devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

// These cases mirror FreeTimeTests.swift, ToolWriteParserTests and the rate_free_time and
// log_free_time rules in ToolWriteApplier: the device checks every write again.

const message = (fn: () => unknown) => {
  try {
    fn();
    return null;
  } catch (error) {
    return (error as Error).message;
  }
};

const NOW = new Date('2026-06-10T12:00:00+02:00');
const record = (kind: MirrorRecord['kind'], id: string, payload: Record<string, unknown>): MirrorRecord =>
  ({ module: 'freeTime', kind, id, updatedAt: '2026-06-09T20:00:00Z', payload } as MirrorRecord);
const entry = (id: string, date: string, activity: string, minutes: number) =>
  record('free_time_entry', id, { date, activity, minutes, createdAt: `${date}T20:00:00+02:00` });
const PROFILE = record('free_time_profile', 'current', {
  ratings: [{ activity: 'Reading', rating: 'productive', ratedBy: 'user', updatedAt: '2026-06-08T21:00:00+02:00' }],
});
const ENTRIES = [entry('a', '2026-06-08', 'Gaming', 90), entry('b', '2026-06-09', 'Reading', 30), entry('c', '2026-03-01', 'Chess', 60)];

describe('free time rules', () => {
  it('folds activities like the app', () => {
    expect(activityKey('  Straße   MALEN ')).toBe('strasse malen');
    expect(activityKey('Café')).toBe(activityKey('cafe'));
  });

  it('checks the shape of a rating call', () => {
    expect(message(() => parseRatings({}))).toBe('ratings must list 1 to 30 activities.');
    expect(message(() => parseRatings({ ratings: Array.from({ length: 31 }, () => ({ activity: 'x', rating: 'neutral' })) })))
      .toBe('ratings must list 1 to 30 activities.');
    expect(message(() => parseRatings({ ratings: [{ activity: ' ', rating: 'neutral' }] }))).toBe('ratings[0].activity must have 1 to 60 characters.');
    expect(message(() => parseRatings({ ratings: [{ activity: 'Gaming', rating: 'bad' }] })))
      .toBe('ratings[0].rating must be productive, neutral or unproductive.');
    expect(message(() => parseRatings({ ratings: [{ activity: 'Gaming', rating: 'neutral', reason: 'x'.repeat(201) }] })))
      .toBe('ratings[0].reason may be at most 200 characters.');
    expect(message(() => parseRatings({ ratings: [{ activity: 'Gaming', rating: 'neutral' }, { activity: 'GAMING ', rating: 'productive' }] })))
      .toBe('“GAMING” is listed twice.');
  });

  it('rates only logged activities and never over the user', () => {
    const rate = (ratings: unknown[], profile: MirrorRecord | null = PROFILE) =>
      rateFreeTime({ ratings }, profile, ENTRIES, NOW, 'Europe/Berlin');
    expect(message(() => rate([{ activity: 'Gaming', rating: 'unproductive' }], null))).toContain('has not shared free time yet');
    expect(message(() => rate([{ activity: 'Chess', rating: 'productive' }])))
      .toBe('No free time called “Chess” was logged in the last 12 weeks. Rate only activities get_free_time lists.');
    expect(message(() => rate([{ activity: 'Gaming', rating: 'unproductive' }, { activity: 'reading', rating: 'neutral' }])))
      .toBe('The user rated “Reading” as productive themselves. Leave it out; they can change it in Free time.');

    expect(rate([{ activity: ' gaming ', rating: 'unproductive', reason: '  Mostly   menus ' }])).toEqual({
      ratings: [
        { activity: 'gaming', rating: 'unproductive', reason: 'Mostly menus', ratedBy: 'claude', updatedAt: '2026-06-10T12:00:00+02:00' },
        { activity: 'Reading', rating: 'productive', ratedBy: 'user', updatedAt: '2026-06-08T21:00:00+02:00' },
      ],
      options: { ratings: ['productive', 'neutral', 'unproductive'] },
    });
  });

  it('checks a free-time log like the app', () => {
    const log = (args: Record<string, unknown>, entries: MirrorRecord[] = ENTRIES) => logFreeTime(args, entries, NOW, 'Europe/Berlin');
    expect(message(() => log({ activity: 'Gaming', minutes: 30 }))).toBe('date is required.');
    expect(message(() => log({ date: '2026-6-9', activity: 'Gaming', minutes: 30 }))).toBe('date must be a date like 2026-03-01.');
    expect(message(() => log({ date: '2026-02-30', activity: 'Gaming', minutes: 30 }))).toBe('date must be a date like 2026-03-01.');
    expect(message(() => log({ date: '2026-06-09', activity: '  ', minutes: 30 }))).toBe('activity must have 1 to 60 characters.');
    expect(message(() => log({ date: '2026-06-09', activity: 'x'.repeat(61), minutes: 30 }))).toBe('activity must have 1 to 60 characters.');
    for (const minutes of [0, 1441, 1.5, '30', undefined]) {
      expect(message(() => log({ date: '2026-06-09', activity: 'Gaming', minutes }))).toBe('minutes must be a whole number from 1 to 1440.');
    }
    // Today (10 June in Berlin) and the six days before.
    expect(message(() => log({ date: '2026-06-11', activity: 'Gaming', minutes: 30 })))
      .toBe('date must be today or one of the 6 days before (2026-06-04 to 2026-06-10).');
    expect(message(() => log({ date: '2026-06-03', activity: 'Gaming', minutes: 30 })))
      .toBe('date must be today or one of the 6 days before (2026-06-04 to 2026-06-10).');
    expect(log({ date: '2026-06-04', activity: 'Gaming', minutes: 30 }).id).toBeNull();
  });

  it('adds to the day\'s entry of the activity or makes a new one', () => {
    const log = (args: Record<string, unknown>, entries: MirrorRecord[] = ENTRIES) => logFreeTime(args, entries, NOW, 'Europe/Berlin');
    // Another spelling of the same activity joins its entry, which keeps its name.
    expect(log({ date: '2026-06-08', activity: '  GAMING ', minutes: 45 })).toEqual({
      id: 'a',
      payload: { date: '2026-06-08', activity: 'Gaming', minutes: 135, createdAt: '2026-06-08T20:00:00+02:00', updatedAt: '2026-06-10T12:00:00+02:00' },
    });
    expect(log({ date: '2026-06-09', activity: ' Board   games ', minutes: 60 })).toEqual({
      id: null,
      payload: { date: '2026-06-09', activity: 'Board games', minutes: 60, createdAt: '2026-06-10T12:00:00+02:00', updatedAt: '2026-06-10T12:00:00+02:00' },
    });
    // A day has 24 hours: an entry stops at 24 hours, and so does the day.
    const full = [entry('x', '2026-06-09', 'Sleepover', 1400), entry('y', '2026-06-09', 'Reading', 30)];
    expect(message(() => log({ date: '2026-06-09', activity: 'Gaming', minutes: 20 }, full)))
      .toBe('A day has 24 hours. Together the entries of this day would be 24 h 10 min.');
    expect(message(() => log({ date: '2026-06-09', activity: 'sleepover', minutes: 60 }, full)))
      .toBe('A day has 24 hours. Together the entries of this day would be 24 h 30 min.');
    expect(log({ date: '2026-06-09', activity: 'Reading', minutes: 10 }, full).payload.minutes).toBe(40);
    expect([duration(45), duration(120), duration(90)]).toEqual(['45 min', '2 h', '1 h 30 min']);
  });

  it('keeps at most 300 rated activities', () => {
    const full = record('free_time_profile', 'current', {
      ratings: Array.from({ length: 300 }, (_, i) => ({ activity: `Thing ${i}`, rating: 'neutral', ratedBy: 'claude' })),
    });
    expect(message(() => rateFreeTime({ ratings: [{ activity: 'Gaming', rating: 'neutral' }] }, full, ENTRIES, NOW, 'Europe/Berlin')))
      .toBe('There are already 300 rated activities. Remove some in Free time first.');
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

describe('free time over MCP', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
    const p = permissions();
    await setPermissions(server, device, { ...p, modules: { ...p.modules, freeTime: 'readWrite' } });
  });
  afterEach(async () => server.close());

  it('reads the week and queues ratings that reads show at once', async () => {
    // The server works with the real clock: today's entries.
    const today = dayKey(new Date(), 'Europe/Berlin');
    const recent = [entry('a', today, 'Gaming', 90), entry('b', today, 'Reading', 30)];
    const { tokens } = await connectClient(server, device, ['freeTime:write']);
    const client = await mcpClient(server, tokens.access_token);

    const missing = await client.callTool({ name: 'get_free_time', arguments: {} });
    expect(missing.isError).toBe(true);
    expect(parse(missing).error).toContain('has not shared free time yet');

    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin', replaceModules: ['freeTime'],
        upserts: [PROFILE, ...recent].map((r) => ({ module: r.module, kind: r.kind, id: r.id, updatedAt: r.updatedAt, payload: r.payload })),
      }),
    });
    expect(upload.body.rejected).toEqual([]);

    const week = parse(await client.callTool({ name: 'get_free_time', arguments: { weekOf: today } }));
    expect(week.minutesByRating).toEqual({ productive: 30, neutral: 0, unproductive: 0, unrated: 90 });
    expect(week.unratedActivities).toEqual(['Gaming']);

    const refused = await client.callTool({ name: 'rate_free_time', arguments: { ratings: [{ activity: 'Reading', rating: 'neutral' }] } });
    expect(refused.isError).toBe(true);
    expect(parse(refused).error).toContain('rated “Reading” as productive themselves');

    const rated = parse(await client.callTool({
      name: 'rate_free_time', arguments: { ratings: [{ activity: 'Gaming', rating: 'unproductive', reason: 'Late at night' }] },
    }));
    expect(rated.status).toBe('queued');
    const after = parse(await client.callTool({ name: 'get_free_time', arguments: { weekOf: today } }));
    expect(after.minutesByRating.unproductive).toBe(90);
    expect(after.activities[0]).toMatchObject({ activity: 'Gaming', rating: 'unproductive', ratedBy: 'claude', reason: 'Late at night' });

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; status: string; module: string }) => [c.toolName, c.status, c.module])).toEqual([
      ['rate_free_time', 'pending', 'freeTime'],
    ]);
    await client.close();
  });

  it('logs free time that reads show at once, beside the day\'s split', async () => {
    const today = dayKey(new Date(), 'Europe/Berlin');
    const split = record('free_time_day', today, {
      date: today, activeMinutes: 900, calendarMinutes: 510, focusMinutes: 120.4,
      focus: [{ label: 'Homework', minutes: 120 }, { label: '', minutes: 5 }, { minutes: 3 }], freeMinutes: 270,
    });
    const broken = record('free_time_day', '2026-01-05', { date: '2026-01-05', activeMinutes: -1, calendarMinutes: 0, focusMinutes: 0, freeMinutes: 0 });
    const { tokens } = await connectClient(server, device, ['freeTime:write']);
    const client = await mcpClient(server, tokens.access_token);
    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin', replaceModules: ['freeTime'],
        upserts: [PROFILE, split, broken, entry('a', today, 'Gaming', 90)]
          .map((r) => ({ module: r.module, kind: r.kind, id: r.id, updatedAt: r.updatedAt, payload: r.payload })),
      }),
    });
    expect(upload.body.rejected).toEqual([]);

    const before = parse(await client.callTool({ name: 'get_free_time', arguments: { weekOf: today } }));
    expect(before.daySplits).toEqual([{
      date: today, activeMinutes: 900, calendarMinutes: 510, focusMinutes: 120, focus: [{ label: 'Homework', minutes: 120 }],
      freeMinutes: 270, loggedMinutes: 90, unloggedMinutes: 180,
    }]);

    const refused = await client.callTool({ name: 'log_free_time', arguments: { date: today, activity: 'Sleepover', minutes: 1400 } });
    expect(refused.isError).toBe(true);
    expect(parse(refused).error).toBe('A day has 24 hours. Together the entries of this day would be 24 h 50 min.');

    const joined = parse(await client.callTool({ name: 'log_free_time', arguments: { date: today, activity: 'gaming', minutes: 30 } }));
    expect(joined).toMatchObject({ status: 'queued', id: 'a' });
    const added = parse(await client.callTool({ name: 'log_free_time', arguments: { date: today, activity: 'Football', minutes: 60 } }));
    expect(added.status).toBe('queued');
    expect(added.id).toMatch(/^[0-9A-F-]{36}$/);

    const after = parse(await client.callTool({ name: 'get_free_time', arguments: { weekOf: today } }));
    // Ordered by when each entry was made; the fixture's entry is made at 20:00, so sort here.
    expect(after.days[0].entries.map((e: { id: string; activity: string; minutes: number }) => [e.id, e.activity, e.minutes])
      .sort((x: string[], y: string[]) => (x[1]! < y[1]! ? -1 : 1)))
      .toEqual([[added.id, 'Football', 60], ['a', 'Gaming', 120]]);
    expect(after.daySplits[0]).toMatchObject({ loggedMinutes: 180, unloggedMinutes: 90 });

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; access: string; assignedEntityID: string | null }) =>
      [c.toolName, c.access, c.assignedEntityID !== null])).toEqual([
      ['log_free_time', 'create', true], ['log_free_time', 'create', true],
    ]);
    expect(queue.body.commands[1].assignedEntityID).toBe(added.id);
    await client.close();
  });

  it('is unavailable without the scope', async () => {
    const { tokens } = await connectClient(server, device, ['tasks:write']);
    const client = await mcpClient(server, tokens.access_token);
    const names = (await client.listTools()).tools.map((t) => t.name);
    expect(names).not.toContain('rate_free_time');
    expect(names).not.toContain('get_free_time');
    expect(names).not.toContain('log_free_time');
    await client.close();
  });
});

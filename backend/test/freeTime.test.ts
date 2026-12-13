import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import type { MirrorRecord } from '../src/bridge/mirror.js';
import { dayKey } from '../src/lib/time.js';
import { activityKey, parseRatings, rateFreeTime } from '../src/mcp/freeTime.js';
import { connectClient, devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

// These cases mirror FreeTimeTests.swift and the rate_free_time rules in ToolWriteApplier:
// the device checks every rating again.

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

  it('is unavailable without the scope', async () => {
    const { tokens } = await connectClient(server, device, ['tasks:write']);
    const client = await mcpClient(server, tokens.access_token);
    const names = (await client.listTools()).tools.map((t) => t.name);
    expect(names).not.toContain('rate_free_time');
    expect(names).not.toContain('get_free_time');
    await client.close();
  });
});

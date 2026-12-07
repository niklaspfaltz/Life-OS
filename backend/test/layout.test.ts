import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { authorize } from '../src/lib/authorizer.js';
import { defaultPermissions, parsePermissions } from '../src/lib/permissions.js';
import { checkSemantics } from '../src/mcp/writes.js';
import { catalog, connectClient, devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

// These cases mirror AppLayoutTests.swift: the device checks every proposal again.

const message = (fn: () => unknown) => {
  try {
    fn();
    return null;
  } catch (error) {
    return (error as Error).message;
  }
};

const LAYOUT = {
  mode: 'system', accent: 'champagne', density: 'comfortable',
  homeSections: ['todayOverview', 'quickActions', 'agenda', 'tasks'],
  hiddenHomeSections: ['habits', 'myModules', 'dailyProgress', 'sleep', 'focus', 'goals', 'journalPrompt'],
  tabs: ['planner', 'tasks', 'journal'],
  recentChanges: [],
  options: { accents: [{ id: 'champagne', name: 'Champagne', description: 'warm, muted gold (the default)', light: '#6E5B37', dark: '#C9AE7C' }] },
};

describe('look and layout rules', () => {
  it('always asks the user, and only accepts the presets', () => {
    const p = { ...defaultPermissions(), externalAccessEnabled: true };
    expect(p.modules.appearance).toBe('readWrite');
    expect(authorize(catalog, 'update_app_layout', { accent: 'sage' }, p)).toEqual({
      kind: 'requireConfirmation', module: 'appearance', reason: 'Changes to the look and layout are applied only after you review them.',
    });
    expect(authorize(catalog, 'get_app_layout', {}, p)).toEqual({ kind: 'execute', module: 'appearance' });
    expect(authorize(catalog, 'update_app_layout', { accent: 'neon' }, p).kind).toBe('denied');
    expect(authorize(catalog, 'update_app_layout', { tabs: ['planner'] }, p).kind).toBe('denied');
    expect(authorize(catalog, 'update_app_layout', { tabs: ['planner', 'tasks', 'settings'] }, p).kind).toBe('denied');
    expect(authorize(catalog, 'update_app_layout', { colour: '#FF0000' }, p).kind).toBe('denied');
    // Settings uploaded before the module existed leave it off.
    expect(parsePermissions({ modules: { tasks: 'readWrite' } })!.modules.appearance).toBe('off');
  });

  it('checks what the schema cannot express', () => {
    expect(message(() => checkSemantics('update_app_layout', {}))).toContain('at least one of');
    expect(message(() => checkSemantics('update_app_layout', { homeSections: ['agenda', 'agenda'] }))).toContain('a card more than once');
    expect(message(() => checkSemantics('update_app_layout', { tabs: ['planner', 'tasks', 'tasks'] }))).toContain('a module more than once');
    expect(message(() => checkSemantics('update_app_layout', { density: 'compact' }))).toBeNull();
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

describe('look and layout over MCP', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
    await setPermissions(server, device, permissions());
  });
  afterEach(async () => server.close());

  it('reads the layout the app shared and queues proposals for the user', async () => {
    const { tokens } = await connectClient(server, device, ['appearance:write']);
    const client = await mcpClient(server, tokens.access_token);

    const missing = await client.callTool({ name: 'get_app_layout', arguments: {} });
    expect(missing.isError).toBe(true);
    expect(parse(missing).error).toContain('has not shared its look and layout');

    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin', replaceModules: ['appearance'],
        upserts: [{ module: 'appearance', kind: 'app_layout', id: 'current', updatedAt: '2026-06-09T08:00:00Z', payload: LAYOUT }],
      }),
    });
    expect(upload.body.rejected).toEqual([]);
    expect(parse(await client.callTool({ name: 'get_app_layout', arguments: {} }))).toEqual(LAYOUT);

    const proposed = parse(await client.callTool({ name: 'update_app_layout', arguments: { accent: 'sage', tabs: ['planner', 'habits', 'health'] } }));
    expect(proposed.status).toBe('awaiting_user_confirmation');
    // Nothing changes before the user approves.
    expect(parse(await client.callTool({ name: 'get_app_layout', arguments: {} })).accent).toBe('champagne');

    const empty = await client.callTool({ name: 'update_app_layout', arguments: {} });
    expect(empty.isError).toBe(true);
    const twice = await client.callTool({ name: 'update_app_layout', arguments: { homeSections: ['agenda', 'agenda'] } });
    expect(parse(twice).error).toContain('more than once');

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; status: string; module: string }) => [c.toolName, c.status, c.module])).toEqual([
      ['update_app_layout', 'awaitingUser', 'appearance'],
    ]);
    await client.close();
  });

  it('rejects layout records filed under another module', async () => {
    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin',
        upserts: [{ module: 'tasks', kind: 'app_layout', id: 'current', updatedAt: '2026-06-09T08:00:00Z', payload: LAYOUT }],
      }),
    });
    expect(upload.body.rejected).toHaveLength(1);
  });

  it('is unavailable without the scope', async () => {
    const { tokens } = await connectClient(server, device, ['tasks:write']);
    const client = await mcpClient(server, tokens.access_token);
    expect((await client.listTools()).tools.map((t) => t.name)).not.toContain('update_app_layout');
    await client.close();
  });
});

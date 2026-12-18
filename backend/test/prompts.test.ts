import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { ErrorCode, McpError } from '@modelcontextprotocol/sdk/types.js';
import { defaultPermissions } from '../src/lib/permissions.js';
import { getPrompt, MAX_SAVE_TEXT_LENGTH, promptsFor } from '../src/mcp/prompts.js';
import { catalog, connectClient, devLogin, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

const ALL_TOOLS = catalog.tools.map((tool) => tool.name);
const MODULES = [...new Set(catalog.tools.map((tool) => tool.module).filter((m): m is NonNullable<typeof m> => m !== null))];
const toolsOf = (module: string) => catalog.tools.filter((tool) => tool.module === module).map((tool) => tool.name);
const without = (...modules: string[]) => new Set(ALL_TOOLS.filter((name) => !modules.some((m) => toolsOf(m).includes(name))));
const only = (...modules: string[]) => new Set(modules.flatMap(toolsOf));

const textOf = (tools: ReadonlySet<string>, name: string, args?: Record<string, string>) => {
  const content = getPrompt(tools, name, args).messages[0]!.content;
  if (content.type !== 'text') throw new Error('expected text');
  return content.text;
};
/** Catalog tool names a prompt text mentions. */
const mentioned = (text: string) => ALL_TOOLS.filter((name) => new RegExp(`\\b${name}\\b`).test(text));
const failure = (fn: () => unknown) => {
  try {
    fn();
    return null;
  } catch (error) {
    return error as McpError;
  }
};

describe('MCP prompts', () => {
  it('offers every prompt when every tool is available', () => {
    expect(promptsFor(new Set(ALL_TOOLS)).map((p) => p.name)).toEqual([
      'plan_my_day', 'plan_tomorrow', 'weekly_review', 'save_to_life_os', 'draft_replies',
    ]);
    const save = promptsFor(new Set(ALL_TOOLS)).find((p) => p.name === 'save_to_life_os')!;
    expect(save.arguments).toEqual([{ name: 'text', description: 'What to save, in your own words', required: true }]);
  });

  it('names only tools the connection has, whatever is switched off', () => {
    const toolSets = [new Set(ALL_TOOLS), ...MODULES.map((m) => without(m)), ...MODULES.map((m) => only(m)), only('planner'), only('insights')];
    let checked = 0;
    for (const tools of toolSets) {
      for (const prompt of promptsFor(tools)) {
        const text = textOf(tools, prompt.name, { text: 'Buy oat milk' });
        expect(mentioned(text).filter((name) => !tools.has(name)), `${prompt.name}`).toEqual([]);
        checked += 1;
      }
    }
    expect(checked).toBeGreaterThan(20);
  });

  it('plans with or without tasks', () => {
    const withTasks = textOf(new Set(ALL_TOOLS), 'plan_my_day');
    expect(withTasks).toContain('get_tasks with view "today" and with view "overdue"');
    expect(withTasks).toContain('update_daily_plan');
    expect(withTasks).toContain('plan nothing that has already passed');
    const plannerOnly = textOf(only('planner'), 'plan_tomorrow');
    expect(mentioned(plannerOnly)).toEqual(['get_daily_plan', 'create_daily_plan', 'update_daily_plan', 'get_day_context']);
    expect(plannerOnly).toContain('Plan tomorrow.');
    expect(plannerOnly).not.toContain('already passed');
  });

  it('asks before the weekly review changes anything', () => {
    const full = textOf(new Set(ALL_TOOLS), 'weekly_review');
    expect(full).toContain('Change nothing until I agree.');
    expect(mentioned(full)).toEqual(expect.arrayContaining(['get_weekly_summary', 'get_goals', 'create_task', 'update_goal']));
    const readOnly = textOf(only('insights'), 'weekly_review');
    expect(mentioned(readOnly)).toEqual(['get_weekly_summary']);
    expect(readOnly).toContain('Do not change anything.');
  });

  it('saves the text the user typed, trimmed and within limits', () => {
    const notesOnly = only('knowledge');
    expect(promptsFor(notesOnly).map((p) => p.name)).toEqual(['save_to_life_os']);
    const text = textOf(notesOnly, 'save_to_life_os', { text: '  Idea: walk after lunch  ' });
    expect(text.split('\n').slice(0, 3)).toEqual(['Save this in Life OS:', '', 'Idea: walk after lunch']);
    expect(mentioned(text)).toEqual(['create_note']);

    const missing: Array<Record<string, string> | undefined> = [undefined, {}, { text: '   ' }];
    for (const args of missing) {
      const error = failure(() => getPrompt(notesOnly, 'save_to_life_os', args));
      expect(error?.code).toBe(ErrorCode.InvalidParams);
      expect(error?.message).toContain('needs text');
    }
    expect(failure(() => getPrompt(notesOnly, 'save_to_life_os', { text: 'x'.repeat(MAX_SAVE_TEXT_LENGTH) }))).toBeNull();
    expect(failure(() => getPrompt(notesOnly, 'save_to_life_os', { text: 'x'.repeat(MAX_SAVE_TEXT_LENGTH + 1) }))?.message).toContain('too long');
  });

  it('refuses unknown prompts and prompts whose tools are off', () => {
    const unknown = failure(() => getPrompt(new Set(ALL_TOOLS), 'delete_everything', {}));
    expect(unknown).toBeInstanceOf(McpError);
    expect(unknown?.code).toBe(ErrorCode.InvalidParams);
    const mailOff = failure(() => getPrompt(without('mail'), 'draft_replies', {}));
    expect(mailOff?.code).toBe(ErrorCode.InvalidParams);
    expect(mailOff?.message).toContain('Settings, Claude');
    expect(promptsFor(new Set())).toEqual([]);
  });
});

describe('MCP prompts over the connector', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
  });
  afterEach(async () => server.close());

  async function mcpClient(accessToken: string): Promise<Client> {
    const client = new Client({ name: 'standard-test', version: '1.0.0' });
    await client.connect(new StreamableHTTPClientTransport(new URL(`${server.url}/mcp`), {
      requestInit: { headers: { Authorization: `Bearer ${accessToken}` } },
    }));
    return client;
  }

  it('lists prompts by scopes ∩ permissions and follows permission changes', async () => {
    await setPermissions(server, device, permissions());
    const { tokens } = await connectClient(server, device, ['planner:write', 'tasks:write', 'insights:read', 'knowledge:write', 'mail:write']);
    const client = await mcpClient(tokens.access_token);
    expect(client.getServerCapabilities()?.prompts).toBeDefined();

    // Mail is off in the app by default, so "Draft replies" is missing even with the scope.
    const names = async () => (await client.listPrompts()).prompts.map((p) => p.name);
    expect(await names()).toEqual(['plan_my_day', 'plan_tomorrow', 'weekly_review', 'save_to_life_os']);
    const plan = await client.getPrompt({ name: 'plan_my_day' });
    expect(plan.messages).toHaveLength(1);
    expect(plan.messages[0]!.role).toBe('user');
    const planText = (plan.messages[0]!.content as { text: string }).text;
    expect(mentioned(planText)).toEqual(['get_tasks', 'get_daily_plan', 'create_daily_plan', 'update_daily_plan', 'get_day_context']);

    const saved = await client.getPrompt({ name: 'save_to_life_os', arguments: { text: 'Call the landlord on Monday' } });
    expect((saved.messages[0]!.content as { text: string }).text).toContain('Call the landlord on Monday');
    await expect(client.getPrompt({ name: 'save_to_life_os', arguments: {} })).rejects.toThrow(/needs text/);

    await setPermissions(server, device, permissions({ modules: { ...defaultPermissions().modules, mail: 'readWrite', planner: 'readOnly' } }));
    expect(await names()).toEqual(['weekly_review', 'save_to_life_os', 'draft_replies']);
    await expect(client.getPrompt({ name: 'plan_my_day' })).rejects.toThrow(/Settings, Claude/);

    await setPermissions(server, device, permissions({ externalAccessEnabled: false }));
    expect(await names()).toEqual([]);
    await expect(client.getPrompt({ name: 'weekly_review' })).rejects.toThrow(McpError);
    await client.close();
  });
});

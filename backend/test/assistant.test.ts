import { afterEach, describe, expect, it } from 'vitest';
import type Anthropic from '@anthropic-ai/sdk';
import { echoableContent, FALLBACK_BETA, type AssistantModel } from '../src/assistant/service.js';
import { devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

type Params = Anthropic.Beta.Messages.MessageCreateParamsNonStreaming;
type Message = Anthropic.Beta.Messages.BetaMessage;

function message(content: unknown[], stop_reason: string, extra: Partial<Message> = {}): Message {
  return {
    id: 'msg_test', type: 'message', role: 'assistant', model: 'claude-opus-5-5', content, stop_reason,
    stop_sequence: null, stop_details: null, usage: { input_tokens: 10, output_tokens: 10 }, container: null, context_management: null,
    ...extra,
  } as unknown as Message;
}

class FakeModel implements AssistantModel {
  readonly calls: Params[] = [];
  constructor(private readonly responses: Message[]) {}
  async send(params: Params): Promise<Message> {
    this.calls.push(structuredClone(params));
    const next = this.responses.shift();
    if (!next) throw new Error('no scripted response');
    return next;
  }
}

describe('in-app assistant', () => {
  let server: TestServer;
  afterEach(async () => server?.close());

  async function setup(responses: Message[]) {
    const model = new FakeModel(responses);
    server = await startServer({ model });
    const device = await devLogin(server);
    await setPermissions(server, device, permissions());
    const conversation = await json(`${server.url}/v1/assistant/conversations`, { method: 'POST', token: device, body: '{}' });
    return { model, device, id: conversation.body.id as string, tools: conversation.body.tools as string[] };
  }

  const context = { now: '2026-06-10T12:00:00+02:00', timeZone: 'Europe/Berlin', locale: 'de_DE' };

  it('runs a manual tool loop with the device executing tools', async () => {
    const { model, device, id, tools } = await setup([
      message([{ type: 'thinking', thinking: '', signature: 'sig' }, { type: 'text', text: 'Let me check.' },
        { type: 'tool_use', id: 'toolu_1', name: 'get_tasks', input: { view: 'today' } }], 'tool_use'),
      message([{ type: 'text', text: 'You have one task today.' }], 'end_turn'),
    ]);
    expect(tools).toContain('create_task');
    expect(tools).not.toContain('search_journal');

    const first = await json(`${server.url}/v1/assistant/conversations/${id}/turns`, {
      method: 'POST', token: device, body: JSON.stringify({ kind: 'user', text: 'Was steht heute an?', context }),
    });
    expect(first.status).toBe(200);
    expect(first.body.toolCalls).toEqual([{ id: 'toolu_1', name: 'get_tasks', input: { view: 'today' }, module: 'tasks', access: 'read' }]);

    const request = model.calls[0]!;
    expect(request.model).toBe('claude-opus-5-5');
    expect(request.thinking).toEqual({ type: 'adaptive' });
    expect(request.output_config).toEqual({ effort: 'medium' });
    expect(request.betas).toEqual([FALLBACK_BETA]);
    expect(request.fallbacks).toBe('default');
    expect(request.tool_choice).toEqual({ type: 'auto' });
    expect((request.system as Array<{ cache_control?: unknown }>)[0]!.cache_control).toEqual({ type: 'ephemeral' });
    const userText = ((request.messages[0]!.content as Array<{ text: string }>)[0]!).text;
    expect(userText).toContain('Now: 2026-06-10T12:00:00+02:00');
    expect(userText).toContain('Was steht heute an?');

    // A new user message is refused while tool results are pending.
    const early = await json(`${server.url}/v1/assistant/conversations/${id}/turns`, {
      method: 'POST', token: device, body: JSON.stringify({ kind: 'user', text: 'hello', context }),
    });
    expect(early.status).toBe(409);

    const second = await json(`${server.url}/v1/assistant/conversations/${id}/turns`, {
      method: 'POST', token: device,
      body: JSON.stringify({ kind: 'toolResults', results: [{ toolUseId: 'toolu_1', content: '{"tasks":[{"title":"Thesis"}]}' }] }),
    });
    expect(second.body.text).toBe('You have one task today.');
    // History is append-only: the assistant turn (with thinking) is echoed unchanged.
    const history = model.calls[1]!.messages;
    expect(history).toHaveLength(3);
    expect((history[1]!.content as Array<{ type: string }>).map((b) => b.type)).toEqual(['thinking', 'text', 'tool_use']);
    expect((history[2]!.content as Array<{ type: string; tool_use_id: string }>)[0]).toMatchObject({ type: 'tool_result', tool_use_id: 'toolu_1' });
    // The tool set stays frozen across turns.
    expect(model.calls[1]!.tools).toEqual(model.calls[0]!.tools);
  });

  it('flags tool calls whose input does not match the schema', async () => {
    const { device, id } = await setup([
      message([{ type: 'tool_use', id: 'toolu_2', name: 'create_task', input: { title: '' } }], 'tool_use'),
    ]);
    const res = await json(`${server.url}/v1/assistant/conversations/${id}/turns`, {
      method: 'POST', token: device, body: JSON.stringify({ kind: 'user', text: 'Add a task', context }),
    });
    expect(res.body.toolCalls[0].validationError).toBe('Invalid input: title: must have at least 1 characters');
  });

  it('rolls back a declined user message', async () => {
    const { model, device, id } = await setup([
      message([], 'refusal', { stop_details: { type: 'refusal', category: 'cyber', explanation: null } as never }),
      message([{ type: 'text', text: 'Sure.' }], 'end_turn'),
    ]);
    const refused = await json(`${server.url}/v1/assistant/conversations/${id}/turns`, {
      method: 'POST', token: device, body: JSON.stringify({ kind: 'user', text: 'something', context }),
    });
    expect(refused.body.stopReason).toBe('refusal');
    await json(`${server.url}/v1/assistant/conversations/${id}/turns`, {
      method: 'POST', token: device, body: JSON.stringify({ kind: 'user', text: 'Plan my day', context }),
    });
    expect(model.calls[1]!.messages).toHaveLength(1);
  });

  it('does not echo thinking or tool calls from before a fallback boundary', () => {
    const content = [
      { type: 'thinking', thinking: '', signature: 'a' },
      { type: 'tool_use', id: 'old', name: 'get_tasks', input: {} },
      { type: 'text', text: 'partial' },
      { type: 'fallback', from: { model: 'claude-opus-5-5' }, to: { model: 'claude-opus-4-8' } },
      { type: 'tool_use', id: 'new', name: 'get_tasks', input: {} },
    ] as unknown as Anthropic.Beta.Messages.BetaContentBlock[];
    expect(echoableContent(content).map((b) => (b.type === 'tool_use' ? `tool_use:${b.id}` : b.type))).toEqual(['text', 'fallback', 'tool_use:new']);
  });

  it('answers 503 when no API key is configured', async () => {
    server = await startServer({ model: null });
    const device = await devLogin(server);
    const res = await json(`${server.url}/v1/assistant/conversations`, { method: 'POST', token: device, body: '{}' });
    expect(res.status).toBe(503);
  });
});

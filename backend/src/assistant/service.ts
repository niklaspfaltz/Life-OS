import { randomUUID } from 'node:crypto';
import Anthropic from '@anthropic-ai/sdk';
import type { DB } from '../db.js';
import { availableTools, moduleFor, toolNamed, type ToolCatalog } from '../lib/catalog.js';
import type { Sealer } from '../lib/crypto.js';
import { validateArguments } from '../lib/validator.js';
import type { Store } from '../store.js';
import { SYSTEM_PROMPT } from './prompt.js';

/**
 * In-app assistant: a server-held conversation with a manual tool loop. The backend holds the
 * Anthropic key and the message history; the device executes tools (it owns the data), shows
 * write proposals for approval, and returns tool results.
 */

type MessageParam = Anthropic.Beta.Messages.BetaMessageParam;
type ContentBlock = Anthropic.Beta.Messages.BetaContentBlock;
type Message = Anthropic.Beta.Messages.BetaMessage;
type CreateParams = Anthropic.Beta.Messages.MessageCreateParamsNonStreaming;

export const FALLBACK_BETA = 'server-side-fallback-2026-07-01';
const MAX_MESSAGES = 240;
const MAX_STATE_BYTES = 4 * 1024 * 1024;
export const CONVERSATION_TTL_MS = 30 * 24 * 3600 * 1000;

/** The model call, injectable so tests do not reach the network. */
export interface AssistantModel {
  send(params: CreateParams): Promise<Message>;
}

export function anthropicModel(apiKey: string): AssistantModel {
  const client = new Anthropic({ apiKey, maxRetries: 2 });
  return {
    // Streaming avoids HTTP timeouts on long responses; finalMessage() assembles the result.
    send: (params) => client.beta.messages.stream(params).finalMessage(),
  };
}

export interface AssistantOptions {
  model: string;
  effort: 'low' | 'medium' | 'high' | 'xhigh' | 'max';
  maxTokens: number;
}

interface ConversationState {
  toolNames: string[];
  messages: MessageParam[];
  pendingToolUseIds: string[];
  closedReason: string | null;
}

export interface TurnContext {
  /** Current local time on the device, ISO 8601 with offset. */
  now: string;
  timeZone: string;
  locale?: string | undefined;
}

export type TurnInput =
  | { kind: 'user'; text: string; context: TurnContext }
  | { kind: 'toolResults'; results: Array<{ toolUseId: string; content: string; isError?: boolean | undefined }> };

export interface ToolCall {
  id: string;
  name: string;
  input: Record<string, unknown>;
  module: string | null;
  access: string | null;
  /** Set when the input does not match the tool schema; the device answers with an error result. */
  validationError?: string;
}

export interface TurnResult {
  conversationId: string;
  stopReason: string;
  text: string;
  toolCalls: ToolCall[];
  fallbackUsed: boolean;
  model: string;
  truncated: boolean;
}

export class AssistantError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(message);
  }
}

/**
 * After a mid-output fallback, thinking and tool_use blocks before the final `fallback` block
 * must not be echoed; the `fallback` block itself stays where it appeared.
 */
export function echoableContent(content: ContentBlock[]): ContentBlock[] {
  const boundary = content.map((b) => b.type).lastIndexOf('fallback');
  if (boundary < 0) return content;
  const dropBefore = new Set(['thinking', 'redacted_thinking', 'tool_use', 'server_tool_use']);
  return content.filter((block, index) => index >= boundary || !dropBefore.has(block.type));
}

export class AssistantService {
  constructor(
    private readonly db: DB,
    private readonly sealer: Sealer,
    private readonly store: Store,
    private readonly catalog: ToolCatalog,
    private readonly model: AssistantModel | null,
    private readonly options: AssistantOptions,
    private readonly now: () => number = Date.now,
  ) {}

  get available(): boolean {
    return this.model !== null;
  }

  createConversation(userId: string): { id: string; tools: string[] } {
    const permissions = this.store.getPermissions(userId);
    // The tool set is frozen per conversation so the cached prompt prefix stays valid.
    // Permissions that shrink later are still enforced on the device before anything runs.
    const toolNames = availableTools(this.catalog, permissions).map((t) => t.name);
    const id = randomUUID();
    const state: ConversationState = { toolNames, messages: [], pendingToolUseIds: [], closedReason: null };
    this.db
      .prepare('INSERT INTO conversations (id, user_id, created_at, updated_at, state_sealed) VALUES (?, ?, ?, ?, ?)')
      .run(id, userId, this.now(), this.now(), this.seal(userId, id, state));
    return { id, tools: toolNames };
  }

  deleteConversation(userId: string, id: string): boolean {
    return this.db.prepare('DELETE FROM conversations WHERE id = ? AND user_id = ?').run(id, userId).changes === 1;
  }

  pruneConversations(): void {
    this.db.prepare('DELETE FROM conversations WHERE updated_at <= ?').run(this.now() - CONVERSATION_TTL_MS);
  }

  async turn(userId: string, conversationId: string, input: TurnInput): Promise<TurnResult> {
    if (!this.model) throw new AssistantError(503, 'assistant_unavailable', 'The assistant is not configured on this server.');
    const state = this.load(userId, conversationId);
    if (state.closedReason) throw new AssistantError(409, 'conversation_closed', state.closedReason);
    if (state.messages.length >= MAX_MESSAGES) throw new AssistantError(409, 'conversation_too_long', 'Start a new conversation.');

    const appended = this.userMessage(state, input);
    state.messages.push(appended);

    const tools = state.toolNames
      .map((name) => toolNamed(this.catalog, name))
      .filter((t) => t !== undefined)
      .map((t) => ({ name: t.name, description: t.description, input_schema: t.inputSchema as { type: 'object' }, eager_input_streaming: true }));

    const params: CreateParams = {
      model: this.options.model,
      max_tokens: this.options.maxTokens,
      thinking: { type: 'adaptive' },
      output_config: { effort: this.options.effort },
      system: [{ type: 'text', text: SYSTEM_PROMPT, cache_control: { type: 'ephemeral' } }],
      messages: state.messages,
      betas: [FALLBACK_BETA],
      fallbacks: 'default',
      ...(tools.length ? { tools, tool_choice: { type: 'auto' as const } } : {}),
    };

    let response: Message;
    try {
      response = await this.model.send(params);
    } catch (error) {
      throw mapModelError(error);
    }

    if (response.stop_reason === 'refusal') {
      // Discard the declined (partial) output. A declined user message is rolled back so the
      // conversation can continue; a decline in the middle of a tool round ends it.
      state.messages.pop();
      if (input.kind === 'toolResults') state.closedReason = 'Claude could not continue this conversation. Start a new one.';
      this.save(userId, conversationId, state);
      this.store.audit({ userId, channel: 'inApp', clientName: 'STANDARD', toolName: 'assistant', outcome: 'refused', detail: response.stop_details?.category ?? null });
      return {
        conversationId, stopReason: 'refusal', toolCalls: [], fallbackUsed: false, model: response.model, truncated: false,
        text: 'Claude can’t help with that request.',
      };
    }

    const content = echoableContent(response.content);
    const toolUses = content.filter((b): b is Anthropic.Beta.Messages.BetaToolUseBlock => b.type === 'tool_use');
    if (response.stop_reason === 'max_tokens' && toolUses.length > 0) {
      state.messages.pop();
      this.save(userId, conversationId, state);
      throw new AssistantError(502, 'response_too_long', 'The response was cut off. Try a narrower request.');
    }

    state.messages.push({ role: 'assistant', content: content as unknown as Anthropic.Beta.Messages.BetaContentBlockParam[] });
    state.pendingToolUseIds = toolUses.map((t) => t.id);
    this.save(userId, conversationId, state);

    const toolCalls = toolUses.map((use): ToolCall => {
      const input = (typeof use.input === 'object' && use.input !== null ? use.input : {}) as Record<string, unknown>;
      const tool = state.toolNames.includes(use.name) ? toolNamed(this.catalog, use.name) : undefined;
      const call: ToolCall = {
        id: use.id, name: use.name, input,
        module: tool ? moduleFor(this.catalog, tool, input) : null,
        access: tool?.access ?? null,
      };
      if (!tool) call.validationError = `Unknown tool ${use.name}.`;
      else {
        const validation = validateArguments(input, tool.inputSchema);
        if (!validation.ok) call.validationError = `Invalid input: ${validation.message}`;
      }
      this.store.audit({ userId, channel: 'inApp', clientName: 'STANDARD', toolName: use.name, module: call.module, outcome: call.validationError ? 'invalid' : 'requested' });
      return call;
    });

    const fallbackUsed = response.content.some((b) => b.type === 'fallback')
      || (response.usage.iterations ?? []).some((entry) => entry.type === 'fallback_message');

    return {
      conversationId,
      stopReason: response.stop_reason ?? 'end_turn',
      text: content.filter((b): b is Anthropic.Beta.Messages.BetaTextBlock => b.type === 'text').map((b) => b.text).join('\n\n').trim(),
      toolCalls,
      fallbackUsed,
      model: response.model,
      truncated: response.stop_reason === 'max_tokens',
    };
  }

  private userMessage(state: ConversationState, input: TurnInput): MessageParam {
    if (input.kind === 'user') {
      if (state.pendingToolUseIds.length > 0) {
        throw new AssistantError(409, 'tool_results_required', 'Send the results of the pending tool calls first.');
      }
      const context = `<context>\nNow: ${input.context.now}\nTime zone: ${input.context.timeZone}${input.context.locale ? `\nLocale: ${input.context.locale}` : ''}\n</context>`;
      return { role: 'user', content: [{ type: 'text', text: `${context}\n\n${input.text}` }] };
    }
    const expected = state.pendingToolUseIds;
    const byId = new Map(input.results.map((r) => [r.toolUseId, r]));
    if (expected.length === 0 || byId.size !== expected.length || !expected.every((id) => byId.has(id))) {
      throw new AssistantError(409, 'tool_results_mismatch', 'Results must answer exactly the pending tool calls.');
    }
    return {
      role: 'user',
      content: expected.map((id) => {
        const r = byId.get(id)!;
        return { type: 'tool_result' as const, tool_use_id: id, content: r.content, ...(r.isError ? { is_error: true } : {}) };
      }),
    };
  }

  private load(userId: string, id: string): ConversationState {
    const row = this.db.prepare('SELECT state_sealed FROM conversations WHERE id = ? AND user_id = ?').get(id, userId) as
      | { state_sealed: string }
      | undefined;
    if (!row) throw new AssistantError(404, 'not_found', 'Conversation not found.');
    return this.sealer.openJSON<ConversationState>(row.state_sealed, `conversation:${userId}:${id}`);
  }

  private save(userId: string, id: string, state: ConversationState): void {
    const sealed = this.seal(userId, id, state);
    if (sealed.length > MAX_STATE_BYTES) state.closedReason = 'This conversation is too long. Start a new one.';
    this.db
      .prepare('UPDATE conversations SET state_sealed = ?, updated_at = ? WHERE id = ? AND user_id = ?')
      .run(sealed.length > MAX_STATE_BYTES ? this.seal(userId, id, { ...state, messages: [] }) : sealed, this.now(), id, userId);
  }

  private seal(userId: string, id: string, state: ConversationState): string {
    return this.sealer.sealJSON(state, `conversation:${userId}:${id}`);
  }
}

function mapModelError(error: unknown): AssistantError {
  if (error instanceof Anthropic.RateLimitError) return new AssistantError(429, 'assistant_busy', 'Claude is busy. Try again in a moment.');
  if (error instanceof Anthropic.AuthenticationError || error instanceof Anthropic.PermissionDeniedError) {
    console.error('Anthropic credentials rejected', error.status);
    return new AssistantError(503, 'assistant_unavailable', 'The assistant is not available right now.');
  }
  if (error instanceof Anthropic.BadRequestError) {
    console.error('Anthropic rejected the request', error.message);
    return new AssistantError(502, 'assistant_error', 'The assistant could not process this request.');
  }
  if (error instanceof Anthropic.APIConnectionError) return new AssistantError(502, 'assistant_unreachable', 'Claude could not be reached.');
  if (error instanceof Anthropic.APIError) return new AssistantError(502, 'assistant_error', 'Claude returned an error.');
  throw error;
}

import { randomUUID } from 'node:crypto';
import type { Mirror, MirrorRecord } from '../bridge/mirror.js';
import type { EntityKind } from '../bridge/types.js';
import { authorize } from '../lib/authorizer.js';
import { moduleFor, toolNamed, type ToolCatalog } from '../lib/catalog.js';
import { MODULE_TITLES } from '../lib/permissions.js';
import { scopesAllow } from '../lib/scopes.js';
import type { Store } from '../store.js';
import { READ_TOOLS, ToolInputError, type ReadContext } from './reads.js';
import { checkCustomWrite } from './custom.js';
import { PROFILE_ID, logFreeTime, rateFreeTime } from './freeTime.js';
import { draftEmail } from './mail.js';
import { DELETION_KINDS, WRITE_TARGETS, checkSemantics, optimisticPayload } from './writes.js';

/**
 * Runs one MCP tool call for an authenticated external client. Effective rights are the
 * intersection of the OAuth scopes granted to this connection and the user's current
 * in-app permissions, re-read on every call so revocation takes effect immediately.
 */

export interface ExternalCallContext {
  userId: string;
  clientName: string;
  scopes: readonly string[];
  store: Store;
  mirror: Mirror;
  catalog: ToolCatalog;
  now?: Date;
}

export interface ToolOutcome {
  isError: boolean;
  result: Record<string, unknown>;
}

const fail = (message: string): ToolOutcome => ({ isError: true, result: { error: message } });

export async function executeExternalTool(ctx: ExternalCallContext, toolName: string, rawArgs: unknown): Promise<ToolOutcome> {
  const now = ctx.now ?? new Date();
  const args = (typeof rawArgs === 'object' && rawArgs !== null && !Array.isArray(rawArgs) ? rawArgs : {}) as Record<string, unknown>;
  const audit = (outcome: string, module: string | null, detail?: string) =>
    ctx.store.audit({ userId: ctx.userId, channel: 'external', clientName: ctx.clientName, toolName, module, outcome, detail: detail ?? null });

  const tool = toolNamed(ctx.catalog, toolName);
  if (!tool) {
    await audit('denied', null, 'unknown tool');
    return fail(`Unknown tool ${toolName}.`);
  }
  const module = moduleFor(ctx.catalog, tool, args);
  if (module && !scopesAllow(ctx.scopes, module, tool.access)) {
    await audit('denied', module, 'scope');
    return fail(`This connection was not granted ${tool.access === 'read' ? 'read' : 'write'} access to ${MODULE_TITLES[module]}. Reconnect and approve it in Life OS if you need it.`);
  }

  const [permissions, timeZone] = await Promise.all([ctx.store.getPermissions(ctx.userId), ctx.store.getTimeZone(ctx.userId)]);

  // Resolve the target of updates and deletions so missing items fail early and external
  // (Apple Calendar) events are recognised.
  let target: MirrorRecord | null = null;
  const writeTarget = WRITE_TARGETS[toolName];
  if (writeTarget?.mode === 'update' && toolName !== 'update_daily_plan') {
    const id = typeof args.id === 'string' ? args.id : '';
    const kinds: EntityKind[] = writeTarget.kind === 'event' ? ['event', 'external_event'] : [writeTarget.kind];
    target = await firstRecord(ctx, kinds, id);
  } else if (tool.access === 'delete') {
    const kinds = DELETION_KINDS[String(args.entityType)] ?? [];
    const id = typeof args.id === 'string' ? args.id : '';
    target = await firstRecord(ctx, kinds, id);
  }
  const targetIsExternal = target?.kind === 'external_event' || target?.payload.source === 'apple';

  const decision = authorize(ctx.catalog, toolName, args, permissions, targetIsExternal);
  if (decision.kind === 'denied') {
    await audit('denied', module, decision.reason);
    return fail(decision.reason);
  }

  try {
    if (tool.access === 'read') {
      const handler = READ_TOOLS[toolName];
      if (!handler) return fail(`${toolName} is not available over this connection.`);
      const readContext: ReadContext = {
        list: (kinds) => ctx.mirror.list(ctx.userId, kinds),
        get: (kind, id) => ctx.mirror.get(ctx.userId, kind, id),
        timeZone, now,
      };
      const result = (await handler(readContext, args)) as Record<string, unknown>;
      await audit('read', decision.module);
      return { isError: false, result };
    }

    if ((writeTarget?.mode === 'update' && toolName !== 'update_daily_plan') || tool.access === 'delete') {
      if (!target) {
        await audit('rejected', decision.module, 'not found');
        return fail(`No ${String(args.entityType ?? writeTarget?.kind ?? 'item').replace('_', ' ')} with id ${String(args.id)} is shared with Claude.`);
      }
    }
    if (toolName === 'update_goal' && typeof args.completeMilestoneId === 'string') {
      const milestones = Array.isArray(target?.payload.milestones) ? (target!.payload.milestones as Array<Record<string, unknown>>) : [];
      if (!milestones.some((m) => m.id === args.completeMilestoneId)) return fail(`No milestone with id ${args.completeMilestoneId} in this goal.`);
    }
    checkSemantics(toolName, args);
    const customPayload = await checkCustomWrite(toolName, args, {
      target, now, timeZone, moduleRecord: (id) => ctx.mirror.get(ctx.userId, 'custom_module', id),
    });

    // rate_free_time: checked against the shared entries and ratings; reads show the new
    // ratings at once (the device applies the same rules and may still refuse).
    const freeTimeProfile = toolName === 'rate_free_time'
      ? rateFreeTime(args, await ctx.mirror.get(ctx.userId, 'free_time_profile', PROFILE_ID),
        await ctx.mirror.list(ctx.userId, ['free_time_entry']), now, timeZone)
      : null;
    // log_free_time: checked against the day's shared entries; the time joins the activity's
    // entry of that day when it has one, as on the device.
    const freeTimeLog = toolName === 'log_free_time'
      ? logFreeTime(args, await ctx.mirror.list(ctx.userId, ['free_time_entry']), now, timeZone)
      : null;
    // draft_email: checked against the shared mailboxes and waiting mail.
    const mailDraft = toolName === 'draft_email'
      ? draftEmail(args, await ctx.mirror.list(ctx.userId, ['mail_mailbox', 'mail_waiting']), now)
      : null;

    // Upper case, as the app writes UUIDs: its upload then replaces the optimistic record
    // instead of adding a second one.
    const assignedEntityID = writeTarget?.mode === 'create' ? randomUUID().toUpperCase() : null;
    // The entry Claude's time ends up in: the new one, or the day's entry of the activity.
    const entityID = freeTimeLog?.id ?? assignedEntityID;
    const awaitingUser = decision.kind !== 'execute';
    const command = await ctx.mirror.enqueue(ctx.userId, {
      toolName,
      module: decision.module,
      access: tool.access,
      arguments: args,
      assignedEntityID,
      targetKind: writeTarget ? (target?.kind ?? writeTarget.kind) : (target?.kind ?? null),
      clientName: ctx.clientName,
      status: awaitingUser ? 'awaitingUser' : 'pending',
    });

    let mirrored = false;
    if (!awaitingUser && freeTimeProfile) {
      mirrored = true;
      await ctx.mirror.put(ctx.userId, {
        module: decision.module, kind: 'free_time_profile', id: PROFILE_ID, updatedAt: now.toISOString(), payload: freeTimeProfile,
      }, command.id);
    }
    if (!awaitingUser && writeTarget) {
      const payload = customPayload !== undefined
        ? customPayload
        : mailDraft ?? freeTimeLog?.payload ?? optimisticPayload(toolName, args, target, now, timeZone);
      if (payload) {
        mirrored = true;
        await ctx.mirror.put(ctx.userId, {
          module: decision.module,
          kind: target?.kind ?? writeTarget.kind,
          id: entityID ?? target!.id,
          updatedAt: now.toISOString(),
          payload,
        }, command.id);
      }
    }

    if (decision.kind === 'pendingDeletion') {
      await audit('deletion_requested', decision.module);
      return {
        isError: false,
        result: {
          status: 'awaiting_user_approval', requestId: command.id,
          message: 'Nothing was deleted. Life OS will ask the user to approve this deletion.',
        },
      };
    }
    if (decision.kind === 'requireConfirmation') {
      await audit('awaiting_confirmation', decision.module);
      return {
        isError: false,
        result: {
          status: 'awaiting_user_confirmation', requestId: command.id, reason: decision.reason,
          message: 'Proposed. The change is applied only after the user confirms it in Life OS.',
        },
      };
    }
    await audit('queued', decision.module);
    return {
      isError: false,
      result: {
        status: 'queued', requestId: command.id, ...(entityID ? { id: entityID } : {}),
        message: mirrored
          ? 'Accepted. Life OS applies the change on the user’s device the next time it syncs; reads already reflect it.'
          // Without a mirror record (e.g. planner rules), reads change only once the device has applied it.
          : 'Accepted. Life OS applies the change on the user’s device the next time it syncs; reads show it after that.',
      },
    };
  } catch (error) {
    if (error instanceof ToolInputError) {
      await audit('rejected', decision.module, 'invalid input');
      return fail(error.message);
    }
    throw error;
  }
}

/** The first of `kinds` that has a mirrored record with this id. */
async function firstRecord(ctx: ExternalCallContext, kinds: EntityKind[], id: string): Promise<MirrorRecord | null> {
  for (const kind of kinds) {
    const record = await ctx.mirror.get(ctx.userId, kind, id);
    if (record) return record;
  }
  return null;
}

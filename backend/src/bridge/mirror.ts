import { randomUUID } from 'node:crypto';
import type { DB, Queryable } from '../db.js';
import type { Sealer } from '../lib/crypto.js';
import { isAIModule, levelFor, type AIAccess, type AIModule, type ClaudePermissions } from '../lib/permissions.js';
import {
  KIND_MODULE, isEntityKind, type BridgeCommand, type BridgeRecord, type BridgeUpload, type CommandStatus, type EntityKind,
} from './types.js';

/**
 * The authorised mirror (records the user allowed external Claude clients to read) and the
 * command queue (writes requested by external clients, applied by the app).
 */

export interface MirrorRecord {
  kind: EntityKind;
  id: string;
  module: AIModule;
  updatedAt: string;
  payload: Record<string, unknown>;
  /** Set while the record reflects a queued change the app has not confirmed yet. */
  pendingCommandId: string | null;
}

export interface UploadResult {
  upserted: number;
  deleted: number;
  rejected: Array<{ kind: string; id: string; reason: string }>;
}

/** A module may be mirrored only while external access is on and the module is enabled. */
export function mayMirror(permissions: ClaudePermissions, module: AIModule): boolean {
  return permissions.externalAccessEnabled && levelFor(permissions, module) !== 'off';
}

export class Mirror {
  /** Called after a command was queued (wakes the answering device; see PushNotifier). */
  onEnqueue: ((userId: string) => void) | null = null;

  constructor(readonly db: DB, readonly sealer: Sealer, readonly now: () => number = Date.now) {}

  private aad(userId: string, kind: string, id: string): string {
    return `mirror:${userId}:${kind}:${id}`;
  }

  async applyUpload(userId: string, upload: BridgeUpload, permissions: ClaudePermissions): Promise<UploadResult> {
    return this.db.transaction(async (tx) => {
      const result: UploadResult = { upserted: 0, deleted: 0, rejected: [] };
      for (const module of upload.replaceModules.filter(isAIModule)) {
        // Keep optimistic records of commands the app has not processed yet.
        await tx.run(
          `DELETE FROM mirror_records WHERE user_id = ? AND module = ? AND (pending_command_id IS NULL OR pending_command_id NOT IN
            (SELECT id FROM commands WHERE user_id = ? AND status = 'pending'))`,
          [userId, module, userId],
        );
      }
      for (const uploaded of upload.upserts) {
        const { module, kind } = uploaded;
        if (!isEntityKind(kind) || !isAIModule(module)) {
          // A newer app: the server learns the kind when it is updated.
          result.rejected.push({ kind, id: uploaded.id, reason: 'kind is not known to this server' });
          continue;
        }
        const record: BridgeRecord = { ...uploaded, module, kind };
        const expected = KIND_MODULE[record.kind];
        if (!expected || expected !== record.module) {
          result.rejected.push({ kind: record.kind, id: record.id, reason: 'kind is not mirrored for this module' });
          continue;
        }
        if (!mayMirror(permissions, record.module)) {
          result.rejected.push({ kind: record.kind, id: record.id, reason: 'module is not authorised for external access' });
          continue;
        }
        await this.put(userId, record, null, tx);
        result.upserted += 1;
      }
      for (const ref of upload.deletions) {
        const separator = ref.indexOf(':');
        const kind = ref.slice(0, separator), id = ref.slice(separator + 1);
        result.deleted += await tx.run('DELETE FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ?', [userId, kind, id]);
      }
      return result;
    });
  }

  async put(userId: string, record: BridgeRecord, pendingCommandId: string | null, db: Queryable = this.db): Promise<void> {
    const updatedAt = Date.parse(record.updatedAt);
    await db.run(
      `INSERT INTO mirror_records (user_id, kind, id, module, updated_at, pending_command_id, payload_sealed)
       VALUES (?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (user_id, kind, id) DO UPDATE SET module = excluded.module, updated_at = excluded.updated_at,
         pending_command_id = excluded.pending_command_id, payload_sealed = excluded.payload_sealed`,
      [userId, record.kind, record.id, record.module, updatedAt, pendingCommandId,
        this.sealer.sealJSON(record.payload, this.aad(userId, record.kind, record.id))],
    );
  }

  async delete(userId: string, kind: string, id: string): Promise<void> {
    await this.db.run('DELETE FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ?', [userId, kind, id]);
  }

  /** Removes everything mirrored for modules the user no longer allows. */
  async purgeUnauthorised(userId: string, permissions: ClaudePermissions): Promise<number> {
    const rows = await this.db.all<{ module: AIModule }>('SELECT DISTINCT module FROM mirror_records WHERE user_id = ?', [userId]);
    let purged = 0;
    for (const { module } of rows) {
      if (!mayMirror(permissions, module)) {
        purged += await this.db.run('DELETE FROM mirror_records WHERE user_id = ? AND module = ?', [userId, module]);
      }
    }
    return purged;
  }

  async purgeAll(userId: string): Promise<void> {
    await this.db.run('DELETE FROM mirror_records WHERE user_id = ?', [userId]);
  }

  async get(userId: string, kind: EntityKind, id: string): Promise<MirrorRecord | null> {
    const row = await this.db.one<RecordRow>('SELECT * FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ?', [userId, kind, id]);
    return row ? this.decode(userId, row) : null;
  }

  async list(userId: string, kinds: EntityKind[]): Promise<MirrorRecord[]> {
    if (kinds.length === 0) return [];
    const placeholders = kinds.map(() => '?').join(', ');
    const rows = await this.db.all<RecordRow>(`SELECT * FROM mirror_records WHERE user_id = ? AND kind IN (${placeholders})`, [userId, ...kinds]);
    return rows.map((row) => this.decode(userId, row));
  }

  async counts(userId: string): Promise<Record<string, number>> {
    const rows = await this.db.all<{ module: string; n: number }>(
      'SELECT module, COUNT(*) AS n FROM mirror_records WHERE user_id = ? GROUP BY module',
      [userId],
    );
    return Object.fromEntries(rows.map((r) => [r.module, r.n]));
  }

  private decode(userId: string, row: RecordRow): MirrorRecord {
    return {
      kind: row.kind as EntityKind,
      id: row.id,
      module: row.module as AIModule,
      updatedAt: new Date(row.updated_at).toISOString(),
      payload: this.sealer.openJSON<Record<string, unknown>>(row.payload_sealed, this.aad(userId, row.kind, row.id)),
      pendingCommandId: row.pending_command_id,
    };
  }

  // MARK: Command queue

  async enqueue(
    userId: string,
    input: {
      toolName: string; module: AIModule; access: AIAccess; arguments: Record<string, unknown>;
      assignedEntityID: string | null; targetKind: EntityKind | null; clientName: string; status: 'pending' | 'awaitingUser';
    },
  ): Promise<BridgeCommand> {
    const id = randomUUID();
    const createdAt = this.now();
    await this.db.run(
      `INSERT INTO commands (id, user_id, tool_name, module, access, arguments_sealed, assigned_entity_id, target_kind, client_name, created_at, status)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [id, userId, input.toolName, input.module, input.access, this.sealer.sealJSON(input.arguments, `command:${userId}:${id}`),
        input.assignedEntityID, input.targetKind, input.clientName, createdAt, input.status],
    );
    this.onEnqueue?.(userId);
    return {
      id, toolName: input.toolName, module: input.module, access: input.access, arguments: input.arguments,
      assignedEntityID: input.assignedEntityID, clientName: input.clientName, createdAt: new Date(createdAt).toISOString(), status: input.status,
    };
  }

  /** Commands the app still has to apply or present to the user, oldest first. */
  async openCommands(userId: string): Promise<BridgeCommand[]> {
    const rows = await this.db.all<CommandRow>(
      `SELECT * FROM commands WHERE user_id = ? AND status IN ('pending', 'awaitingUser') ORDER BY created_at ASC, seq ASC LIMIT 500`,
      [userId],
    );
    return rows.map((row) => this.decodeCommand(userId, row));
  }

  async openCommandCount(userId: string): Promise<number> {
    const row = await this.db.one<{ n: number }>(
      `SELECT COUNT(*) AS n FROM commands WHERE user_id = ? AND status IN ('pending', 'awaitingUser')`,
      [userId],
    );
    return Math.min(row?.n ?? 0, 500);
  }

  async recentCommands(userId: string, limit = 50): Promise<Array<BridgeCommand & { message: string | null; resolvedAt: string | null }>> {
    const rows = await this.db.all<CommandRow>('SELECT * FROM commands WHERE user_id = ? ORDER BY created_at DESC, seq DESC LIMIT ?', [userId, limit]);
    return rows.map((row) => ({
      ...this.decodeCommand(userId, row),
      message: row.message,
      resolvedAt: row.resolved_at ? new Date(row.resolved_at).toISOString() : null,
    }));
  }

  async commandStatus(userId: string, id: string): Promise<{ status: CommandStatus; message: string | null } | null> {
    const row = await this.db.one<{ status: CommandStatus; message: string | null }>('SELECT status, message FROM commands WHERE user_id = ? AND id = ?', [
      userId, id,
    ]);
    return row ?? null;
  }

  /**
   * Records the app's verdict. A rejected create also removes its optimistic mirror record;
   * other changes are corrected by the app's next upload of the affected records.
   */
  async acknowledge(
    userId: string,
    acks: Array<{ commandID: string; status: 'applied' | 'rejected'; message?: string | null | undefined }>,
  ): Promise<number> {
    return this.db.transaction(async (tx) => {
      let updated = 0;
      for (const ack of acks) {
        // Resolves each command once, even when two acknowledgements race.
        const row = await tx.one<CommandRow>(
          `UPDATE commands SET status = ?, message = ?, resolved_at = ?
           WHERE user_id = ? AND id = ? AND status IN ('pending', 'awaitingUser') RETURNING *`,
          [ack.status, ack.message ?? null, this.now(), userId, ack.commandID],
        );
        if (!row) continue;
        if (row.target_kind) {
          if (ack.status === 'rejected' && row.access === 'create' && row.assigned_entity_id) {
            await tx.run('DELETE FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ? AND pending_command_id = ?', [
              userId, row.target_kind, row.assigned_entity_id, row.id,
            ]);
          } else {
            await tx.run('UPDATE mirror_records SET pending_command_id = NULL WHERE user_id = ? AND pending_command_id = ?', [userId, row.id]);
          }
        }
        updated += 1;
      }
      return updated;
    });
  }

  /** Called when permissions shrink: queued work for modules Claude may no longer write is dropped. */
  async rejectUnauthorisedCommands(userId: string, permissions: ClaudePermissions): Promise<number> {
    const open = await this.db.all<{ id: string; module: AIModule }>(
      `SELECT id, module FROM commands WHERE user_id = ? AND status IN ('pending', 'awaitingUser')`,
      [userId],
    );
    const acks = open
      .filter((c) => !permissions.externalAccessEnabled || levelFor(permissions, c.module) !== 'readWrite')
      .map((c) => ({ commandID: c.id, status: 'rejected' as const, message: 'Claude access was withdrawn before this change was applied.' }));
    return acks.length ? this.acknowledge(userId, acks) : 0;
  }

  private decodeCommand(userId: string, row: CommandRow): BridgeCommand {
    return {
      id: row.id,
      toolName: row.tool_name,
      module: row.module as AIModule,
      access: row.access as AIAccess,
      arguments: this.sealer.openJSON<Record<string, unknown>>(row.arguments_sealed, `command:${userId}:${row.id}`),
      assignedEntityID: row.assigned_entity_id,
      clientName: row.client_name,
      createdAt: new Date(row.created_at).toISOString(),
      status: row.status as CommandStatus,
    };
  }
}

interface RecordRow {
  kind: string;
  id: string;
  module: string;
  updated_at: number;
  pending_command_id: string | null;
  payload_sealed: string;
}

interface CommandRow {
  id: string;
  tool_name: string;
  module: string;
  access: string;
  arguments_sealed: string;
  assigned_entity_id: string | null;
  target_kind: string | null;
  client_name: string;
  created_at: number;
  status: string;
  message: string | null;
  resolved_at: number | null;
}

export { randomUUID as newEntityID };

import { randomUUID } from 'node:crypto';
import { transaction, type DB } from '../db.js';
import type { Sealer } from '../lib/crypto.js';
import { levelFor, type AIAccess, type AIModule, type ClaudePermissions } from '../lib/permissions.js';
import {
  KIND_MODULE, type BridgeCommand, type BridgeRecord, type BridgeUpload, type CommandStatus, type EntityKind,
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

  applyUpload(userId: string, upload: BridgeUpload, permissions: ClaudePermissions): UploadResult {
    const result: UploadResult = { upserted: 0, deleted: 0, rejected: [] };
    transaction(this.db, () => {
      for (const module of upload.replaceModules) {
        // Keep optimistic records of commands the app has not processed yet.
        this.db
          .prepare(
            `DELETE FROM mirror_records WHERE user_id = ? AND module = ? AND (pending_command_id IS NULL OR pending_command_id NOT IN
              (SELECT id FROM commands WHERE user_id = ? AND status = 'pending'))`,
          )
          .run(userId, module, userId);
      }
      for (const record of upload.upserts) {
        const expected = KIND_MODULE[record.kind];
        if (!expected || expected !== record.module) {
          result.rejected.push({ kind: record.kind, id: record.id, reason: 'kind is not mirrored for this module' });
          continue;
        }
        if (!mayMirror(permissions, record.module)) {
          result.rejected.push({ kind: record.kind, id: record.id, reason: 'module is not authorised for external access' });
          continue;
        }
        this.put(userId, record, null);
        result.upserted += 1;
      }
      for (const ref of upload.deletions) {
        const separator = ref.indexOf(':');
        const kind = ref.slice(0, separator), id = ref.slice(separator + 1);
        const deletion = this.db.prepare('DELETE FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ?').run(userId, kind, id);
        result.deleted += Number(deletion.changes);
      }
    });
    return result;
  }

  put(userId: string, record: BridgeRecord, pendingCommandId: string | null): void {
    const updatedAt = Date.parse(record.updatedAt);
    this.db
      .prepare(
        `INSERT INTO mirror_records (user_id, kind, id, module, updated_at, pending_command_id, payload_sealed)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (user_id, kind, id) DO UPDATE SET module = excluded.module, updated_at = excluded.updated_at,
           pending_command_id = excluded.pending_command_id, payload_sealed = excluded.payload_sealed`,
      )
      .run(userId, record.kind, record.id, record.module, updatedAt, pendingCommandId,
        this.sealer.sealJSON(record.payload, this.aad(userId, record.kind, record.id)));
  }

  delete(userId: string, kind: string, id: string): void {
    this.db.prepare('DELETE FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ?').run(userId, kind, id);
  }

  /** Removes everything mirrored for modules the user no longer allows. */
  purgeUnauthorised(userId: string, permissions: ClaudePermissions): number {
    const rows = this.db.prepare('SELECT DISTINCT module FROM mirror_records WHERE user_id = ?').all(userId) as Array<{ module: AIModule }>;
    let purged = 0;
    for (const { module } of rows) {
      if (!mayMirror(permissions, module)) {
        purged += Number(this.db.prepare('DELETE FROM mirror_records WHERE user_id = ? AND module = ?').run(userId, module).changes);
      }
    }
    return purged;
  }

  purgeAll(userId: string): void {
    this.db.prepare('DELETE FROM mirror_records WHERE user_id = ?').run(userId);
  }

  get(userId: string, kind: EntityKind, id: string): MirrorRecord | null {
    const row = this.db.prepare('SELECT * FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ?').get(userId, kind, id) as
      | RecordRow
      | undefined;
    return row ? this.decode(userId, row) : null;
  }

  list(userId: string, kinds: EntityKind[]): MirrorRecord[] {
    if (kinds.length === 0) return [];
    const placeholders = kinds.map(() => '?').join(', ');
    const rows = this.db
      .prepare(`SELECT * FROM mirror_records WHERE user_id = ? AND kind IN (${placeholders})`)
      .all(userId, ...kinds) as unknown as RecordRow[];
    return rows.map((row) => this.decode(userId, row));
  }

  counts(userId: string): Record<string, number> {
    const rows = this.db.prepare('SELECT module, COUNT(*) AS n FROM mirror_records WHERE user_id = ? GROUP BY module').all(userId) as Array<{
      module: string;
      n: number;
    }>;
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

  enqueue(
    userId: string,
    input: {
      toolName: string; module: AIModule; access: AIAccess; arguments: Record<string, unknown>;
      assignedEntityID: string | null; targetKind: EntityKind | null; clientName: string; status: 'pending' | 'awaitingUser';
    },
  ): BridgeCommand {
    const id = randomUUID();
    const createdAt = this.now();
    this.db
      .prepare(
        `INSERT INTO commands (id, user_id, tool_name, module, access, arguments_sealed, assigned_entity_id, target_kind, client_name, created_at, status)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .run(id, userId, input.toolName, input.module, input.access, this.sealer.sealJSON(input.arguments, `command:${userId}:${id}`),
        input.assignedEntityID, input.targetKind, input.clientName, createdAt, input.status);
    this.onEnqueue?.(userId);
    return {
      id, toolName: input.toolName, module: input.module, access: input.access, arguments: input.arguments,
      assignedEntityID: input.assignedEntityID, clientName: input.clientName, createdAt: new Date(createdAt).toISOString(), status: input.status,
    };
  }

  /** Commands the app still has to apply or present to the user, oldest first. */
  openCommands(userId: string): BridgeCommand[] {
    const rows = this.db
      .prepare(`SELECT * FROM commands WHERE user_id = ? AND status IN ('pending', 'awaitingUser') ORDER BY created_at ASC, rowid ASC LIMIT 500`)
      .all(userId) as unknown as CommandRow[];
    return rows.map((row) => this.decodeCommand(userId, row));
  }

  recentCommands(userId: string, limit = 50): Array<BridgeCommand & { message: string | null; resolvedAt: string | null }> {
    const rows = this.db
      .prepare('SELECT * FROM commands WHERE user_id = ? ORDER BY created_at DESC, rowid DESC LIMIT ?')
      .all(userId, limit) as unknown as CommandRow[];
    return rows.map((row) => ({
      ...this.decodeCommand(userId, row),
      message: row.message,
      resolvedAt: row.resolved_at ? new Date(row.resolved_at).toISOString() : null,
    }));
  }

  commandStatus(userId: string, id: string): { status: CommandStatus; message: string | null } | null {
    const row = this.db.prepare('SELECT status, message FROM commands WHERE user_id = ? AND id = ?').get(userId, id) as
      | { status: CommandStatus; message: string | null }
      | undefined;
    return row ?? null;
  }

  /**
   * Records the app's verdict. A rejected create also removes its optimistic mirror record;
   * other changes are corrected by the app's next upload of the affected records.
   */
  acknowledge(userId: string, acks: Array<{ commandID: string; status: 'applied' | 'rejected'; message?: string | null | undefined }>): number {
    let updated = 0;
    transaction(this.db, () => {
      for (const ack of acks) {
        const row = this.db
          .prepare(`SELECT * FROM commands WHERE user_id = ? AND id = ? AND status IN ('pending', 'awaitingUser')`)
          .get(userId, ack.commandID) as unknown as CommandRow | undefined;
        if (!row) continue;
        this.db
          .prepare('UPDATE commands SET status = ?, message = ?, resolved_at = ? WHERE id = ?')
          .run(ack.status, ack.message ?? null, this.now(), row.id);
        if (row.target_kind) {
          if (ack.status === 'rejected' && row.access === 'create' && row.assigned_entity_id) {
            this.db
              .prepare('DELETE FROM mirror_records WHERE user_id = ? AND kind = ? AND id = ? AND pending_command_id = ?')
              .run(userId, row.target_kind, row.assigned_entity_id, row.id);
          } else {
            this.db
              .prepare('UPDATE mirror_records SET pending_command_id = NULL WHERE user_id = ? AND pending_command_id = ?')
              .run(userId, row.id);
          }
        }
        updated += 1;
      }
    });
    return updated;
  }

  /** Called when permissions shrink: queued work for modules Claude may no longer write is dropped. */
  rejectUnauthorisedCommands(userId: string, permissions: ClaudePermissions): number {
    const open = this.db.prepare(`SELECT id, module FROM commands WHERE user_id = ? AND status IN ('pending', 'awaitingUser')`).all(userId) as Array<{
      id: string;
      module: AIModule;
    }>;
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

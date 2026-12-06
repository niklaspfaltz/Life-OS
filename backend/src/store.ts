import { randomUUID } from 'node:crypto';
import type { DB } from './db.js';
import { hashToken, normalizePairingCode, pairingCode, randomToken } from './lib/crypto.js';
import { noPermissions, parsePermissions, type ClaudePermissions } from './lib/permissions.js';
import { isValidTimeZone } from './lib/time.js';

/** Users, device sessions, synced settings, pairing codes and the audit log. */

export const SESSION_TTL_MS = 90 * 24 * 3600 * 1000;
export const PAIRING_TTL_MS = 10 * 60 * 1000;

export interface AuditEntry {
  userId: string;
  channel: 'inApp' | 'external' | 'system';
  clientName: string;
  toolName: string;
  module?: string | null;
  outcome: string;
  detail?: string | null;
}

export class Store {
  constructor(readonly db: DB, readonly now: () => number = Date.now) {}

  // MARK: Users

  findOrCreateAppleUser(appleSub: string): string {
    const row = this.db.prepare('SELECT id FROM users WHERE apple_sub = ?').get(appleSub) as { id: string } | undefined;
    if (row) return row.id;
    const id = randomUUID();
    this.db.prepare('INSERT INTO users (id, apple_sub, created_at) VALUES (?, ?, ?)').run(id, appleSub, this.now());
    return id;
  }

  findOrCreateDevUser(deviceId: string): string {
    const row = this.db.prepare('SELECT id FROM users WHERE dev_device_id = ?').get(deviceId) as { id: string } | undefined;
    if (row) return row.id;
    const id = randomUUID();
    this.db.prepare('INSERT INTO users (id, dev_device_id, created_at) VALUES (?, ?, ?)').run(id, deviceId, this.now());
    return id;
  }

  /** Removes the user and, via cascades, every record, token, command and conversation. */
  deleteUser(userId: string): void {
    this.db.prepare('DELETE FROM users WHERE id = ?').run(userId);
  }

  // MARK: Device sessions

  /** `attestKeyId`: the App Attest key verified at sign-in, if any. */
  createSession(userId: string, attestKeyId: string | null = null): { token: string; expiresAt: number } {
    const token = randomToken();
    const now = this.now();
    const expiresAt = now + SESSION_TTL_MS;
    this.db
      .prepare('INSERT INTO device_sessions (token_hash, user_id, created_at, expires_at, last_used_at, attest_key_id) VALUES (?, ?, ?, ?, ?, ?)')
      .run(hashToken(token), userId, now, expiresAt, now, attestKeyId);
    return { token, expiresAt };
  }

  session(token: string): { userId: string; attestKeyId: string | null } | null {
    const hash = hashToken(token);
    const row = this.db.prepare('SELECT user_id, expires_at, attest_key_id FROM device_sessions WHERE token_hash = ?').get(hash) as
      | { user_id: string; expires_at: number; attest_key_id: string | null }
      | undefined;
    if (!row || row.expires_at <= this.now()) return null;
    this.db.prepare('UPDATE device_sessions SET last_used_at = ? WHERE token_hash = ?').run(this.now(), hash);
    return { userId: row.user_id, attestKeyId: row.attest_key_id };
  }

  sessionUser(token: string): string | null {
    return this.session(token)?.userId ?? null;
  }

  /** Ends the session and returns its App Attest key id, which the caller removes. */
  deleteSession(token: string): string | null {
    const hash = hashToken(token);
    const row = this.db.prepare('SELECT attest_key_id FROM device_sessions WHERE token_hash = ?').get(hash) as
      | { attest_key_id: string | null }
      | undefined;
    this.db.prepare('DELETE FROM device_sessions WHERE token_hash = ?').run(hash);
    return row?.attest_key_id ?? null;
  }

  // MARK: Synced settings

  private ensureState(userId: string): void {
    this.db.prepare('INSERT OR IGNORE INTO user_state (user_id, updated_at) VALUES (?, ?)').run(userId, this.now());
  }

  getPermissions(userId: string): ClaudePermissions {
    const row = this.db.prepare('SELECT permissions_json FROM user_state WHERE user_id = ?').get(userId) as
      | { permissions_json: string | null }
      | undefined;
    if (!row?.permissions_json) return noPermissions();
    return parsePermissions(JSON.parse(row.permissions_json)) ?? noPermissions();
  }

  setPermissions(userId: string, permissions: ClaudePermissions): void {
    this.ensureState(userId);
    this.db
      .prepare('UPDATE user_state SET permissions_json = ?, updated_at = ? WHERE user_id = ?')
      .run(JSON.stringify(permissions), this.now(), userId);
  }

  getTimeZone(userId: string): string {
    const row = this.db.prepare('SELECT time_zone FROM user_state WHERE user_id = ?').get(userId) as { time_zone: string } | undefined;
    return row && isValidTimeZone(row.time_zone) ? row.time_zone : 'UTC';
  }

  setTimeZone(userId: string, timeZone: string): void {
    if (!isValidTimeZone(timeZone)) return;
    this.ensureState(userId);
    this.db.prepare('UPDATE user_state SET time_zone = ?, updated_at = ? WHERE user_id = ?').run(timeZone, this.now(), userId);
  }

  markMirrorSynced(userId: string): void {
    this.ensureState(userId);
    this.db.prepare('UPDATE user_state SET mirror_synced_at = ? WHERE user_id = ?').run(this.now(), userId);
  }

  markCommandsPulled(userId: string): void {
    this.ensureState(userId);
    this.db.prepare('UPDATE user_state SET commands_pulled_at = ? WHERE user_id = ?').run(this.now(), userId);
  }

  syncStatus(userId: string): { mirrorSyncedAt: number | null; commandsPulledAt: number | null } {
    const row = this.db.prepare('SELECT mirror_synced_at, commands_pulled_at FROM user_state WHERE user_id = ?').get(userId) as
      | { mirror_synced_at: number | null; commands_pulled_at: number | null }
      | undefined;
    return { mirrorSyncedAt: row?.mirror_synced_at ?? null, commandsPulledAt: row?.commands_pulled_at ?? null };
  }

  // MARK: Pairing codes (link an external Claude client to this user)

  createPairingCode(userId: string): { code: string; expiresAt: number } {
    const now = this.now();
    // One active code per user: creating a new one invalidates older ones.
    this.db.prepare('DELETE FROM pairing_codes WHERE user_id = ? OR expires_at <= ?').run(userId, now);
    const code = pairingCode();
    const expiresAt = now + PAIRING_TTL_MS;
    this.db
      .prepare('INSERT INTO pairing_codes (code_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)')
      .run(hashToken(code), userId, now, expiresAt);
    return { code, expiresAt };
  }

  /** Single use: returns the user and marks the code used, or null. */
  consumePairingCode(input: string): string | null {
    const code = normalizePairingCode(input);
    if (code.length !== 8) return null;
    const hash = hashToken(code);
    const row = this.db.prepare('SELECT user_id, expires_at, used_at FROM pairing_codes WHERE code_hash = ?').get(hash) as
      | { user_id: string; expires_at: number; used_at: number | null }
      | undefined;
    if (!row || row.used_at !== null || row.expires_at <= this.now()) return null;
    const result = this.db.prepare('UPDATE pairing_codes SET used_at = ? WHERE code_hash = ? AND used_at IS NULL').run(this.now(), hash);
    return result.changes === 1 ? row.user_id : null;
  }

  // MARK: Audit log (AI actions; never stores content, only tool, module and outcome)

  audit(entry: AuditEntry): void {
    this.db
      .prepare(
        'INSERT INTO audit_log (user_id, at, channel, client_name, tool_name, module, outcome, detail) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      )
      .run(entry.userId, this.now(), entry.channel, entry.clientName, entry.toolName, entry.module ?? null, entry.outcome, entry.detail ?? null);
  }

  listAudit(userId: string, limit = 200): Array<Record<string, unknown>> {
    const rows = this.db
      .prepare(
        'SELECT id, at, channel, client_name, tool_name, module, outcome, detail FROM audit_log WHERE user_id = ? ORDER BY id DESC LIMIT ?',
      )
      .all(userId, limit) as Array<Record<string, unknown>>;
    return rows.map((r) => ({
      id: r.id,
      at: new Date(r.at as number).toISOString(),
      channel: r.channel,
      clientName: r.client_name,
      toolName: r.tool_name,
      module: r.module,
      outcome: r.outcome,
      detail: r.detail,
    }));
  }

  /** Housekeeping: expired sessions, codes and pending authorisations. */
  prune(): void {
    const now = this.now();
    this.db.prepare('DELETE FROM device_sessions WHERE expires_at <= ?').run(now);
    this.db.prepare('DELETE FROM pairing_codes WHERE expires_at <= ?').run(now);
    this.db.prepare('DELETE FROM attest_challenges WHERE expires_at <= ?').run(now);
    this.db.prepare('DELETE FROM oauth_pending WHERE expires_at <= ?').run(now);
    this.db.prepare('DELETE FROM oauth_codes WHERE expires_at <= ?').run(now - 24 * 3600 * 1000);
    this.db.prepare('DELETE FROM oauth_tokens WHERE expires_at <= ?').run(now - 24 * 3600 * 1000);
    this.db.prepare('DELETE FROM audit_log WHERE at <= ?').run(now - 180 * 24 * 3600 * 1000);
  }
}

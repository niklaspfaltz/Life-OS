import { randomUUID } from 'node:crypto';
import type { DB } from './db.js';
import { accountKey, hashToken, normalizeAccountKey, normalizePairingCode, pairingCode, randomToken } from './lib/crypto.js';
import { noPermissions, parsePermissions, type ClaudePermissions } from './lib/permissions.js';
import { isValidTimeZone } from './lib/time.js';

/** Users, device sessions, synced settings, pairing codes and the audit log. */

export const SESSION_TTL_MS = 90 * 24 * 3600 * 1000;
export const PAIRING_TTL_MS = 10 * 60 * 1000;

export interface AuditEntry {
  userId: string;
  channel: 'external' | 'system';
  clientName: string;
  toolName: string;
  module?: string | null;
  outcome: string;
  detail?: string | null;
}

class ServerClaimedError extends Error {}

export class Store {
  constructor(readonly db: DB, readonly now: () => number = Date.now) {}

  // MARK: Users

  async findOrCreateAppleUser(appleSub: string): Promise<string> {
    await this.db.run('INSERT INTO users (id, apple_sub, created_at) VALUES (?, ?, ?) ON CONFLICT (apple_sub) DO NOTHING', [
      randomUUID(), appleSub, this.now(),
    ]);
    const row = await this.db.one<{ id: string }>('SELECT id FROM users WHERE apple_sub = ?', [appleSub]);
    return row!.id;
  }

  async findOrCreateDevUser(deviceId: string): Promise<string> {
    await this.db.run('INSERT INTO users (id, dev_device_id, created_at) VALUES (?, ?, ?) ON CONFLICT (dev_device_id) DO NOTHING', [
      randomUUID(), deviceId, this.now(),
    ]);
    const row = await this.db.one<{ id: string }>('SELECT id FROM users WHERE dev_device_id = ?', [deviceId]);
    return row!.id;
  }

  /** Removes the user and, via cascades, every record, token, command and session (and a server claim). */
  async deleteUser(userId: string): Promise<void> {
    await this.db.run('DELETE FROM users WHERE id = ?', [userId]);
  }

  // MARK: Server owner (personal servers without Sign in with Apple)

  async ownerClaimed(): Promise<boolean> {
    return (await this.db.one('SELECT 1 AS claimed FROM server_owner')) !== undefined;
  }

  /**
   * The first device to call this owns the server: creates the owner and returns its account
   * key (shown once in the app, stored here only as a hash). Null once the server is claimed.
   */
  async claimServer(): Promise<{ userId: string; accountKey: string } | null> {
    const key = accountKey();
    try {
      return await this.db.transaction(async (tx) => {
        const userId = randomUUID();
        await tx.run('INSERT INTO users (id, created_at) VALUES (?, ?)', [userId, this.now()]);
        const claimed = await tx.run(
          'INSERT INTO server_owner (id, user_id, key_hash, created_at) VALUES (1, ?, ?, ?) ON CONFLICT (id) DO NOTHING',
          [userId, hashToken(normalizeAccountKey(key)), this.now()],
        );
        // Rolls the new user back as well.
        if (claimed !== 1) throw new ServerClaimedError();
        return { userId, accountKey: key };
      });
    } catch (error) {
      if (error instanceof ServerClaimedError) return null;
      throw error;
    }
  }

  /**
   * Shared server: creates an account with its own account key (shown once in the app,
   * stored here only as a hash).
   */
  async createAccount(): Promise<{ userId: string; accountKey: string }> {
    const key = accountKey();
    return this.db.transaction(async (tx) => {
      const userId = randomUUID();
      await tx.run('INSERT INTO users (id, created_at) VALUES (?, ?)', [userId, this.now()]);
      await tx.run('INSERT INTO account_keys (user_id, key_hash, created_at) VALUES (?, ?, ?)', [
        userId, hashToken(normalizeAccountKey(key)), this.now(),
      ]);
      return { userId, accountKey: key };
    });
  }

  /** The account whose current account key is `key`: the owner's, or one made on a shared server. */
  async accountForKey(key: string): Promise<string | null> {
    const normalized = normalizeAccountKey(key);
    if (normalized.length !== 25) return null;
    const hash = hashToken(normalized);
    const row = await this.db.one<{ user_id: string }>(
      'SELECT user_id FROM server_owner WHERE key_hash = ? UNION ALL SELECT user_id FROM account_keys WHERE key_hash = ? LIMIT 1',
      [hash, hash],
    );
    return row?.user_id ?? null;
  }

  /** Replaces an account key; the old one stops working. Null if `userId` has no account key. */
  async renewAccountKey(userId: string): Promise<string | null> {
    const key = accountKey();
    const hash = hashToken(normalizeAccountKey(key));
    const changed = (await this.db.run('UPDATE server_owner SET key_hash = ? WHERE user_id = ?', [hash, userId]))
      || (await this.db.run('UPDATE account_keys SET key_hash = ? WHERE user_id = ?', [hash, userId]));
    return changed === 1 ? key : null;
  }

  async isOwner(userId: string): Promise<boolean> {
    return (await this.db.one('SELECT 1 AS owner FROM server_owner WHERE user_id = ?', [userId])) !== undefined;
  }

  // MARK: Device sessions

  /** `attestKeyId`: the App Attest key verified at sign-in, if any. */
  async createSession(userId: string, attestKeyId: string | null = null): Promise<{ token: string; expiresAt: number }> {
    const token = randomToken();
    const now = this.now();
    const expiresAt = now + SESSION_TTL_MS;
    await this.db.run(
      'INSERT INTO device_sessions (token_hash, user_id, created_at, expires_at, last_used_at, attest_key_id) VALUES (?, ?, ?, ?, ?, ?)',
      [hashToken(token), userId, now, expiresAt, now, attestKeyId],
    );
    return { token, expiresAt };
  }

  async session(token: string): Promise<{ userId: string; attestKeyId: string | null } | null> {
    const hash = hashToken(token);
    const now = this.now();
    const row = await this.db.one<{ user_id: string; expires_at: number; last_used_at: number; attest_key_id: string | null }>(
      'SELECT user_id, expires_at, last_used_at, attest_key_id FROM device_sessions WHERE token_hash = ?',
      [hash],
    );
    if (!row || row.expires_at <= now) return null;
    // Recorded at most once a minute.
    if (row.last_used_at < now - 60_000) await this.db.run('UPDATE device_sessions SET last_used_at = ? WHERE token_hash = ?', [now, hash]);
    return { userId: row.user_id, attestKeyId: row.attest_key_id };
  }

  async sessionUser(token: string): Promise<string | null> {
    return (await this.session(token))?.userId ?? null;
  }

  /** Ends the session and returns its App Attest key id, which the caller removes. */
  async deleteSession(token: string): Promise<string | null> {
    const row = await this.db.one<{ attest_key_id: string | null }>('DELETE FROM device_sessions WHERE token_hash = ? RETURNING attest_key_id', [
      hashToken(token),
    ]);
    return row?.attest_key_id ?? null;
  }

  // MARK: Synced settings

  private async ensureState(userId: string): Promise<void> {
    await this.db.run('INSERT INTO user_state (user_id, updated_at) VALUES (?, ?) ON CONFLICT (user_id) DO NOTHING', [userId, this.now()]);
  }

  async getPermissions(userId: string): Promise<ClaudePermissions> {
    const row = await this.db.one<{ permissions_json: string | null }>('SELECT permissions_json FROM user_state WHERE user_id = ?', [userId]);
    if (!row?.permissions_json) return noPermissions();
    return parsePermissions(JSON.parse(row.permissions_json)) ?? noPermissions();
  }

  async setPermissions(userId: string, permissions: ClaudePermissions): Promise<void> {
    await this.ensureState(userId);
    await this.db.run('UPDATE user_state SET permissions_json = ?, updated_at = ? WHERE user_id = ?', [
      JSON.stringify(permissions), this.now(), userId,
    ]);
  }

  async getTimeZone(userId: string): Promise<string> {
    const row = await this.db.one<{ time_zone: string }>('SELECT time_zone FROM user_state WHERE user_id = ?', [userId]);
    return row && isValidTimeZone(row.time_zone) ? row.time_zone : 'UTC';
  }

  async setTimeZone(userId: string, timeZone: string): Promise<void> {
    if (!isValidTimeZone(timeZone)) return;
    await this.ensureState(userId);
    await this.db.run('UPDATE user_state SET time_zone = ?, updated_at = ? WHERE user_id = ?', [timeZone, this.now(), userId]);
  }

  async markMirrorSynced(userId: string): Promise<void> {
    await this.ensureState(userId);
    await this.db.run('UPDATE user_state SET mirror_synced_at = ? WHERE user_id = ?', [this.now(), userId]);
  }

  async markCommandsPulled(userId: string): Promise<void> {
    await this.ensureState(userId);
    await this.db.run('UPDATE user_state SET commands_pulled_at = ? WHERE user_id = ?', [this.now(), userId]);
  }

  async syncStatus(userId: string): Promise<{ mirrorSyncedAt: number | null; commandsPulledAt: number | null }> {
    const row = await this.db.one<{ mirror_synced_at: number | null; commands_pulled_at: number | null }>(
      'SELECT mirror_synced_at, commands_pulled_at FROM user_state WHERE user_id = ?',
      [userId],
    );
    return { mirrorSyncedAt: row?.mirror_synced_at ?? null, commandsPulledAt: row?.commands_pulled_at ?? null };
  }

  // MARK: Pairing codes (link an external Claude client to this user)

  async createPairingCode(userId: string): Promise<{ code: string; expiresAt: number }> {
    const now = this.now();
    const code = pairingCode();
    const expiresAt = now + PAIRING_TTL_MS;
    await this.db.transaction(async (tx) => {
      // One active code per user: creating a new one invalidates older ones.
      await tx.run('DELETE FROM pairing_codes WHERE user_id = ? OR expires_at <= ?', [userId, now]);
      await tx.run('INSERT INTO pairing_codes (code_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)', [
        hashToken(code), userId, now, expiresAt,
      ]);
    });
    return { code, expiresAt };
  }

  /** Single use: returns the user and marks the code used, or null. */
  async consumePairingCode(input: string): Promise<string | null> {
    const code = normalizePairingCode(input);
    if (code.length !== 8) return null;
    const now = this.now();
    const row = await this.db.one<{ user_id: string }>(
      'UPDATE pairing_codes SET used_at = ? WHERE code_hash = ? AND used_at IS NULL AND expires_at > ? RETURNING user_id',
      [now, hashToken(code), now],
    );
    return row?.user_id ?? null;
  }

  // MARK: Audit log (AI actions; never stores content, only tool, module and outcome)

  async audit(entry: AuditEntry): Promise<void> {
    await this.db.run(
      'INSERT INTO audit_log (user_id, at, channel, client_name, tool_name, module, outcome, detail) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [entry.userId, this.now(), entry.channel, entry.clientName, entry.toolName, entry.module ?? null, entry.outcome, entry.detail ?? null],
    );
  }

  async listAudit(userId: string, limit = 200): Promise<Array<Record<string, unknown>>> {
    const rows = await this.db.all<Record<string, unknown>>(
      'SELECT id, at, channel, client_name, tool_name, module, outcome, detail FROM audit_log WHERE user_id = ? ORDER BY id DESC LIMIT ?',
      [userId, limit],
    );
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

  /** Housekeeping: expired sessions, codes, pending authorisations and idle rate-limit buckets. */
  async prune(): Promise<void> {
    const now = this.now();
    const day = 24 * 3600 * 1000;
    await this.db.run('DELETE FROM device_sessions WHERE expires_at <= ?', [now]);
    await this.db.run('DELETE FROM pairing_codes WHERE expires_at <= ?', [now]);
    await this.db.run('DELETE FROM attest_challenges WHERE expires_at <= ?', [now]);
    await this.db.run('DELETE FROM oauth_pending WHERE expires_at <= ?', [now]);
    await this.db.run('DELETE FROM oauth_codes WHERE expires_at <= ?', [now - day]);
    await this.db.run('DELETE FROM oauth_tokens WHERE expires_at <= ?', [now - day]);
    await this.db.run('DELETE FROM audit_log WHERE at <= ?', [now - 180 * day]);
    await this.db.run('DELETE FROM rate_limits WHERE updated_at <= ?', [now - 3600 * 1000]);
  }
}

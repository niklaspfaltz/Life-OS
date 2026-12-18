import { mkdirSync } from 'node:fs';

/**
 * Postgres storage. With DATABASE_URL the server talks to a Postgres server (Neon on Vercel)
 * through `pg`; without it, it runs an embedded Postgres (PGlite) in a local directory, or in
 * memory for tests. Every user-content column is sealed with AES-256-GCM (see `Sealer`);
 * tokens and codes are stored as SHA-256 hashes only.
 *
 * Statements use `?` placeholders, numbered ($1, $2, …) before they reach Postgres.
 * Timestamps are milliseconds since 1970 in BIGINT columns, read back as numbers.
 */

const MIGRATIONS: string[] = [
  `
  CREATE TABLE users (
    id TEXT PRIMARY KEY,
    apple_sub TEXT UNIQUE,
    dev_device_id TEXT UNIQUE,
    created_at BIGINT NOT NULL
  );
  CREATE TABLE attest_challenges (
    challenge_hash TEXT PRIMARY KEY,
    expires_at BIGINT NOT NULL
  );
  CREATE TABLE attest_keys (
    key_id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    public_key TEXT NOT NULL,
    counter BIGINT NOT NULL,
    environment TEXT NOT NULL,
    created_at BIGINT NOT NULL,
    last_used_at BIGINT
  );
  CREATE TABLE device_sessions (
    token_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at BIGINT NOT NULL,
    expires_at BIGINT NOT NULL,
    last_used_at BIGINT NOT NULL,
    attest_key_id TEXT REFERENCES attest_keys(key_id) ON DELETE SET NULL
  );
  CREATE INDEX device_sessions_by_user ON device_sessions(user_id);
  CREATE TABLE user_state (
    user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    permissions_json TEXT,
    time_zone TEXT NOT NULL DEFAULT 'UTC',
    mirror_synced_at BIGINT,
    commands_pulled_at BIGINT,
    updated_at BIGINT NOT NULL
  );
  CREATE TABLE mirror_records (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,
    id TEXT NOT NULL,
    module TEXT NOT NULL,
    updated_at BIGINT NOT NULL,
    pending_command_id TEXT,
    payload_sealed TEXT NOT NULL,
    PRIMARY KEY (user_id, kind, id)
  );
  CREATE INDEX mirror_by_module ON mirror_records(user_id, module);
  CREATE TABLE commands (
    seq BIGINT GENERATED ALWAYS AS IDENTITY,
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    tool_name TEXT NOT NULL,
    module TEXT NOT NULL,
    access TEXT NOT NULL,
    arguments_sealed TEXT NOT NULL,
    assigned_entity_id TEXT,
    target_kind TEXT,
    client_name TEXT NOT NULL,
    created_at BIGINT NOT NULL,
    status TEXT NOT NULL,
    message TEXT,
    resolved_at BIGINT
  );
  CREATE INDEX commands_by_user ON commands(user_id, status, created_at);
  CREATE TABLE pairing_codes (
    code_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at BIGINT NOT NULL,
    expires_at BIGINT NOT NULL,
    used_at BIGINT
  );
  CREATE TABLE oauth_clients (
    client_id TEXT PRIMARY KEY,
    info_json TEXT NOT NULL,
    created_at BIGINT NOT NULL
  );
  CREATE TABLE oauth_pending (
    id TEXT PRIMARY KEY,
    client_id TEXT NOT NULL,
    params_json TEXT NOT NULL,
    created_at BIGINT NOT NULL,
    expires_at BIGINT NOT NULL,
    failed_attempts INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE oauth_grants (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    client_id TEXT NOT NULL,
    client_name TEXT NOT NULL,
    scopes TEXT NOT NULL,
    created_at BIGINT NOT NULL,
    last_used_at BIGINT,
    revoked_at BIGINT
  );
  CREATE INDEX grants_by_user ON oauth_grants(user_id);
  CREATE TABLE oauth_codes (
    code_hash TEXT PRIMARY KEY,
    grant_id TEXT NOT NULL REFERENCES oauth_grants(id) ON DELETE CASCADE,
    client_id TEXT NOT NULL,
    code_challenge TEXT NOT NULL,
    redirect_uri TEXT NOT NULL,
    scopes TEXT NOT NULL,
    expires_at BIGINT NOT NULL,
    used_at BIGINT
  );
  CREATE TABLE oauth_tokens (
    token_hash TEXT PRIMARY KEY,
    grant_id TEXT NOT NULL REFERENCES oauth_grants(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,
    client_id TEXT NOT NULL,
    scopes TEXT NOT NULL,
    expires_at BIGINT NOT NULL,
    revoked_at BIGINT
  );
  CREATE INDEX tokens_by_grant ON oauth_tokens(grant_id);
  CREATE TABLE audit_log (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at BIGINT NOT NULL,
    channel TEXT NOT NULL,
    client_name TEXT NOT NULL,
    tool_name TEXT NOT NULL,
    module TEXT,
    outcome TEXT NOT NULL,
    detail TEXT
  );
  CREATE INDEX audit_by_user ON audit_log(user_id, at);
  CREATE TABLE push_tokens (
    user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    token_sealed TEXT NOT NULL,
    environment TEXT NOT NULL,
    updated_at BIGINT NOT NULL
  );
  -- Token buckets shared by every server instance (see RateLimiter).
  CREATE TABLE rate_limits (
    key TEXT PRIMARY KEY,
    tokens DOUBLE PRECISION NOT NULL,
    updated_at BIGINT NOT NULL,
    allowed BOOLEAN NOT NULL
  );
  -- A personal server: the first device to claim it owns it, and signs in again with the
  -- account key it was given (stored only as a hash). Deleting the owner frees the server.
  CREATE TABLE server_owner (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    user_id TEXT NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
    key_hash TEXT NOT NULL UNIQUE,
    created_at BIGINT NOT NULL
  );
  `,
  `
  ALTER TABLE oauth_pending ADD COLUMN app_id TEXT UNIQUE,
    ADD COLUMN answered_by TEXT REFERENCES users(id) ON DELETE CASCADE,
    ADD COLUMN answer_scopes TEXT;
  `,
  `
  -- A shared server (OPEN_SIGN_UP=1): every account created in the app has its own account
  -- key, stored only as a hash. The owner's key stays in server_owner.
  CREATE TABLE account_keys (
    user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    key_hash TEXT NOT NULL UNIQUE,
    created_at BIGINT NOT NULL
  );
  `,
];

export type Params = readonly unknown[];
export type Row = Record<string, unknown>;

export interface Queryable {
  /** The first row, or undefined. */
  one<T = Row>(sql: string, params?: Params): Promise<T | undefined>;
  all<T = Row>(sql: string, params?: Params): Promise<T[]>;
  /** Runs a statement and returns the number of rows it inserted, changed or deleted. */
  run(sql: string, params?: Params): Promise<number>;
}

export interface DB extends Queryable {
  /**
   * Runs `body` in one transaction. Queries inside it must go through `tx`: the embedded
   * database waits for the transaction to end before it runs anything else. A deadlock or
   * serialization failure rolls back and runs `body` again, so it must not keep state
   * outside the transaction.
   */
  transaction<T>(body: (tx: Queryable) => Promise<T>): Promise<T>;
  close(): Promise<void>;
  readonly kind: 'postgres' | 'embedded';
}

export interface DatabaseOptions {
  /** postgres:// URL of a Postgres server. */
  url?: string | undefined;
  /** Directory of the embedded database, or ":memory:". Used when `url` is absent. */
  path?: string | undefined;
  /** Receives the connection pool of a Postgres server (on Vercel: releases idle connections before the instance suspends). */
  onPool?: ((pool: import('pg').Pool) => void) | undefined;
}

export async function openDatabase(options: DatabaseOptions): Promise<DB> {
  const db = options.url ? await openPostgres(options.url, options.onPool) : await openEmbedded(options.path ?? ':memory:');
  try {
    await migrate(db);
  } catch (error) {
    await db.close();
    throw error;
  }
  return db;
}

// MARK: Placeholders

const numbered = new Map<string, string>();

/** `?` → `$1`, `$2`, … outside single-quoted literals. */
export function numberPlaceholders(sql: string): string {
  const cached = numbered.get(sql);
  if (cached !== undefined) return cached;
  let result = '';
  let index = 0;
  let quoted = false;
  for (const character of sql) {
    if (character === "'") quoted = !quoted;
    result += character === '?' && !quoted ? `$${++index}` : character;
  }
  if (numbered.size < 2000) numbered.set(sql, result);
  return result;
}

const values = (params: Params | undefined): unknown[] => (params ?? []).map((value) => (value === undefined ? null : value));

// MARK: Migrations

/** Lock id shared by every instance, so only one runs migrations at a time. */
const MIGRATION_LOCK = 72_741_731;

async function migrate(db: DB): Promise<void> {
  await db.transaction(async (tx) => {
    await tx.one('SELECT pg_advisory_xact_lock(?)', [MIGRATION_LOCK]);
    await tx.run('CREATE TABLE IF NOT EXISTS schema_version (version INTEGER NOT NULL)');
    const row = await tx.one<{ version: number }>('SELECT version FROM schema_version');
    let version = row?.version ?? 0;
    if (!row) await tx.run('INSERT INTO schema_version (version) VALUES (0)');
    const start = version;
    while (version < MIGRATIONS.length) {
      await exec(tx, MIGRATIONS[version]!);
      version += 1;
    }
    if (version !== start) await tx.run('UPDATE schema_version SET version = ?', [version]);
  });
}

/** Multi-statement SQL (migrations only). */
async function exec(tx: Queryable, sql: string): Promise<void> {
  const raw = (tx as Queryable & { exec?: (sql: string) => Promise<void> }).exec;
  if (!raw) throw new Error('This connection cannot run migrations');
  await raw(sql);
}

// MARK: Postgres server (pg)

const RETRYABLE = new Set(['40001', '40P01']);

async function openPostgres(url: string, onPool?: (pool: import('pg').Pool) => void): Promise<DB> {
  const { default: pg } = await import('pg');
  const parsed = new URL(url);
  const sslmode = parsed.searchParams.get('sslmode');
  // TLS with certificate verification, except for a local server or an explicit sslmode=disable.
  for (const key of ['sslmode', 'channel_binding', 'uselibpqcompat']) parsed.searchParams.delete(key);
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(parsed.hostname);
  const ssl = sslmode === 'disable' || (local && !sslmode) ? false : { rejectUnauthorized: true };
  const bigint = (value: string) => Number(value);
  const pool = new pg.Pool({
    connectionString: parsed.href,
    ssl,
    max: 5,
    idleTimeoutMillis: 10_000,
    connectionTimeoutMillis: 10_000,
    types: {
      // BIGINT (timestamps in milliseconds, counts) as numbers.
      getTypeParser: ((oid: number, format?: 'text' | 'binary') =>
        oid === 20 ? bigint : pg.types.getTypeParser(oid, format)) as typeof pg.types.getTypeParser,
    },
  });
  pool.on('error', (error) => console.error('Postgres connection error', error));
  onPool?.(pool);

  const queryable = (client: { query: (text: string, values?: unknown[]) => Promise<{ rows: unknown[]; rowCount: number | null }> }) => {
    const q = {
      one: async <T>(sql: string, params?: Params) => (await client.query(numberPlaceholders(sql), values(params))).rows[0] as T | undefined,
      all: async <T>(sql: string, params?: Params) => (await client.query(numberPlaceholders(sql), values(params))).rows as T[],
      run: async (sql: string, params?: Params) => (await client.query(numberPlaceholders(sql), values(params))).rowCount ?? 0,
      // Without parameters pg uses the simple protocol, which accepts several statements.
      exec: async (sql: string) => void (await client.query(sql)),
    };
    return q;
  };

  const base = queryable(pool);
  return {
    kind: 'postgres',
    one: base.one,
    all: base.all,
    run: base.run,
    async transaction<T>(body: (tx: Queryable) => Promise<T>): Promise<T> {
      for (let attempt = 1; ; attempt += 1) {
        const client = await pool.connect();
        // A connection that cannot roll back is closed instead of going back to the pool.
        let broken: Error | undefined;
        try {
          await client.query('BEGIN');
          const result = await body(queryable(client));
          await client.query('COMMIT');
          return result;
        } catch (error) {
          await client.query('ROLLBACK').catch((rollbackError: Error) => {
            broken = rollbackError;
          });
          const code = (error as { code?: unknown }).code;
          if (attempt < 3 && typeof code === 'string' && RETRYABLE.has(code)) continue;
          throw error;
        } finally {
          client.release(broken);
        }
      }
    },
    close: () => pool.end(),
  };
}

// MARK: Embedded Postgres (PGlite)

async function openEmbedded(path: string): Promise<DB> {
  const { PGlite, types } = await import('@electric-sql/pglite');
  const memory = path === ':memory:';
  if (!memory) mkdirSync(path, { recursive: true });
  const options = { parsers: { [types.INT8]: (value: string) => Number(value) } };
  const pg = memory ? await PGlite.create(options) : await PGlite.create(path, options);

  type Runner = { query: (text: string, params?: unknown[]) => Promise<{ rows: unknown[]; affectedRows?: number; rowCount?: number }>; exec: (sql: string) => Promise<unknown> };
  const queryable = (runner: Runner) => ({
    one: async <T>(sql: string, params?: Params) => (await runner.query(numberPlaceholders(sql), values(params))).rows[0] as T | undefined,
    all: async <T>(sql: string, params?: Params) => (await runner.query(numberPlaceholders(sql), values(params))).rows as T[],
    run: async (sql: string, params?: Params) => {
      const result = await runner.query(numberPlaceholders(sql), values(params));
      return result.affectedRows ?? result.rowCount ?? 0;
    },
    exec: async (sql: string) => void (await runner.exec(sql)),
  });

  const base = queryable(pg as unknown as Runner);
  return {
    kind: 'embedded',
    one: base.one,
    all: base.all,
    run: base.run,
    transaction: <T>(body: (tx: Queryable) => Promise<T>) => pg.transaction((tx) => body(queryable(tx as unknown as Runner))),
    close: () => pg.close(),
  };
}

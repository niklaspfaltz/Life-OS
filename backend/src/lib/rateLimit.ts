import type { DB } from '../db.js';

/**
 * Token bucket per key (an IP address or a user), kept in the database so every server
 * instance (serverless functions included) counts against the same bucket.
 */
export class RateLimiter {
  constructor(
    private readonly db: DB,
    /** Namespace of the keys, e.g. "consent". */
    private readonly name: string,
    private readonly options: { capacity: number; refillPerMinute: number },
    private readonly now: () => number = Date.now,
  ) {}

  async take(key: string, cost = 1): Promise<boolean> {
    const { capacity, refillPerMinute } = this.options;
    // SET expressions read the bucket as it was before this statement, so `allowed`
    // reports whether the refilled bucket held enough tokens.
    const row = await this.db.one<{ allowed: boolean }>(
      `INSERT INTO rate_limits AS r (key, tokens, updated_at, allowed) VALUES ($1, $2::float8 - $5::float8, $3::bigint, TRUE)
       ON CONFLICT (key) DO UPDATE SET
         allowed = LEAST($2::float8, r.tokens + GREATEST(0, $3::bigint - r.updated_at) * $4::float8) >= $5::float8,
         tokens = LEAST($2::float8, r.tokens + GREATEST(0, $3::bigint - r.updated_at) * $4::float8)
           - CASE WHEN LEAST($2::float8, r.tokens + GREATEST(0, $3::bigint - r.updated_at) * $4::float8) >= $5::float8 THEN $5::float8 ELSE 0 END,
         updated_at = GREATEST(r.updated_at, $3::bigint)
       RETURNING allowed`,
      [`${this.name}:${key}`, capacity, this.now(), refillPerMinute / 60_000, cost],
    );
    return row?.allowed === true;
  }
}

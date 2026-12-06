/**
 * In-process token bucket keyed by client (IP or user). Sufficient for a single instance;
 * a multi-instance deployment needs a shared store (documented in SECURITY.md).
 */
export class RateLimiter {
  private readonly buckets = new Map<string, { tokens: number; updated: number }>();

  constructor(
    private readonly options: { capacity: number; refillPerMinute: number },
    private readonly now: () => number = Date.now,
  ) {}

  take(key: string, cost = 1): boolean {
    const now = this.now();
    const bucket = this.buckets.get(key) ?? { tokens: this.options.capacity, updated: now };
    const refill = ((now - bucket.updated) / 60_000) * this.options.refillPerMinute;
    bucket.tokens = Math.min(this.options.capacity, bucket.tokens + refill);
    bucket.updated = now;
    const allowed = bucket.tokens >= cost;
    if (allowed) bucket.tokens -= cost;
    this.buckets.set(key, bucket);
    if (this.buckets.size > 50_000) this.evict(now);
    return allowed;
  }

  private evict(now: number): void {
    for (const [key, bucket] of this.buckets) {
      if (now - bucket.updated > 10 * 60_000) this.buckets.delete(key);
    }
  }
}

import type { RateLimitConfig, Vendor } from "./config";
import { GatewayError } from "./errors";

interface Bucket {
  tokens: number;
  lastRefillMs: number;
}

const PRUNE_IDLE_MS = 5 * 60_000;

/**
 * In-memory token-bucket rate limiter per user, clinic, and global vendor scope.
 * Checks all buckets before consuming so a failing scope never drains another.
 */
export class RateLimiter {
  private readonly buckets = new Map<string, Bucket>();
  private lastPruneMs = Date.now();

  constructor(private readonly nowFn: () => number = () => Date.now()) {}

  consume(
    vendor: Vendor,
    limits: RateLimitConfig,
    callerKind: "user" | "backend",
    uid: string,
    clinicId?: string,
  ): void {
    const now = this.nowFn();
    this.maybePrune(now);

    const checks: Array<{ key: string; cap: number }> = [];
    if (limits.globalPerMin > 0) {
      checks.push({ key: `${vendor}:global`, cap: limits.globalPerMin });
    }
    if (clinicId && limits.perClinicPerMin > 0) {
      checks.push({ key: `${vendor}:clinic:${clinicId}`, cap: limits.perClinicPerMin });
    }
    if (callerKind === "user" && uid && limits.perUserPerMin > 0) {
      checks.push({ key: `${vendor}:user:${uid}`, cap: limits.perUserPerMin });
    }

    // Refill and verify all buckets first.
    const refilled: Array<{ key: string; cap: number; tokens: number }> = [];
    for (const c of checks) {
      const b = this.refill(c.key, c.cap, now);
      if (b.tokens < 1) {
        throw new GatewayError("rate_limited", "Rate limit exceeded. Try again shortly.", true);
      }
      refilled.push({ key: c.key, cap: c.cap, tokens: b.tokens });
    }

    // Deduct one token from every checked bucket.
    for (const r of refilled) {
      this.buckets.set(r.key, {
        tokens: r.tokens - 1,
        lastRefillMs: now,
      });
    }
  }

  clear(): void {
    this.buckets.clear();
  }

  private refill(key: string, capacity: number, now: number): Bucket {
    const existing = this.buckets.get(key);
    if (!existing) {
      return { tokens: capacity, lastRefillMs: now };
    }
    const elapsedMs = Math.max(0, now - existing.lastRefillMs);
    const ratePerMs = capacity / 60_000;
    const tokens = Math.min(capacity, existing.tokens + elapsedMs * ratePerMs);
    return { tokens, lastRefillMs: now };
  }

  private maybePrune(now: number): void {
    if (now - this.lastPruneMs < PRUNE_IDLE_MS) return;
    this.lastPruneMs = now;
    for (const [k, b] of this.buckets.entries()) {
      if (now - b.lastRefillMs > PRUNE_IDLE_MS) {
        this.buckets.delete(k);
      }
    }
  }
}

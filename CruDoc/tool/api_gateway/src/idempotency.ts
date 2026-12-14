import { createHash } from "node:crypto";
import type { Firestore } from "firebase-admin/firestore";

export interface IdempotentReply {
  status: number;
  body: unknown;
}

interface MemoryEntry extends IdempotentReply {
  expiresAtMs: number;
}

const TTL_MS = 24 * 60 * 60 * 1000;

export function idempotencyDocId(key: string): string {
  return createHash("sha256").update(key).digest("hex");
}

/**
 * 24-hour idempotency store backed by Firestore `gatewayIdem/{sha256(key)}`
 * with an in-memory cache/fallback for fast repeat hits and offline tests.
 */
export class IdempotencyStore {
  private readonly mem = new Map<string, MemoryEntry>();

  constructor(
    private readonly db: Firestore | null = null,
    private readonly nowFn: () => number = () => Date.now(),
  ) {}

  async get(key: string): Promise<IdempotentReply | null> {
    const id = idempotencyDocId(key);
    const now = this.nowFn();

    const cached = this.mem.get(id);
    if (cached) {
      if (cached.expiresAtMs > now) {
        return { status: cached.status, body: cached.body };
      }
      this.mem.delete(id);
    }

    if (!this.db) return null;
    try {
      const snap = await this.db.collection("gatewayIdem").doc(id).get();
      if (!snap.exists) return null;
      const data = snap.data() || {};
      const expiresAtMs =
        typeof data.expiresAtMs === "number" ? data.expiresAtMs : 0;
      if (expiresAtMs <= now) return null;
      const entry: IdempotentReply = {
        status: typeof data.status === "number" ? data.status : 200,
        body: data.body,
      };
      this.mem.set(id, { ...entry, expiresAtMs });
      return entry;
    } catch {
      return null;
    }
  }

  async put(key: string, reply: IdempotentReply): Promise<void> {
    const id = idempotencyDocId(key);
    const now = this.nowFn();
    const expiresAtMs = now + TTL_MS;
    this.mem.set(id, { ...reply, expiresAtMs });

    if (!this.db) return;
    try {
      await this.db.collection("gatewayIdem").doc(id).set({
        status: reply.status,
        body: reply.body,
        createdAtMs: now,
        expiresAtMs,
      });
    } catch (err) {
      console.warn("[idempotency] write failed:", (err as Error).message);
    }
  }
}

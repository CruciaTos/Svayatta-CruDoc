/**
 * Idempotency for relay sends. A caller that sends an Idempotency-Key header
 * on a send (WhatsApp message, Gmail send, a Razorpay payment request or
 * refund) can retry as often as it likes: the same key with the same request
 * gets the first successful answer back, and the vendor is not called again.
 *
 *  - Same key, same request, first call done (2xx): the stored answer, marked
 *    `idempotent-replayed: true`.
 *  - Same key, same request, first call still running: waits for it and
 *    shares its answer (or its failure).
 *  - Same key, different request: 422 idempotency_key_reused.
 *  - A failed first call (vendor error, timeout, non-2xx) is not stored, so
 *    a retry really retries.
 *
 * Kept in memory on each gateway instance for 24 hours (at most 10,000 keys;
 * the oldest go first). With several instances, a retry that lands on a
 * different instance is not recognised: the guard is per instance, which is
 * enough for a client retrying right after a timeout while min-instances is 1.
 * Move it to Firestore (as the webhook replay memory is) if the gateway ever
 * runs wide.
 */
import {GatewayError} from "./errors";

export interface StoredAnswer {
  status: number;
  type: string | null;
  body: Buffer;
}

interface Entry {
  fingerprint: string;
  until: number;
  pending?: Promise<StoredAnswer>;
  done?: StoredAnswer;
}

export const IDEMPOTENCY_TTL_MS = 24 * 60 * 60 * 1000;
const MAX_KEYS = 10_000;
/** Answers larger than this are not kept (the retry goes through again). */
const MAX_STORED_BYTES = 1_000_000;

export const IDEMPOTENCY_KEY = /^[A-Za-z0-9_.:-]{1,128}$/;

export class IdempotencyStore {
  private entries = new Map<string, Entry>();

  constructor(private now: () => number = Date.now, private ttlMs = IDEMPOTENCY_TTL_MS) {}

  /**
   * Runs `exec` once per key. `replayed` is true when the answer came from an
   * earlier (or concurrent) call with the same key.
   */
  async run(
    key: string,
    fingerprint: string,
    exec: () => Promise<StoredAnswer>,
  ): Promise<{answer: StoredAnswer; replayed: boolean}> {
    const at = this.now();
    const hit = this.entries.get(key);
    if (hit && hit.until > at) {
      if (hit.fingerprint !== fingerprint) {
        throw new GatewayError(422, "idempotency_key_reused",
          "That Idempotency-Key was already used for a different request.");
      }
      if (hit.done) return {answer: hit.done, replayed: true};
      if (hit.pending) return {answer: await hit.pending, replayed: true};
    }

    const entry: Entry = {fingerprint, until: at + this.ttlMs};
    entry.pending = exec();
    this.entries.set(key, entry);
    if (this.entries.size > MAX_KEYS) this.sweep(at);
    try {
      const answer = await entry.pending;
      entry.pending = undefined;
      if (answer.status >= 200 && answer.status < 300 && answer.body.length <= MAX_STORED_BYTES) {
        entry.done = answer;
      } else {
        this.entries.delete(key);
      }
      return {answer, replayed: false};
    } catch (e) {
      this.entries.delete(key);
      throw e;
    }
  }

  private sweep(at: number): void {
    for (const [k, e] of this.entries) if (e.until <= at) this.entries.delete(k);
    // Still too many: drop the oldest finished ones.
    for (const [k, e] of this.entries) {
      if (this.entries.size <= MAX_KEYS) break;
      if (e.done) this.entries.delete(k);
    }
  }
}

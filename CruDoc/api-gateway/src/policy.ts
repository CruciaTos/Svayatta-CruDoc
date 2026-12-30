/**
 * Every operation the gateway knows. Anything not listed here is refused:
 * the gateway is not an open proxy, and callers never pass a vendor URL.
 */

export type CallerKind = "user" | "service" | "superAdmin";

export interface RatePerMinute {
  /** Per signed-in user (or per service account). */
  user: number;
  /** Per clinic, across all its members. */
  clinic: number;
  /** Everyone together, per gateway instance. */
  global: number;
}

export interface OperationPolicy {
  vendor: string;
  op: string;
  /** Who may call it at all. */
  callers: CallerKind[];
  /**
   * The clinic permission a user needs: "member" (any active member), or a
   * permission key such as "ai" (owners and the admin role always pass).
   */
  perm: string;
  /** Largest request body (REST) or whole utterance (stream), in bytes. */
  maxBytes: number;
  timeoutMs: number;
  rate: RatePerMinute;
}

/** Audio is 16 kHz mono PCM16: 32,000 bytes a second. */
const AUDIO_SECOND = 32_000;

export const POLICIES: Record<string, OperationPolicy> = {
  "sarvam.stt": {
    vendor: "sarvam",
    op: "stt",
    callers: ["user", "service", "superAdmin"],
    perm: "member",
    // At most 30 s / 1 MB of audio per clip.
    maxBytes: Math.min(30 * AUDIO_SECOND, 1_000_000),
    timeoutMs: 20_000,
    rate: {user: 60, clinic: 400, global: 4_000},
  },
  "sarvam.stt-stream": {
    vendor: "sarvam",
    op: "stt-stream",
    callers: ["user", "superAdmin"],
    perm: "member",
    // One utterance; dictation can run long, so 60 s.
    maxBytes: 60 * AUDIO_SECOND,
    timeoutMs: 90_000,
    rate: {user: 60, clinic: 400, global: 4_000},
  },
  "sarvam.form": {
    vendor: "sarvam",
    op: "form",
    callers: ["user", "superAdmin"],
    perm: "member",
    // One sentence and the form's field list.
    maxBytes: 48 * 1024,
    timeoutMs: 8_000,
    rate: {user: 30, clinic: 200, global: 2_000},
  },
  "gemini.generate": {
    vendor: "gemini",
    op: "generate",
    callers: ["user", "service", "superAdmin"],
    perm: "member",
    // Scanned pages and audio travel inline.
    maxBytes: 20_000_000,
    timeoutMs: 120_000,
    rate: {user: 30, clinic: 200, global: 2_000},
  },
  "gemini.stream": {
    vendor: "gemini",
    op: "stream",
    callers: ["user", "service", "superAdmin"],
    perm: "member",
    maxBytes: 20_000_000,
    timeoutMs: 180_000,
    rate: {user: 30, clinic: 200, global: 2_000},
  },
};

export function policyFor(key: string): OperationPolicy {
  const p = POLICIES[key];
  if (!p) throw new Error(`No policy for ${key}`);
  return p;
}

import { createHash } from "node:crypto";
import { FieldValue, type Firestore } from "firebase-admin/firestore";
import type { CallerKind } from "./auth";
import type { Vendor } from "./config";

export interface CallAuditEntry {
  callerKind: CallerKind | "webhook" | "anonymous";
  uid: string;
  clinicId?: string;
  vendor: Vendor | "gateway";
  op: string;
  status: number;
  latencyMs: number;
  bytesIn: number;
  bytesOut: number;
}

interface UsageBucket {
  month: string;
  clinicId: string;
  vendor: string;
  calls: number;
  errors: number;
  bytesIn: number;
  bytesOut: number;
  latencyMsSum: number;
  byOp: Record<string, number>;
}

interface HealthBucket {
  day: string;
  vendor: string;
  calls: number;
  errors: number;
  latencies: number[];
}

const FLUSH_INTERVAL_MS = 10_000;
const MAX_LATENCY_SAMPLES = 2000;

export function hashUid(uid: string): string {
  if (!uid) return "anonymous";
  return createHash("sha256").update(uid).digest("hex").slice(0, 16);
}

function istDateParts(now = new Date()): { yyyymm: string; yyyymmdd: string } {
  const formatted = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Kolkata",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(now); // YYYY-MM-DD
  const yyyymmdd = formatted.replace(/-/g, "");
  return {
    yyyymm: yyyymmdd.slice(0, 6),
    yyyymmdd,
  };
}

function approxP95(samples: number[]): number {
  if (samples.length === 0) return 0;
  const sorted = [...samples].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.ceil(sorted.length * 0.95) - 1);
  return Math.round(sorted[idx]);
}

export class UsageRecorder {
  private readonly usage = new Map<string, UsageBucket>();
  private readonly health = new Map<string, HealthBucket>();
  private timer: NodeJS.Timeout | null = null;

  constructor(private readonly db: Firestore | null = null) {}

  start(): void {
    if (!this.db || this.timer) return;
    this.timer = setInterval(() => {
      void this.flush();
    }, FLUSH_INTERVAL_MS);
    this.timer.unref();
  }

  async stop(): Promise<void> {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
    await this.flush();
  }

  /** Emits the structured Cloud Logging audit line and buffers usage/health counters. */
  record(entry: CallAuditEntry): void {
    const uidHash = hashUid(entry.uid);
    const isError = entry.status >= 400;

    // Structured Cloud Logging line (never bodies, names, transcripts, or tokens).
    console.log(
      JSON.stringify({
        kind: "gateway_call",
        time: new Date().toISOString(),
        callerKind: entry.callerKind,
        uidHash,
        clinicId: entry.clinicId ?? null,
        vendor: entry.vendor,
        op: entry.op,
        status: entry.status,
        latencyMs: Math.round(entry.latencyMs),
        bytesIn: entry.bytesIn,
        bytesOut: entry.bytesOut,
      }),
    );

    if (entry.vendor === "gateway") return;

    const { yyyymm, yyyymmdd } = istDateParts();
    const clinicKey = entry.clinicId || "none";
    const usageKey = `${yyyymm}_${clinicKey}_${entry.vendor}`;
    let u = this.usage.get(usageKey);
    if (!u) {
      u = {
        month: yyyymm,
        clinicId: clinicKey,
        vendor: entry.vendor,
        calls: 0,
        errors: 0,
        bytesIn: 0,
        bytesOut: 0,
        latencyMsSum: 0,
        byOp: {},
      };
      this.usage.set(usageKey, u);
    }
    u.calls += 1;
    if (isError) u.errors += 1;
    u.bytesIn += entry.bytesIn;
    u.bytesOut += entry.bytesOut;
    u.latencyMsSum += Math.round(entry.latencyMs);
    u.byOp[entry.op] = (u.byOp[entry.op] ?? 0) + 1;

    const healthKey = `${yyyymmdd}_${entry.vendor}`;
    let h = this.health.get(healthKey);
    if (!h) {
      h = {
        day: yyyymmdd,
        vendor: entry.vendor,
        calls: 0,
        errors: 0,
        latencies: [],
      };
      this.health.set(healthKey, h);
    }
    h.calls += 1;
    if (isError) h.errors += 1;
    if (h.latencies.length < MAX_LATENCY_SAMPLES) {
      h.latencies.push(Math.round(entry.latencyMs));
    }
  }

  async flush(): Promise<void> {
    if (!this.db) {
      this.usage.clear();
      this.health.clear();
      return;
    }

    const usageSnap = Array.from(this.usage.entries());
    const healthSnap = Array.from(this.health.entries());
    this.usage.clear();
    this.health.clear();

    const ops: Array<Promise<unknown>> = [];
    for (const [docId, u] of usageSnap) {
      const byOpInc: Record<string, FieldValue> = {};
      for (const [op, count] of Object.entries(u.byOp)) {
        byOpInc[op] = FieldValue.increment(count);
      }
      ops.push(
        this.db
          .collection("gatewayUsage")
          .doc(docId)
          .set(
            {
              month: u.month,
              clinicId: u.clinicId,
              vendor: u.vendor,
              calls: FieldValue.increment(u.calls),
              errors: FieldValue.increment(u.errors),
              bytesIn: FieldValue.increment(u.bytesIn),
              bytesOut: FieldValue.increment(u.bytesOut),
              latencyMsSum: FieldValue.increment(u.latencyMsSum),
              byOp: byOpInc,
              updatedAt: FieldValue.serverTimestamp(),
            },
            { merge: true },
          )
          .catch((err) => {
            console.warn("[usage] flush gatewayUsage failed:", (err as Error).message);
          }),
      );
    }

    for (const [docId, h] of healthSnap) {
      ops.push(
        this.db
          .collection("gatewayHealth")
          .doc(docId)
          .set(
            {
              day: h.day,
              vendor: h.vendor,
              calls: FieldValue.increment(h.calls),
              errors: FieldValue.increment(h.errors),
              p95Ms: approxP95(h.latencies),
              updatedAt: FieldValue.serverTimestamp(),
            },
            { merge: true },
          )
          .catch((err) => {
            console.warn("[usage] flush gatewayHealth failed:", (err as Error).message);
          }),
      );
    }

    await Promise.all(ops);
  }
}

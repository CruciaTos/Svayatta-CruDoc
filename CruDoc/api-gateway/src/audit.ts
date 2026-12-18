/**
 * One audit record per call: who, which clinic, which vendor operation, how
 * it went, how long it took and how many bytes moved. Never the request or
 * response body: those hold patient data.
 *
 * Records go to Firestore gateway_audit (read by Super Admin) with an
 * expireAt 180 days out for the TTL policy (CERT-In retention), and to
 * Cloud Logging as one JSON line.
 */
import {AppCheckResult} from "./auth";
import {CallerKind} from "./policy";

export interface AuditRecord {
  at: Date;
  vendor: string;
  op: string;
  callerKind: CallerKind | "unknown";
  uid: string | null;
  clinicId: string | null;
  /** HTTP status sent back (101 for a stream that opened). */
  status: number;
  /** "ok" or the error code sent back. */
  outcome: string;
  latencyMs: number;
  bytesIn: number;
  bytesOut: number;
  appCheck: AppCheckResult | null;
  /** Gemini model, if any. Never prompts or transcripts. */
  model?: string;
  /**
   * True when patient identifiers were masked before the vendor saw the text;
   * "partial" when the request also carried pictures or audio, which can't be
   * masked. Never the values.
   */
  masked?: boolean | "partial";
}

export interface AuditSink {
  write(record: AuditRecord): void;
}

export const AUDIT_RETENTION_DAYS = 180;

type FirestoreLike = {
  collection(name: string): {add(data: Record<string, unknown>): Promise<unknown>};
};

export class FirestoreAuditSink implements AuditSink {
  constructor(private db: FirestoreLike, private log: (line: string) => void = console.log) {}

  write(record: AuditRecord): void {
    const expireAt = new Date(record.at.getTime() + AUDIT_RETENTION_DAYS * 86_400_000);
    const doc: Record<string, unknown> = {...record, expireAt};
    if (doc.model === undefined) delete doc.model;
    if (doc.masked === undefined) delete doc.masked;
    this.log(JSON.stringify({
      severity: record.status >= 500 ? "ERROR" : record.status >= 400 ? "WARNING" : "INFO",
      message: `gateway ${record.vendor}.${record.op} ${record.status} ${record.outcome}`,
      ...record,
      at: record.at.toISOString(),
    }));
    // Fire and forget: a slow audit write must not slow the call down.
    this.db.collection("gateway_audit").add(doc).catch((e: unknown) => {
      this.log(JSON.stringify({severity: "ERROR", message: `audit write failed: ${String(e)}`}));
    });
  }
}

/** Keeps records in memory; for tests. */
export class MemoryAuditSink implements AuditSink {
  records: AuditRecord[] = [];
  write(record: AuditRecord): void {
    this.records.push(record);
  }
}

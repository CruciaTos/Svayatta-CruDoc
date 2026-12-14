import { randomUUID } from "node:crypto";
import type { FastifyReply, FastifyRequest } from "fastify";
import type { Firestore } from "firebase-admin/firestore";
import { performance } from "node:perf_hooks";
import type { Authenticator, CallerIdentity, CallerKind } from "./auth";
import type { ConfigStore, Vendor, VendorGatewayConfig } from "./config";
import { GatewayError, isGatewayError } from "./errors";
import type { HttpClient, HttpResponseData } from "./http";
import type { IdempotencyStore } from "./idempotency";
import type { RateLimiter } from "./limits";
import type { UsageRecorder } from "./usage";

export interface GatewayDeps {
  auth: Authenticator;
  config: ConfigStore;
  limits: RateLimiter;
  usage: UsageRecorder;
  idem: IdempotencyStore;
  http: HttpClient;
  db: Firestore | null;
  verifyFirebaseToken: (token: string) => Promise<{ uid: string }>;
  mintIdToken?: (targetUrl: string) => Promise<string>;
}

export interface RouteOptions {
  vendor: Vendor;
  op: string | ((req: FastifyRequest) => string);
  allow: readonly CallerKind[];
}

export interface RouteContext {
  caller: CallerIdentity;
  cfg: VendorGatewayConfig;
  bytesIn: number;
}

export interface RouteResult {
  status?: number;
  body: unknown;
  bytesOut?: number;
  raw?: boolean;
  contentType?: string;
}

const FORBIDDEN_URL_FIELDS = new Set([
  "url",
  "host",
  "hostname",
  "baseUrl",
  "base_url",
  "targetUrl",
  "target_url",
  "endpoint",
  "origin",
]);

/** Ensures callers never pass arbitrary URLs or hosts to proxy routes. */
export function assertNoCallerUrlFields(
  obj: Record<string, unknown>,
  allowKeys: ReadonlySet<string> = new Set(),
): void {
  for (const key of Object.keys(obj)) {
    if (FORBIDDEN_URL_FIELDS.has(key) && !allowKeys.has(key)) {
      throw new GatewayError(
        "bad_request",
        `Field '${key}' is not allowed; callers cannot specify URLs or hosts.`,
        false,
      );
    }
  }
}

export function asPlainObject(raw: unknown): Record<string, unknown> {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    throw new GatewayError("bad_request", "Request body must be a JSON object.", false);
  }
  return raw as Record<string, unknown>;
}

export function estimateBytesIn(req: FastifyRequest): number {
  const cl = Number(req.headers["content-length"] || 0);
  if (Number.isFinite(cl) && cl > 0) return cl;
  if (Buffer.isBuffer(req.body)) return req.body.length;
  if (typeof req.body === "string") return Buffer.byteLength(req.body);
  if (req.body && typeof req.body === "object") {
    try {
      return Buffer.byteLength(JSON.stringify(req.body));
    } catch {
      return 0;
    }
  }
  return 0;
}

export function parseJsonBuffer(buf: Buffer): unknown {
  if (buf.length === 0) return {};
  try {
    return JSON.parse(buf.toString("utf8"));
  } catch {
    return null;
  }
}

export function vendorResponseOrThrow(vendor: string, res: HttpResponseData): unknown {
  if (res.status >= 400) {
    throw new GatewayError(
      "vendor_error",
      `Vendor ${vendor} returned HTTP ${res.status}.`,
      res.status === 429 || res.status >= 500,
    );
  }
  const parsed = parseJsonBuffer(res.body);
  if (parsed === null) {
    throw new GatewayError("vendor_error", `Vendor ${vendor} returned invalid JSON.`, true);
  }
  return parsed;
}

export function buildMultipartBody(opts: {
  fields: Record<string, string>;
  file?: { fieldName: string; filename: string; contentType: string; data: Buffer };
}): { body: Buffer; contentType: string } {
  const boundary = `----SvayattaGw${randomUUID().replace(/-/g, "")}`;
  const chunks: Buffer[] = [];

  for (const [k, v] of Object.entries(opts.fields)) {
    const safeName = k.replace(/["\r\n]/g, "");
    chunks.push(
      Buffer.from(
        `--${boundary}\r\nContent-Disposition: form-data; name="${safeName}"\r\n\r\n${v}\r\n`,
        "utf8",
      ),
    );
  }

  if (opts.file) {
    const safeField = opts.file.fieldName.replace(/["\r\n]/g, "");
    const safeFile = opts.file.filename.replace(/["\r\n]/g, "");
    const safeType = opts.file.contentType.replace(/[\r\n]/g, "");
    chunks.push(
      Buffer.from(
        `--${boundary}\r\nContent-Disposition: form-data; name="${safeField}"; filename="${safeFile}"\r\nContent-Type: ${safeType}\r\n\r\n`,
        "utf8",
      ),
    );
    chunks.push(opts.file.data);
    chunks.push(Buffer.from("\r\n", "utf8"));
  }

  chunks.push(Buffer.from(`--${boundary}--\r\n`, "utf8"));
  return {
    body: Buffer.concat(chunks),
    contentType: `multipart/form-data; boundary=${boundary}`,
  };
}

/**
 * Wraps a gateway route with auth, kill switch, body-size cap, rate limit,
 * usage/health aggregation, and structured audit logging.
 */
export async function runRoute(
  deps: GatewayDeps,
  req: FastifyRequest,
  reply: FastifyReply,
  opts: RouteOptions,
  handler: (ctx: RouteContext) => Promise<RouteResult>,
): Promise<void> {
  const started = performance.now();
  let caller: CallerIdentity = { kind: "user", uid: "" };
  const resolvedOp = typeof opts.op === "function" ? opts.op(req) : opts.op;
  let status = 500;
  const bytesIn = estimateBytesIn(req);
  let bytesOut = 0;

  try {
    await deps.config.refreshIfStale();
    caller = await deps.auth.authenticate(req, opts.allow);
    const cfg = deps.config.assertEnabled(opts.vendor, resolvedOp);

    if (bytesIn > cfg.maxBodyBytes) {
      throw new GatewayError("too_large", "Request body exceeds limit.", false);
    }

    deps.limits.consume(
      opts.vendor,
      cfg.rateLimits,
      caller.kind,
      caller.uid,
      caller.clinicId,
    );

    const res = await handler({ caller, cfg, bytesIn });
    status = res.status ?? 200;

    if (res.raw) {
      const buf = Buffer.isBuffer(res.body) ? res.body : Buffer.from(String(res.body ?? ""));
      bytesOut = res.bytesOut ?? buf.length;
      if (res.contentType) {
        void reply.header("Content-Type", res.contentType);
      }
      void reply.code(status).send(buf);
      return;
    }

    const serialized = JSON.stringify(res.body);
    bytesOut = res.bytesOut ?? Buffer.byteLength(serialized);
    void reply
      .code(status)
      .header("Content-Type", "application/json; charset=utf-8")
      .send(serialized);
  } catch (err) {
    if (isGatewayError(err)) {
      status = err.statusCode;
      const bodyStr = JSON.stringify(err.toJSON());
      bytesOut = Buffer.byteLength(bodyStr);
      void reply
        .code(status)
        .header("Content-Type", "application/json; charset=utf-8")
        .send(bodyStr);
      return;
    }
    status = 502;
    const gwErr = new GatewayError("vendor_error", "Gateway upstream error.", true);
    const bodyStr = JSON.stringify(gwErr.toJSON());
    bytesOut = Buffer.byteLength(bodyStr);
    void reply
      .code(status)
      .header("Content-Type", "application/json; charset=utf-8")
      .send(bodyStr);
  } finally {
    deps.usage.record({
      callerKind: caller.uid ? caller.kind : "anonymous",
      uid: caller.uid,
      clinicId: caller.clinicId,
      vendor: opts.vendor,
      op: resolvedOp,
      status,
      latencyMs: performance.now() - started,
      bytesIn,
      bytesOut,
    });
  }
}

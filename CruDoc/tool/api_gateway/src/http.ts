import { Pool, type Dispatcher } from "undici";
import { GatewayError } from "./errors";

export interface HttpResponseData {
  status: number;
  headers: Record<string, string>;
  body: Buffer;
}

export interface HttpStreamResponse {
  status: number;
  headers: Record<string, string>;
  body: NodeJS.ReadableStream | AsyncIterable<Uint8Array>;
}

export interface HttpClient {
  request(opts: {
    origin: string;
    path: string;
    method: "GET" | "POST" | "PUT" | "DELETE" | "PATCH";
    headers?: Record<string, string>;
    body?: string | Buffer;
    timeoutMs: number;
    idempotent?: boolean;
  }): Promise<HttpResponseData>;

  stream(opts: {
    origin: string;
    path: string;
    method: "POST" | "GET";
    headers?: Record<string, string>;
    body?: string | Buffer;
    timeoutMs: number;
  }): Promise<HttpStreamResponse>;

  close(): Promise<void>;
}

function normalizeHeaders(
  raw: Record<string, string | string[] | undefined>,
): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(raw)) {
    if (typeof v === "string") out[k.toLowerCase()] = v;
    else if (Array.isArray(v) && v.length > 0) out[k.toLowerCase()] = v.join(", ");
  }
  return out;
}

function isTimeoutError(err: unknown): boolean {
  if (!err || typeof err !== "object") return false;
  const e = err as { name?: string; code?: string };
  return (
    e.name === "TimeoutError" ||
    e.name === "AbortError" ||
    e.name === "HeadersTimeoutError" ||
    e.name === "BodyTimeoutError" ||
    e.code === "UND_ERR_HEADERS_TIMEOUT" ||
    e.code === "UND_ERR_BODY_TIMEOUT" ||
    e.code === "ETIMEDOUT"
  );
}

/**
 * Undici keep-alive Pool client with jittered retries (up to 2) for idempotent ops.
 */
export class PooledHttpClient implements HttpClient {
  private readonly pools = new Map<string, Pool>();

  private getPool(origin: string): Pool {
    let pool = this.pools.get(origin);
    if (!pool) {
      pool = new Pool(origin, {
        connections: 32,
        keepAliveTimeout: 30_000,
        keepAliveMaxTimeout: 60_000,
      });
      this.pools.set(origin, pool);
    }
    return pool;
  }

  async request(opts: {
    origin: string;
    path: string;
    method: "GET" | "POST" | "PUT" | "DELETE" | "PATCH";
    headers?: Record<string, string>;
    body?: string | Buffer;
    timeoutMs: number;
    idempotent?: boolean;
  }): Promise<HttpResponseData> {
    const maxAttempts = opts.idempotent ? 3 : 1;
    let lastErr: unknown = null;

    for (let attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        const pool = this.getPool(opts.origin);
        const res = await pool.request({
          path: opts.path,
          method: opts.method,
          headers: opts.headers,
          body: opts.body,
          headersTimeout: opts.timeoutMs,
          bodyTimeout: opts.timeoutMs,
        });
        const buf = Buffer.from(await res.body.arrayBuffer());
        const headers = normalizeHeaders(res.headers as Record<string, string | string[] | undefined>);
        if (opts.idempotent && (res.statusCode === 429 || res.statusCode >= 500) && attempt < maxAttempts) {
          await jitterSleep(attempt);
          continue;
        }
        return {
          status: res.statusCode,
          headers,
          body: buf,
        };
      } catch (err) {
        lastErr = err;
        if (opts.idempotent && attempt < maxAttempts) {
          await jitterSleep(attempt);
          continue;
        }
      }
    }

    if (isTimeoutError(lastErr)) {
      throw new GatewayError("timeout", "Upstream vendor timed out.", true);
    }
    throw new GatewayError(
      "vendor_error",
      `Upstream vendor request failed: ${(lastErr as Error)?.message || "network error"}`,
      true,
    );
  }

  async stream(opts: {
    origin: string;
    path: string;
    method: "POST" | "GET";
    headers?: Record<string, string>;
    body?: string | Buffer;
    timeoutMs: number;
  }): Promise<HttpStreamResponse> {
    try {
      const pool = this.getPool(opts.origin);
      const res: Dispatcher.ResponseData = await pool.request({
        path: opts.path,
        method: opts.method,
        headers: opts.headers,
        body: opts.body,
        headersTimeout: opts.timeoutMs,
        bodyTimeout: opts.timeoutMs,
      });
      return {
        status: res.statusCode,
        headers: normalizeHeaders(res.headers as Record<string, string | string[] | undefined>),
        body: res.body as AsyncIterable<Uint8Array>,
      };
    } catch (err) {
      if (isTimeoutError(err)) {
        throw new GatewayError("timeout", "Upstream stream timed out.", true);
      }
      throw new GatewayError(
        "vendor_error",
        `Upstream stream failed: ${(err as Error)?.message || "network error"}`,
        true,
      );
    }
  }

  async close(): Promise<void> {
    await Promise.all(Array.from(this.pools.values()).map((p) => p.close()));
    this.pools.clear();
  }
}

function jitterSleep(attempt: number): Promise<void> {
  const ms = Math.pow(2, attempt - 1) * 150 + Math.floor(Math.random() * 150);
  return new Promise((resolve) => setTimeout(resolve, ms));
}

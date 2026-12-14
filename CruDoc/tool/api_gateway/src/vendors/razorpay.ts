import { createHash } from "node:crypto";
import type { FastifyInstance } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  parseJsonBuffer,
  runRoute,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";

const RAZORPAY_ORIGIN = "https://api.razorpay.com";

// Strict allowlist of Razorpay paths under /v1/ (payments, orders, refunds, qr_codes, payment_links).
const RAZORPAY_REQUEST_ALLOWLIST: Record<"GET" | "POST", readonly RegExp[]> = {
  GET: [
    /^\/v1\/payments(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/payments\/[A-Za-z0-9_-]{1,128}(?:\/refunds(?:\/[A-Za-z0-9_-]{1,128})?)?(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/orders(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/orders\/[A-Za-z0-9_-]{1,128}(?:\/payments)?(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/refunds(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/refunds\/[A-Za-z0-9_-]{1,128}$/,
    /^\/v1\/payments\/qr_codes(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/payments\/qr_codes\/[A-Za-z0-9_-]{1,128}(?:\/payments)?(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/payment_links(?:\?[A-Za-z0-9_=&%+-]*)?$/,
    /^\/v1\/payment_links\/[A-Za-z0-9_-]{1,128}$/,
  ],
  POST: [
    /^\/v1\/payments\/[A-Za-z0-9_-]{1,128}\/(?:capture|refund)$/,
    /^\/v1\/orders$/,
    /^\/v1\/refunds$/,
    /^\/v1\/payments\/qr_codes$/,
    /^\/v1\/payments\/qr_codes\/[A-Za-z0-9_-]{1,128}\/close$/,
    /^\/v1\/payment_links\/?$/,
    /^\/v1\/payment_links\/[A-Za-z0-9_-]{1,128}\/cancel$/,
  ],
};

const OP_SPEC: Record<string, { method: "GET" | "POST"; pathRe: RegExp }> = {
  listPayments: { method: "GET", pathRe: /^\/v1\/payments(?:\?[A-Za-z0-9_=&%+-]*)?$/ },
  createQrCode: { method: "POST", pathRe: /^\/v1\/payments\/qr_codes$/ },
  createPaymentLink: { method: "POST", pathRe: /^\/v1\/payment_links\/?$/ },
  fetchQrPayments: {
    method: "GET",
    pathRe: /^\/v1\/payments\/qr_codes\/[A-Za-z0-9_-]{1,128}\/payments(?:\?[A-Za-z0-9_=&%+-]*)?$/,
  },
  fetchPaymentLink: { method: "GET", pathRe: /^\/v1\/payment_links\/[A-Za-z0-9_-]{1,128}$/ },
  fetchPayment: { method: "GET", pathRe: /^\/v1\/payments\/[A-Za-z0-9_-]{1,128}$/ },
  closeQrCode: { method: "POST", pathRe: /^\/v1\/payments\/qr_codes\/[A-Za-z0-9_-]{1,128}\/close$/ },
  cancelPaymentLink: { method: "POST", pathRe: /^\/v1\/payment_links\/[A-Za-z0-9_-]{1,128}\/cancel$/ },
};

function isSafePath(path: string): boolean {
  return (
    path.startsWith("/v1/") &&
    !path.startsWith("//") &&
    !path.includes("..") &&
    !path.includes("@") &&
    !/[\s\r\n]/.test(path)
  );
}

function validateRazorpayRequest(
  operation: string,
  opBody: Record<string, unknown>,
): { method: "GET" | "POST"; path: string; payload?: unknown; keyId: string; keySecret: string } {
  const keyId = typeof opBody.keyId === "string" ? opBody.keyId.trim() : "";
  const keySecret = typeof opBody.keySecret === "string" ? opBody.keySecret.trim() : "";
  if (!keyId || !keySecret) {
    throw new GatewayError("bad_request", "Razorpay keyId and keySecret are required.", false);
  }

  const methodRaw = typeof opBody.method === "string" ? opBody.method.trim().toUpperCase() : "";
  if (methodRaw !== "GET" && methodRaw !== "POST") {
    throw new GatewayError("bad_request", "method must be GET or POST.", false);
  }
  const method = methodRaw as "GET" | "POST";

  const path = typeof opBody.path === "string" ? opBody.path.trim() : "";
  if (!isSafePath(path)) {
    throw new GatewayError("bad_request", "Invalid Razorpay path.", false);
  }

  if (operation === "request") {
    const allowed = RAZORPAY_REQUEST_ALLOWLIST[method].some((re) => re.test(path));
    if (!allowed) {
      throw new GatewayError("bad_request", "Razorpay path is not in allowlist.", false);
    }
  } else {
    const spec = OP_SPEC[operation];
    if (!spec) {
      throw new GatewayError("bad_request", "Unknown Razorpay operation.", false);
    }
    if (method !== spec.method || !spec.pathRe.test(path)) {
      throw new GatewayError("bad_request", `Invalid method or path for ${operation}.`, false);
    }
  }

  let payload: unknown;
  if (opBody.payload !== undefined) {
    if (!opBody.payload || typeof opBody.payload !== "object" || Array.isArray(opBody.payload)) {
      throw new GatewayError("bad_request", "payload must be a JSON object.", false);
    }
    assertNoCallerUrlFields(opBody.payload as Record<string, unknown>);
    payload = opBody.payload;
  }

  return { method, path, payload, keyId, keySecret };
}

export function registerRazorpayRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/razorpay/call (backend; uses per-clinic keyId/keySecret from caller)
  app.post("/v1/razorpay/call", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      {
        vendor: "razorpay",
        op: (r) => {
          const b = r.body as Record<string, unknown> | undefined;
          return typeof b?.operation === "string" && b.operation.trim() ? b.operation.trim() : "call";
        },
        allow: ["backend"],
      },
      async ({ cfg }) => {
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const operation = typeof body.operation === "string" ? body.operation.trim() : "";
        const opBody =
          body.body && typeof body.body === "object" && !Array.isArray(body.body)
            ? (body.body as Record<string, unknown>)
            : {};
        assertNoCallerUrlFields(opBody);

        const spec = validateRazorpayRequest(operation, opBody);
        const keyTag = createHash("sha256").update(spec.keyId).digest("hex").slice(0, 12);

        const idempotencyKey =
          typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim() : "";
        if (idempotencyKey) {
          const cached = await deps.idem.get(`razorpay:${operation}:${keyTag}:${idempotencyKey}`);
          if (cached) {
            return { status: cached.status, body: cached.body };
          }
        }

        const basic = Buffer.from(`${spec.keyId}:${spec.keySecret}`).toString("base64");

        const res = await deps.http.request({
          origin: RAZORPAY_ORIGIN,
          path: spec.path,
          method: spec.method,
          headers: {
            Authorization: `Basic ${basic}`,
            ...(spec.payload !== undefined ? { "Content-Type": "application/json" } : {}),
          },
          body: spec.payload !== undefined ? JSON.stringify(spec.payload) : undefined,
          timeoutMs: cfg.timeoutMs,
          idempotent: spec.method === "GET",
        });

        const parsedBody = parseJsonBuffer(res.body) ?? {};
        const resultBody = {
          ok: res.status >= 200 && res.status < 300,
          status: res.status,
          body: parsedBody,
        };

        if (idempotencyKey && resultBody.ok) {
          await deps.idem.put(`razorpay:${operation}:${keyTag}:${idempotencyKey}`, {
            status: 200,
            body: resultBody,
          });
        }
        return { body: resultBody };
      },
    );
  });
}

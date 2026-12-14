import type { FastifyInstance } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";
import { getSecret, requireSecret } from "../secrets";

const SAFE_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

function youpiOrigin(): string {
  const raw = (process.env.YOUPI_BASE_URL || "").trim().replace(/\/+$/, "");
  if (!raw) {
    throw new GatewayError("disabled", "YOUPI_BASE_URL is not configured.", false);
  }
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new GatewayError("disabled", "YOUPI_BASE_URL is invalid.", false);
  }
  if (url.protocol !== "https:" && url.hostname !== "localhost" && url.hostname !== "127.0.0.1") {
    throw new GatewayError("disabled", "YOUPI_BASE_URL must use HTTPS.", false);
  }
  return url.origin;
}

export function registerYoupiRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/youpi/call (backend: createPayment, cancelCheckout, getPayment)
  app.post("/v1/youpi/call", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      {
        vendor: "youpi",
        op: (r) => {
          const b = r.body as Record<string, unknown> | undefined;
          return typeof b?.operation === "string" && b.operation.trim() ? b.operation.trim() : "call";
        },
        allow: ["backend"],
      },
      async ({ cfg }) => {
        const apiKey = requireSecret("YOUPI_API_KEY");
        const origin = youpiOrigin();
        const fallbackMerchantId = getSecret("YOUPI_MERCHANT_ID");

        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const operation = typeof body.operation === "string" ? body.operation.trim() : "";
        const opBody =
          body.body && typeof body.body === "object" && !Array.isArray(body.body)
            ? (body.body as Record<string, unknown>)
            : {};
        assertNoCallerUrlFields(opBody);

        const merchantId =
          typeof opBody.merchantId === "string" && opBody.merchantId.trim()
            ? opBody.merchantId.trim()
            : fallbackMerchantId;

        let method: "GET" | "POST";
        let path: string;
        let payload: Record<string, unknown> | undefined;

        switch (operation) {
          case "createPayment": {
            method = "POST";
            path = "/api/v1/payments";
            const inner = asPlainObject(opBody.payload);
            assertNoCallerUrlFields(inner);
            payload = inner;
            break;
          }
          case "getPayment": {
            const paymentId = typeof opBody.paymentId === "string" ? opBody.paymentId.trim() : "";
            if (!SAFE_ID_RE.test(paymentId)) {
              throw new GatewayError("bad_request", "Invalid paymentId.", false);
            }
            method = "GET";
            path = `/api/v1/payments/${encodeURIComponent(paymentId)}`;
            break;
          }
          case "cancelCheckout": {
            const paymentId = typeof opBody.paymentId === "string" ? opBody.paymentId.trim() : "";
            if (!SAFE_ID_RE.test(paymentId)) {
              throw new GatewayError("bad_request", "Invalid paymentId.", false);
            }
            method = "POST";
            path = `/api/v1/checkout/${encodeURIComponent(paymentId)}/cancel`;
            break;
          }
          default:
            throw new GatewayError("bad_request", "Unknown YouPI operation.", false);
        }

        const headers: Record<string, string> = {
          "Content-Type": "application/json",
          "X-Api-Key": apiKey,
        };
        if (merchantId) headers["X-Merchant-Id"] = merchantId;

        if (operation === "createPayment") {
          const idemKey =
            typeof opBody.idempotencyKey === "string" && opBody.idempotencyKey.trim()
              ? opBody.idempotencyKey.trim()
              : typeof payload?.orderId === "string" && payload.orderId.trim()
                ? payload.orderId.trim()
                : "";
          if (idemKey) {
            headers["Idempotency-Key"] = idemKey;
          }
        }

        const res = await deps.http.request({
          origin,
          path,
          method,
          headers,
          body: payload !== undefined ? JSON.stringify(payload) : undefined,
          timeoutMs: cfg.timeoutMs,
          idempotent: method === "GET",
        });

        return { body: vendorResponseOrThrow("youpi", res) };
      },
    );
  });
}

import {HttpsError} from "firebase-functions/v2/https";
import {callGateway, GatewayError, gatewayEnabled} from "../gateway";

/** The few Razorpay REST calls, made with the clinic's own API keys. */

const BASE_URL = "https://api.razorpay.com";
const TIMEOUT_MS = 15000;

export interface Credentials {
  keyId: string;
  keySecret: string;
}

export interface RazorpayResponse {
  ok: boolean;
  status: number;
  body: Record<string, any>;
}

function operationFor(method: "GET" | "POST", path: string): string {
  if (method === "GET" && path.startsWith("/v1/payments?")) return "listPayments";
  if (method === "POST" && path === "/v1/payments/qr_codes") return "createQrCode";
  if (method === "POST" && (path === "/v1/payment_links/" || path === "/v1/payment_links")) {
    return "createPaymentLink";
  }
  if (method === "GET" && /^\/v1\/payments\/qr_codes\/[^/]+\/payments$/.test(path)) {
    return "fetchQrPayments";
  }
  if (method === "GET" && /^\/v1\/payment_links\/[^/]+$/.test(path)) {
    return "fetchPaymentLink";
  }
  if (method === "GET" && /^\/v1\/payments\/[^/]+$/.test(path)) {
    return "fetchPayment";
  }
  if (method === "POST" && /^\/v1\/payments\/qr_codes\/[^/]+\/close$/.test(path)) {
    return "closeQrCode";
  }
  if (method === "POST" && /^\/v1\/payment_links\/[^/]+\/cancel$/.test(path)) {
    return "cancelPaymentLink";
  }
  return "request";
}

function idempotencyKeyFor(payload?: Record<string, unknown>): string | undefined {
  if (!payload) return undefined;
  if (typeof payload.reference_id === "string" && payload.reference_id) {
    return payload.reference_id;
  }
  const notes = payload.notes;
  if (notes && typeof notes === "object" && typeof (notes as {requestId?: unknown}).requestId === "string") {
    return (notes as {requestId: string}).requestId;
  }
  return undefined;
}

export async function razorpay(
  creds: Credentials,
  method: "GET" | "POST",
  path: string,
  payload?: Record<string, unknown>,
): Promise<RazorpayResponse> {
  if (gatewayEnabled()) {
    const operation = operationFor(method, path);
    const idempotencyKey = method === "POST" ? idempotencyKeyFor(payload) : undefined;
    try {
      const res = await callGateway<Record<string, any>>("/v1/razorpay/call", {
        operation,
        body: {
          method,
          path,
          ...(payload ? {payload} : {}),
          keyId: creds.keyId,
          keySecret: creds.keySecret,
        },
        ...(idempotencyKey ? {idempotencyKey} : {}),
      }, {signal: AbortSignal.timeout(TIMEOUT_MS)});
      if (typeof res.ok === "boolean" && typeof res.status === "number") {
        return {
          ok: res.ok,
          status: res.status,
          body: (res.body ?? {}) as Record<string, any>,
        };
      }
      return {ok: true, status: 200, body: res ?? {}};
    } catch (err) {
      if (err instanceof GatewayError && err.error !== "timeout") {
        return {
          ok: false,
          status: err.status,
          body: {error: {code: err.error, description: err.message}},
        };
      }
      throw new HttpsError("unavailable", "Couldn't reach Razorpay. Try again.");
    }
  }

  const basic = Buffer.from(`${creds.keyId}:${creds.keySecret}`)
    .toString("base64");
  let res;
  try {
    res = await fetch(`${BASE_URL}${path}`, {
      method,
      headers: {
        "Authorization": `Basic ${basic}`,
        ...(payload ? {"Content-Type": "application/json"} : {}),
      },
      body: payload ? JSON.stringify(payload) : undefined,
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch (_) {
    throw new HttpsError("unavailable", "Couldn't reach Razorpay. Try again.");
  }
  const body = await res.json().catch(() => ({}));
  return {
    ok: res.ok,
    status: res.status,
    body: (body ?? {}) as Record<string, any>,
  };
}

/** What to tell the clinic when Razorpay says no. */
export function razorpayError(res: RazorpayResponse): HttpsError {
  console.error(`[Razorpay] ${res.status} ${res.body.error?.code ?? ""}`);
  if (res.status === 401) {
    return new HttpsError(
      "failed-precondition",
      "Razorpay rejected the saved keys. Connect Razorpay again.",
    );
  }
  if (res.status >= 500 || res.status === 429) {
    return new HttpsError("unavailable", "Razorpay is busy. Try again.");
  }
  const reason = String(res.body.error?.description ?? "").slice(0, 200);
  return new HttpsError(
    "failed-precondition",
    reason ? `Razorpay: ${reason}` : "Razorpay refused the request.",
  );
}

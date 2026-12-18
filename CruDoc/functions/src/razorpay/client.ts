import {HttpsError} from "firebase-functions/v2/https";
import {idempotencyHeader, vendorFetch} from "../gateway";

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

export async function razorpay(
  creds: Credentials,
  method: "GET" | "POST",
  path: string,
  payload?: Record<string, unknown>,
  idempotencyKey?: string,
): Promise<RazorpayResponse> {
  const basic = Buffer.from(`${creds.keyId}:${creds.keySecret}`)
    .toString("base64");
  let res;
  try {
    res = await vendorFetch(`${BASE_URL}${path}`, {
      method,
      headers: {
        "Authorization": `Basic ${basic}`,
        ...(payload ? {"Content-Type": "application/json"} : {}),
        ...idempotencyHeader(idempotencyKey),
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

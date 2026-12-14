import {GoogleAuth, IdTokenClient, OAuth2Client} from "google-auth-library";

const DEFAULT_AUDIENCE = "https://api.svayatta.in";

/** Error returned by the Svayatta API gateway (`{error, message, retryable}`). */
export class GatewayError extends Error {
  readonly error: string;
  readonly retryable: boolean;
  readonly status: number;

  constructor(error: string, message: string, retryable: boolean, status: number) {
    super(message);
    this.name = "GatewayError";
    this.error = error;
    this.retryable = retryable;
    this.status = status;
  }
}

export interface CallGatewayOptions {
  stream?: boolean;
  multipart?: FormData;
  method?: "GET" | "POST";
  headers?: Record<string, string>;
  signal?: AbortSignal;
}

let authInstance: GoogleAuth | null = null;
const idTokenClients = new Map<string, Promise<IdTokenClient>>();
let verifierClient: OAuth2Client | null = null;

function gatewayBaseUrl(): string {
  return (process.env.API_GATEWAY_URL || "").trim().replace(/\/+$/, "");
}

function gatewayAudience(): string {
  return (process.env.API_GATEWAY_AUDIENCE || "").trim() || DEFAULT_AUDIENCE;
}

function getIdTokenClient(audience: string): Promise<IdTokenClient> {
  let pending = idTokenClients.get(audience);
  if (!pending) {
    authInstance ??= new GoogleAuth();
    pending = authInstance.getIdTokenClient(audience).catch((err) => {
      idTokenClients.delete(audience);
      throw err;
    });
    idTokenClients.set(audience, pending);
  }
  return pending;
}

/** True when `API_GATEWAY_URL` is configured; false keeps direct vendor calls. */
export function gatewayEnabled(): boolean {
  return Boolean(gatewayBaseUrl());
}

/**
 * Calls the Svayatta API gateway with a Google service-account ID token for
 * `API_GATEWAY_AUDIENCE` (default `https://api.svayatta.in`).
 */
export async function callGateway<T = unknown>(
  route: string,
  body: unknown,
  opts?: CallGatewayOptions,
): Promise<T> {
  const baseUrl = gatewayBaseUrl();
  if (!baseUrl) {
    throw new Error("API_GATEWAY_URL is not configured.");
  }

  const normalizedRoute = route.startsWith("/") ? route : `/${route}`;
  const url = `${baseUrl}${normalizedRoute}`;
  const audience = gatewayAudience();

  const client = await getIdTokenClient(audience);
  const authHeaders = new Headers(await client.getRequestHeaders(url));

  const headers = new Headers(opts?.headers);
  const authValue = authHeaders.get("authorization");
  if (authValue) {
    headers.set("authorization", authValue);
  }

  const method = opts?.method ?? "POST";
  let requestBody: BodyInit | undefined;
  if (opts?.multipart) {
    // Let fetch set the multipart/form-data Content-Type with boundary.
    headers.delete("content-type");
    requestBody = opts.multipart;
  } else if (method !== "GET") {
    if (!headers.has("content-type")) {
      headers.set("content-type", "application/json");
    }
    requestBody = JSON.stringify(body ?? {});
  }

  const response = await fetch(url, {
    method,
    headers,
    body: requestBody,
    signal: opts?.signal,
  });

  if (!response.ok) {
    const rawText = await response.text().catch(() => "");
    let parsed: Record<string, unknown> = {};
    if (rawText) {
      try {
        const json = JSON.parse(rawText);
        if (json && typeof json === "object") {
          parsed = json as Record<string, unknown>;
        }
      } catch {
        // Non-JSON error body; fall back to HTTP status.
      }
    }
    const error = typeof parsed.error === "string" && parsed.error ?
      parsed.error :
      `http_${response.status}`;
    const message = typeof parsed.message === "string" && parsed.message ?
      parsed.message :
      (rawText.slice(0, 300) || `Gateway request failed with HTTP ${response.status}`);
    const retryable = typeof parsed.retryable === "boolean" ?
      parsed.retryable :
      (response.status === 429 || response.status >= 500);
    throw new GatewayError(error, message, retryable, response.status);
  }

  if (opts?.stream) {
    return response as unknown as T;
  }

  const contentType = (response.headers.get("content-type") || "").toLowerCase();
  if (contentType.includes("application/json") || contentType.includes("+json")) {
    return (await response.json()) as T;
  }
  if (contentType.startsWith("text/")) {
    return (await response.text()) as unknown as T;
  }

  const buf = Buffer.from(await response.arrayBuffer());
  if (buf.length === 0) {
    return {} as T;
  }
  try {
    return JSON.parse(buf.toString("utf8")) as T;
  } catch {
    return buf as unknown as T;
  }
}

function headerValue(
  headers: Record<string, string | string[] | undefined>,
  name: string,
): string {
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() === name) {
      return Array.isArray(v) ? String(v[0] ?? "") : String(v ?? "");
    }
  }
  return "";
}

/**
 * Audiences a gateway forward to this request may be minted for: this
 * function's own URL (with and without the path), plus any listed in
 * `GATEWAY_FORWARD_AUDIENCES`.
 */
function forwardAudiences(req: {
  headers?: Record<string, string | string[] | undefined>;
  originalUrl?: string;
}): string[] {
  const out = new Set<string>();
  for (const a of (process.env.GATEWAY_FORWARD_AUDIENCES || "").split(",")) {
    const t = a.trim().replace(/\/+$/, "");
    if (t) out.add(t);
  }
  const host = headerValue(req.headers ?? {}, "host").trim();
  if (host && /^[a-z0-9.-]+(:\d+)?$/i.test(host)) {
    out.add(`https://${host}`);
    const path = (req.originalUrl || "").split("?")[0].replace(/\/+$/, "");
    if (path) out.add(`https://${host}${path}`);
  }
  return [...out];
}

/**
 * True when the inbound webhook request carries a valid Google ID token,
 * addressed to this function, whose verified email is listed in
 * `GATEWAY_SERVICE_ACCOUNT`.
 */
export async function isFromGateway(req: {
  headers?: Record<string, string | string[] | undefined>;
  originalUrl?: string;
}): Promise<boolean> {
  const allowedRaw = (process.env.GATEWAY_SERVICE_ACCOUNT || "").trim();
  if (!allowedRaw) return false;
  const allowed = new Set(
    allowedRaw.split(",").map((s) => s.trim().toLowerCase()).filter(Boolean),
  );
  if (allowed.size === 0) return false;

  const headers = req.headers ?? {};
  let authHeader = "";
  for (const [k, v] of Object.entries(headers)) {
    if (k.toLowerCase() === "authorization") {
      authHeader = Array.isArray(v) ? String(v[0] ?? "") : String(v ?? "");
      break;
    }
  }
  const match = authHeader.match(/^Bearer\s+(\S+)$/i);
  if (!match) return false;

  // The gateway mints the token for the target function's URL. Only accept a
  // token addressed to this function, so a token meant for another service
  // can't be replayed here.
  const audiences = forwardAudiences(req);
  if (audiences.length === 0) return false;

  try {
    verifierClient ??= new OAuth2Client();
    const ticket = await verifierClient.verifyIdToken({
      idToken: match[1],
      audience: audiences,
    });
    const payload = ticket.getPayload();
    if (!payload || payload.email_verified !== true || !payload.email) {
      return false;
    }
    return allowed.has(payload.email.toLowerCase());
  } catch {
    return false;
  }
}

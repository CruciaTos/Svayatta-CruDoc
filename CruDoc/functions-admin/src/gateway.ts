/**
 * Outside vendors through the Svayatta API gateway (CruDoc/api-gateway).
 *
 * `vendorFetch` is a drop-in for `fetch` in code that calls a vendor. While
 * GATEWAY_URL is unset it IS `fetch`: nothing changes. Once it's set, each
 * vendor URL is sent to the gateway's matching connector instead, signed with
 * this function's service-account ID token; the gateway adds the vendor key
 * and returns the vendor's own response, so callers parse it as before. Our
 * own keys are stripped from the request on the way: the gateway holds them.
 *
 *   GATEWAY_URL        e.g. https://api.svayatta.in (or the run.app URL)
 *   GATEWAY_AUDIENCE   the audience the gateway expects; defaults to GATEWAY_URL
 */

export function gatewayUrl(): string {
  return (process.env.GATEWAY_URL || "").trim().replace(/\/+$/, "");
}

/** Whether vendor calls go through the gateway (and our vendor keys may be absent). */
export function gatewayEnabled(): boolean {
  return gatewayUrl() !== "";
}

// ── Our identity, for the gateway ────────────────────────────────────────

let cachedToken: {token: string; until: number} | null = null;

/**
 * A Google-signed ID token for this function's service account, from the
 * metadata server, with the gateway as its audience. Cached ~50 minutes.
 * GATEWAY_ID_TOKEN overrides it (emulator, tests).
 */
export async function gatewayIdToken(fetchImpl: typeof fetch = fetch): Promise<string> {
  const fixed = (process.env.GATEWAY_ID_TOKEN || "").trim();
  if (fixed) return fixed;
  if (cachedToken && cachedToken.until > Date.now()) return cachedToken.token;
  const audience = (process.env.GATEWAY_AUDIENCE || "").trim() || gatewayUrl();
  const res = await fetchImpl(
    "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/identity" +
      `?audience=${encodeURIComponent(audience)}&format=full`,
    {headers: {"Metadata-Flavor": "Google"}},
  );
  if (!res.ok) throw new Error(`metadata identity token: HTTP ${res.status}`);
  const token = (await res.text()).trim();
  cachedToken = {token, until: Date.now() + 50 * 60_000};
  return token;
}

/** For tests. */
export function resetGatewayToken(): void {
  cachedToken = null;
}

// ── Which connector a vendor URL belongs to ──────────────────────────────

export interface Route {
  /** A relay connector, or "gemini" for the Gemini-compatible route. */
  connector: string;
  params: Record<string, string | boolean>;
  /** Gemini only: the gateway path to post to instead of /v1/relay. */
  geminiPath?: string;
  /** The Authorization header is the user's own vendor token: pass it as X-Vendor-Authorization. */
  vendorAuth?: boolean;
}

function abdmBases(): {gateway: string[]; abha: string[]} {
  return {
    gateway: ["https://apis.abdm.gov.in/api/hiecm", "https://dev.abdm.gov.in/api/hiecm"],
    abha: ["https://abha.abdm.gov.in/api/abha/v3", "https://abhasbx.abdm.gov.in/abha/api/v3"],
  };
}

let voiceBase = "";

/**
 * The voice service address (Super Admin functions), for routing. Set by the
 * caller because it may come from a deploy parameter rather than the environment.
 */
export function setVoiceServiceUrl(url: string): void {
  voiceBase = url.trim().replace(/\/+$/, "");
}

function voiceServiceUrl(): string {
  return voiceBase || (process.env.VOICE_SERVICE_URL || "").trim().replace(/\/+$/, "");
}

const RAZORPAY_MONEY_PATH = /^\/v1\/(payments\/[A-Za-z0-9_-]{1,128}\/(capture|refund)|refunds)$/;
const DIGILOCKER_PATH = /^\/public\/oauth2\/1\/(token|revoke|user)$/;

/** The voice service's admin calls, as the gateway's voicebot.admin actions. */
function voiceRoute(pathname: string, q: Record<string, string>, method: string): Route | null {
  const route = (action: string, extra: Record<string, string | boolean> = {}): Route =>
    ({connector: "voicebot.admin", params: {action, ...extra}});
  const pick = (...keys: string[]) =>
    Object.fromEntries(keys.filter((k) => q[k] !== undefined).map((k) => [k, q[k]]));
  let m: RegExpExecArray | null;
  if (method === "GET") {
    if (pathname === "/api/admin/status") return route("status", q.deep === "true" ? {deep: true} : {});
    if (pathname === "/api/admin/config") return route("config");
    if (pathname === "/api/admin/calls") {
      return route("listCalls", pick("clinic_external_id", "twilio_number", "days", "limit"));
    }
    if (pathname === "/api/admin/appointments") {
      return route("listAppointments", pick("clinic_external_id", "days", "limit"));
    }
    if (pathname === "/api/admin/receptionist-lines") return route("listLines", pick("clinic_external_id"));
  }
  if ((m = /^\/api\/admin\/receptionist-lines\/([^/]+)$/.exec(pathname))) {
    if (method === "PUT") return route("upsertLine", {twilioNumber: decodeURIComponent(m[1])});
    if (method === "DELETE") return route("deactivateLine", {twilioNumber: decodeURIComponent(m[1])});
  }
  if (method === "PUT" && (m = /^\/api\/admin\/clinics\/([^/]+)\/entitlement$/.exec(pathname))) {
    return route("setEntitlement", {clinicId: decodeURIComponent(m[1])});
  }
  return null;
}

/** The gateway connector for a vendor URL, or null if it isn't one we route. */
export function routeFor(rawUrl: string, hadAuthorization: boolean, method = "GET"): Route | null {
  let u: URL;
  try {
    u = new URL(rawUrl);
  } catch {
    return null;
  }
  const full = `${u.origin}${u.pathname}`;
  const q = Object.fromEntries(u.searchParams.entries());
  let m: RegExpExecArray | null;

  // WhatsApp Cloud API
  if (u.host === "graph.facebook.com") {
    if ((m = /^\/v[\d.]+\/(\d{5,25})\/messages$/.exec(u.pathname))) {
      return {connector: "whatsapp.messages", params: {phoneNumberId: m[1]}};
    }
    if (/^\/v[\d.]+\/oauth\/access_token$/.test(u.pathname)) {
      return {connector: "whatsapp.oauth-token", params: {}};
    }
    if ((m = /^\/v[\d.]+(\/\d{5,25}(?:\/subscribed_apps)?)$/.exec(u.pathname))) {
      return {connector: "whatsapp.graph", params: {path: m[1], ...(q.fields ? {fields: q.fields} : {})},
        vendorAuth: true};
    }
  }

  // Google sign-in and Gmail (the reminder function's web client)
  if (full === "https://oauth2.googleapis.com/token") return {connector: "google.oauth-token", params: {client: "server"}};
  if (full === "https://oauth2.googleapis.com/revoke") return {connector: "google.oauth-revoke", params: {}};
  if (full === "https://gmail.googleapis.com/gmail/v1/users/me/messages/send") {
    return {connector: "gmail.send", params: {}, vendorAuth: true};
  }

  // Gemini: Google's own REST shape, unchanged, on the gateway's native route.
  if (u.host === "generativelanguage.googleapis.com" &&
    (m = /^\/(v1beta|v1)\/models\/([A-Za-z0-9._-]+:(?:generateContent|streamGenerateContent))$/.exec(u.pathname))) {
    const alt = q.alt === "sse" ? "?alt=sse" : "";
    return {connector: "gemini", params: {}, geminiPath: `/v1/gemini/native/${m[1]}/models/${m[2]}${alt}`};
  }

  // Sarvam
  if (u.host === "api.sarvam.ai") {
    if ((m = /^\/doc-ai\/v1(\/job\/.+)$/.exec(u.pathname))) return {connector: "sarvam.docai", params: {path: m[1]}};
    if (u.pathname === "/translate") return {connector: "sarvam.translate", params: {}};
  }
  if (u.host === "apps.sarvam.ai" &&
    (m = /^\/api\/app-authoring\/v1\/orgs\/([^/]+)\/workspaces\/([^/]+)\/deployments(\/.*)?$/.exec(u.pathname))) {
    return {connector: "sarvam.deployments", params: {
      orgId: m[1], workspaceId: m[2], ...(m[3] ? {suffix: m[3]} : {}),
      ...(q.limit ? {limit: q.limit} : {}), ...(q.offset ? {offset: q.offset} : {}),
    }};
  }

  // ABDM
  const abdm = abdmBases();
  for (const base of abdm.gateway) {
    if (full.startsWith(`${base}/`)) return {connector: "abdm.gateway", params: {path: full.slice(base.length)}};
  }
  for (const base of abdm.abha) {
    if (full.startsWith(`${base}/`)) {
      return {connector: "abdm.abha", params: {path: full.slice(base.length), auth: hadAuthorization, ...q}};
    }
  }

  // Razorpay: the clinic's own keys (Basic) travel as X-Vendor-Authorization.
  if (u.host === "api.razorpay.com") {
    if (method === "GET") {
      const {count, skip, from, to} = q;
      return {connector: "razorpay.read", vendorAuth: true, params: {
        path: u.pathname,
        ...(count ? {count} : {}), ...(skip ? {skip} : {}), ...(from ? {from} : {}), ...(to ? {to} : {}),
      }};
    }
    if (method === "POST") {
      return {
        connector: RAZORPAY_MONEY_PATH.test(u.pathname) ? "razorpay.payment-action" : "razorpay.write",
        vendorAuth: true, params: {path: u.pathname},
      };
    }
    return null;
  }

  // DigiLocker (Meri Pehchaan): token and revoke use our client; user takes the patient's token.
  if (u.host === "digilocker.meripehchaan.gov.in" && (m = DIGILOCKER_PATH.exec(u.pathname))) {
    if (m[1] === "token" && method === "POST") return {connector: "digilocker.token", params: {}};
    if (m[1] === "revoke" && method === "POST") return {connector: "digilocker.revoke", params: {}};
    if (m[1] === "user" && method === "GET") return {connector: "digilocker.user", params: {}, vendorAuth: true};
    return null;
  }

  // The voice receptionist service (Super Admin).
  const voice = voiceServiceUrl();
  if (voice && full.startsWith(`${voice}/api/admin/`)) return voiceRoute(u.pathname, q, method);

  // YouPI (our payment gateway)
  const youpi = (process.env.YOUPI_BASE_URL || "").trim().replace(/\/+$/, "");
  if (youpi && full.startsWith(`${youpi}/`)) {
    return {connector: "youpi.api", params: {path: full.slice(youpi.length)}};
  }
  return null;
}

/** Headers that carry our own vendor keys: never sent to the gateway. */
const OUR_KEYS = new Set(["api-subscription-key", "x-api-key", "x-goog-api-key", "x-cm-id"]);

function headerRecord(init?: RequestInit): Record<string, string> {
  const out: Record<string, string> = {};
  new Headers(init?.headers ?? {}).forEach((v, k) => {
    out[k.toLowerCase()] = v;
  });
  return out;
}

/** Removes our client secret from a JSON or form body (the gateway adds its own). */
function withoutClientSecret(body: RequestInit["body"], contentType: string): RequestInit["body"] {
  if (typeof body !== "string") return body;
  try {
    if (contentType.includes("application/x-www-form-urlencoded")) {
      const form = new URLSearchParams(body);
      form.delete("client_secret");
      form.delete("client_id");
      return form.toString();
    }
    if (contentType.includes("application/json")) {
      const json = JSON.parse(body);
      if (json && typeof json === "object") {
        delete json.client_secret;
        return JSON.stringify(json);
      }
    }
  } catch {
    // not ours to change
  }
  return body;
}

/**
 * An Idempotency-Key header for a send, so a retry through the gateway is made
 * once. Empty while the gateway is off (direct calls stay exactly as they were)
 * or when there is no key. Characters the gateway doesn't accept become "_".
 */
export function idempotencyHeader(key?: string): Record<string, string> {
  if (!key || !gatewayEnabled()) return {};
  const safe = key.replace(/[^A-Za-z0-9_.:-]/g, "_").slice(0, 128);
  return safe ? {"Idempotency-Key": safe} : {};
}

/**
 * `fetch` for vendor calls: direct while GATEWAY_URL is unset, through the
 * gateway once it is.
 */
export async function vendorFetch(
  input: RequestInfo | URL,
  init?: RequestInit,
  fetchImpl: typeof fetch = fetch,
): Promise<Response> {
  const base = gatewayUrl();
  const url = input instanceof Request ? input.url : String(input);
  if (!base) return fetchImpl(input, init);

  const headers = headerRecord(init);
  const method = (init?.method ?? "GET").toUpperCase();
  const route = routeFor(url, Boolean(headers.authorization), method);
  if (!route) {
    console.warn(`[gateway] no connector for ${new URL(url).host}; calling it directly`);
    return fetchImpl(input, init);
  }

  const out: Record<string, string> = {};
  const auth = headers.authorization;
  for (const [k, v] of Object.entries(headers)) {
    if (k === "authorization" || OUR_KEYS.has(k)) continue;
    out[k] = v;
  }
  if (route.vendorAuth && auth) out["x-vendor-authorization"] = auth;
  out.authorization = `Bearer ${await gatewayIdToken(fetchImpl)}`;

  let body = init?.body;
  if (["whatsapp.oauth-token", "google.oauth-token", "digilocker.token"].includes(route.connector)) {
    body = withoutClientSecret(body, headers["content-type"] ?? "");
  }

  if (route.geminiPath) {
    return fetchImpl(`${base}${route.geminiPath}`, {...init, method: "POST", headers: out, body});
  }
  out["x-relay-method"] = method;
  out["x-relay-params"] = JSON.stringify(route.params);
  return fetchImpl(`${base}/v1/relay/${route.connector}`, {
    ...init,
    method: "POST",
    headers: out,
    body: method === "GET" ? undefined : body,
  });
}

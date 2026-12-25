/**
 * Relay connectors: the vendor calls our backends and apps make that aren't
 * speech or Gemini. Each connector is one fixed vendor address, built from
 * checked parameters (never a URL from the caller), plus the credential the
 * gateway adds. The vendor's answer comes back unchanged, so callers keep
 * their own response handling.
 *
 *   POST /v1/relay/{connector}
 *   X-Relay-Method   GET | POST | PATCH | PUT | DELETE (default POST)
 *   X-Relay-Params   JSON object of the connector's parameters
 *   X-Vendor-Authorization  the user's own token, where a connector uses one
 *                    (Gmail send, Google userinfo); never one of our keys
 *   body             sent to the vendor as is
 */
import {CallerKind, OperationPolicy} from "./policy";
import {GatewayError, badRequest, notConfigured} from "./errors";

export interface RelayInput {
  method: string;
  params: Record<string, unknown>;
  body: Buffer;
  contentType: string;
}

export interface Built {
  url: string;
  headers?: Record<string, string>;
  /** Replaces the caller's body (e.g. to add a client secret). */
  body?: Buffer;
}

export interface Connector {
  name: string;
  policy: OperationPolicy;
  methods: string[];
  /** Caller headers passed on to the vendor (lower case). */
  forwardHeaders?: string[];
  /** Pass X-Vendor-Authorization on as Authorization (the user's own token). */
  vendorAuth?: "required" | "optional";
  /** The scheme X-Vendor-Authorization must use ("Basic" for a clinic's Razorpay keys). */
  vendorAuthScheme?: "Basic" | "Bearer";
  /**
   * An Idempotency-Key header makes a retry safe: the same key and request
   * again gets the first answer back instead of a second send (relay.ts).
   */
  idempotent?: boolean;
  build(input: RelayInput, env: VendorEnv): Promise<Built> | Built;
}

export interface TenantCreds {
  token: string;
  phoneNumberId: string;
}

/** Everything the connectors need: our keys and a few lookups. */
export interface VendorEnv {
  sarvamKey: string;
  /**
   * Sarvam Voice Agents workspace key (sk_samvaad_...), for deployments. Not
   * the platform key above: the agents API answers 401 to that one.
   */
  sarvamAgentsKey: string;
  whatsapp: {
    token: string;
    phoneNumberId: string;
    graphVersion: string;
    appSecret: string;
    /** A connected clinic's own number and token (whatsapp_tenants + Secret Manager). */
    tenant(doctorId: string): Promise<TenantCreds>;
    /** The same, found by the clinic's phone number id. */
    tenantByPhone(phoneNumberId: string): Promise<TenantCreds>;
  };
  google: {
    gmailClientId: string;
    gmailClientSecret: string;
    desktopClientId: string;
    desktopClientSecret: string;
    mapsKey: string;
  };
  abdm: {
    gatewayBaseUrl: string;
    abhaBaseUrl: string;
    cmId: string;
    /** A session token from ABDM, cached until shortly before it expires. */
    sessionToken(): Promise<string>;
  };
  youpi: {baseUrl: string; merchantId: string};
  /** Our DigiLocker (Meri Pehchaan) requester credentials. */
  digilocker: {clientId: string; clientSecret: string};
  /** The voice receptionist (Curo) server's admin API. */
  voicebot: {baseUrl: string; adminKey: string};
  github: {repos: string[]; token: string};
}

// ── Parameter checks ─────────────────────────────────────────────────────

const ID = /^[A-Za-z0-9_-]{1,200}$/;

function str(params: Record<string, unknown>, key: string, pattern: RegExp, required = true): string {
  const v = params[key];
  if (v === undefined || v === null || v === "") {
    if (required) throw badRequest(`${key} is required.`);
    return "";
  }
  const s = String(v);
  if (!pattern.test(s)) throw badRequest(`${key} is not valid.`);
  return s;
}

/** A vendor sub-path: segments of safe characters, no "..", no query. */
function path(params: Record<string, unknown>, key: string, pattern: RegExp): string {
  const p = str(params, key, pattern);
  if (p.includes("..") || p.includes("//")) throw badRequest(`${key} is not valid.`);
  return p;
}

function query(params: Record<string, unknown>, allowed: Record<string, RegExp>): string {
  const q = new URLSearchParams();
  for (const [k, pattern] of Object.entries(allowed)) {
    const v = params[k];
    if (v === undefined || v === null || v === "") continue;
    const s = String(v);
    if (!pattern.test(s)) throw badRequest(`${k} is not valid.`);
    q.set(k, s);
  }
  const text = q.toString();
  return text ? `?${text}` : "";
}

function need(value: string, what: string): string {
  if (!value) throw notConfigured(what);
  return value;
}

/** Adds fields to a JSON or form body, overwriting anything the caller sent for them. */
function withFields(input: RelayInput, fields: Record<string, string>): Buffer {
  if (input.contentType.includes("application/x-www-form-urlencoded")) {
    const form = new URLSearchParams(input.body.toString("utf8"));
    for (const [k, v] of Object.entries(fields)) form.set(k, v);
    return Buffer.from(form.toString());
  }
  let json: Record<string, unknown> = {};
  if (input.body.length) {
    try {
      json = JSON.parse(input.body.toString("utf8"));
    } catch {
      throw badRequest("The body isn't JSON.");
    }
  }
  return Buffer.from(JSON.stringify({...json, ...fields}));
}

// ── Policies ─────────────────────────────────────────────────────────────

const DIGILOCKER_LIMITS: Partial<OperationPolicy> = {
  maxBytes: 4_000, timeoutMs: 15_000, rate: {user: 120, clinic: 20, global: 300},
};

const SERVICE: CallerKind[] = ["service"];
const APP: CallerKind[] = ["user", "service", "superAdmin"];

function policy(
  vendor: string,
  op: string,
  callers: CallerKind[],
  opts: Partial<OperationPolicy> = {},
): OperationPolicy {
  return {
    vendor,
    op,
    callers,
    perm: "member",
    maxBytes: 5_000_000,
    timeoutMs: 30_000,
    rate: {user: 120, clinic: 1_000, global: 10_000},
    ...opts,
  };
}

// ── Razorpay, DigiLocker and voice-service checks ─────────────────────────

const RZP_ID = "[A-Za-z0-9_-]{1,128}";
const rx = (s: string) => new RegExp(`^${s}$`);

const RAZORPAY_READ = [
  "/v1/payments", `/v1/payments/${RZP_ID}`, `/v1/payments/${RZP_ID}/refunds`, `/v1/payments/${RZP_ID}/refunds/${RZP_ID}`,
  "/v1/orders", `/v1/orders/${RZP_ID}`, `/v1/orders/${RZP_ID}/payments`,
  "/v1/refunds", `/v1/refunds/${RZP_ID}`,
  "/v1/payments/qr_codes", `/v1/payments/qr_codes/${RZP_ID}`, `/v1/payments/qr_codes/${RZP_ID}/payments`,
  "/v1/payment_links", `/v1/payment_links/${RZP_ID}`,
].map(rx);

const RAZORPAY_WRITE = [
  "/v1/payments/qr_codes", `/v1/payments/qr_codes/${RZP_ID}/close`,
  "/v1/payment_links/?", `/v1/payment_links/${RZP_ID}/cancel`,
  "/v1/orders",
].map(rx);

const RAZORPAY_MONEY = [`/v1/payments/${RZP_ID}/(capture|refund)`, "/v1/refunds"].map(rx);

function rzpPath(params: Record<string, unknown>, allowed: RegExp[]): string {
  const p = path(params, "path", /^\/v1\/[A-Za-z0-9/_-]{1,300}$/);
  if (!allowed.some((re) => re.test(p))) throw badRequest("path is not allowed.");
  return p;
}

/** Fields that would point a vendor at an address of the caller's choosing. */
const NO_EXEMPT: ReadonlySet<string> = new Set();
const URL_FIELD = /(^|_)(url|uri|callback|webhook|redirect)/i;

/**
 * The one address field a receptionist line legitimately carries: the
 * clinic's booking system, set from Super Admin (service callers only).
 */
const VOICE_URL_FIELDS: ReadonlySet<string> = new Set(["appointment_provider_config.base_url"]);

function noUrlFields(value: unknown, depth = 0, allow: ReadonlySet<string> = NO_EXEMPT, parent = ""): void {
  if (depth > 6 || !value || typeof value !== "object") return;
  for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
    if (URL_FIELD.test(k) && !allow.has(`${parent}.${k}`)) throw badRequest(`Field "${k}" is not allowed: callers can't name addresses.`);
    if (k !== "notes") noUrlFields(v, depth + 1, allow, k);
  }
}

/** A JSON object body with no address fields (an empty body is fine). */
function jsonObject(body: Buffer, allow: ReadonlySet<string> = NO_EXEMPT): Buffer | undefined {
  if (!body.length) return undefined;
  let json: unknown;
  try {
    json = JSON.parse(body.toString("utf8"));
  } catch {
    throw badRequest("The body isn't JSON.");
  }
  if (!json || typeof json !== "object" || Array.isArray(json)) throw badRequest("The body must be a JSON object.");
  noUrlFields(json, 0, allow);
  return body;
}

function formField(form: URLSearchParams, key: string, pattern: RegExp): string {
  const v = form.get(key) ?? "";
  if (!v) throw badRequest(`${key} is required.`);
  if (!pattern.test(v)) throw badRequest(`${key} is not valid.`);
  return v;
}

const DIGILOCKER_BASE = "https://digilocker.meripehchaan.gov.in/public/oauth2/1";

const SAFE_ID = /^[A-Za-z0-9_+-]{1,128}$/;
const VOICEBOT_ACTIONS: Record<string, {method: string; path: (p: Record<string, unknown>) => string}> = {
  status: {method: "GET", path: (p) => `/api/admin/status${p.deep === true || p.deep === "true" ? "?deep=true" : ""}`},
  config: {method: "GET", path: () => "/api/admin/config"},
  listCalls: {method: "GET", path: (p) => `/api/admin/calls${query(p, {
    clinic_external_id: SAFE_ID, twilio_number: SAFE_ID, days: /^\d{1,3}$/, limit: /^\d{1,3}$/,
  })}`},
  listAppointments: {method: "GET", path: (p) => `/api/admin/appointments${query(p, {
    clinic_external_id: SAFE_ID, days: /^\d{1,3}$/, limit: /^\d{1,3}$/,
  })}`},
  listLines: {method: "GET", path: (p) => `/api/admin/receptionist-lines${query(p, {clinic_external_id: SAFE_ID})}`},
  upsertLine: {method: "PUT", path: (p) => `/api/admin/receptionist-lines/${encodeURIComponent(str(p, "twilioNumber", SAFE_ID))}`},
  deactivateLine: {method: "DELETE", path: (p) => `/api/admin/receptionist-lines/${encodeURIComponent(str(p, "twilioNumber", SAFE_ID))}`},
  setEntitlement: {method: "PUT", path: (p) => `/api/admin/clinics/${encodeURIComponent(str(p, "clinicId", SAFE_ID))}/entitlement`},
};

// ── The connectors ───────────────────────────────────────────────────────

export const CONNECTORS: Connector[] = [
  // Sarvam document AI (scan extract) and translate, from functions.
  {
    name: "sarvam.docai",
    policy: policy("sarvam", "docai", SERVICE, {maxBytes: 25_000_000, timeoutMs: 60_000}),
    methods: ["GET", "POST"],
    build: (i, env) => ({
      url: `https://api.sarvam.ai/doc-ai/v1${path(i.params, "path",
        /^\/job\/(extract|[A-Za-z0-9_-]{1,128}(\/(status|results))?)$/)}`,
      headers: {"api-subscription-key": need(env.sarvamKey, "Sarvam")},
    }),
  },
  {
    name: "sarvam.translate",
    policy: policy("sarvam", "translate", SERVICE),
    methods: ["POST"],
    build: (_i, env) => ({
      url: "https://api.sarvam.ai/translate",
      headers: {"api-subscription-key": need(env.sarvamKey, "Sarvam")},
    }),
  },
  // Sarvam voice-agent deployments (Super Admin AI Phone Lines).
  {
    name: "sarvam.deployments",
    policy: policy("sarvam", "deployments", SERVICE),
    methods: ["GET", "POST", "PATCH", "PUT", "DELETE"],
    build: (i, env) => {
      const org = str(i.params, "orgId", ID);
      const ws = str(i.params, "workspaceId", ID);
      const sub = str(i.params, "suffix", /^(\/[A-Za-z0-9_-]{1,128}(\/status)?)?$/, false);
      return {
        url: `https://apps.sarvam.ai/api/app-authoring/v1/orgs/${org}/workspaces/${ws}/deployments${sub}` +
          query(i.params, {limit: /^\d{1,4}$/, offset: /^\d{1,6}$/}),
        headers: {"X-API-Key": need(env.sarvamAgentsKey, "Sarvam Voice Agents")},
      };
    },
  },

  // WhatsApp Cloud API: only our backends send.
  {
    name: "whatsapp.messages",
    policy: policy("whatsapp", "messages", SERVICE, {rate: {user: 600, clinic: 600, global: 10_000}}),
    methods: ["POST"],
    idempotent: true,
    // The number sending: a clinic's own (by "tenant", or by its
    // "phoneNumberId"), else the shared CruDoc number.
    build: async (i, env) => {
      const tenant = str(i.params, "tenant", ID, false);
      const phone = str(i.params, "phoneNumberId", /^\d{5,25}$/, false);
      const shared = () => ({
        token: need(env.whatsapp.token, "WhatsApp"),
        phoneNumberId: need(env.whatsapp.phoneNumberId, "WhatsApp"),
      });
      const creds = tenant ? await env.whatsapp.tenant(tenant) :
        phone && phone !== env.whatsapp.phoneNumberId ? await env.whatsapp.tenantByPhone(phone) :
          shared();
      return {
        url: `https://graph.facebook.com/${env.whatsapp.graphVersion}/${encodeURIComponent(creds.phoneNumberId)}/messages`,
        headers: {Authorization: `Bearer ${creds.token}`},
      };
    },
  },
  {
    // Embedded Signup: a clinic's code for its own token. The app secret is ours.
    name: "whatsapp.oauth-token",
    policy: policy("whatsapp", "oauth-token", SERVICE),
    methods: ["POST"],
    build: (i, env) => ({
      url: `https://graph.facebook.com/${env.whatsapp.graphVersion}/oauth/access_token`,
      headers: {"content-type": "application/json"},
      body: withFields({...i, contentType: "application/json"},
        {client_secret: need(env.whatsapp.appSecret, "WhatsApp app secret")}),
    }),
  },
  {
    // Reading a just-connected number and subscribing its account, with the
    // clinic's own new token (X-Vendor-Authorization).
    name: "whatsapp.graph",
    policy: policy("whatsapp", "graph", SERVICE),
    methods: ["GET", "POST"],
    vendorAuth: "required",
    build: (i, env) => ({
      url: `https://graph.facebook.com/${env.whatsapp.graphVersion}` +
        path(i.params, "path", /^\/\d{5,25}(\/subscribed_apps)?$/) +
        query(i.params, {fields: /^[a-z_,]{1,300}$/}),
    }),
  },

  // Google sign-in and Gmail.
  {
    // Code or refresh token → access token. The client secret is ours:
    // "server" for the reminder function's web client, "desktop" for the
    // Windows app's client.
    name: "google.oauth-token",
    policy: policy("google", "oauth-token", APP),
    methods: ["POST"],
    build: (i, env) => {
      const client = str(i.params, "client", /^(server|desktop)$/);
      const id = client === "server" ? env.google.gmailClientId : env.google.desktopClientId;
      const secret = client === "server" ? env.google.gmailClientSecret : env.google.desktopClientSecret;
      return {
        url: "https://oauth2.googleapis.com/token",
        headers: {"content-type": "application/x-www-form-urlencoded"},
        body: withFields({...i, contentType: "application/x-www-form-urlencoded"}, {
          client_id: need(id, `Google ${client} OAuth client`),
          client_secret: need(secret, `Google ${client} OAuth client`),
        }),
      };
    },
  },
  {
    name: "google.oauth-revoke",
    policy: policy("google", "oauth-revoke", APP),
    methods: ["POST"],
    build: () => ({url: "https://oauth2.googleapis.com/revoke"}),
  },
  {
    name: "google.userinfo",
    policy: policy("google", "userinfo", APP),
    methods: ["GET"],
    vendorAuth: "required",
    build: () => ({url: "https://www.googleapis.com/oauth2/v2/userinfo"}),
  },
  {
    name: "gmail.send",
    policy: policy("gmail", "send", APP, {maxBytes: 25_000_000, rate: {user: 120, clinic: 1_000, global: 10_000}}),
    methods: ["POST"],
    vendorAuth: "required",
    idempotent: true,
    build: () => ({url: "https://gmail.googleapis.com/gmail/v1/users/me/messages/send"}),
  },

  // Google Places and Geocoding (clinic address lookup).
  {
    name: "places.autocomplete",
    policy: policy("places", "autocomplete", APP, {rate: {user: 120, clinic: 1_000, global: 10_000}}),
    methods: ["POST"],
    forwardHeaders: ["x-goog-fieldmask"],
    build: (_i, env) => ({
      url: "https://places.googleapis.com/v1/places:autocomplete",
      headers: {"X-Goog-Api-Key": need(env.google.mapsKey, "Google Maps")},
    }),
  },
  {
    name: "places.details",
    policy: policy("places", "details", APP),
    methods: ["GET"],
    forwardHeaders: ["x-goog-fieldmask"],
    build: (i, env) => ({
      url: `https://places.googleapis.com/v1/places/${str(i.params, "placeId", /^[A-Za-z0-9_-]{5,400}$/)}`,
      headers: {"X-Goog-Api-Key": need(env.google.mapsKey, "Google Maps")},
    }),
  },
  {
    name: "places.geocode",
    policy: policy("places", "geocode", APP),
    methods: ["GET"],
    build: (i, env) => {
      const q = query(i.params, {
        latlng: /^-?\d{1,3}(\.\d+)?,-?\d{1,3}(\.\d+)?$/,
        address: /^[^\n\r]{1,300}$/,
        place_id: /^[A-Za-z0-9_-]{5,400}$/,
        language: /^[a-z]{2}(-[A-Z]{2})?$/,
        region: /^[a-z]{2}$/,
      });
      if (!q) throw badRequest("latlng, address or place_id is required.");
      const key = encodeURIComponent(need(env.google.mapsKey, "Google Maps"));
      return {url: `https://maps.googleapis.com/maps/api/geocode/json${q}&key=${key}`};
    },
  },

  // Google Routes: the drive to a home visit.
  {
    name: "routes.compute",
    policy: policy("places", "routes", APP, {maxBytes: 20_000, rate: {user: 60, clinic: 300, global: 3_000}}),
    methods: ["POST"],
    forwardHeaders: ["x-goog-fieldmask"],
    build: (_i, env) => ({
      url: "https://routes.googleapis.com/directions/v2:computeRoutes",
      headers: {"X-Goog-Api-Key": need(env.google.mapsKey, "Google Maps")},
    }),
  },

  // ABDM (ABHA, health information exchange). The gateway logs in to ABDM.
  {
    name: "abdm.gateway",
    policy: policy("abdm", "gateway", SERVICE),
    methods: ["GET", "POST", "PATCH"],
    forwardHeaders: ["request-id", "timestamp", "x-hip-id", "x-hiu-id"],
    build: async (i, env) => ({
      url: `${env.abdm.gatewayBaseUrl}${path(i.params, "path", /^\/[A-Za-z0-9/_.-]{1,200}$/)}`,
      headers: {
        "X-CM-ID": env.abdm.cmId,
        "Authorization": `Bearer ${await env.abdm.sessionToken()}`,
      },
    }),
  },
  {
    name: "abdm.abha",
    policy: policy("abdm", "abha", SERVICE),
    methods: ["GET", "POST"],
    forwardHeaders: ["request-id", "timestamp", "x-token", "x-hip-id", "benefit-name", "accept"],
    build: async (i, env) => {
      const url = `${env.abdm.abhaBaseUrl}${path(i.params, "path", /^\/[A-Za-z0-9/_.-]{1,200}$/)}` +
        query(i.params, {
          abhaNumber: /^[0-9-]{1,40}$/, loginHint: /^[a-z-]{1,40}$/, txnId: ID,
        });
      // A few ABHA calls (the public certificate) take no session.
      const auth = i.params.auth !== false;
      return {
        url,
        headers: auth ? {Authorization: `Bearer ${await env.abdm.sessionToken()}`} : ({} as Record<string, string>),
      };
    },
  },

  // YouPI (CruDoc's own UPI payment gateway).
  {
    name: "youpi.api",
    policy: policy("youpi", "api", SERVICE),
    methods: ["GET", "POST"],
    forwardHeaders: ["idempotency-key"],
    build: (i, env) => ({
      url: need(env.youpi.baseUrl, "YouPI") + path(i.params, "path",
        /^\/api\/v1\/(payments(\/[A-Za-z0-9_-]{1,128})?|checkout\/[A-Za-z0-9_-]{1,128}\/cancel)$/),
      headers: env.youpi.merchantId ? {"X-Merchant-Id": env.youpi.merchantId} : ({} as Record<string, string>),
    }),
  },

  // Razorpay: each clinic collects into its own account, so the clinic's own
  // keys (Basic keyId:keySecret) come in X-Vendor-Authorization and are never
  // stored here. Reads, payment requests and money movements are separate
  // operations, each with its own limits and kill switch.
  {
    name: "razorpay.read",
    policy: policy("razorpay", "read", SERVICE, {
      maxBytes: 1_000, timeoutMs: 15_000, rate: {user: 600, clinic: 120, global: 2_000},
    }),
    methods: ["GET"],
    vendorAuth: "required",
    vendorAuthScheme: "Basic",
    build: (i) => ({
      url: `https://api.razorpay.com${rzpPath(i.params, RAZORPAY_READ)}` +
        query(i.params, {count: /^\d{1,3}$/, skip: /^\d{1,6}$/, from: /^\d{1,12}$/, to: /^\d{1,12}$/}),
    }),
  },
  {
    // UPI QR codes, payment links and orders; closing or cancelling one.
    name: "razorpay.write",
    policy: policy("razorpay", "write", SERVICE, {
      maxBytes: 16_000, timeoutMs: 20_000, rate: {user: 300, clinic: 60, global: 1_000},
    }),
    methods: ["POST"],
    vendorAuth: "required",
    vendorAuthScheme: "Basic",
    idempotent: true,
    build: (i) => ({
      url: `https://api.razorpay.com${rzpPath(i.params, RAZORPAY_WRITE)}`,
      headers: {"content-type": "application/json"},
      body: jsonObject(i.body),
    }),
  },
  {
    // Capture and refund: the calls that move money, kept apart and tighter.
    name: "razorpay.payment-action",
    policy: policy("razorpay", "payment-action", SERVICE, {
      maxBytes: 8_000, timeoutMs: 20_000, rate: {user: 60, clinic: 20, global: 200},
    }),
    methods: ["POST"],
    vendorAuth: "required",
    vendorAuthScheme: "Basic",
    idempotent: true,
    build: (i) => ({
      url: `https://api.razorpay.com${rzpPath(i.params, RAZORPAY_MONEY)}`,
      headers: {"content-type": "application/json"},
      body: jsonObject(i.body),
    }),
  },

  // DigiLocker (Meri Pehchaan): "fill the patient from DigiLocker". The
  // client id and secret are ours; the patient's own codes and tokens pass
  // through and are never logged (the audit record has no bodies).
  {
    name: "digilocker.token",
    policy: policy("digilocker", "token", SERVICE, DIGILOCKER_LIMITS),
    methods: ["POST"],
    build: (i, env) => {
      const form = new URLSearchParams(i.body.toString("utf8"));
      const code = formField(form, "code", /^[A-Za-z0-9._~-]{1,512}$/);
      const verifier = formField(form, "code_verifier", /^[A-Za-z0-9._~-]{43,128}$/);
      const redirect = formField(form, "redirect_uri", /^(https:\/\/|http:\/\/(localhost|127\.0\.0\.1)[:/])[^\s]{1,300}$/);
      return {
        url: `${DIGILOCKER_BASE}/token`,
        headers: {"content-type": "application/x-www-form-urlencoded"},
        // Rebuilt from the checked fields: nothing else the caller sent goes on.
        body: Buffer.from(new URLSearchParams({
          code,
          grant_type: "authorization_code",
          client_id: need(env.digilocker.clientId, "DigiLocker"),
          client_secret: need(env.digilocker.clientSecret, "DigiLocker"),
          redirect_uri: redirect,
          code_verifier: verifier,
        }).toString()),
      };
    },
  },
  {
    name: "digilocker.revoke",
    policy: policy("digilocker", "revoke", SERVICE, DIGILOCKER_LIMITS),
    methods: ["POST"],
    build: (i, env) => {
      const form = new URLSearchParams(i.body.toString("utf8"));
      const token = formField(form, "token", /^[A-Za-z0-9._~+/=-]{1,4096}$/);
      const hint = form.get("token_type_hint") || "access_token";
      if (hint !== "access_token" && hint !== "refresh_token") throw badRequest("token_type_hint is not valid.");
      const basic = Buffer.from(
        `${need(env.digilocker.clientId, "DigiLocker")}:${need(env.digilocker.clientSecret, "DigiLocker")}`,
      ).toString("base64");
      return {
        url: `${DIGILOCKER_BASE}/revoke`,
        headers: {"content-type": "application/x-www-form-urlencoded", "Authorization": `Basic ${basic}`},
        body: Buffer.from(new URLSearchParams({token, token_type_hint: hint}).toString()),
      };
    },
  },
  {
    // The patient's own access token, from the code exchange, in X-Vendor-Authorization.
    name: "digilocker.user",
    policy: policy("digilocker", "user", SERVICE, {...DIGILOCKER_LIMITS, maxBytes: 1_000}),
    methods: ["GET"],
    vendorAuth: "required",
    vendorAuthScheme: "Bearer",
    build: () => ({url: `${DIGILOCKER_BASE}/user`}),
  },

  // The voice receptionist's admin API (the Curo server): lines, calls, entitlements.
  {
    name: "voicebot.admin",
    policy: policy("voicebot", "admin", SERVICE, {
      maxBytes: 32_000, timeoutMs: 30_000, rate: {user: 120, clinic: 60, global: 300},
    }),
    methods: ["GET", "PUT", "DELETE"],
    build: (i, env) => {
      const action = str(i.params, "action", /^[A-Za-z]{1,30}$/);
      const spec = VOICEBOT_ACTIONS[action];
      if (!spec) throw badRequest("Unknown voicebot action.");
      if (spec.method !== i.method) throw badRequest(`${action} takes ${spec.method}.`);
      const base = need(env.voicebot.baseUrl, "The voice service");
      if (!/^(https:\/\/|http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$)/.test(base)) {
        throw notConfigured("The voice service address (it must be https)");
      }
      return {
        url: `${base}${spec.path(i.params)}`,
        headers: {
          "x-api-key": need(env.voicebot.adminKey, "The voice service"),
          "content-type": "application/json",
        },
        // Only the PUTs carry a body; whatever came with a GET or DELETE is dropped.
        body: (spec.method === "PUT" ? jsonObject(i.body, VOICE_URL_FIELDS) : undefined) ?? Buffer.alloc(0),
      };
    },
  },

  // GitHub: the app's update check.
  {
    name: "github.latest-release",
    policy: policy("github", "latest-release", APP, {rate: {user: 30, clinic: 300, global: 5_000}}),
    methods: ["GET"],
    build: (i, env) => {
      const repo = str(i.params, "repo", /^[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}$/);
      if (!env.github.repos.includes(repo)) throw badRequest("That repository isn't allowed.");
      return {
        url: `https://api.github.com/repos/${repo}/releases/latest`,
        headers: {
          "Accept": "application/vnd.github+json",
          "User-Agent": "svayatta-api-gateway",
          ...(env.github.token ? {Authorization: `Bearer ${env.github.token}`} : {}),
        },
      };
    },
  },
  {
    // The release's small manifest asset (not installers: those stay direct).
    name: "github.release-asset",
    policy: policy("github", "release-asset", APP, {maxBytes: 0, rate: {user: 30, clinic: 300, global: 5_000}}),
    methods: ["GET"],
    build: (i, env) => {
      const url = str(i.params, "url", /^https:\/\/github\.com\/[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}\/releases\/download\/[A-Za-z0-9_.+-]{1,100}\/[A-Za-z0-9_.+-]{1,200}\.json$/);
      const repo = url.split("/").slice(3, 5).join("/");
      if (!env.github.repos.includes(repo)) throw badRequest("That repository isn't allowed.");
      return {url, headers: {"User-Agent": "svayatta-api-gateway"}};
    },
  },
];

export const CONNECTOR_BY_NAME = new Map(CONNECTORS.map((c) => [c.name, c]));

/** The largest answer relayed back; release assets are small manifests. */
export const MAX_RESPONSE_BYTES = 30_000_000;

/**
 * ABDM session tokens (client credentials). Cached until a minute before
 * they expire; one login at a time.
 */
export class AbdmSession {
  private cached: {token: string; until: number} | null = null;
  private pending: Promise<string> | null = null;

  constructor(
    private fetchImpl: typeof fetch,
    private cfg: {gatewayBaseUrl: string; cmId: string; clientId: string; clientSecret: string},
    private now: () => number = Date.now,
  ) {}

  async token(): Promise<string> {
    if (this.cached && this.now() < this.cached.until) return this.cached.token;
    if (!this.pending) this.pending = this.login().finally(() => (this.pending = null));
    return this.pending;
  }

  private async login(): Promise<string> {
    if (!this.cfg.clientId || !this.cfg.clientSecret) throw notConfigured("ABDM");
    const res = await this.fetchImpl(`${this.cfg.gatewayBaseUrl}/gateway/v3/sessions`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "REQUEST-ID": crypto.randomUUID(),
        "TIMESTAMP": new Date(this.now()).toISOString(),
        "X-CM-ID": this.cfg.cmId,
      },
      body: JSON.stringify({
        clientId: this.cfg.clientId,
        clientSecret: this.cfg.clientSecret,
        grantType: "client_credentials",
      }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!res.ok) throw new GatewayError(502, "vendor_error", `ABDM login answered ${res.status}.`, res.status >= 500);
    const data = (await res.json()) as {accessToken?: string; expiresIn?: number};
    if (!data.accessToken) throw new GatewayError(502, "vendor_error", "ABDM login returned no token.", true);
    const ttl = Math.max(Number(data.expiresIn ?? 0) * 1000 - 60_000, 30_000);
    this.cached = {token: data.accessToken, until: this.now() + ttl};
    return data.accessToken;
  }
}

// The guard (kill switch, caller check, limits) looks connectors up like any
// other operation.
import {POLICIES} from "./policy";
for (const c of CONNECTORS) POLICIES[c.name] = c.policy;

/** Inbound webhooks: audited and switchable like the rest ("<vendor>.hook"). */
export const HOOK_VENDORS = ["whatsapp", "sarvam", "youpi", "abdm", "razorpay"] as const;
for (const v of HOOK_VENDORS) {
  POLICIES[`${v}.hook`] = {
    vendor: v,
    op: "hook",
    callers: [],
    perm: "member",
    maxBytes: 5_000_000,
    timeoutMs: 30_000,
    rate: {user: 0, clinic: 0, global: 0},
  };
}

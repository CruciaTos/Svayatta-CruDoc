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
export const HOOK_VENDORS = ["whatsapp", "sarvam", "youpi", "abdm"] as const;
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

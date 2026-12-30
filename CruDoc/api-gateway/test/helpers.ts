import WebSocket from "ws";

import {GatewayDeps, buildApp} from "../src/app";
import {MemoryAuditSink} from "../src/audit";
import {AuthDeps, Authenticator, Membership} from "../src/auth";
import {RateLimiter} from "../src/limits";
import {Switches} from "../src/switches";
import {VendorEnv} from "../src/connectors";
import {HookConfig, MemoryHookDedupe} from "../src/routes/hooks";

/** A token whose payload names an issuer; the fake verifiers below look it up by value. */
export function token(iss: string, name: string): string {
  const enc = (o: object) => Buffer.from(JSON.stringify(o)).toString("base64url");
  return `${enc({alg: "none"})}.${enc({iss, sub: name})}.${name}`;
}

export const FIREBASE = "https://securetoken.google.com/svayatta-crudoc-dev";
export const GOOGLE = "https://accounts.google.com";

export const OWNER = token(FIREBASE, "owner");
export const MEMBER = token(FIREBASE, "member");
export const EXMEMBER = token(FIREBASE, "exmember");
export const ADMIN = token(FIREBASE, "admin2fa");
export const ADMIN_NO_2FA = token(FIREBASE, "admin-no2fa");
export const BACKEND = token(GOOGLE, "backend");
export const STRANGER_SA = token(GOOGLE, "stranger");

export interface Fakes {
  authDeps: AuthDeps;
  memberships: Map<string, Membership>;
  appCheckValid: Set<string>;
}

export function fakeAuthDeps(overrides: Partial<AuthDeps> = {}): Fakes {
  const users: Record<string, {uid: string; claims: Record<string, unknown>}> = {
    owner: {uid: "clinicA", claims: {}},
    member: {uid: "uMember", claims: {}},
    exmember: {uid: "uEx", claims: {}},
    "admin2fa": {uid: "uAdmin", claims: {role: "superAdmin", isTwoFAVerified: true}},
    "admin-no2fa": {uid: "uAdmin2", claims: {role: "superAdmin"}},
  };
  const memberships = new Map<string, Membership>([
    ["clinicA/uMember", {active: true, roleId: "reception", perms: ["appointments"]}],
    ["clinicA/uEx", {active: false}],
  ]);
  const appCheckValid = new Set(["good-appcheck"]);
  const sig = (t: string) => t.split(".")[2];
  const authDeps: AuthDeps = {
    verifyFirebaseToken: async (t) => {
      const u = users[sig(t)];
      if (!u) throw new Error("bad token");
      return u;
    },
    verifyServiceToken: async (t) => {
      const name = sig(t);
      if (name === "backend") return {email: "functions@svayatta-crudoc-dev.iam.gserviceaccount.com"};
      if (name === "stranger") return {email: "someone@else.iam.gserviceaccount.com"};
      throw new Error("bad token");
    },
    verifyAppCheck: async (t) => {
      if (!appCheckValid.has(t)) throw new Error("bad app check");
    },
    membership: async (clinicId, uid) => memberships.get(`${clinicId}/${uid}`) ?? null,
    userClinicId: async (uid) => (uid === "uMember" || uid === "uEx" ? "clinicA" : null),
    allowedServiceAccounts: ["functions@svayatta-crudoc-dev.iam.gserviceaccount.com"],
    appCheckMode: "monitor",
    ...overrides,
  };
  return {authDeps, memberships, appCheckValid};
}

export interface FetchCall {
  url: string;
  init: RequestInit;
}

export function fakeVendors(): VendorEnv {
  return {
    sarvamKey: "sarvam-test-key",
    sarvamAgentsKey: "sarvam-agents-test-key",
    whatsapp: {
      token: "wa-shared-token",
      phoneNumberId: "1111111111",
      graphVersion: "v23.0",
      appSecret: "meta-app-secret",
      tenant: async (id) => {
        if (id !== "clinicA") throw new Error("not connected");
        return {token: "wa-clinicA-token", phoneNumberId: "2222222222"};
      },
      tenantByPhone: async (phone) => {
        if (phone !== "2222222222") throw new Error("unknown number");
        return {token: "wa-clinicA-token", phoneNumberId: "2222222222"};
      },
    },
    google: {
      gmailClientId: "server-client", gmailClientSecret: "server-secret",
      desktopClientId: "desktop-client", desktopClientSecret: "desktop-secret",
      mapsKey: "maps-key",
    },
    abdm: {
      gatewayBaseUrl: "https://abdm.test/api/hiecm",
      abhaBaseUrl: "https://abha.test/abha/api/v3",
      cmId: "sbx",
      sessionToken: async () => "abdm-session",
    },
    youpi: {baseUrl: "https://youpi.test", merchantId: "m-1"},
    digilocker: {clientId: "dl-client", clientSecret: "dl-secret"},
    voicebot: {baseUrl: "https://voice.test", adminKey: "voice-admin-key"},
    github: {repos: ["svayatta/crudoc-releases"], token: ""},
  };
}

export const HOOKS: HookConfig = {
  functionsBase: "https://functions.test",
  whatsappAppSecret: "meta-app-secret",
  whatsappVerifyToken: "verify-me",
  sarvamWebhookSecret: "sarvam-hook-secret",
  youpiWebhookSecret: "youpi-hook-secret",
  abdmCallbackKey: "abdm-key",
  razorpayWebhookSecret: "",
};

export async function makeApp(opts: {
  fetch?: typeof fetch;
  authDeps?: Partial<AuthDeps>;
  sarvamWsUrl?: string;
} = {}) {
  const fakes = fakeAuthDeps(opts.authDeps);
  const audit = new MemoryAuditSink();
  const switches = new Switches();
  const calls: FetchCall[] = [];
  const fetchImpl: typeof fetch = opts.fetch ?? (async (url, init) => {
    calls.push({url: String(url), init: init ?? {}});
    return new Response(JSON.stringify({transcript: " hello there "}), {status: 200});
  });
  const recordingFetch: typeof fetch = async (url, init) => {
    if (opts.fetch) calls.push({url: String(url), init: init ?? {}});
    return fetchImpl(url, init);
  };
  const deps: GatewayDeps = {
    auth: new Authenticator(fakes.authDeps),
    switches,
    limiter: new RateLimiter(),
    audit,
    sarvam: {
      apiKey: "sarvam-test-key",
      model: "saaras:v4",
      language: "en-IN",
      commandLanguage: "unknown",
      restUrl: "https://sarvam.test/speech-to-text",
      wsUrl: opts.sarvamWsUrl ?? "ws://127.0.0.1:9/never",
      chatUrl: "https://sarvam.test/chat",
      formModel: "form-test-model",
      connect: (url, headers) => new WebSocket(url, {headers}),
    },
    gemini: {
      apiKey: "gemini-test-key",
      baseUrl: "https://gemini.test/v1beta/models",
      models: ["gemini-3.5-flash"],
    },
    vendors: fakeVendors(),
    hooks: {...HOOKS},
    hookDedupe: new MemoryHookDedupe(),
    fetch: recordingFetch,
    corsOrigins: ["https://superadmin.svayatta.in"],
  };
  const app = await buildApp(deps);
  return {app, deps, audit, switches, calls, fakes};
}

/** One second of a 440 Hz tone at 16 kHz, loud enough not to count as silence. */
export function tone(seconds = 1): Buffer {
  const n = 16_000 * seconds;
  const b = Buffer.alloc(n * 2);
  for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(Math.sin((2 * Math.PI * 440 * i) / 16_000) * 8000), i * 2);
  return b;
}

export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

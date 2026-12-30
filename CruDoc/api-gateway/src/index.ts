/**
 * Production entry point (Cloud Run). Settings come from the environment;
 * the vendor keys come from Secret Manager, mounted as environment variables.
 *
 *   Secrets (Secret Manager, mounted as variables of the same name):
 *     SARVAM_API_KEY, SARVAM_AGENTS_API_KEY, GEMINI_API_KEY, WHATSAPP_ACCESS_TOKEN, WHATSAPP_APP_SECRET,
 *     WHATSAPP_WEBHOOK_VERIFY_TOKEN, GMAIL_OAUTH_CLIENT_ID, GMAIL_OAUTH_CLIENT_SECRET,
 *     GOOGLE_DESKTOP_OAUTH_CLIENT_SECRET, GOOGLE_MAPS_API_KEY, ABDM_CLIENT_ID,
 *     ABDM_CLIENT_SECRET, ABDM_CALLBACK_KEY, SARVAM_WEBHOOK_SECRET, YOUPI_WEBHOOK_SECRET,
 *     DIGILOCKER_CLIENT_SECRET, VOICE_SERVICE_ADMIN_KEY,
 *     RAZORPAY_WEBHOOK_SECRET (optional: only for one shared account-level webhook, see hooks.ts),
 *     GITHUB_TOKEN (optional)
 *   WHATSAPP_PHONE_NUMBER_ID, WHATSAPP_GRAPH_VERSION   the shared number (default v23.0)
 *   GOOGLE_DESKTOP_OAUTH_CLIENT_ID   the Windows app's OAuth client id
 *   ABDM_ENV                         sandbox (default) | production
 *   YOUPI_BASE_URL, YOUPI_MERCHANT_ID
 *   DIGILOCKER_CLIENT_ID             our DigiLocker (Meri Pehchaan) requester id
 *   VOICE_SERVICE_URL                the voice receptionist (Curo) server, https
 *   GITHUB_REPOS                     repos the update check may read, owner/name, comma-separated
 *   FUNCTIONS_BASE_URL               where webhooks are passed on, e.g.
 *                                    https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net
 *   GATEWAY_AUDIENCE                 this service's public URL, e.g. https://api.svayatta.in;
 *                                    the audience backends put in their ID tokens
 *   GATEWAY_SERVICE_ACCOUNTS         comma-separated service-account emails allowed to call
 *   APP_CHECK_MODE                   off | monitor (default) | enforce
 *   GATEWAY_CORS_ORIGINS             comma-separated browser origins
 *   SARVAM_STT_MODEL                 default saaras:v4
 *   SARVAM_LANGUAGE                  dictation; default en-IN ("unknown" auto-detects)
 *   SARVAM_COMMAND_LANGUAGE          spoken commands; default unknown (any language)
 *   SARVAM_FORM_MODEL                reads spoken forms; default sarvam-105b-conversations
 *   GEMINI_MODELS                    comma-separated allowlist
 *   PORT                             set by Cloud Run
 */
import {initializeApp} from "firebase-admin/app";
import {getAppCheck} from "firebase-admin/app-check";
import {getAuth} from "firebase-admin/auth";
import {getFirestore} from "firebase-admin/firestore";
import {SecretManagerServiceClient} from "@google-cloud/secret-manager";
import {OAuth2Client} from "google-auth-library";
import WebSocket from "ws";

import {buildApp} from "./app";
import {AbdmSession, TenantCreds} from "./connectors";
import {FirestoreHookDedupe} from "./routes/hooks";
import {FirestoreAuditSink} from "./audit";
import {AppCheckMode, Authenticator} from "./auth";
import {GatewayError} from "./errors";
import {RateLimiter} from "./limits";
import {Switches} from "./switches";

const list = (v: string | undefined, fallback = "") =>
  (v ?? fallback).split(",").map((s) => s.trim()).filter(Boolean);
const env = (name: string, fallback = "") => (process.env[name] ?? fallback).trim();

/** ABDM's addresses, as in functions/src/abdm/config.ts. */
function abdmUrls(): {gatewayBaseUrl: string; abhaBaseUrl: string; cmId: string} {
  const prod = ["production", "prod"].includes(env("ABDM_ENV", "sandbox").toLowerCase());
  return prod ?
    {gatewayBaseUrl: "https://apis.abdm.gov.in/api/hiecm", abhaBaseUrl: "https://abha.abdm.gov.in/api/abha/v3", cmId: "abdm"} :
    {gatewayBaseUrl: "https://dev.abdm.gov.in/api/hiecm", abhaBaseUrl: "https://abhasbx.abdm.gov.in/abha/api/v3", cmId: "sbx"};
}

async function main(): Promise<void> {
  initializeApp();
  const db = getFirestore();
  const audience = (process.env.GATEWAY_AUDIENCE ?? "").trim();
  const google = new OAuth2Client();
  const mode = (process.env.APP_CHECK_MODE ?? "monitor").trim() as AppCheckMode;

  const switches = new Switches();
  const auth = new Authenticator({
    verifyFirebaseToken: async (token) => {
      const decoded = await getAuth().verifyIdToken(token);
      return {uid: decoded.uid, claims: decoded as unknown as Record<string, unknown>};
    },
    verifyServiceToken: async (token) => {
      if (!audience) throw new Error("GATEWAY_AUDIENCE is not set");
      const ticket = await google.verifyIdToken({idToken: token, audience});
      const p = ticket.getPayload();
      if (!p?.email || p.email_verified !== true) throw new Error("no verified email");
      return {email: p.email};
    },
    verifyAppCheck: async (token) => {
      await getAppCheck().verifyToken(token);
    },
    membership: async (clinicId, uid) => {
      const snap = await db.doc(`clinics/${clinicId}/members/${uid}`).get();
      if (!snap.exists) return null;
      const d = snap.data() ?? {};
      return {
        active: d.active === true,
        roleId: typeof d.roleId === "string" ? d.roleId : undefined,
        perms: Array.isArray(d.perms) ? d.perms.map(String) : [],
      };
    },
    userClinicId: async (uid) => {
      const snap = await db.doc(`users/${uid}`).get();
      const id = snap.get("clinicId");
      return typeof id === "string" && id ? id : null;
    },
    allowedServiceAccounts: list(process.env.GATEWAY_SERVICE_ACCOUNTS),
    appCheckMode: ["off", "monitor", "enforce"].includes(mode) ? mode : "monitor",
    forceAppCheck: () => switches.appCheckEnforced(),
  });

  // Kill switches: live from Firestore; the last state seen stays in force
  // if the listener breaks.
  db.doc("gateway_config/switches").onSnapshot(
    (snap) => switches.set(snap.data()),
    (err) => console.error(JSON.stringify({severity: "ERROR", message: `switch listener: ${err}`})),
  );

  // Super Admin's own settings, the whole gatewayConfig collection:
  // global {maskingEnabled, enforceAppCheck} and one document per vendor
  // {enabled, disabledOps}. Same fail-safe: the last state stays if it breaks.
  db.collection("gatewayConfig").onSnapshot(
    (snap) => switches.setAdminConfig(snap.docs.map((d) => [d.id, d.data()] as [string, Record<string, unknown>])),
    (err) => console.error(JSON.stringify({severity: "ERROR", message: `gatewayConfig listener: ${err}`})),
  );

  // A clinic's own WhatsApp number: whatsapp_tenants/{uid} and its token in
  // Secret Manager (wa_token_{uid}), as functions/src/whatsapp/tenants.ts.
  const secrets = new SecretManagerServiceClient();
  const tenantCache = new Map<string, {creds: TenantCreds; until: number}>();
  const tenant = async (doctorId: string): Promise<TenantCreds> => {
    const hit = tenantCache.get(doctorId);
    if (hit && hit.until > Date.now()) return hit.creds;
    const snap = await db.doc(`whatsapp_tenants/${doctorId}`).get();
    const d = snap.data() ?? {};
    if (!snap.exists || d.status !== "connected" || !d.phoneNumberId || !d.tokenSecretName) {
      throw new GatewayError(409, "not_connected", "This clinic's WhatsApp number isn't connected.");
    }
    const [version] = await secrets.accessSecretVersion({name: `${d.tokenSecretName}/versions/latest`});
    const token = version.payload?.data?.toString() ?? "";
    if (!token) throw new GatewayError(409, "not_connected", "This clinic's WhatsApp number isn't connected.");
    const creds = {token, phoneNumberId: String(d.phoneNumberId)};
    tenantCache.set(doctorId, {creds, until: Date.now() + 60_000});
    return creds;
  };
  const tenantByPhone = async (phoneNumberId: string): Promise<TenantCreds> => {
    const q = await db.collection("whatsapp_tenants").where("phoneNumberId", "==", phoneNumberId).limit(1).get();
    if (q.empty) throw new GatewayError(409, "not_connected", "No clinic has this WhatsApp number.");
    return tenant(q.docs[0].id);
  };
  const abdm = abdmUrls();
  const abdmSession = new AbdmSession(globalThis.fetch, {
    ...abdm, clientId: env("ABDM_CLIENT_ID"), clientSecret: env("ABDM_CLIENT_SECRET"),
  });

  const app = await buildApp({
    auth,
    switches,
    limiter: new RateLimiter(),
    audit: new FirestoreAuditSink(db),
    sarvam: {
      apiKey: (process.env.SARVAM_API_KEY ?? "").trim(),
      model: (process.env.SARVAM_STT_MODEL ?? "saaras:v4").trim(),
      language: (process.env.SARVAM_LANGUAGE ?? "en-IN").trim(),
      commandLanguage: (process.env.SARVAM_COMMAND_LANGUAGE ?? "unknown").trim(),
      restUrl: "https://api.sarvam.ai/speech-to-text",
      wsUrl: "wss://api.sarvam.ai/speech-to-text-realtime/ws",
      chatUrl: "https://api.sarvam.ai/v1/chat/completions",
      formModel: (process.env.SARVAM_FORM_MODEL ?? "sarvam-105b-conversations").trim(),
      connect: (url, headers) => new WebSocket(url, {headers, handshakeTimeout: 8_000}),
    },
    gemini: {
      apiKey: (process.env.GEMINI_API_KEY ?? "").trim(),
      baseUrl: "https://generativelanguage.googleapis.com/v1beta/models",
      models: list(process.env.GEMINI_MODELS, "gemini-3.5-flash,gemini-3.5-flash-lite,gemini-3.8-flash,gemini-2.5-flash"),
    },
    vendors: {
      sarvamKey: env("SARVAM_API_KEY"),
      sarvamAgentsKey: env("SARVAM_AGENTS_API_KEY"),
      whatsapp: {
        token: env("WHATSAPP_ACCESS_TOKEN"),
        phoneNumberId: env("WHATSAPP_PHONE_NUMBER_ID"),
        graphVersion: env("WHATSAPP_GRAPH_VERSION", "v23.0"),
        appSecret: env("WHATSAPP_APP_SECRET"),
        tenant,
        tenantByPhone,
      },
      google: {
        gmailClientId: env("GMAIL_OAUTH_CLIENT_ID"),
        gmailClientSecret: env("GMAIL_OAUTH_CLIENT_SECRET"),
        desktopClientId: env("GOOGLE_DESKTOP_OAUTH_CLIENT_ID"),
        desktopClientSecret: env("GOOGLE_DESKTOP_OAUTH_CLIENT_SECRET"),
        mapsKey: env("GOOGLE_MAPS_API_KEY"),
      },
      abdm: {...abdm, sessionToken: () => abdmSession.token()},
      youpi: {baseUrl: env("YOUPI_BASE_URL").replace(/\/+$/, ""), merchantId: env("YOUPI_MERCHANT_ID")},
      digilocker: {clientId: env("DIGILOCKER_CLIENT_ID"), clientSecret: env("DIGILOCKER_CLIENT_SECRET")},
      voicebot: {baseUrl: env("VOICE_SERVICE_URL").replace(/\/+$/, ""), adminKey: env("VOICE_SERVICE_ADMIN_KEY")},
      github: {repos: list(process.env.GITHUB_REPOS), token: env("GITHUB_TOKEN")},
    },
    hooks: {
      functionsBase: env("FUNCTIONS_BASE_URL").replace(/\/+$/, ""),
      whatsappAppSecret: env("WHATSAPP_APP_SECRET"),
      whatsappVerifyToken: env("WHATSAPP_WEBHOOK_VERIFY_TOKEN"),
      sarvamWebhookSecret: env("SARVAM_WEBHOOK_SECRET"),
      youpiWebhookSecret: env("YOUPI_WEBHOOK_SECRET"),
      abdmCallbackKey: env("ABDM_CALLBACK_KEY"),
      razorpayWebhookSecret: env("RAZORPAY_WEBHOOK_SECRET"),
    },
    hookDedupe: new FirestoreHookDedupe(db),
    fetch: globalThis.fetch,
    corsOrigins: list(process.env.GATEWAY_CORS_ORIGINS),
  });

  const port = Number(process.env.PORT ?? 8080);
  await app.listen({port, host: "0.0.0.0"});
  console.log(JSON.stringify({severity: "INFO", message: `api-gateway listening on ${port}`}));
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});

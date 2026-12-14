import * as crypto from "crypto";
import * as admin from "firebase-admin";
import {SecretManagerServiceClient} from "@google-cloud/secret-manager";
import {defineSecret} from "firebase-functions/params";
import {
  CallableRequest,
  HttpsError,
  onCall,
  onRequest,
} from "firebase-functions/v2/https";
import {rejectSuperAdmin, requirePlanModule} from "../clinic-app-guard";
import {callGateway, GatewayError, gatewayEnabled} from "../gateway";
import {getWebhookAppSecret} from "./config";
import {getDb} from "./db";
import {
  CONNECTIONS_COLLECTION,
  TENANTS_COLLECTION,
  clearTenantCache,
  getTenantConfig,
  saveTenant,
  secretNameFor,
  writeTenantToken,
} from "./tenants";

/**
 * Per-clinic WhatsApp Business App (coexistence) onboarding & disconnect.
 *
 * Flow:
 *   1. App calls `startWhatsAppConnect` -> receives single-use hosted URL.
 *   2. Clinic signs in with Facebook Embedded Signup on svayatta.in and scans
 *      the QR code with their WhatsApp Business app.
 *   3. Hosted page POSTs {state, code, wabaId, phoneNumberId} to
 *      `completeWhatsAppConnect`, which exchanges the code server-side,
 *      subscribes the WABA to CruDoc's webhook, and saves the tenant token
 *      in Secret Manager (never in Firestore or logs).
 *
 * Coexistence numbers stay active on the WhatsApp Business app, so we do NOT
 * call `/{phoneNumberId}/register`.
 */

const REGION = "asia-south1";
const META_APP_ID = "4802097520076129";
const CONNECT_STATES_COLLECTION = "whatsapp_connect_states";
const CONNECT_PAGE_BASE = "https://svayatta.in/crudoc/connect-whatsapp";
const ALLOWED_ORIGIN = "https://svayatta.in";
const STATE_TTL_MS = 15 * 60 * 1000;
const MESSAGING_MODULE = "omnichannel_messaging";

const webhookAppSecret = defineSecret("WHATSAPP_WEBHOOK_APP_SECRET");

let secretsClient: SecretManagerServiceClient | null = null;

function getSecrets(): SecretManagerServiceClient {
  if (!secretsClient) {
    secretsClient = new SecretManagerServiceClient();
  }
  return secretsClient;
}

function graphVersion(): string {
  return (process.env.WHATSAPP_GRAPH_VERSION || "v23.0").trim();
}

class ConnectHttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
    this.name = "ConnectHttpError";
  }
}

/** Only the clinic owner (uid == clinicId) may connect or disconnect WhatsApp. */
async function requireOwner(request: CallableRequest): Promise<string> {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  rejectSuperAdmin(request);

  const me = (await getDb().collection("users").doc(uid).get()).data() ?? {};
  rejectSuperAdmin(request, me);
  const clinicId = typeof me.clinicId === "string" ? me.clinicId : "";
  if (clinicId && clinicId !== uid) {
    throw new HttpsError(
      "permission-denied",
      "Only the clinic owner can manage the WhatsApp connection.",
    );
  }
  await requirePlanModule(uid, MESSAGING_MODULE, "WhatsApp");
  return uid;
}

function cleanString(value: unknown, maxLen: number): string {
  if (typeof value !== "string") return "";
  const trimmed = value.trim();
  if (!trimmed || trimmed.length > maxLen) return "";
  return trimmed;
}

async function parseJsonSafe(response: Response): Promise<Record<string, unknown>> {
  try {
    const parsed = await response.json();
    return parsed && typeof parsed === "object" ?
      (parsed as Record<string, unknown>) :
      {};
  } catch {
    return {};
  }
}

function extractMetaError(payload: Record<string, unknown>, fallback: string): string {
  const err = payload.error;
  if (err && typeof err === "object") {
    const msg = (err as {message?: unknown}).message;
    if (typeof msg === "string" && msg.trim()) return msg.trim();
  }
  return fallback;
}

async function exchangeCodeForToken(
  code: string,
  appSecret: string,
): Promise<string> {
  if (gatewayEnabled()) {
    let payload: Record<string, unknown>;
    try {
      payload = await callGateway<Record<string, unknown>>("/v1/whatsapp/graph", {
        method: "POST",
        path: `/${graphVersion()}/oauth/access_token`,
        body: {
          client_id: META_APP_ID,
          ...(appSecret ? {client_secret: appSecret} : {}),
          code,
        },
      });
    } catch (err) {
      const status = err instanceof GatewayError ? err.status : 502;
      console.error(`[WhatsApp Connect] oauth/access_token failed (${status}): ${(err as Error).message}`);
      throw new ConnectHttpError(
        status >= 400 && status < 500 ? 400 : 502,
        "meta_oauth_failed",
        "Could not complete Facebook authorization. Please try connecting again.",
      );
    }
    const token = typeof payload.access_token === "string" ?
      payload.access_token.trim() :
      "";
    if (!token) {
      throw new ConnectHttpError(
        502,
        "meta_oauth_failed",
        "Could not complete Facebook authorization. Please try connecting again.",
      );
    }
    return token;
  }

  const url = `https://graph.facebook.com/${graphVersion()}/oauth/access_token`;
  const response = await fetch(url, {
    method: "POST",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({
      client_id: META_APP_ID,
      client_secret: appSecret,
      code,
    }),
  });

  const payload = await parseJsonSafe(response);
  const token = typeof payload.access_token === "string" ?
    payload.access_token.trim() :
    "";

  if (!response.ok || !token) {
    const detail = extractMetaError(
      payload,
      `HTTP ${response.status} exchanging Meta authorization code.`,
    );
    console.error(`[WhatsApp Connect] oauth/access_token failed (${response.status}): ${detail}`);
    throw new ConnectHttpError(
      response.status >= 400 && response.status < 500 ? 400 : 502,
      "meta_oauth_failed",
      "Could not complete Facebook authorization. Please try connecting again.",
    );
  }

  return token;
}

interface PhoneDetails {
  displayPhoneNumber?: string;
  verifiedName?: string;
  qualityRating?: string;
  status?: string;
  isOnBizApp?: boolean;
}

async function fetchPhoneDetails(
  phoneNumberId: string,
  token: string,
): Promise<PhoneDetails> {
  const fields = [
    "display_phone_number",
    "verified_name",
    "quality_rating",
    "status",
    "is_on_biz_app",
    "platform_type",
  ].join(",");

  let payload: Record<string, unknown>;
  if (gatewayEnabled()) {
    try {
      payload = await callGateway<Record<string, unknown>>("/v1/whatsapp/graph", {
        method: "GET",
        path: `/${graphVersion()}/${encodeURIComponent(phoneNumberId)}?fields=${fields}`,
      });
    } catch (err) {
      const status = err instanceof GatewayError ? err.status : 502;
      console.error(`[WhatsApp Connect] phone lookup failed (${status}): ${(err as Error).message}`);
      throw new ConnectHttpError(
        502,
        "phone_lookup_failed",
        "Could not read your WhatsApp Business phone number from Meta.",
      );
    }
  } else {
    const url =
      `https://graph.facebook.com/${graphVersion()}` +
      `/${encodeURIComponent(phoneNumberId)}?fields=${fields}`;

    const response = await fetch(url, {
      method: "GET",
      headers: {Authorization: `Bearer ${token}`},
    });

    payload = await parseJsonSafe(response);
    if (!response.ok) {
      const detail = extractMetaError(
        payload,
        `HTTP ${response.status} reading phone number details.`,
      );
      console.error(`[WhatsApp Connect] phone lookup failed (${response.status}): ${detail}`);
      throw new ConnectHttpError(
        502,
        "phone_lookup_failed",
        "Could not read your WhatsApp Business phone number from Meta.",
      );
    }
  }

  return {
    displayPhoneNumber: typeof payload.display_phone_number === "string" ?
      payload.display_phone_number.trim() :
      undefined,
    verifiedName: typeof payload.verified_name === "string" ?
      payload.verified_name.trim() :
      undefined,
    qualityRating: typeof payload.quality_rating === "string" ?
      payload.quality_rating.trim() :
      undefined,
    status: typeof payload.status === "string" ?
      payload.status.trim() :
      undefined,
    isOnBizApp: typeof payload.is_on_biz_app === "boolean" ?
      payload.is_on_biz_app :
      undefined,
  };
}

async function subscribeWabaApps(
  wabaId: string,
  token: string,
): Promise<void> {
  if (gatewayEnabled()) {
    try {
      await callGateway("/v1/whatsapp/graph", {
        method: "POST",
        path: `/${graphVersion()}/${encodeURIComponent(wabaId)}/subscribed_apps`,
      });
      return;
    } catch (err) {
      const status = err instanceof GatewayError ? err.status : 502;
      console.error(`[WhatsApp Connect] subscribed_apps failed (${status}): ${(err as Error).message}`);
      throw new ConnectHttpError(
        502,
        "subscribe_failed",
        "Could not subscribe your WhatsApp Business account to CruDoc.",
      );
    }
  }

  const url =
    `https://graph.facebook.com/${graphVersion()}` +
    `/${encodeURIComponent(wabaId)}/subscribed_apps`;

  const response = await fetch(url, {
    method: "POST",
    headers: {Authorization: `Bearer ${token}`},
  });

  const payload = await parseJsonSafe(response);
  if (!response.ok) {
    const detail = extractMetaError(
      payload,
      `HTTP ${response.status} subscribing WABA webhook.`,
    );
    console.error(`[WhatsApp Connect] subscribed_apps failed (${response.status}): ${detail}`);
    throw new ConnectHttpError(
      502,
      "subscribe_failed",
      "Could not subscribe your WhatsApp Business account to CruDoc.",
    );
  }
}

async function markPendingRegister(params: {
  doctorId: string;
  wabaId: string;
  phoneNumberId: string;
  token: string;
  phone: PhoneDetails;
}): Promise<void> {
  const {secretName, version} = await writeTenantToken(
    params.doctorId,
    params.token,
  );
  const now = admin.firestore.FieldValue.serverTimestamp();
  const db = getDb();

  await db.collection(TENANTS_COLLECTION).doc(params.doctorId).set(
    {
      doctorId: params.doctorId,
      wabaId: params.wabaId,
      phoneNumberId: params.phoneNumberId,
      displayPhoneNumber: params.phone.displayPhoneNumber || null,
      verifiedName: params.phone.verifiedName || null,
      qualityRating: params.phone.qualityRating || null,
      tokenSecretName: secretName,
      tokenVersion: version,
      status: "pending_register",
      updatedAt: now,
    },
    {merge: true},
  );

  await db.collection(CONNECTIONS_COLLECTION).doc(params.doctorId).set(
    {
      doctorId: params.doctorId,
      connected: false,
      status: "pending_register",
      displayPhoneNumber: params.phone.displayPhoneNumber || null,
      verifiedName: params.phone.verifiedName || null,
      needsReauth: false,
      updatedAt: now,
    },
    {merge: true},
  );

  clearTenantCache(params.doctorId);
}

/**
 * Starts a clinic's WhatsApp onboarding session by issuing a single-use state
 * nonce and returning the hosted Embedded Signup URL.
 */
export const startWhatsAppConnect = onCall(
  {region: REGION},
  async (request) => {
    const doctorId = await requireOwner(request);
    const state = crypto.randomBytes(24).toString("base64url");
    const expiresAt = admin.firestore.Timestamp.fromMillis(
      Date.now() + STATE_TTL_MS,
    );

    await getDb().collection(CONNECT_STATES_COLLECTION).doc(state).set({
      doctorId,
      used: false,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      expiresAt,
    });

    return {
      url: `${CONNECT_PAGE_BASE}?state=${encodeURIComponent(state)}`,
    };
  },
);

/**
 * Completes WhatsApp Embedded Signup after the hosted page finishes the Meta
 * flow. Validates and consumes the single-use state nonce, exchanges the OAuth
 * code, verifies coexistence status, subscribes the WABA, and saves tenant
 * credentials in Secret Manager.
 */
export const completeWhatsAppConnect = onRequest(
  {
    region: REGION,
    cors: [ALLOWED_ORIGIN],
    secrets: [webhookAppSecret],
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({error: "Method not allowed."});
      return;
    }

    const body = (req.body && typeof req.body === "object" ? req.body : {}) as {
      state?: unknown;
      code?: unknown;
      wabaId?: unknown;
      phoneNumberId?: unknown;
    };

    const state = cleanString(body.state, 128);
    const code = cleanString(body.code, 4096);
    const wabaId = cleanString(body.wabaId, 64);
    const phoneNumberId = cleanString(body.phoneNumberId, 64);

    if (!/^[A-Za-z0-9_-]{16,128}$/.test(state)) {
      res.status(400).json({error: "Invalid or missing connect session state."});
      return;
    }
    if (!code) {
      res.status(400).json({error: "Missing Facebook authorization code."});
      return;
    }
    if (!/^[A-Za-z0-9_-]{3,64}$/.test(wabaId)) {
      res.status(400).json({error: "Missing WhatsApp Business Account id."});
      return;
    }
    if (!/^[A-Za-z0-9_-]{3,64}$/.test(phoneNumberId)) {
      res.status(400).json({
        error:
          "No WhatsApp phone number was selected. " +
          "Please finish the WhatsApp Business app step and try again.",
      });
      return;
    }

    const appSecret = getWebhookAppSecret();
    if (!appSecret && !gatewayEnabled()) {
      console.error("[WhatsApp Connect] WHATSAPP_WEBHOOK_APP_SECRET is unset");
      res.status(500).json({error: "Server configuration is incomplete."});
      return;
    }

    try {
      const stateRef = getDb().collection(CONNECT_STATES_COLLECTION).doc(state);
      const doctorId = await getDb().runTransaction(async (tx) => {
        const snap = await tx.get(stateRef);
        if (!snap.exists) {
          throw new ConnectHttpError(
            400,
            "invalid_state",
            "This connect link is invalid. Start again from CruDoc.",
          );
        }
        const doc = snap.data() || {};
        if (doc.used === true) {
          throw new ConnectHttpError(
            409,
            "state_used",
            "This connect link was already used. Start again from CruDoc.",
          );
        }
        const expiresAt = doc.expiresAt as admin.firestore.Timestamp | undefined;
        if (!expiresAt || expiresAt.toMillis() < Date.now()) {
          throw new ConnectHttpError(
            410,
            "state_expired",
            "This connect link expired. Start again from CruDoc.",
          );
        }
        const ownerId = typeof doc.doctorId === "string" ? doc.doctorId : "";
        if (!ownerId) {
          throw new ConnectHttpError(
            400,
            "invalid_state",
            "Invalid connect session.",
          );
        }

        tx.update(stateRef, {
          used: true,
          usedAt: admin.firestore.FieldValue.serverTimestamp(),
        });
        return ownerId;
      });

      const token = await exchangeCodeForToken(code, appSecret);
      const phone = await fetchPhoneDetails(phoneNumberId, token);

      const isCoexistence =
        phone.isOnBizApp === true ||
        (phone.isOnBizApp === undefined && phone.status === "CONNECTED");

      if (!isCoexistence) {
        await markPendingRegister({
          doctorId,
          wabaId,
          phoneNumberId,
          token,
          phone,
        });
        res.status(422).json({
          error:
            "This number is not connected to the WhatsApp Business app. " +
            "Coexistence onboarding requires scanning the QR code from your " +
            "WhatsApp Business mobile app.",
          status: "pending_register",
        });
        return;
      }

      await subscribeWabaApps(wabaId, token);

      await saveTenant({
        doctorId,
        wabaId,
        phoneNumberId,
        token,
        displayPhoneNumber: phone.displayPhoneNumber,
        verifiedName: phone.verifiedName,
      });

      if (phone.qualityRating) {
        await getDb().collection(TENANTS_COLLECTION).doc(doctorId).set(
          {qualityRating: phone.qualityRating},
          {merge: true},
        );
      }

      console.log(
        `[WhatsApp Connect] connected clinic=${doctorId} waba=${wabaId} phone=${phoneNumberId}`,
      );
      res.status(200).json({
        ok: true,
        displayPhoneNumber: phone.displayPhoneNumber ?? null,
        verifiedName: phone.verifiedName ?? null,
      });
    } catch (err) {
      if (err instanceof ConnectHttpError) {
        res.status(err.status).json({error: err.message, code: err.code});
        return;
      }
      console.error("[WhatsApp Connect] unexpected error", err);
      res.status(500).json({
        error: "Could not complete WhatsApp connection. Please try again.",
      });
    }
  },
);

async function destroyTenantTokenVersions(
  secretName: string,
  knownVersion?: string,
): Promise<void> {
  const client = getSecrets();
  try {
    const [versions] = await client.listSecretVersions({parent: secretName});
    for (const v of versions) {
      if (!v.name || v.state === "DESTROYED") continue;
      try {
        await client.destroySecretVersion({name: v.name});
      } catch (err) {
        const code = (err as {code?: number})?.code;
        // 5 = NOT_FOUND, 9 = FAILED_PRECONDITION (already destroyed)
        if (code !== 5 && code !== 9) throw err;
      }
    }
  } catch (err) {
    const code = (err as {code?: number})?.code;
    if (code === 5) return; // Secret was never created.
    if (knownVersion && knownVersion !== "latest") {
      try {
        await client.destroySecretVersion({
          name: `${secretName}/versions/${knownVersion}`,
        });
        return;
      } catch (innerErr) {
        const innerCode = (innerErr as {code?: number})?.code;
        if (innerCode === 5 || innerCode === 9) return;
      }
    }
    throw err;
  }
}

/**
 * Disconnects the clinic's WhatsApp number, deletes its Secret Manager token
 * version(s), and updates both Firestore collections.
 */
export const disconnectWhatsApp = onCall(
  {region: REGION},
  async (request) => {
    const doctorId = await requireOwner(request);
    const config = await getTenantConfig(doctorId);
    clearTenantCache(doctorId);

    const secretName = config?.tokenSecretName || secretNameFor(doctorId);
    await destroyTenantTokenVersions(secretName, config?.tokenVersion);

    const now = admin.firestore.FieldValue.serverTimestamp();
    const db = getDb();

    await db.collection(TENANTS_COLLECTION).doc(doctorId).set(
      {
        status: "disconnected",
        tokenVersion: null,
        disconnectedAt: now,
        updatedAt: now,
      },
      {merge: true},
    );

    await db.collection(CONNECTIONS_COLLECTION).doc(doctorId).set(
      {
        doctorId,
        connected: false,
        status: "disconnected",
        displayPhoneNumber: null,
        verifiedName: null,
        needsReauth: false,
        updatedAt: now,
      },
      {merge: true},
    );

    console.log(`[WhatsApp Connect] disconnected clinic=${doctorId}`);
    return {ok: true};
  },
);

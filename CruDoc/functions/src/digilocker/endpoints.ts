import * as crypto from "crypto";
import {CallableRequest, HttpsError, onCall} from "firebase-functions/v2/https";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {loadCaller, requirePerm} from "../clinic";
import {rejectSuperAdmin} from "../clinic-app-guard";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {getDb} from "../whatsapp/db";
import {DIGILOCKER} from "./config";
import {
  countStart, loadConfig, requests, SESSION_MS, sessionRef, sweep,
} from "./store";
import {sealSecret} from "./vault";

/**
 * "Fill patient details from DigiLocker": the desk starts a session and shows
 * its link as a QR; the patient consents on their own phone; the callback
 * (callback.ts) leaves the details for the desk. Aadhaar numbers are never
 * asked for or kept.
 */

const DOC_ID = /^[A-Za-z0-9_-]{1,128}$/;

function input(request: CallableRequest): Record<string, unknown> {
  return (request.data || {}) as Record<string, unknown>;
}

function text(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

/** Whoever may add or change patients in this clinic. */
async function requirePatientEditor(request: CallableRequest) {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  rejectSuperAdmin(request);
  const clinicId = text(input(request).clinicId);
  if (!DOC_ID.test(clinicId)) {
    throw new HttpsError("invalid-argument", "clinicId is required.");
  }
  const me = (await getDb().collection("users").doc(uid).get()).data() ?? {};
  rejectSuperAdmin(request, me);
  requirePerm(await loadCaller(request, clinicId), "patients.edit");
  return {uid, clinicId};
}

export const digilockerStart = onCall(
  {region: "asia-south1", secrets: [patientKekPepperSecret]},
  async (request) => {
    const {uid, clinicId} = await requirePatientEditor(request);
    const config = await loadConfig();
    if (!config) {
      throw new HttpsError(
        "failed-precondition", "DigiLocker isn't available yet.",
      );
    }
    await countStart(clinicId);
    await sweep(clinicId);

    const ref = requests(clinicId).doc();
    const sessionId = ref.id;
    const state = `${sessionId}-${crypto.randomBytes(32).toString("hex")}`;
    const verifier = crypto.randomBytes(48).toString("base64url");
    const expiresAt = Date.now() + SESSION_MS;

    const batch = getDb().batch();
    batch.set(sessionRef(sessionId), {
      clinicId,
      uid,
      stateHash: crypto.createHash("sha256").update(state).digest("hex"),
      sealedVerifier: sealSecret(sessionId, verifier),
      expiresAt: Timestamp.fromMillis(expiresAt),
    });
    batch.set(ref, {
      status: "waiting",
      createdBy: uid,
      createdAt: FieldValue.serverTimestamp(),
      expiresAt: Timestamp.fromMillis(expiresAt),
    });
    await batch.commit();

    const query = new URLSearchParams({
      response_type: "code",
      client_id: config.clientId,
      redirect_uri: config.redirectUri,
      state,
      code_challenge: crypto.createHash("sha256").update(verifier)
        .digest("base64url"),
      code_challenge_method: "S256",
      purpose: DIGILOCKER.purpose,
      service_name: DIGILOCKER.serviceName,
    });
    return {
      sessionId,
      url: `${DIGILOCKER.authorizeUrl}?${query.toString()}`,
      expiresAt,
    };
  },
);

export const digilockerCancel = onCall(
  {region: "asia-south1"},
  async (request) => {
    const {uid, clinicId} = await requirePatientEditor(request);
    const sessionId = text(input(request).sessionId);
    if (!DOC_ID.test(sessionId)) {
      throw new HttpsError("invalid-argument", "sessionId is required.");
    }
    const ref = requests(clinicId).doc(sessionId);
    const data = (await ref.get()).data();
    if (data && data.createdBy !== uid) {
      throw new HttpsError("permission-denied", "That isn't your request.");
    }
    await ref.delete();
    // The app may have deleted the request itself; the session is still ours.
    const session = (await sessionRef(sessionId).get()).data();
    if (session?.clinicId === clinicId && session.uid === uid) {
      await sessionRef(sessionId).delete();
    }
    return {ok: true};
  },
);

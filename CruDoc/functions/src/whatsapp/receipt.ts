/**
 * Sending a payment receipt to the patient who just paid.
 *
 * The PDF is uploaded to Meta and sent as a document header on an approved
 * template, so it reaches the patient as an attachment inside WhatsApp and
 * never sits at a URL a stranger could fetch.
 *
 * The caller passes a patient id, never a phone number. An earlier endpoint
 * in this module took a phone straight from the request body, which let
 * anyone who found the URL message anyone from CruDoc's number (see the
 * note in whatsapp-endpoints.ts). The number is read here, server side,
 * from a patient the caller's own clinic owns.
 */

import * as admin from "firebase-admin";
import {defineSecret} from "firebase-functions/params";
import {CallableRequest, HttpsError, onCall} from "firebase-functions/v2/https";

import {getDb} from "./db";
import {isOptedOut} from "./optouts";
import {MetaSendError, sendTemplateMessage, uploadMedia} from "./send";
import {PAYMENT_RECEIPT} from "./templates";
import {
  decryptField, PatientKeyring, patientKekPepperSecret,
} from "../crypto/patientCipher";

const REGION = "asia-south1";

/**
 * The shared number's token, and the pepper that unwraps the clinic's key so
 * the patient's phone can be read. Without both declared here the function
 * runs without them and every send fails at the first call.
 */
const accessToken = defineSecret("WHATSAPP_ACCESS_TOKEN");

/** The largest PDF we will carry. Meta's own document limit is 100 MB. */
const MAX_PDF_BYTES = 10 * 1024 * 1024;

/**
 * Normalises to the digits Meta wants: no plus, no spaces, country code
 * present. Indian ten-digit numbers get 91, matching the app's own rule in
 * WhatsAppTemplateService.normalizePhone.
 */
export function normalisePhone(raw: string | null | undefined): string | null {
  if (!raw) return null;
  let digits = String(raw).replace(/\D/g, "").replace(/^0+/, "");
  if (!digits) return null;
  if (digits.length === 10) digits = `91${digits}`;
  if (digits.length < 10 || digits.length > 15) return null;
  return digits;
}

function cleanString(value: unknown, maxLen: number): string {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, maxLen);
}

/**
 * The caller must be signed in and must be asking about their own clinic's
 * patient. Staff may collect payments, so this is not owner-only, unlike
 * connecting WhatsApp.
 */
async function requireClinic(request: CallableRequest): Promise<string> {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");

  const me = (await getDb().collection("users").doc(uid).get()).data() ?? {};
  const clinicId = typeof me.clinicId === "string" && me.clinicId ?
    me.clinicId :
    uid;
  return clinicId;
}

export interface SendReceiptResult {
  /** Meta's message id, when it went. */
  messageId?: string;
  /** Why it did not go, for the app to show plainly. */
  skipped?: "no_phone" | "opted_out";
}

/**
 * Uploads the receipt and sends it. Separated from the callable so it can be
 * tested without a request.
 */
export async function sendReceiptToPatient(params: {
  clinicId: string;
  patientId: string;
  pdf: Buffer;
  fileName: string;
  amount: string;
  clinicName: string;
}): Promise<SendReceiptResult> {
  const db = getDb();
  const snap = await db.collection("patients").doc(params.patientId).get();
  if (!snap.exists) {
    throw new HttpsError("not-found", "That patient no longer exists.");
  }
  const patient = snap.data() ?? {};

  // The patient must belong to the caller's clinic. Without this check a
  // signed-in user of any clinic could message any patient in the system.
  const owner = String(patient.doctorId || patient.clinicId || "");
  if (owner !== params.clinicId) {
    throw new HttpsError("permission-denied", "That patient is not yours.");
  }

  // Patient fields are encrypted with the clinic's key: read as they are,
  // the phone would be ciphertext, not a number.
  const dek = await new PatientKeyring(db).dekFor(params.clinicId);
  const plain = (value: unknown) => decryptField(value, dek) ?? "";

  const phone = normalisePhone(plain(patient.phone));
  if (!phone) return {skipped: "no_phone"};
  if (await isOptedOut(phone)) return {skipped: "opted_out"};

  const firstName = plain(patient.firstName) || "there";

  const mediaId = await uploadMedia({
    bytes: params.pdf,
    filename: params.fileName,
    mimeType: "application/pdf",
  });

  const {messageId} = await sendTemplateMessage({
    to: phone,
    spec: PAYMENT_RECEIPT,
    mediaId,
    params: {
      patientFirstName: firstName,
      amount: params.amount,
      clinicName: params.clinicName,
      fileName: params.fileName,
    },
    // One receipt per record, however many times the button is pressed.
    idempotencyKey: `receipt:${params.patientId}:${params.fileName}`,
  });

  return {messageId};
}

/**
 * Sends the receipt for a payment to the patient who made it.
 *
 * The PDF arrives base64 encoded because it is rendered on the device, from
 * the clinic's own letterhead and template, and re-rendering it on the
 * server would mean a second implementation that could drift from the one
 * the doctor sees.
 */
export const sendPaymentReceipt = onCall(
  {
    region: REGION,
    memory: "512MiB",
    timeoutSeconds: 120,
    secrets: [accessToken, patientKekPepperSecret],
  },
  async (request): Promise<SendReceiptResult> => {
    const clinicId = await requireClinic(request);
    const data = request.data ?? {};

    const patientId = cleanString(data.patientId, 128);
    const fileName = cleanString(data.fileName, 200) || "receipt.pdf";
    const amount = cleanString(data.amount, 40);
    const clinicName = cleanString(data.clinicName, 120);
    const pdfBase64 = typeof data.pdfBase64 === "string" ? data.pdfBase64 : "";

    if (!patientId) {
      throw new HttpsError("invalid-argument", "A patient is required.");
    }
    if (!amount || !clinicName) {
      throw new HttpsError(
        "invalid-argument",
        "The amount and the clinic name are required.",
      );
    }
    if (!pdfBase64) {
      throw new HttpsError("invalid-argument", "The receipt is missing.");
    }

    const pdf = Buffer.from(pdfBase64, "base64");
    if (!pdf.length) {
      throw new HttpsError("invalid-argument", "The receipt could not be read.");
    }
    if (pdf.length > MAX_PDF_BYTES) {
      throw new HttpsError("invalid-argument", "That receipt is too large.");
    }

    try {
      return await sendReceiptToPatient({
        clinicId,
        patientId,
        pdf,
        fileName,
        amount,
        clinicName,
      });
    } catch (err) {
      if (err instanceof HttpsError) throw err;
      if (err instanceof MetaSendError) {
        // Meta's own words are often the useful ones ("template does not
        // exist", "re-engagement needed"), so they are passed through
        // rather than flattened to a generic failure.
        throw new HttpsError("unavailable", err.message, {
          code: err.code,
          permanent: err.permanent,
        });
      }
      console.error(
        `[receipt] send failed for ${patientId}: ${(err as Error).message}`,
      );
      throw new HttpsError("internal", "The receipt could not be sent.");
    }
  },
);

/** Kept so the module has a use for admin when tests stub Firestore. */
export type ReceiptTimestamp = admin.firestore.Timestamp;

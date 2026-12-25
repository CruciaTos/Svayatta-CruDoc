/**
 * Sending a payment receipt to the patient who just paid.
 *
 * Both channels, not the first that works. The doctor pressed one button
 * meaning "give this patient their receipt", and a patient who has given the
 * clinic a number and an address is reachable at both; this is a record of
 * money taken, so it is worth having in a mailbox as well as a chat. That is
 * why this does not go through reminders/deliver.ts, whose job is the
 * opposite: pick the single cheapest channel that can reach someone.
 *
 * On WhatsApp the PDF is uploaded to Meta and sent as a document header on
 * an approved template, so it arrives as an attachment and never sits at a
 * URL a stranger could fetch. On email it is a MIME attachment sent from the
 * clinic's own connected Gmail account.
 *
 * Neither channel can fail the other: each is tried, and the result says
 * what happened on both.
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
import {CLINIC_TIME_ZONE, formatDate} from "./format";
import {isOptedOut} from "./optouts";
import {MetaSendError, sendTemplateMessage, uploadMedia} from "./send";
import {PAYMENT_RECEIPT} from "./templates";
import {
  decryptField, PatientKeyring, patientKekPepperSecret,
} from "../crypto/patientCipher";
import {flagGmailReauth, loadGmailSender} from "../reminders/deliver";
import {
  gmailClientIdSecret, gmailClientSecretSecret, GmailError, isPlausibleEmail,
  refreshAccessToken, sendGmail,
} from "../reminders/gmail";
import {readSettings, renderEmail} from "../reminders/settings";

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

/** Why a channel did not carry the receipt. */
export type SkipReason =
  /** No number, or no address, on the patient record. */
  | "no_contact"
  /** The patient replied STOP to the shared number. */
  | "opted_out"
  /** The clinic has not connected this channel. */
  | "not_connected"
  /** It was tried and the other end refused. */
  | "failed";

export interface ChannelOutcome {
  sent: boolean;
  reason?: SkipReason;
  /** The provider's id for the message, when it went. */
  messageId?: string;
  /** The provider's own words, for the log. Never shown to a patient. */
  detail?: string;
}

export interface SendReceiptResult {
  whatsapp: ChannelOutcome;
  email: ChannelOutcome;
  /** True when the receipt reached the patient on at least one channel. */
  sent: boolean;
  /**
   * Set only when nothing went, so builds older than this change -- which
   * read a single `skipped` field and knew nothing of channels -- still show
   * the right thing rather than claiming a send that never happened.
   */
  skipped?: "no_phone" | "opted_out";
}

/** The WhatsApp half. Never throws: a refusal is an outcome, not a failure. */
async function sendOnWhatsApp(params: {
  phone: string | null;
  firstName: string;
  pdf: Buffer;
  fileName: string;
  amount: string;
  clinicName: string;
  patientId: string;
}): Promise<ChannelOutcome> {
  if (!params.phone) return {sent: false, reason: "no_contact"};
  try {
    if (await isOptedOut(params.phone)) {
      return {sent: false, reason: "opted_out"};
    }
    const mediaId = await uploadMedia({
      bytes: params.pdf,
      filename: params.fileName,
      mimeType: "application/pdf",
    });
    const {messageId} = await sendTemplateMessage({
      to: params.phone,
      spec: PAYMENT_RECEIPT,
      mediaId,
      params: {
        patientFirstName: params.firstName,
        amount: params.amount,
        clinicName: params.clinicName,
        fileName: params.fileName,
      },
      // One receipt per record, however many times the button is pressed.
      idempotencyKey: `receipt:${params.patientId}:${params.fileName}`,
    });
    return {sent: true, messageId};
  } catch (err) {
    const detail = err instanceof MetaSendError ?
      `${err.code}: ${err.message}` :
      (err as Error).message;
    console.error(`[receipt] whatsapp failed for ${params.patientId}: ${detail}`);
    return {sent: false, reason: "failed", detail: detail.slice(0, 200)};
  }
}

/** The email half. Never throws, for the same reason. */
async function sendOnEmail(params: {
  clinicId: string;
  patientId: string;
  email: string | null;
  patientName: string;
  pdf: Buffer;
  fileName: string;
  amount: string;
  clinicName: string;
  invoice: string;
}): Promise<ChannelOutcome> {
  if (!isPlausibleEmail(params.email)) {
    return {sent: false, reason: "no_contact"};
  }

  const sender = await loadGmailSender(params.clinicId);
  if (!sender) return {sent: false, reason: "not_connected"};

  try {
    // The clinic's own wording, which it can edit in Settings, with the
    // fixed receipt footer. `receiptsEnabled` is deliberately not consulted:
    // that switch governs the automatic receipt sent when an invoice is
    // marked paid, and this one was asked for by hand.
    const user = (
      await getDb().collection("users").doc(params.clinicId).get()
    ).data();
    const settings = readSettings(user);
    const {subject, body} = renderEmail(
      settings.email.receipt,
      {
        patient: params.patientName,
        date: formatDate(new Date(), CLINIC_TIME_ZONE),
        time: "",
        clinic: params.clinicName,
        doctor: params.clinicName,
        amount: params.amount,
        invoice: params.invoice,
      },
      "receipt",
    );

    const accessToken = await refreshAccessToken(sender.refreshToken);
    const {messageId} = await sendGmail({
      accessToken,
      fromAddress: sender.address,
      to: params.email as string,
      subject,
      body,
      attachments: [{
        filename: params.fileName,
        mimeType: "application/pdf",
        bytes: params.pdf,
      }],
      idempotencyKey: `receipt:${params.patientId}:${params.fileName}:email`,
    });
    return {sent: true, messageId};
  } catch (err) {
    if (err instanceof GmailError && err.reauth) {
      // The clinic must reconnect; the app watches this flag and says so.
      await flagGmailReauth(params.clinicId).catch(() => undefined);
    }
    const detail = err instanceof GmailError ?
      `${err.code}: ${err.message}` :
      (err as Error).message;
    console.error(`[receipt] email failed for ${params.patientId}: ${detail}`);
    return {sent: false, reason: "failed", detail: detail.slice(0, 200)};
  }
}

/**
 * Sends the receipt on both channels. Separated from the callable so it can
 * be tested without a request.
 */
export async function sendReceiptToPatient(params: {
  clinicId: string;
  patientId: string;
  pdf: Buffer;
  fileName: string;
  amount: string;
  clinicName: string;
  invoice?: string;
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

  // Names and the phone are encrypted with the clinic's key: read as they
  // are, the phone would be ciphertext, not a number. The address is stored
  // in plain text (see PatientRepository._encryptedForFirestore), so it is
  // taken as it comes.
  const dek = await new PatientKeyring(db).dekFor(params.clinicId);
  const plain = (value: unknown) => decryptField(value, dek) ?? "";

  const phone = normalisePhone(plain(patient.phone));
  const firstName = plain(patient.firstName) || "there";
  const fullName = [firstName, plain(patient.lastName)]
    .filter((part) => part && part !== "there").join(" ") || firstName;
  const email = typeof patient.email === "string" ? patient.email.trim() : "";

  // Both are attempted together: the PDF is already in hand and neither
  // depends on the other's outcome.
  const [whatsapp, emailed] = await Promise.all([
    sendOnWhatsApp({
      phone,
      firstName,
      pdf: params.pdf,
      fileName: params.fileName,
      amount: params.amount,
      clinicName: params.clinicName,
      patientId: params.patientId,
    }),
    sendOnEmail({
      clinicId: params.clinicId,
      patientId: params.patientId,
      email,
      patientName: fullName,
      pdf: params.pdf,
      fileName: params.fileName,
      amount: params.amount,
      clinicName: params.clinicName,
      invoice: params.invoice ?? "",
    }),
  ]);

  const sent = whatsapp.sent || emailed.sent;
  const result: SendReceiptResult = {whatsapp, email: emailed, sent};
  if (!sent) {
    result.skipped = whatsapp.reason === "opted_out" ? "opted_out" : "no_phone";
  }
  return result;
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
    secrets: [
      accessToken,
      patientKekPepperSecret,
      // Without these two declared the email half refreshes no token and
      // every receipt silently goes WhatsApp-only.
      gmailClientIdSecret,
      gmailClientSecretSecret,
    ],
  },
  async (request): Promise<SendReceiptResult> => {
    const clinicId = await requireClinic(request);
    const data = request.data ?? {};

    const patientId = cleanString(data.patientId, 128);
    const fileName = cleanString(data.fileName, 200) || "receipt.pdf";
    const amount = cleanString(data.amount, 40);
    const clinicName = cleanString(data.clinicName, 120);
    const invoice = cleanString(data.invoice, 60);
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
      // A channel refusing is reported in the result, not thrown: one dead
      // channel must not hide a receipt the other one delivered. Only a bad
      // request or an unreadable patient reaches the catch below.
      return await sendReceiptToPatient({
        clinicId,
        patientId,
        pdf,
        fileName,
        amount,
        clinicName,
        invoice,
      });
    } catch (err) {
      if (err instanceof HttpsError) throw err;
      console.error(
        `[receipt] send failed for ${patientId}: ${(err as Error).message}`,
      );
      throw new HttpsError("internal", "The receipt could not be sent.");
    }
  },
);

/** Kept so the module has a use for admin when tests stub Firestore. */
export type ReceiptTimestamp = admin.firestore.Timestamp;

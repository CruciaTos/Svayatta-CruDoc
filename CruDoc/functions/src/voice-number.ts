import * as admin from "firebase-admin";
import {HttpsError} from "firebase-functions/v2/https";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {decryptProfileField} from "./crypto/profileCipher";

/**
 * A clinic buys its own AI receptionist number from the app.
 *
 *   app ──planPayments{startVoiceNumber}──▶ ₹60 UPI checkout (plan_payments)
 *   paid ──▶ voice_requests/{orderId} {status: "paid"}       (this file)
 *        ──▶ provisionVoiceRequest (functions-admin) takes a pool number,
 *            puts it on the Sarvam agent and writes voice_lines/{aiNumber}
 *        ──▶ the app's Settings → Call forwarding shows the number and
 *            the forwarding steps
 *
 * Super Admin sees every request, its payment and its outcome on the AI
 * phone lines page, and can retry one that failed. When the pool has no free
 * number the request waits (waiting_number) and is served as soon as Super
 * Admin adds numbers.
 */

export const VOICE_REQUESTS = "voice_requests";
export const VOICE_SETTINGS_DOC = "platform_settings/voice_receptionist";
export const DEFAULT_NUMBER_FEE_INR = 60;
export const AI_CALLING_MODULE = "ai_agentic_calling";

export type VoiceRequestStatus = "paid" | "provisioning" | "waiting_number" | "provisioned" | "failed";

/**
 * Requests that block paying again: still on their way to a line, or failed
 * (already paid; Super Admin retries those, the clinic never pays twice).
 */
export const OPEN_REQUEST_STATUSES: readonly VoiceRequestStatus[] =
  ["paid", "provisioning", "waiting_number", "failed"];

/** "+91 98220 22222", "09822022222" or "9822022222" -> "919822022222", else null. */
export function indianDigits(raw: unknown): string | null {
  if (typeof raw !== "string" && typeof raw !== "number") return null;
  let d = String(raw).replace(/\D/g, "").replace(/^0+/, "");
  if (d.length === 10) d = `91${d}`;
  return d.length === 12 && d.startsWith("91") ? d : null;
}

/** The one-time fee for a number, from Super Admin's settings (₹60 unless set). */
export function numberFeeInr(settings: admin.firestore.DocumentData | undefined): number {
  const v = settings?.numberFeeInr;
  return typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 100_000 ? v : DEFAULT_NUMBER_FEE_INR;
}

/**
 * Everything that must hold before the fee is taken: the clinic's plan
 * includes the AI receptionist, it has no line and no request on the way,
 * and the numbers make sense. Returns the order's fields and price.
 */
export async function prepareVoiceNumberOrder(
  db: admin.firestore.Firestore,
  clinicId: string,
  data: Record<string, unknown> | undefined,
): Promise<{amountPaise: number; fields: Record<string, unknown>}> {
  const published = indianDigits(data?.publishedNumber);
  if (!published) {
    throw new HttpsError("invalid-argument", "Enter your clinic's phone number, the one patients call.");
  }
  const rawTransfer = data?.transferNumber;
  let transfer: string | null = null;
  if (rawTransfer !== undefined && rawTransfer !== null && rawTransfer !== "") {
    transfer = indianDigits(rawTransfer);
    if (!transfer) throw new HttpsError("invalid-argument", "The reception number isn't an Indian phone number.");
    if (transfer === published) {
      throw new HttpsError("invalid-argument",
        "Use a different number for reception: calls to your clinic number will go to the AI.");
    }
  }

  const [owner, settings, lines, requests, taken] = await Promise.all([
    db.collection("users").doc(clinicId).get(),
    db.doc(VOICE_SETTINGS_DOC).get(),
    db.collection("voice_lines").where("doctorId", "==", clinicId).get(),
    db.collection(VOICE_REQUESTS).where("clinicId", "==", clinicId).get(),
    db.collection("voice_lines").where("publishedNumber", "==", published).get(),
  ]);
  const modules = Array.isArray(owner.data()?.enabledModules) ?
    (owner.data()?.enabledModules as unknown[]).map((m) => String(m).toLowerCase()) : [];
  if (!modules.includes(AI_CALLING_MODULE)) {
    throw new HttpsError("failed-precondition",
      "Your plan doesn't include the AI phone receptionist yet. Add it from Plans first.");
  }
  if (lines.docs.some((d) => d.data().released !== true)) {
    throw new HttpsError("already-exists", "Your clinic already has an AI number.");
  }
  if (requests.docs.some((d) => OPEN_REQUEST_STATUSES.includes(d.data().status))) {
    throw new HttpsError("already-exists", "Your AI number is already being set up.");
  }
  if (taken.docs.some((d) => d.data().released !== true)) {
    throw new HttpsError("already-exists",
      "That phone number already forwards to another AI line. Contact CruDoc support.");
  }

  const fee = numberFeeInr(settings.data());
  return {
    amountPaise: fee * 100,
    fields: {kind: "voice_number", clinicId, publishedNumber: published, transferNumber: transfer, modules: []},
  };
}

export const voiceRequestRef = (orderId: string) =>
  admin.firestore().collection(VOICE_REQUESTS).doc(orderId);

/**
 * Records a paid number order, inside the settling transaction (after all
 * its reads, [existing] being one of them): a receipt, and the request that
 * provisionVoiceRequest turns into a line. Once per order however often it
 * runs; returns the receipt id, or "" when it was already recorded.
 */
export function settleVoiceNumber(
  tx: admin.firestore.Transaction,
  orderId: string,
  order: admin.firestore.DocumentData,
  user: admin.firestore.DocumentData,
  existing: admin.firestore.DocumentSnapshot,
  utr: string,
  receipt: Record<string, unknown>,
): string {
  if (existing.exists) return "";
  const uid = String(order.doctorId);
  const clinicId = String(order.clinicId || uid);
  const transactionId =
    `TXN_${Date.now()}_${Math.random().toString(36).slice(2, 8).toUpperCase()}`;
  const amountInr = order.amountPaise / 100;
  tx.set(admin.firestore().collection("payment_transactions").doc(transactionId), {
    transactionId,
    doctorId: uid,
    doctorEmail: String(user.email ?? ""),
    doctorName: decryptProfileField(user.name, uid) ||
      decryptProfileField(user.displayName, uid) || "Doctor",
    amount: amountInr,
    currency: "INR",
    paymentMethod: "UPI",
    transactionReference: utr,
    kind: "voice_number",
    clinicId,
    activatedModules: [],
    addedModules: [],
    renewedModules: [],
    status: "success",
    timestamp: Timestamp.now(),
    ...receipt,
  });
  tx.set(existing.ref, {
    orderId,
    clinicId,
    doctorId: uid,
    publishedNumber: order.publishedNumber,
    transferNumber: order.transferNumber ?? null,
    amountPaise: order.amountPaise,
    amountInr,
    transactionId,
    utr,
    gateway: String(receipt.gateway ?? ""),
    status: "paid" as VoiceRequestStatus,
    aiNumber: null,
    error: null,
    attempts: 0,
    paidAt: FieldValue.serverTimestamp(),
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  return transactionId;
}

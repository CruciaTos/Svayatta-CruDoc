import {FieldValue} from "firebase-admin/firestore";
import {getDb} from "../whatsapp/db";

/**
 * Where a clinic's online payments live, and the only status changes a
 * payment request may make. The clinic id is the owner's uid.
 *
 *   clinics/{id}/private/razorpay          server only: key id, sealed secrets
 *   clinics/{id}/online_payments/razorpay  what the app shows; no secrets
 *   clinics/{id}/payment_requests/{rid}    one QR or payment link
 */

export type RequestStatus = "waiting" | "paid" | "cancelled" | "expired";

export interface Payment {
  paymentId?: string;
  method?: string;
  /** What Razorpay kept, tax included. */
  feePaise?: number;
}

/** The fee on a Razorpay payment entity, when there is one. */
export function feeOf(
  entity: Record<string, unknown> | undefined,
): number | undefined {
  const fee = entity?.fee;
  return typeof fee === "number" && Number.isInteger(fee) && fee > 0 ?
    fee : undefined;
}

const METHODS = ["upi", "card", "netbanking", "wallet"];

/** Safe to use as a Firestore document id. */
export const DOC_ID = /^[A-Za-z0-9_-]{1,128}$/;

export function clinicDocs(clinicId: string) {
  const clinic = getDb().collection("clinics").doc(clinicId);
  return {
    secret: clinic.collection("private").doc("razorpay"),
    status: clinic.collection("online_payments").doc("razorpay"),
    requests: clinic.collection("payment_requests"),
  };
}

export function requestRef(clinicId: string, requestId: string) {
  return clinicDocs(clinicId).requests.doc(requestId);
}

/**
 * Records money that arrived. A paid request is never touched again (events
 * repeat); one already marked expired or cancelled still becomes paid.
 */
export async function markPaid(
  clinicId: string,
  requestId: string,
  payment: Payment,
): Promise<void> {
  const ref = requestRef(clinicId, requestId);
  await getDb().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists || snap.data()?.status === "paid") return;
    tx.update(ref, {
      status: "paid",
      // The app asks for paid ones with applied == false.
      applied: false,
      paidAt: FieldValue.serverTimestamp(),
      ...(payment.paymentId ? {paymentId: payment.paymentId} : {}),
      ...(payment.method && METHODS.includes(payment.method) ?
        {method: payment.method} : {}),
      ...(payment.feePaise ? {feePaise: payment.feePaise} : {}),
    });
  });
}

/** Closes a waiting request and returns the status it ends up with. */
export async function closeIfWaiting(
  clinicId: string,
  requestId: string,
  status: "cancelled" | "expired",
): Promise<RequestStatus> {
  const ref = requestRef(clinicId, requestId);
  return getDb().runTransaction(async (tx) => {
    const current = (await tx.get(ref)).data()?.status as RequestStatus;
    if (current !== "waiting") return current;
    tx.update(ref, {status});
    return status;
  });
}

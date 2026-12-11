import * as admin from "firebase-admin";
import {getDb} from "../whatsapp/db";
import {notify} from "../notify/guard";
import {decryptField, PatientKeyring} from "../crypto/patientCipher";
import {firstNameOf} from "../whatsapp/format";
import {REQUESTS_COLLECTION, THREADS_COLLECTION} from "./config";

/** Small Firestore helpers shared by the endpoint, the sweep and the reply handler. */

export function requestRef(id: string) {
  return getDb().collection(REQUESTS_COLLECTION).doc(id);
}

export function threadRef(phone: string) {
  return getDb().collection(THREADS_COLLECTION).doc(phone);
}

export function stamp(): admin.firestore.FieldValue {
  return admin.firestore.FieldValue.serverTimestamp();
}

/**
 * Closes every open conversation for a request. Threads are keyed by phone,
 * which the request does not hold (it is encrypted patient data), so they are
 * found by request id.
 */
export async function deleteThreadsFor(requestId: string): Promise<void> {
  const snap = await getDb().collection(THREADS_COLLECTION)
    .where("requestId", "==", requestId).get();
  for (const doc of snap.docs) await doc.ref.delete();
}

/** What the clinic is told, per reason. [name] is the patient's first name (the clinic chose to see names in pushes). */
function clinicBody(reason: string, name: string): string {
  const who = name || "A patient";
  switch (reason) {
  case "patient_declined":
    return `${who} declined their follow-up. Open to call them.`;
  case "no_free_slot":
    return `${who} could not be booked for their follow-up. Open to call them.`;
  case "send_failed":
  case "send_rejected":
    return `The follow-up message to ${name || "a patient"} could not be sent. Open to call them.`;
  default:
    return `${who} did not pick a follow-up time. Open to call them.`;
  }
}

/** The patient's first name, or "" when it can't be read: the push then says "A patient". */
async function patientFirstName(
  clinicId: string,
  patientId: unknown,
): Promise<string> {
  try {
    if (typeof patientId !== "string" || !patientId) return "";
    const snap = await getDb().collection("patients").doc(patientId).get();
    const p = snap.data();
    if (!p) return "";
    const dek = await new PatientKeyring(getDb()).dekFor(clinicId);
    const plain = (v: unknown) => decryptField(v, dek) ?? "";
    return firstNameOf({
      firstName: plain(p.firstName),
      lastName: plain(p.lastName),
      fullName: plain(p.fullName),
    });
  } catch {
    return "";
  }
}

/**
 * Hands a request to the clinic. The app lists
 * `followup_requests where status == needs_clinic` in its notification
 * screen (with `needsClinicReason`), and the clinic owner gets one push per
 * request. The push is best-effort: it can never break the booking flow.
 */
export async function markNeedsClinic(
  requestId: string,
  reason: string,
): Promise<void> {
  await requestRef(requestId).update({
    status: "needs_clinic",
    needsClinicReason: reason,
    updatedAt: stamp(),
  });
  await deleteThreadsFor(requestId);
  try {
    const doc = await requestRef(requestId).get();
    const clinicId = doc.data()?.doctorId;
    if (typeof clinicId !== "string" || !clinicId) return;
    const name = await patientFirstName(clinicId, doc.data()?.patientId);
    await notify({
      uid: clinicId,
      key: `followup_clinic_${requestId}`,
      type: "followup",
      title: "A follow-up needs you",
      body: clinicBody(reason, name),
      data: {type: "followup", id: requestId},
      channelId: "tasks",
      queueIfHeld: true,
    });
  } catch (e) {
    console.error("[followups] clinic push failed", e);
  }
}

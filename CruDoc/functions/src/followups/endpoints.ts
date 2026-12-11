import {CallableRequest, HttpsError, onCall} from "firebase-functions/v2/https";
import {onSchedule} from "firebase-functions/v2/scheduler";
import * as admin from "firebase-admin";
import {rejectSuperAdmin} from "../clinic-app-guard";
import {loadCaller, requirePerm} from "../clinic";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {localDateOf} from "../voice/schedule";
import {getDb} from "../whatsapp/db";
import {askOnFor, checkTargetDate} from "./slots";
import {deleteThreadsFor, requestRef, stamp} from "./store";
import {runFollowUpSweep} from "./sweep";

/**
 * Follow-up booking over WhatsApp: the callable the app uses when a visit note
 * names a follow-up date, and the daily sweep that asks the patient.
 * The reply handling lives in reply.ts, called from the WhatsApp webhook.
 */

const REGION = "asia-south1";

export interface ScheduleFollowUpResult {
  status: string;
  askOn: string | null;
}

function text(v: unknown, max = 128): string {
  return typeof v === "string" ? v.trim().slice(0, max) : "";
}

/**
 * The callable's logic, separate from onCall so tests can drive it with a fake
 * request and a clock.
 *
 * Authorisation: the patient's clinic is read from the patient record, and the
 * caller must be an active member of that clinic with the `schedule`
 * permission (loadCaller is the same check the other clinic callables use).
 * A patient in another clinic therefore answers permission-denied.
 */
export async function scheduleFollowUpImpl(
  request: Pick<CallableRequest, "auth" | "data">,
  now: Date = new Date(),
): Promise<ScheduleFollowUpResult> {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  rejectSuperAdmin(request as CallableRequest);

  const db = getDb();
  const me = (await db.collection("users").doc(uid).get()).data() ?? {};
  rejectSuperAdmin(request as CallableRequest, me);

  const data = (request.data || {}) as Record<string, unknown>;
  const patientId = text(data.patientId);
  const visitId = text(data.visitId);
  if (!patientId || !visitId || patientId.includes("/") || visitId.includes("/")) {
    throw new HttpsError("invalid-argument", "patientId and visitId are required.");
  }
  if (typeof data.enabled !== "boolean") {
    throw new HttpsError("invalid-argument", "enabled must be true or false.");
  }
  const enabled = data.enabled;

  const patientSnap = await db.collection("patients").doc(patientId).get();
  const patient = patientSnap.data();
  if (!patientSnap.exists || !patient || patient.isDeleted === true ||
    typeof patient.doctorId !== "string" || !patient.doctorId) {
    throw new HttpsError("invalid-argument", "Patient not found.");
  }
  const clinicId = patient.doctorId;

  const caller = await loadCaller(request, clinicId);
  requirePerm(caller, "schedule");

  const today = localDateOf(now);
  const ref = requestRef(visitId);
  const existingSnap = await ref.get();
  const existing = existingSnap.data();
  if (existing && existing.doctorId !== clinicId) {
    throw new HttpsError("permission-denied", "That visit belongs to another clinic.");
  }

  // ---- switching it off ------------------------------------------------
  if (!enabled) {
    if (!existing) return {status: "cancelled", askOn: null};
    if (existing.status === "booked") {
      return {status: "booked", askOn: existing.askOn ?? null};
    }
    if (existing.status !== "cancelled") {
      await ref.update({status: "cancelled", updatedAt: stamp()});
      await deleteThreadsFor(visitId);
    }
    return {status: "cancelled", askOn: null};
  }

  // ---- switching it on -------------------------------------------------
  const check = checkTargetDate(data.targetDate, today);
  if (!check.ok) {
    // Too close to ask five days ahead and still book: nothing is written.
    if (check.reason === "too_soon") return {status: "too_soon", askOn: null};
    throw new HttpsError(
      "invalid-argument",
      check.reason === "too_far" ?
        "targetDate is too far ahead." :
        "targetDate must be a real date, YYYY-MM-DD.",
    );
  }
  const targetDate = check.date;
  const askOn = askOnFor(targetDate, today);

  // Attending doctor: the visit's own, if the visit has synced, else the caller.
  const visit = (await db.collection("appointments").doc(visitId).get()).data();
  if (visit && typeof visit.doctorId === "string" && visit.doctorId !== clinicId) {
    throw new HttpsError("invalid-argument", "That visit belongs to another clinic.");
  }
  const attending = visit && typeof visit.attendingDoctorUid === "string" &&
    visit.attendingDoctorUid ? visit.attendingDoctorUid : uid;

  let resetThread = false;
  const result = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const cur = snap.data();

    if (!snap.exists || !cur) {
      tx.set(ref, {
        doctorId: clinicId,
        attendingDoctorUid: attending,
        patientId,
        visitId,
        targetDate,
        askOn,
        status: "pending",
        createdByUid: uid,
        createdAt: stamp(),
        updatedAt: stamp(),
        unresolvedReplies: 0,
      });
      return {status: "pending", askOn};
    }

    if (cur.status === "booked") {
      return {status: "booked", askOn: (cur.askOn as string) ?? null};
    }
    const live = cur.status === "pending" || cur.status === "asking" ||
      cur.status === "asked";
    if (live && cur.targetDate === targetDate) {
      return {status: String(cur.status), askOn: (cur.askOn as string) ?? askOn};
    }

    // A changed date, or a request that had ended and is switched on again,
    // starts over: the patient is asked afresh for the new day.
    tx.update(ref, {
      attendingDoctorUid: attending,
      patientId,
      targetDate,
      askOn,
      status: "pending",
      unresolvedReplies: 0,
      askAttempts: 0,
      askedAt: admin.firestore.FieldValue.delete(),
      claimedAtMs: admin.firestore.FieldValue.delete(),
      needsClinicReason: admin.firestore.FieldValue.delete(),
      clinicHandledAt: admin.firestore.FieldValue.delete(),
      lastSkipReason: admin.firestore.FieldValue.delete(),
      updatedAt: stamp(),
    });
    resetThread = true;
    return {status: "pending", askOn};
  });
  if (resetThread) await deleteThreadsFor(visitId);
  return result;
}

/**
 * The app calls this when a visit note names a follow-up date (or the doctor
 * removes it). Idempotent: one request per visit.
 */
export const scheduleFollowUp = onCall({region: REGION}, async (request) => {
  return scheduleFollowUpImpl(request);
});

/**
 * Asks patients for a follow-up time, every day at 11:00 IST. One run at a
 * time and no retries: a second overlapping run would only race the first
 * (the per-request claim would catch it, but not racing is cheaper). Needs the
 * pepper to read patient names and phones; sending goes through the outbox,
 * whose own worker holds the WhatsApp token.
 */
export const sendFollowUpSlotRequests = onSchedule(
  {
    schedule: "0 11 * * *",
    timeZone: "Asia/Kolkata",
    region: REGION,
    maxInstances: 1,
    timeoutSeconds: 540,
    memory: "512MiB",
    retryCount: 0,
    secrets: [patientKekPepperSecret],
  },
  async () => {
    await runFollowUpSweep();
  },
);


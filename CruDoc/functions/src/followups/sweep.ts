import * as admin from "firebase-admin";
import {getDb} from "../whatsapp/db";
import {
  CLINIC_TIME_ZONE, firstNameOf, formatDate, normalisePhone,
} from "../whatsapp/format";
import {filterOptedOut} from "../whatsapp/optouts";
import {enqueueWhatsApp} from "../whatsapp/outbox";
import {assessDoctor} from "../whatsapp/reminders";
import {FOLLOWUP_SLOT_REQUEST} from "../whatsapp/templates";
import {decryptField, PatientKeyring} from "../crypto/patientCipher";
import {addDays, localDateOf} from "../voice/schedule";
import {loadFreeTimes} from "./availability";
import {
  MAX_ASK_ATTEMPTS, MAX_ASKS_PER_CLINIC, REQUESTS_COLLECTION, STALE_CLAIM_MS,
  THREADS_COLLECTION,
} from "./config";
import {instantOf} from "./slots";
import {deleteThreadsFor, markNeedsClinic, requestRef, stamp, threadRef} from "./store";

/**
 * The daily sweep that asks patients which time they want for a follow-up.
 *
 * A request (src/followups/endpoints.ts) is ready when its askOn date has come
 * and the follow-up date is still ahead. Each ready request is claimed in a
 * transaction (pending -> asking) so two overlapping runs cannot both send,
 * then sent through the WhatsApp outbox, which already handles the clinic's
 * own number, the shared number, retries, and waiting for Meta to approve the
 * template. "asked" therefore means "handed to the outbox"; the outbox row is
 * deduplicated on (visit, follow-up date), so even a crash between the send
 * and the status write cannot make the patient receive two.
 *
 * Nothing here logs a name, a phone or message text: ids and reasons only.
 */

export class FollowUpSendError extends Error {
  constructor(message: string, readonly permanent: boolean) {
    super(message);
    this.name = "FollowUpSendError";
  }
}

export interface AskArgs {
  clinicId: string;
  patientId: string;
  visitId: string;
  targetDate: string;
  toPhone: string;
  params: Record<string, string>;
}

export interface SweepDeps {
  now?: Date;
  /** Throws FollowUpSendError; a plain Error counts as transient. */
  sendAsk?: (args: AskArgs) => Promise<void>;
  keyring?: {dekFor(clinicId: string): Promise<Buffer | null>};
  loadFreeTimes?: typeof loadFreeTimes;
}

export interface FollowUpSweepSummary {
  considered: number;
  asked: number;
  expired: number;
  needsClinic: number;
  failed: number;
  skipped: Record<string, number>;
}

async function defaultSendAsk(args: AskArgs): Promise<void> {
  try {
    await enqueueWhatsApp({
      doctorId: args.clinicId,
      toPhone: args.toPhone,
      templateKey: FOLLOWUP_SLOT_REQUEST.key,
      params: args.params,
      kind: "followup",
      patientId: args.patientId,
      dedupeKey: `followup_${args.visitId}_${args.targetDate}`,
    });
  } catch (err) {
    // A missing template parameter will not fix itself; anything else might.
    const permanent = /is missing:/.test((err as Error)?.message || "");
    throw new FollowUpSendError("could not queue the ask", permanent);
  }
}

/** "Dr Mehta" for "Mehta" or "Dr. Mehta"; the neutral fallback is left alone. */
export function doctorLabel(name: string): string {
  const n = name.trim();
  if (!n || n === "your doctor" || /^dr\b\.?\s/i.test(n)) return n || "your doctor";
  return `Dr ${n}`;
}

export async function runFollowUpSweep(
  deps: SweepDeps = {},
): Promise<FollowUpSweepSummary> {
  const now = deps.now ?? new Date();
  const today = localDateOf(now);
  const tomorrow = addDays(today, 1);
  const db = getDb();
  const sendAsk = deps.sendAsk ?? defaultSendAsk;
  const freeTimesOf = deps.loadFreeTimes ?? loadFreeTimes;
  const keyring = deps.keyring ?? new PatientKeyring(db);

  const summary: FollowUpSweepSummary = {
    considered: 0, asked: 0, expired: 0, needsClinic: 0, failed: 0, skipped: {},
  };
  const skip = (reason: string) => {
    summary.skipped[reason] = (summary.skipped[reason] || 0) + 1;
  };

  // One equality-style filter: no composite index. The date tests run here.
  const snap = await db.collection(REQUESTS_COLLECTION)
    .where("status", "in", ["pending", "asking", "asked"]).get();

  const byClinic = new Map<string, admin.firestore.QueryDocumentSnapshot[]>();
  for (const doc of snap.docs) {
    const d = doc.data();
    const target = String(d.targetDate || "");

    if (target < today) {
      await doc.ref.update({
        status: "expired", updatedAt: stamp(),
      });
      await deleteThreadsFor(doc.id);
      summary.expired++;
      continue;
    }

    const claimedAt = Number(d.claimedAtMs || 0);
    const stale = d.status === "asking" &&
      claimedAt < now.getTime() - STALE_CLAIM_MS;
    if (d.status !== "pending" && !stale) continue;
    if (String(d.askOn || "") > today || target < tomorrow) continue;

    const clinicId = String(d.doctorId || "");
    if (!clinicId) continue;
    const list = byClinic.get(clinicId) ?? [];
    list.push(doc);
    byClinic.set(clinicId, list);
  }

  const recordSkip = async (
    doc: admin.firestore.QueryDocumentSnapshot, reason: string,
  ) => {
    skip(reason);
    if (doc.data().lastSkipReason === reason) return;
    await doc.ref.update({
      lastSkipReason: reason,
      lastSkipAt: admin.firestore.Timestamp.fromDate(now),
    });
  };

  for (const [clinicId, docs] of byClinic) {
    docs.sort((a, b) =>
      String(a.data().askOn).localeCompare(String(b.data().askOn)));
    summary.considered += docs.length;

    const userSnap = await db.collection("users").doc(clinicId).get();
    const userData = userSnap.exists ? userSnap.data() : undefined;
    // Own switch, like recalls: follow-ups do not depend on the day-before
    // reminders being on.
    const profile = assessDoctor(clinicId, userData, false);
    if (!profile.eligible) {
      for (const doc of docs) await recordSkip(doc, profile.reason || "not_eligible");
      continue;
    }

    let dek: Buffer | null = null;
    try {
      dek = await keyring.dekFor(clinicId);
    } catch (err) {
      console.error(
        `[followups] cannot unwrap the key for ${clinicId}: ${(err as Error).message}`,
      );
    }

    let asked = 0;
    for (const doc of docs) {
      const d = doc.data();
      if (asked >= MAX_ASKS_PER_CLINIC) {
        await recordSkip(doc, "over_clinic_cap");
        continue;
      }

      const patientSnap = await db.collection("patients")
        .doc(String(d.patientId || "-")).get();
      const patient = patientSnap.exists ? patientSnap.data() : undefined;
      if (!patient || patient.doctorId !== clinicId || patient.isDeleted === true) {
        await recordSkip(doc, "no_patient");
        continue;
      }
      const plain = (v: unknown) => decryptField(v, dek) ?? "";
      const phone = normalisePhone(plain(patient.phone));
      if (!phone) {
        await recordSkip(doc, "no_phone");
        continue;
      }
      const firstName = firstNameOf({
        firstName: plain(patient.firstName),
        lastName: plain(patient.lastName),
        fullName: plain(patient.fullName),
      });
      if (!firstName) {
        await recordSkip(doc, "no_patient_name");
        continue;
      }
      if (patient.remindersOptOut === true) {
        await recordSkip(doc, "opted_out");
        continue;
      }
      if ((await filterOptedOut([phone])).has(phone)) {
        await recordSkip(doc, "opted_out");
        continue;
      }

      // One open conversation per phone: a second patient on the same number
      // (a family) waits until the first is settled.
      const open = await threadRef(phone).get();
      if (open.exists && open.data()?.requestId !== doc.id) {
        const other = await requestRef(String(open.data()?.requestId)).get();
        if (other.exists && other.data()?.status === "asked" &&
          String(other.data()?.targetDate || "") >= tomorrow) {
          await recordSkip(doc, "phone_busy");
          continue;
        }
      }

      const attending = String(d.attendingDoctorUid || clinicId);
      const free = await freeTimesOf(clinicId, attending, String(d.targetDate), now);
      if (!free.times.length) {
        await markNeedsClinic(doc.id, "no_free_slot");
        summary.needsClinic++;
        continue;
      }

      let doctorName = profile.doctorName;
      if (attending !== clinicId) {
        const a = await db.collection("users").doc(attending).get();
        const ap = assessDoctor(attending, a.exists ? a.data() : undefined, false);
        if (ap.doctorName) doctorName = ap.doctorName;
      }

      // Claim: pending (or a crashed claim gone stale) -> asking.
      const claimed = await db.runTransaction(async (tx) => {
        const fresh = await tx.get(doc.ref);
        const f = fresh.data();
        if (!fresh.exists || !f) return false;
        const isStale = f.status === "asking" &&
          Number(f.claimedAtMs || 0) < now.getTime() - STALE_CLAIM_MS;
        if (f.status !== "pending" && !isStale) return false;
        tx.update(doc.ref, {
          status: "asking", claimedAtMs: now.getTime(), updatedAt: stamp(),
        });
        return true;
      });
      if (!claimed) {
        skip("already_claimed");
        continue;
      }

      const attempts = Number(d.askAttempts || 0) + 1;
      try {
        await sendAsk({
          clinicId,
          patientId: String(d.patientId),
          visitId: doc.id,
          targetDate: String(d.targetDate),
          toPhone: phone,
          params: {
            patientFirstName: firstName,
            clinicName: profile.clinicName,
            doctorName: doctorLabel(doctorName),
            date: formatDate(instantOf(String(d.targetDate), "12:00"), CLINIC_TIME_ZONE),
          },
        });
      } catch (err) {
        const permanent = err instanceof FollowUpSendError && err.permanent;
        console.error(
          `[followups] ask failed for ${doc.id}: ${permanent ? "permanent" : "transient"}`,
        );
        summary.failed++;
        if (permanent || attempts >= MAX_ASK_ATTEMPTS) {
          await doc.ref.update({askAttempts: attempts});
          await markNeedsClinic(doc.id, permanent ? "send_rejected" : "send_failed");
          summary.needsClinic++;
        } else {
          await doc.ref.update({
            status: "pending", askAttempts: attempts, updatedAt: stamp(),
          });
        }
        continue;
      }

      await db.collection(THREADS_COLLECTION).doc(phone).set({
        requestId: doc.id,
        doctorId: clinicId,
        openedAt: admin.firestore.Timestamp.fromDate(now),
      });
      await doc.ref.update({
        status: "asked",
        askedAt: admin.firestore.Timestamp.fromDate(now),
        askAttempts: attempts,
        lastSkipReason: admin.firestore.FieldValue.delete(),
        updatedAt: stamp(),
      });
      asked++;
      summary.asked++;
    }
  }

  console.log(
    `[followups] sweep: considered ${summary.considered}, asked ${summary.asked}, ` +
    `expired ${summary.expired}, needs_clinic ${summary.needsClinic}, ` +
    `failed ${summary.failed}, skipped ${JSON.stringify(summary.skipped)}`,
  );
  return summary;
}

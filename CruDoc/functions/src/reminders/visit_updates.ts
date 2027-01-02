import * as admin from "firebase-admin";
import {getDb} from "../whatsapp/db";
import {
  CLINIC_TIME_ZONE, firstNameOf, formatDate, formatTime, istDateKey,
  normalisePhone,
} from "../whatsapp/format";
import {filterOptedOut} from "../whatsapp/optouts";
import {getConfig, WhatsAppConfig} from "../whatsapp/config";
import {recordApiUsage} from "../api-usage";
import {assessDoctor, DoctorProfile} from "../whatsapp/reminders";
import {sendTemplateMessage} from "../whatsapp/send";
import {readVisit, VISIT_COLLECTIONS, visitWrittenMs} from "../whatsapp/visits";
import {
  APPOINTMENT_REMINDER, TemplateSpec, VISIT_BOOKED, VISIT_CANCELLED,
  VISIT_MOVED, VISIT_ON_THE_WAY,
} from "../whatsapp/templates";
import {decryptField, PatientKeyring} from "../crypto/patientCipher";
import {
  buildClinicContext, deliver, logSkip, reminderWentOut, Rendered,
} from "./deliver";
import {readSettings, ReminderSettings, VisitKind, visitEmail} from "./settings";

/**
 * Tells the patient when their visit is booked, moved or cancelled, and when
 * the doctor sets off for a home visit.
 *
 * Off until the clinic turns on "Visit updates" (`visitUpdatesEnabled`), with
 * one exception: a patient who has already been told a time by us (the
 * evening reminder, say) is told the new one when the visit moves, as long as
 * reminders are on. Otherwise our own message is what sends them to the
 * clinic at the wrong hour.
 *
 * Another exception: a visit an urgent patient pushed back a long way
 * (`movedByDelay`). The app asks for that message unless the clinic chose to
 * send those itself, so it goes whatever these two switches say.
 *
 * What makes this safe to run on every write to a visit:
 *
 *  - It waits SETTLE_MS and reads the visit again. A visit that changed in
 *    the meantime (the app's 7-second Undo, a second drag) is left to that
 *    later write.
 *  - It compares the visit with what the patient was last told, not with the
 *    write before it. So a move that was undone says nothing, and two quick
 *    moves are one message. That is kept in
 *    clinics/{clinicId}/visit_notices/{visitId}, which holds times and flags
 *    only and which no client can read.
 *  - Restored, imported and backdated visits are not news (see BOOKED_MAX_AGE).
 */

/** Longer than the app's 7-second Undo, with room for the sync. */
export const SETTLE_MS = 20_000;

/** A visit written later than this after it was made is a restore, not news. */
const BOOKED_MAX_AGE_MS = 48 * 60 * 60 * 1000;

/** Between a failed send and the one retry. No sweep comes back for these. */
const RETRY_MS = 10_000;

/** Nobody needs a message about a visit that is about to start. */
const MIN_LEAD_MS = 10 * 60 * 1000;

/** "On the way" that reaches us later than this is no longer true. */
const TRAVEL_MAX_AGE_MS = 30 * 60 * 1000;

export const VISIT_NOTICES = "visit_notices";

export type VisitNoticeOutcome =
  "sent" | "queued" | "failed" | "skipped" | "already_handled" | "ignored" |
  "superseded";

export interface VisitNoticeDeps {
  now?: () => Date;
  wait?: (ms: number) => Promise<void>;
  keyring?: PatientKeyring;
  /**
   * When the state in `before` was written, or for a new visit when it was
   * created. Orders two events that arrive the wrong way round.
   */
  asOfMs?: number;
}

type Doc = admin.firestore.DocumentData | undefined;

/** scheduled, cancelled, gone (deleted), or whatever else the app set. */
interface VisitShape {
  startMs: number | null;
  status: string;
}

/** What the patient was last told, or would believe if never told. */
interface Told extends VisitShape {
  /** We messaged them this ourselves. */
  told: boolean;
  /** Counts messages, so going back to an earlier time can be told again. */
  seq: number;
  asOfMs: number;
  /** That was about a delay, so putting it right ignores the switches too. */
  byDelay?: boolean;
  /** A change is waiting to settle; `startMs` is from before the first one. */
  pending: boolean;
}

const NEW = "new";
const GONE = "gone";

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

function msOf(value: unknown): number | null {
  const ms = (value as admin.firestore.Timestamp | undefined)?.toMillis?.() ??
    (typeof value === "number" ? value : null);
  return ms !== null && Number.isFinite(ms) ? ms : null;
}

function shapeOf(data: Doc, missing: string): VisitShape {
  if (!data) return {startMs: null, status: missing};
  const status = String(data.status || "scheduled");
  // Curo and the receptionist cancel a visit by marking it both. That is a
  // cancellation; a deleted one is only a mistake being cleared away.
  if (data.isDeleted === true && status !== "cancelled") {
    return {startMs: null, status: GONE};
  }
  return {startMs: patientStartMs(data), status};
}

/**
 * An urgent patient pushed this visit back and the clinic chose not to have
 * us message about it (`quietStart`). Any later move makes it stale.
 */
function movedQuietly(data: Doc): boolean {
  const start = msOf(data?.scheduledStart);
  return start !== null && msOf(data?.quietStart) === start &&
    msOf(data?.givenStart) !== null;
}

/**
 * An urgent patient pushed this visit back and we are to tell the patient:
 * `quietStart` is the visit's time, with no other time they still go by.
 */
function movedByDelay(data: Doc): boolean {
  const start = msOf(data?.scheduledStart);
  return start !== null && msOf(data?.quietStart) === start &&
    msOf(data?.givenStart) === null;
}

/** The time the patient goes by, which a quiet move leaves as it was. */
function patientStartMs(data: Doc): number | null {
  return movedQuietly(data) ? msOf(data?.givenStart) :
    msOf(data?.scheduledStart);
}

const same = (a: VisitShape, b: VisitShape) =>
  a.startMs === b.startMs && a.status === b.status;

/** What to tell a patient who believes `told`, or null for nothing. */
export function decideNotice(
  told: Pick<Told, "startMs" | "status" | "told">,
  visit: VisitShape,
  nowMs: number,
): "booked" | "moved" | "cancelled" | null {
  if (visit.status === "scheduled") {
    if (visit.startMs === null || visit.startMs < nowMs + MIN_LEAD_MS) {
      return null;
    }
    if ([NEW, GONE, "cancelled"].includes(told.status)) return "booked";
    return visit.startMs === told.startMs ? null : "moved";
  }
  const stillExpected = told.status === "scheduled" &&
    told.startMs !== null && told.startMs > nowMs;
  if (!stillExpected) return null;
  if (visit.status === "cancelled") return "cancelled";
  // Deleting is how a mistaken booking is removed. Only someone we told
  // about it needs to hear it is off.
  if (visit.status === GONE && told.told) return "cancelled";
  return null;
}

/**
 * Whether Meta has approved the four visit templates. Until then sending one
 * fails, and a failed WhatsApp would cost the patient the email as well, since
 * a queued message counts as handled.
 */
function visitTemplatesApproved(): boolean {
  return (process.env.WHATSAPP_VISIT_TEMPLATES || "").trim() === "approved";
}

const VISIT_TEMPLATES: Record<VisitKind, TemplateSpec> = {
  booked: VISIT_BOOKED,
  moved: VISIT_MOVED,
  cancelled: VISIT_CANCELLED,
  on_the_way: VISIT_ON_THE_WAY,
};

function whatsappFor(
  kind: VisitKind,
  clinicId: string,
  phone: string | null,
  params: Record<string, string>,
): Rendered["whatsapp"] {
  // The reminder template states the date and time, which is what someone
  // whose visit moved needs. It says nothing true about the other three.
  const spec = visitTemplatesApproved() ? VISIT_TEMPLATES[kind] :
    kind === "moved" ? APPOINTMENT_REMINDER : null;
  if (!spec) return null;

  let shared: WhatsAppConfig | null = null;
  try {
    shared = getConfig();
  } catch (_) {
    // No shared number: deliver() queues it for the clinic's own.
  }
  if (!shared || !phone) return {templateKey: spec.key, params};
  const config = shared;
  return {
    templateKey: spec.key,
    params,
    // Straight from the shared number, like the reminder this may correct.
    // A refusal is known at once, so the email can still go instead.
    direct: async () => {
      try {
        await sendTemplateMessage({to: phone, spec, config, params});
      } catch (err) {
        await recordApiUsage(clinicId, "whatsapp", spec.key, {error: true});
        throw err;
      }
      await recordApiUsage(clinicId, "whatsapp", spec.key);
      return "sent";
    },
  };
}

interface Clinic {
  id: string;
  userData: Doc;
  profile: DoctorProfile;
  settings: ReminderSettings;
}

async function loadClinic(clinicId: string): Promise<Clinic | null> {
  if (!clinicId) return null;
  const snap = await getDb().collection("users").doc(clinicId).get();
  const userData = snap.exists ? snap.data() : undefined;
  const profile = assessDoctor(clinicId, userData, false);
  if (!profile.eligible) return null;
  return {id: clinicId, userData, profile, settings: readSettings(userData)};
}

/** The name of whoever is seeing the patient, not the clinic's owner. */
async function doctorNameFor(clinic: Clinic, data: Doc): Promise<string> {
  const uid = String(data?.attendingDoctorUid || "");
  if (!uid || uid === clinic.id) return clinic.profile.doctorName;
  const snap = await getDb().collection("users").doc(uid).get();
  return assessDoctor(uid, snap.exists ? snap.data() : undefined, false)
    .doctorName || "your doctor";
}

/** Works out who to tell, writes the message and sends it. */
async function tell(
  clinic: Clinic,
  kind: VisitKind,
  data: admin.firestore.DocumentData,
  about: {refId: string; at: Date; was?: Date; dayKey?: string; attempt?: string},
  deps: VisitNoticeDeps,
): Promise<VisitNoticeOutcome> {
  const db = getDb();
  const dayKey = about.dayKey ?? istDateKey(about.at);
  const patientId = data.patientId ? String(data.patientId) : null;

  let dek: Buffer | null = null;
  try {
    dek = await (deps.keyring ?? new PatientKeyring(db)).dekFor(clinic.id);
  } catch (err) {
    console.error(
      `[visit_updates] cannot unwrap the key for ${clinic.id}: ` +
      `${(err as Error).message}`,
    );
  }
  const plain = (v: unknown) => decryptField(v, dek) ?? "";

  const snap = patientId ?
    await db.collection("patients").doc(patientId).get() : null;
  const patient = snap?.exists ? snap.data() : undefined;
  const firstName = firstNameOf(patient ? {
    firstName: plain(patient.firstName),
    lastName: plain(patient.lastName),
    fullName: plain(patient.fullName),
  } : {fullName: plain(data.patientName || data.walkInName)});
  if (!firstName) {
    await logSkip(
      clinic.id, kind, about.refId, dayKey, patientId, "no_patient_name",
      about.attempt,
    );
    return "skipped";
  }

  const phone = normalisePhone(
    plain(patient?.phone) ||
    plain(data.phone || data.patientPhone || data.walkInPhone),
  );
  const optedOut = patient?.remindersOptOut === true ||
    (!!phone && (await filterOptedOut([phone])).has(phone));

  const doctor = await doctorNameFor(clinic, data);
  const date = formatDate(about.at, CLINIC_TIME_ZONE);
  const time = formatTime(about.at, CLINIC_TIME_ZONE);
  const ctx = await buildClinicContext(
    clinic.id, clinic.userData, clinic.profile.clinicPhone,
  );

  const send = () => deliver(
    ctx,
    {
      patientId,
      phone,
      email: plain(patient?.email).trim().toLowerCase() || null,
      optedOut,
    },
    kind,
    {
      refId: about.refId,
      dayKey,
      attempt: about.attempt,
      whatsapp: whatsappFor(kind, clinic.id, phone, {
        patientFirstName: firstName,
        clinicName: clinic.profile.clinicName,
        doctorName: doctor,
        date,
        time,
        clinicPhone: clinic.profile.clinicPhone || "",
      }),
      email: visitEmail(kind, {
        patient: firstName,
        date,
        time,
        clinic: clinic.profile.clinicName,
        doctor,
        was: about.was &&
          `${formatDate(about.was, CLINIC_TIME_ZONE)} at ` +
          formatTime(about.was, CLINIC_TIME_ZONE),
      }),
    },
  );
  let result = await send();
  if (result.status === "failed") {
    await (deps.wait ?? sleep)(RETRY_MS);
    result = await send();
  }
  return result.status;
}

/**
 * One write to one visit. `before` and `after` are the raw documents either
 * side of it.
 */
export async function noticeVisitChange(
  visitId: string,
  collection: string,
  before: Doc,
  after: Doc,
  deps: VisitNoticeDeps = {},
): Promise<VisitNoticeOutcome> {
  const is = shapeOf(after, GONE);
  // Most writes to a visit are notes, payments and sync stamps.
  if (before && same(shapeOf(before, NEW), is)) return "ignored";
  if (!["scheduled", "cancelled", GONE].includes(is.status)) return "ignored";

  const db = getDb();
  const now = deps.now ?? (() => new Date());
  const clinic = await loadClinic(String((after ?? before)?.doctorId || ""));
  if (!clinic) return "ignored";
  const {visitUpdatesEnabled, remindersEnabled} = clinic.settings;
  const ref = db.collection("clinics").doc(clinic.id)
    .collection(VISIT_NOTICES).doc(visitId);
  const byDelay = movedByDelay(after) ||
    (!visitUpdatesEnabled &&
      ((await ref.get()).data() as Told | undefined)?.byDelay === true);
  if (!visitUpdatesEnabled && !remindersEnabled && !byDelay) return "ignored";

  // A visit that changes between clinic and home starts a new document in the
  // other collection, and what it was before is in the one it left.
  let old = before;
  if (after) {
    for (const name of VISIT_COLLECTIONS.filter((c) => c !== collection)) {
      const left = (await db.collection(name).doc(visitId).get()).data();
      if (left && visitWrittenMs(left) <= visitWrittenMs(after) &&
          (!old || visitWrittenMs(left) > visitWrittenMs(old))) old = left;
    }
  }
  const was = shapeOf(old, NEW);
  if (same(was, is)) return "ignored";

  // The clinic told them the new time itself: only remember it.
  if (movedQuietly(after) && is.status === "scheduled" &&
      was.status === "scheduled") {
    await db.runTransaction(async (tx) => {
      const known = (await tx.get(ref)).data() as Told | undefined;
      if (!known) return;
      tx.set(ref, {
        ...known, ...is, told: true, pending: false,
        asOfMs: deps.asOfMs ?? now().getTime(),
      });
    });
    return "ignored";
  }

  const reminded = was.status === "scheduled" && was.startMs !== null &&
    await reminderWentOut(clinic.id, visitId, was.startMs);

  if (!visitUpdatesEnabled && !reminded && !byDelay) {
    // Nothing to put right unless we told them a time ourselves.
    const known = (await ref.get()).data() as Told | undefined;
    if (!known?.told) return "ignored";
  }

  // Note what the patient believes before this change, then let it settle.
  const asOfMs = deps.asOfMs ?? now().getTime();
  await db.runTransaction(async (tx) => {
    const known = (await tx.get(ref)).data() as Told | undefined;
    const keep = known && (known.pending ?
      known.told || (known.asOfMs <= asOfMs && !reminded) :
      known.told && !reminded);
    if (known && keep) {
      if (!known.pending) tx.set(ref, {...known, pending: true, asOfMs});
      return;
    }
    tx.set(ref, {
      ...was, told: reminded, seq: known?.seq ?? 0, asOfMs, pending: true,
    });
  });

  await (deps.wait ?? sleep)(SETTLE_MS);

  const current = await readVisit(visitId, collection);
  const visit = shapeOf(current, GONE);
  if (!same(visit, is)) return "superseded";
  const told = (await ref.get()).data() as Told | undefined;
  // Gone, or switched off, while this waited: an account being deleted takes
  // its visits with it, and that is not a cancellation.
  const still = await loadClinic(clinic.id);
  if (!told || !still ||
      still.settings.visitUpdatesEnabled !== visitUpdatesEnabled) {
    return "ignored";
  }

  const settle = (next: Partial<Told>) =>
    ref.set({...told, pending: false, ...next});

  const nowMs = now().getTime();
  const kind = decideNotice(told, visit, nowMs);
  const data = current ?? after ?? before;
  if (!kind || !data || (!visitUpdatesEnabled && kind !== "moved")) {
    await settle({});
    return "ignored";
  }

  if (kind === "booked") {
    const createdMs = msOf(data.createdAt);
    const news = told.status !== NEW ||
      (createdMs !== null && nowMs - createdMs <= BOOKED_MAX_AGE_MS);
    if (!news) {
      await settle({});
      return "ignored";
    }
    // Brought over from other software: the patient made it long ago.
    if (told.status === NEW && data.reminderStatus === "imported") {
      await settle({});
      return "ignored";
    }
    if (told.status === NEW && data.source === "whatsapp_followup") {
      // They picked this slot in a WhatsApp chat that has already confirmed it.
      await settle({...visit, told: true, seq: told.seq + 1});
      return "ignored";
    }
  }

  const aboutMs = (kind === "cancelled" ? told.startMs : visit.startMs) as number;
  const outcome = await tell(clinic, kind, data, {
    refId: visitId,
    at: new Date(aboutMs),
    was: kind === "moved" && told.startMs !== null ?
      new Date(told.startMs) : undefined,
    attempt: `${told.seq}_${aboutMs}`,
  }, deps);

  // Another delivery of the same change has it, and will write the outcome.
  if (outcome === "already_handled") return outcome;

  const reached = outcome === "sent" || outcome === "queued";
  // Not reached: someone we told before still believes the old time.
  await settle(reached ?
    {
      ...visit, told: true, seq: told.seq + 1,
      ...(movedByDelay(data) ? {byDelay: true} : {}),
    } : {seq: told.seq + 1});
  return outcome;
}

/** The doctor set off: one message per home visit, however often it toggles. */
export async function noticeOnTheWay(
  entryId: string,
  before: Doc,
  after: Doc,
  deps: VisitNoticeDeps = {},
): Promise<VisitNoticeOutcome> {
  const travelling = (d: Doc) => !!d && d.isDeleted !== true &&
    d.status === "waiting" && !d.arrivedAt && msOf(d.travelStartedAt) !== null;
  if (!travelling(after) || travelling(before)) return "ignored";

  const clinic = await loadClinic(String(after?.doctorId || ""));
  if (!clinic?.settings.visitUpdatesEnabled) return "ignored";

  await (deps.wait ?? sleep)(SETTLE_MS);
  const snap = await getDb().collection("walk_in_queue").doc(entryId).get();
  const entry = snap.exists ? snap.data() : undefined;
  if (!entry || !travelling(entry)) return "superseded";

  const leftMs = msOf(entry.travelStartedAt) as number;
  const nowMs = (deps.now?.() ?? new Date()).getTime();
  if (nowMs - leftMs > TRAVEL_MAX_AGE_MS) return "ignored";

  return tell(clinic, "on_the_way", entry, {
    refId: entryId,
    at: new Date(leftMs),
  }, deps);
}

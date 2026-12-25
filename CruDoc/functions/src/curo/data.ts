import * as admin from "firebase-admin";
import {CallableRequest, HttpsError, onCall} from "firebase-functions/v2/https";
import {
  busyIntervalsFrom, busyQuery, clinicOf, DEFAULT_TZ_OFFSET_MINUTES,
  instantFromClinicLocal, loadBusyIntervals, normaliseTime,
} from "../appointments";
import {Caller, loadCaller, requirePerm} from "../clinic";
import {rejectSuperAdmin, requirePlanModule} from "../clinic-app-guard";
import {
  decryptField, PatientKeyring, patientKekPepperSecret, phoneIndexOf,
} from "../crypto/patientCipher";
import {decryptProfileField} from "../crypto/profileCipher";
import {lockId} from "../voice/routes";
import {
  addDays, daysBetween, fitsHours, freeSlots, hoursText, localDateOf, localTimeOf,
  MAX_DAYS_AHEAD, rangesOn, resolveDate, scheduleFrom, weekdayName,
} from "../voice/schedule";
import {normalisePhone} from "../whatsapp/format";

/**
 * Curo AI's data access: the only way the chatbot reads or changes clinic
 * data. The Curo service (voice-receptionist/app/curo) calls it with the
 * signed-in user's own Firebase ID token, so every operation runs as that
 * person, through the same checks as the rest of the clinic app:
 *
 *   rejectSuperAdmin -> the plan has ai_assistant -> loadCaller (an active
 *   member of this clinic) -> the `ai` permission -> the operation's own
 *   permission -> for one patient, the clinic's assignment scope.
 *
 * Everything returned is by id. No patient or doctor name, phone or email
 * leaves here, because these answers go to the language model. The one
 * exception is `directory`, which the Curo service keeps in memory to
 * recognise and display names; it never puts it in a prompt.
 *
 *   data: {clinicId, op, args}
 */

type Json = Record<string, unknown>;

interface Ctx {
  caller: Caller;
  clinicId: string;
  /** A doctor-kind member of a clinic that limits doctors to their assigned patients. */
  scoped: boolean;
  now: Date;
  args: Json;
}

interface Op {
  /** Needed on top of `ai`; null when any member may. */
  perm: string | null;
  run: (ctx: Ctx) => Promise<Json>;
}

const MAX_NOTES = 10;
const MAX_NOTE_CHARS = 2000;
const DIRECTORY_LIMIT = 5000;
const TS = admin.firestore.Timestamp;

const db = () => admin.firestore();
let sharedKeyring: PatientKeyring | null = null;
const keyring = () => (sharedKeyring ??= new PatientKeyring(db()));

function str(args: Json, key: string, max = 200): string {
  const v = args[key];
  return (typeof v === "string" ? v : typeof v === "number" ? String(v) : "").trim().slice(0, max);
}

function notFound(what: string): HttpsError {
  // The same answer for "doesn't exist" and "not yours": nothing leaks.
  return new HttpsError("not-found", `No such ${what}.`);
}

// ------------------------------------------------------------ who may see

async function isScoped(caller: Caller): Promise<boolean> {
  if (caller.isOwner) return false;
  const [member, clinic] = await Promise.all([
    db().collection("clinics").doc(caller.clinicId).collection("members").doc(caller.uid).get(),
    db().collection("clinics").doc(caller.clinicId).get(),
  ]);
  return (member.data()?.kind ?? "staff") === "doctor" &&
    clinic.data()?.clinicalAccessScope === "assigned";
}

/** Same rule as patientScopeAllowsGet in firestore.rules. */
function patientVisible(ctx: Ctx, data: admin.firestore.DocumentData): boolean {
  if (data.doctorId !== ctx.clinicId || data.isDeleted === true) return false;
  if (!ctx.scoped) return true;
  const assigned = Array.isArray(data.assignedDoctorUids) ? data.assignedDoctorUids : [];
  return assigned.length === 0 || assigned.includes(ctx.caller.uid);
}

async function requirePatient(ctx: Ctx, key = "patientUid"): Promise<admin.firestore.DocumentSnapshot> {
  const id = str(ctx.args, key, 128);
  if (!id) throw new HttpsError("invalid-argument", `${key} is required.`);
  const snap = await db().collection("patients").doc(id).get();
  if (!snap.exists || !patientVisible(ctx, snap.data() || {})) throw notFound("patient");
  return snap;
}

/** The clinic's doctors: the owner (unless they run it without practising) and doctor-kind members. */
async function clinicDoctors(clinicId: string): Promise<Array<{uid: string; user: admin.firestore.DocumentData}>> {
  const [clinic, members] = await Promise.all([
    db().collection("clinics").doc(clinicId).get(),
    db().collection("clinics").doc(clinicId).collection("members").get(),
  ]);
  const ids = [
    ...(clinic.data()?.ownerIsDoctor === false ? [] : [clinicId]),
    ...members.docs
      .filter((m) => m.data().active === true && m.data().kind === "doctor")
      .map((m) => m.id),
  ];
  const users = await Promise.all([...new Set(ids)].map((id) => db().collection("users").doc(id).get()));
  return users.map((u) => ({uid: u.id, user: u.data() || {}}));
}

async function requireDoctor(ctx: Ctx): Promise<{uid: string; user: admin.firestore.DocumentData}> {
  const id = str(ctx.args, "doctorUid", 128);
  if (!id) throw new HttpsError("invalid-argument", "doctorUid is required.");
  const snap = await db().collection("users").doc(id).get();
  if (!snap.exists || clinicOf(id, snap.data()) !== ctx.clinicId) throw notFound("doctor");
  return {uid: id, user: snap.data() || {}};
}

function requireDate(ctx: Ctx): string {
  const date = resolveDate(ctx.args.date, ctx.now);
  if (!date) throw new HttpsError("invalid-argument", "date must be YYYY-MM-DD, today or tomorrow.");
  const ahead = daysBetween(localDateOf(ctx.now), date);
  if (ahead < 0) throw new HttpsError("failed-precondition", "That date has passed.");
  if (ahead > MAX_DAYS_AHEAD) throw new HttpsError("failed-precondition", "Only the next 60 days can be booked.");
  return date;
}

function dayBounds(date: string): {start: Date; end: Date} {
  return {
    start: instantFromClinicLocal(date, "00:00", DEFAULT_TZ_OFFSET_MINUTES),
    end: instantFromClinicLocal(addDays(date, 1), "00:00", DEFAULT_TZ_OFFSET_MINUTES),
  };
}

// ------------------------------------------------------------ shapes

/**
 * Age in years, or null when the date of birth is not known. Same rule as
 * dobIsPlaceholder in the app's patient_completeness.dart, on clinic-local
 * dates: a date that only stands in for an unknown one gives no age.
 */
function ageOf(dob: unknown, createdAt: unknown, notes: string, now: Date): number | null {
  if (!(dob instanceof TS)) return null;
  const born = localDateOf(dob.toDate());
  const registered = localDateOf(createdAt instanceof TS ? createdAt.toDate() : now);
  if (born < "1900" || born >= registered) return null;
  // Older quick-add and radiology imports: 1 January, thirty years before registration.
  if (born === `${Number(registered.slice(0, 4)) - 30}-01-01` &&
    (notes.includes("Added quickly") || notes.includes("Added from a radiology referral"))) {
    return null;
  }
  // Imported rows without one: the import day, as their note says.
  if (notes.includes("Date of birth not in the imported file")) {
    const m = /Imported from .* on (\d{2})\/(\d{2})\/(\d{4})/.exec(notes);
    if (m && born === `${m[3]}-${m[2]}-${m[1]}`) return null;
  }
  const today = localDateOf(now);
  const age = Number(today.slice(0, 4)) - Number(born.slice(0, 4)) -
    (today.slice(5) < born.slice(5) ? 1 : 0);
  return age >= 0 && age < 130 ? age : null;
}

function appointmentOut(id: string, a: admin.firestore.DocumentData, clinicId: string, clinical: boolean): Json {
  const start = (a.scheduledStart as admin.firestore.Timestamp).toDate();
  return {
    appointment_id: id,
    patient_uid: a.patientId ?? null,
    doctor_uid: a.attendingDoctorUid || clinicId,
    date: localDateOf(start),
    weekday: weekdayName(localDateOf(start)),
    time: localTimeOf(start),
    duration_minutes: typeof a.durationMinutes === "number" ? a.durationMinutes : null,
    status: a.status || "scheduled",
    visit_type: a.visitType || "clinic",
    // The reason is clinical; only for those who read clinical records.
    ...(clinical && a.treatmentType ? {reason: String(a.treatmentType).slice(0, 200)} : {}),
  };
}

function jsonList(value: string | null): unknown[] {
  if (!value) return [];
  try {
    const parsed = JSON.parse(value);
    return Array.isArray(parsed) ? parsed : [];
  } catch (_) {
    return [];
  }
}

// ------------------------------------------------------------ operations

const OPS: Record<string, Op> = {
  /** Who is asking and what they may do; the clinic's doctors by id. */
  context: {
    perm: null,
    run: async (ctx) => {
      const today = localDateOf(ctx.now);
      const doctors = await clinicDoctors(ctx.clinicId);
      return {
        today,
        weekday: weekdayName(today),
        now_local: localTimeOf(ctx.now),
        timezone: "Asia/Kolkata",
        user: {
          uid: ctx.caller.uid,
          is_owner: ctx.caller.isOwner,
          is_admin: ctx.caller.isAdmin,
          is_doctor: doctors.some((d) => d.uid === ctx.caller.uid),
          permissions: ctx.caller.perms,
          limited_to_assigned_patients: ctx.scoped,
        },
        doctor_uids: doctors.map((d) => d.uid),
      };
    },
  },

  /**
   * Names for the Curo service to recognise in what the user types and to
   * show in replies. Never sent to the model. Patients only for those who
   * may see patients, and only the ones they may see.
   */
  directory: {
    perm: null,
    run: async (ctx) => {
      const doctors = (await clinicDoctors(ctx.clinicId)).map((d) => ({
        uid: d.uid,
        name: [d.user.aiReceptionist?.announceAs, d.user.displayName, d.user.name, d.user.fullName]
          .map((v) => decryptProfileField(v, d.uid))
          .find((v) => v) || "",
      }));
      if (!ctx.caller.perms.includes("patients.view")) return {doctors, patients: []};
      const dek = await keyring().dekFor(ctx.clinicId);
      const snap = await db().collection("patients")
        .where("doctorId", "==", ctx.clinicId)
        .limit(DIRECTORY_LIMIT)
        .get();
      const patients = snap.docs
        .filter((d) => patientVisible(ctx, d.data()))
        .map((d) => ({
          uid: d.id,
          first: decryptField(d.data().firstName, dek) || "",
          last: decryptField(d.data().lastName, dek) || "",
        }))
        .filter((p) => p.first || p.last);
      return {doctors, patients};
    },
  },

  /** The patients with this phone number, by id. */
  findByPhone: {
    perm: "patients.view",
    run: async (ctx) => {
      const phone = normalisePhone(str(ctx.args, "phone", 32));
      if (!phone) throw new HttpsError("invalid-argument", "That isn't a mobile number.");
      const dek = await keyring().dekFor(ctx.clinicId);
      const index = dek ? phoneIndexOf(phone, dek) : null;
      if (!index) return {patient_uids: []};
      const snap = await db().collection("patients")
        .where("doctorId", "==", ctx.clinicId)
        .where("phoneIndex", "==", index)
        .limit(10)
        .get();
      return {patient_uids: snap.docs.filter((d) => patientVisible(ctx, d.data())).map((d) => d.id)};
    },
  },

  /** Age, sex, assignment and appointments; diagnoses for clinical readers. */
  patientSummary: {
    perm: "patients.view",
    run: async (ctx) => {
      const snap = await requirePatient(ctx);
      const p = snap.data() || {};
      const clinical = ctx.caller.perms.includes("clinical.view");
      const dek = await keyring().dekFor(ctx.clinicId);
      const appts = await db().collection("appointments")
        .where("doctorId", "==", ctx.clinicId)
        .where("patientId", "==", snap.id)
        .limit(100)
        .get();
      const live = appts.docs
        .filter((d) => d.data().isDeleted !== true && d.data().scheduledStart instanceof TS)
        .sort((a, b) => a.data().scheduledStart.toMillis() - b.data().scheduledStart.toMillis());
      const nowMs = ctx.now.getTime();
      return {
        patient_uid: snap.id,
        age: ageOf(p.dateOfBirth, p.createdAt, decryptField(p.notes, dek) || "", ctx.now),
        gender: decryptField(p.gender, dek) || null,
        registered_on: p.createdAt instanceof TS ? localDateOf(p.createdAt.toDate()) : null,
        assigned_doctor_uids: Array.isArray(p.assignedDoctorUids) ? p.assignedDoctorUids : [],
        archived: p.isArchived === true,
        ...(clinical ? {diagnoses: jsonList(decryptField(p.diagnosis, dek)).map(String).slice(0, 20)} : {}),
        upcoming_appointments: live
          .filter((d) => d.data().scheduledStart.toMillis() >= nowMs)
          .slice(0, 10)
          .map((d) => appointmentOut(d.id, d.data(), ctx.clinicId, clinical)),
        recent_visits: live
          .filter((d) => d.data().scheduledStart.toMillis() < nowMs)
          .slice(-10)
          .reverse()
          .map((d) => appointmentOut(d.id, d.data(), ctx.clinicId, clinical)),
      };
    },
  },

  /** Confirmed session notes (never the AI scribe's unreviewed drafts) and homeopathy follow-ups. */
  clinicalNotes: {
    perm: "clinical.view",
    run: async (ctx) => {
      const snap = await requirePatient(ctx);
      const limit = Math.min(Math.max(Number(ctx.args.limit) || 5, 1), MAX_NOTES);
      return {patient_uid: snap.id, notes: (await notesFor(ctx, snap.id)).slice(0, limit)};
    },
  },

  /** What was prescribed, as recorded in the notes. */
  prescriptions: {
    perm: "clinical.view",
    run: async (ctx) => {
      const snap = await requirePatient(ctx);
      const notes = await notesFor(ctx, snap.id);
      return {
        patient_uid: snap.id,
        prescriptions: notes
          .filter((n) => (n.medicines as unknown[]).length || n.remedy)
          .slice(0, MAX_NOTES)
          .map((n) => ({
            date: n.date,
            source: n.kind,
            medicines: n.medicines,
            remedy: n.remedy,
            potency: n.potency,
            repetition: n.repetition,
          })),
      };
    },
  },

  /** A doctor's free times on a date. */
  availability: {
    perm: "schedule",
    run: async (ctx) => {
      const doctor = await requireDoctor(ctx);
      const date = requireDate(ctx);
      const schedule = scheduleFrom(doctor.user.aiReceptionist);
      const {start, end} = dayBounds(date);
      const busy = rangesOn(schedule, date).length ?
        await loadBusyIntervals(ctx.clinicId, doctor.uid, start, end) :
        [];
      return {
        doctor_uid: doctor.uid,
        date,
        weekday: weekdayName(date),
        working: rangesOn(schedule, date).length > 0,
        hours: hoursText(schedule),
        slot_minutes: schedule.slotMinutes,
        free_slots: freeSlots(schedule, date, busy, ctx.now.getTime()).slice(0, 40),
      };
    },
  },

  /** The day's appointments, optionally for one doctor. */
  appointmentsOn: {
    perm: "schedule",
    run: async (ctx) => {
      const date = resolveDate(ctx.args.date, ctx.now);
      if (!date) throw new HttpsError("invalid-argument", "date must be YYYY-MM-DD, today or tomorrow.");
      const doctorUid = str(ctx.args, "doctorUid", 128);
      const {start, end} = dayBounds(date);
      const snap = await db().collection("appointments")
        .where("doctorId", "==", ctx.clinicId)
        .where("scheduledStart", ">=", TS.fromDate(start))
        .where("scheduledStart", "<", TS.fromDate(end))
        .get();
      const clinical = ctx.caller.perms.includes("clinical.view");
      const items = snap.docs
        .filter((d) => d.data().isDeleted !== true)
        .map((d) => appointmentOut(d.id, d.data(), ctx.clinicId, clinical))
        .filter((a) => !doctorUid || a.doctor_uid === doctorUid)
        .sort((a, b) => String(a.time).localeCompare(String(b.time)));
      return {date, weekday: weekdayName(date), appointments: items.slice(0, 100)};
    },
  },

  /** One appointment, for describing it before it is changed. */
  appointment: {
    perm: "schedule",
    run: async (ctx) => {
      const id = str(ctx.args, "appointmentId", 400);
      if (!id) throw new HttpsError("invalid-argument", "appointmentId is required.");
      const snap = await db().collection("appointments").doc(id).get();
      const a = snap.data();
      if (!snap.exists || !a || a.doctorId !== ctx.clinicId || !(a.scheduledStart instanceof TS)) {
        throw notFound("appointment");
      }
      if (a.patientId) {
        const p = await db().collection("patients").doc(String(a.patientId)).get();
        if (p.exists && !patientVisible(ctx, p.data() || {})) throw notFound("appointment");
      }
      const out = appointmentOut(id, a, ctx.clinicId, ctx.caller.perms.includes("clinical.view"));
      return a.isDeleted === true ? {...out, status: "cancelled"} : out;
    },
  },

  /** Each doctor's working hours. */
  clinicHours: {
    perm: null,
    run: async (ctx) => ({
      doctors: (await clinicDoctors(ctx.clinicId)).map((d) => {
        const schedule = scheduleFrom(d.user.aiReceptionist);
        return {
          doctor_uid: d.uid,
          hours: hoursText(schedule),
          slot_minutes: schedule.slotMinutes,
          days_off: schedule.daysOff.slice(0, 30),
          hours_not_set: schedule.defaulted === true,
        };
      }),
    }),
  },

  /** The team: roles and access, by id. */
  team: {
    perm: "team",
    run: async (ctx) => {
      const members = await db().collection("clinics").doc(ctx.clinicId).collection("members").get();
      return {
        owner_uid: ctx.clinicId,
        members: members.docs.map((m) => ({
          member_uid: m.id,
          role: m.data().roleId ?? null,
          kind: m.data().kind ?? "staff",
          active: m.data().active === true,
          permissions: Array.isArray(m.data().perms) ? m.data().perms : [],
        })),
      };
    },
  },

  /**
   * Books an existing patient. The Curo service calls this only when the
   * user presses Confirm, never on the model's say-so; `requestId` (the
   * confirmation's id) makes a retried request book once.
   */
  book: {
    perm: "schedule",
    run: async (ctx) => {
      const patient = await requirePatient(ctx);
      const doctor = await requireDoctor(ctx);
      const date = requireDate(ctx);
      const time = normaliseTime(str(ctx.args, "time", 16));
      if (!/^\d{2}:\d{2}$/.test(time)) throw new HttpsError("invalid-argument", "time must be HH:MM.");
      const requestId = str(ctx.args, "requestId", 64).replace(/[^A-Za-z0-9_-]/g, "");
      if (!requestId) throw new HttpsError("invalid-argument", "requestId is required.");

      const schedule = scheduleFrom(doctor.user.aiReceptionist);
      const minutes = schedule.slotMinutes;
      const start = instantFromClinicLocal(date, time, DEFAULT_TZ_OFFSET_MINUTES);
      const end = new Date(start.getTime() + minutes * 60_000);
      if (start.getTime() < ctx.now.getTime()) {
        throw new HttpsError("failed-precondition", "That time has passed.");
      }
      if (!fitsHours(schedule, date, start, minutes)) {
        throw new HttpsError("failed-precondition", "That time is outside the doctor's hours.");
      }

      const appointmentRef = db().collection("appointments").doc(`curo_${requestId}`);
      const lockRef = db().collection("slot_locks").doc(lockId(doctor.uid, start));
      const reason = str(ctx.args, "reason", 200);
      const outcome = await db().runTransaction(async (tx) => {
        const existing = await tx.get(appointmentRef);
        if (existing.exists) return "already_booked";
        const lock = await tx.get(lockRef);
        const holderId = lock.exists ? lock.data()?.appointmentId : null;
        if (holderId && holderId !== appointmentRef.id) {
          const holder = (await tx.get(db().collection("appointments").doc(holderId))).data();
          if (holder && holder.isDeleted !== true && (holder.status || "scheduled") === "scheduled" &&
            holder.scheduledStart?.toMillis?.() === start.getTime()) {
            throw new HttpsError("already-exists", "That slot is taken.");
          }
        }
        const busy = await tx.get(busyQuery(ctx.clinicId, start, end));
        const clash = busyIntervalsFrom(busy.docs, ctx.clinicId, doctor.uid)
          .find((b) => b.start < end.getTime() && start.getTime() < b.end);
        if (clash) throw new HttpsError("already-exists", "That slot is taken.");

        const now = TS.now();
        tx.set(appointmentRef, {
          doctorId: ctx.clinicId,
          attendingDoctorUid: doctor.uid,
          createdByUid: ctx.caller.uid,
          patientId: patient.id,
          scheduledStart: TS.fromDate(start),
          durationMinutes: minutes,
          address: "",
          latitude: null,
          longitude: null,
          mapsLink: null,
          visitType: "clinic",
          status: "scheduled",
          isPaid: false,
          amountCharged: null,
          isDeleted: false,
          invoiceId: null,
          packageId: null,
          treatmentType: reason || null,
          therapistNotes: null,
          reminderStatus: null,
          calendarEventId: null,
          source: "curo_ai",
          createdAt: now,
          updatedAt: now,
        });
        tx.set(lockRef, {
          appointmentId: appointmentRef.id, doctorId: doctor.uid, start: TS.fromDate(start), createdAt: now,
        });
        return "booked";
      });
      return {
        outcome,
        appointment_id: appointmentRef.id,
        patient_uid: patient.id,
        doctor_uid: doctor.uid,
        date,
        weekday: weekdayName(date),
        time,
      };
    },
  },

  /** Cancels an appointment. Only on the user's Confirm, like `book`. */
  cancel: {
    perm: "schedule",
    run: async (ctx) => {
      const id = str(ctx.args, "appointmentId", 400);
      if (!id) throw new HttpsError("invalid-argument", "appointmentId is required.");
      const ref = db().collection("appointments").doc(id);
      const snap = await ref.get();
      const a = snap.data();
      if (!snap.exists || !a || a.doctorId !== ctx.clinicId || !(a.scheduledStart instanceof TS)) {
        throw notFound("appointment");
      }
      if (a.patientId) {
        const p = await db().collection("patients").doc(String(a.patientId)).get();
        if (p.exists && !patientVisible(ctx, p.data() || {})) throw notFound("appointment");
      }
      if (a.isDeleted === true || a.status === "cancelled") {
        return {outcome: "already_cancelled", appointment_id: id};
      }
      const start = a.scheduledStart.toDate();
      const lockRef = db().collection("slot_locks").doc(lockId(a.attendingDoctorUid || ctx.clinicId, start));
      await db().runTransaction(async (tx) => {
        const lock = await tx.get(lockRef);
        tx.update(ref, {
          status: "cancelled",
          isDeleted: true,
          cancelledByUid: ctx.caller.uid,
          cancelledVia: "curo_ai",
          updatedAt: TS.now(),
        });
        if (lock.exists && lock.data()?.appointmentId === id) tx.delete(lockRef);
      });
      return {outcome: "cancelled", ...appointmentOut(id, a, ctx.clinicId, false)};
    },
  },
};

/** Confirmed consultation notes and homeopathy follow-ups for a patient, newest first. */
async function notesFor(ctx: Ctx, patientId: string): Promise<Json[]> {
  const dek = await keyring().dekFor(ctx.clinicId);
  const text = (v: unknown, max = MAX_NOTE_CHARS) => (decryptField(v, dek) || "").slice(0, max);
  const [consults, homeo] = await Promise.all([
    db().collection("consultation_notes")
      .where("doctorId", "==", ctx.clinicId).where("patientId", "==", patientId).limit(50).get(),
    db().collection("homeopathy_session_notes")
      .where("doctorId", "==", ctx.clinicId).where("patientId", "==", patientId).limit(50).get(),
  ]);
  const out: Array<Json & {at: number}> = [];
  for (const d of consults.docs) {
    const n = d.data();
    // A draft is the AI scribe's note nobody has reviewed: not the record.
    if (n.status !== "confirmed" || n.isDeleted === true) continue;
    const at = n.createdAt instanceof TS ? n.createdAt.toDate() : null;
    if (!at) continue;
    out.push({
      at: at.getTime(),
      note_id: d.id,
      kind: "session_note",
      date: localDateOf(at),
      doctor_uid: n.authorUid || null,
      title: text(n.chiefComplaint, 200),
      notes: text(n.notes),
      advice: text(n.advice, 500),
      medicines: jsonList(decryptField(n.medicines, dek)).map((m) => {
        const x = (m && typeof m === "object" ? m : {}) as Json;
        return {name: String(x.name ?? ""), dosage: String(x.dosage ?? ""), instructions: String(x.instructions ?? "")};
      }).filter((m) => m.name),
      remedy: null,
      potency: null,
      repetition: null,
    });
  }
  for (const d of homeo.docs) {
    const n = d.data();
    if (n.isDeleted === true) continue;
    const at = n.sessionDate instanceof TS ? n.sessionDate.toDate() :
      n.createdAt instanceof TS ? n.createdAt.toDate() : null;
    if (!at) continue;
    out.push({
      at: at.getTime(),
      note_id: d.id,
      kind: "homeopathy_follow_up",
      date: localDateOf(at),
      doctor_uid: null,
      title: text(n.problemToday, 200),
      notes: [
        text(n.symptomDetails, 600), text(n.clinicalImpression, 600), text(n.responseToRemedy, 100),
      ].filter(Boolean).join("\n"),
      advice: text(n.adviceGiven, 500),
      medicines: [],
      remedy: text(n.remedyGiven, 100) || null,
      potency: text(n.potency, 40) || null,
      repetition: text(n.repetition, 100) || null,
    });
  }
  return out
    .sort((a, b) => b.at - a.at)
    // eslint-disable-next-line @typescript-eslint/no-unused-vars
    .map(({at, ...rest}) => rest);
}

// ------------------------------------------------------------ entry point

export const CURO_OPS = Object.keys(OPS);

export async function runCuro(request: CallableRequest, now = new Date()): Promise<Json> {
  rejectSuperAdmin(request);
  const data = (request.data && typeof request.data === "object" ? request.data : {}) as Json;
  const clinicId = str(data, "clinicId", 128);
  const op = OPS[str(data, "op", 40)];
  if (!op) throw new HttpsError("invalid-argument", "Unknown op.");
  const caller = await loadCaller(request, clinicId);
  await requirePlanModule(caller.uid, "ai_assistant", "Curo AI");
  requirePerm(caller, "ai");
  if (op.perm) requirePerm(caller, op.perm);
  const args = (data.args && typeof data.args === "object" ? data.args : {}) as Json;
  const ctx: Ctx = {caller, clinicId, scoped: await isScoped(caller), now, args};
  return op.run(ctx);
}

export const curoData = onCall(
  {
    region: "asia-south1",
    secrets: [patientKekPepperSecret],
    memory: "512MiB",
    timeoutSeconds: 30,
  },
  (request) => runCuro(request),
);

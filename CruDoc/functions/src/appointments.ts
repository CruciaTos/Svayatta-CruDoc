import * as functions from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
import * as crypto from "crypto";
import {defineSecret} from "firebase-functions/params";
import {
  decryptField, encryptField, PatientKeyring, patientKekPepperSecret, phoneIndexOf,
} from "./crypto/patientCipher";
import {normalisePhone} from "./whatsapp/format";


export const voiceBotApiKeySecret = defineSecret("VOICE_BOT_API_KEY");

// ============================================================
// CLINIC-LOCAL DEFAULTS
// ============================================================

/**
 * Fallbacks used only when the caller does not supply these.
 *
 * The AI voice platform is multi-tenant and owns each clinic's real
 * timezone and business hours (its `Clinic.config`), so it passes them on
 * every request. These defaults exist for callers that don't -- e.g. a
 * manual curl, or the legacy single-tenant bot.
 */
export const DEFAULT_TZ_OFFSET_MINUTES = 330; // Asia/Kolkata (+05:30)
export const DEFAULT_SLOT_MINUTES = 30;
const DEFAULT_OPEN_TIME = "09:00";
const DEFAULT_CLOSE_TIME = "18:00";

/** Widest appointment we look back for when detecting slot overlap. */
export const MAX_APPOINTMENT_MINUTES = 240;

/** Statuses that still occupy a slot on the doctor's calendar. */
const BLOCKING_STATUSES = new Set(["scheduled", "completed"]);

function getDb() {
  if (!admin.apps.length) {
    admin.initializeApp();
  }
  return admin.firestore();
}

export function getExpectedVoiceBotKey(): string {
  try {
    const val = voiceBotApiKeySecret.value();
    if (val && val.trim().length > 0) return val.trim();
  } catch (_) {
    // Falls back to process.env in local/emulator environments
  }
  return (process.env.VOICE_BOT_API_KEY || "").trim();
}

// ============================================================
// SHARED REQUEST HELPERS
// ============================================================

/**
 * The slice of the response object this module's helpers need.
 *
 * Declared structurally rather than as `express.Response`, so the
 * functions package needs no `@types/express` dependency of its own and
 * this keeps compiling across firebase-functions major versions (v4 does
 * not re-export a `Response` type from the https namespace).
 */
interface JsonCapableResponse {
  status(code: number): JsonCapableResponse;
  json(body: unknown): unknown;
}

/**
 * Shared `X-Api-Key` gate for every voice-bot endpoint.
 *
 * Returns true when the request is authorised. Otherwise it has already
 * written the error response and the caller must return immediately.
 *
 * Uses a timing-safe comparison so the key cannot be recovered by
 * measuring response times against a guessed prefix.
 */
function authorizeVoiceBot(
  req: functions.Request,
  res: JsonCapableResponse,
): boolean {
  const expectedKey = getExpectedVoiceBotKey();
  if (!expectedKey) {
    console.error(
      "VOICE_BOT_API_KEY not configured in Cloud Functions Secret Manager or env",
    );
    res.status(500).json({success: false, error: "Server misconfiguration"});
    return false;
  }

  const providedKey = req.headers["x-api-key"] as string | undefined;
  if (!providedKey || typeof providedKey !== "string") {
    res.status(401).json({success: false, error: "Unauthorized"});
    return false;
  }

  const providedBuf = Buffer.from(providedKey);
  const expectedBuf = Buffer.from(expectedKey);

  if (
    providedBuf.length !== expectedBuf.length ||
    !crypto.timingSafeEqual(providedBuf, expectedBuf)
  ) {
    res.status(401).json({success: false, error: "Unauthorized"});
    return false;
  }

  return true;
}

/** Reads a string param from either a POST body or a GET query string. */
function readParam(
  src: Record<string, unknown> | undefined,
  key: string,
): string | undefined {
  const value = src?.[key];
  if (typeof value === "string" && value.trim().length > 0) return value.trim();
  if (typeof value === "number") return String(value);
  if (Array.isArray(value)) {
    const first = value[0];
    if (typeof first === "string" && first.trim().length > 0) return first.trim();
  }
  return undefined;
}

/** Reads an integer param, falling back when absent or unparseable. */
function readIntParam(
  src: Record<string, unknown> | undefined,
  key: string,
  fallback: number,
): number {
  const raw = readParam(src, key);
  if (raw === undefined) return fallback;
  const parsed = Number.parseInt(raw, 10);
  return Number.isFinite(parsed) ? parsed : fallback;
}

/**
 * Normalises a time string like "2:30 PM" or "14:30" into "HH:MM"
 * 24-hour format.
 */
export function normaliseTime(raw: string): string {
  const trimmed = raw.trim().toUpperCase();

  // Already 24-hour? e.g. "14:30"
  const match24 = trimmed.match(/^(\d{1,2}):(\d{2})$/);
  if (match24) {
    return `${match24[1].padStart(2, "0")}:${match24[2]}`;
  }

  // 12-hour? e.g. "2:30 PM" or "2:30PM"
  const match12 = trimmed.match(/^(\d{1,2}):(\d{2})\s*(AM|PM)$/);
  if (match12) {
    let hours = parseInt(match12[1], 10);
    const minutes = match12[2];
    const period = match12[3];

    if (period === "PM" && hours !== 12) hours += 12;
    if (period === "AM" && hours === 12) hours = 0;

    return `${hours.toString().padStart(2, "0")}:${minutes}`;
  }

  // Fallback -- return as-is and let the caller's parse handle it
  return trimmed;
}

/**
 * Builds the absolute instant for a clinic-local wall-clock date + time.
 *
 * This must NOT go through `new Date("2026-10-03T10:30:00")`. A date-time
 * string with no offset is interpreted in the *runtime's* zone, which is
 * UTC on Cloud Functions -- so a caller asking for 10:30 got an instant
 * that the Flutter app (which renders `Timestamp.toDate()` in device-local
 * time) displayed as 16:00 IST. Every AI-booked appointment was silently
 * shifted by the clinic's UTC offset. We therefore construct the instant
 * from an explicit offset instead of relying on the ambient zone.
 */
export function instantFromClinicLocal(
  date: string,
  time: string,
  tzOffsetMinutes: number,
): Date {
  const dateMatch = date.trim().match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!dateMatch) {
    throw new Error(`Invalid date "${date}" -- expected YYYY-MM-DD`);
  }

  const timeMatch = normaliseTime(time).match(/^(\d{2}):(\d{2})$/);
  if (!timeMatch) {
    throw new Error(`Invalid time "${time}" -- expected HH:MM or h:MM AM/PM`);
  }

  const [, year, month, day] = dateMatch;
  const [, hours, minutes] = timeMatch;

  const utcMillis =
    Date.UTC(
      Number(year),
      Number(month) - 1,
      Number(day),
      Number(hours),
      Number(minutes),
    ) - tzOffsetMinutes * 60_000;

  const instant = new Date(utcMillis);
  if (Number.isNaN(instant.getTime())) {
    throw new Error(`Could not build an instant from "${date}" + "${time}"`);
  }
  return instant;
}

/**
 * Resolves the appointment start instant from a request body.
 *
 * Prefers `scheduled_start` (a full ISO 8601 string *with* offset, which is
 * unambiguous) and falls back to the legacy `date` + `time` pair
 * interpreted in the clinic's zone.
 */
function resolveScheduledStart(
  body: Record<string, unknown>,
  tzOffsetMinutes: number,
): Date {
  const iso = readParam(body, "scheduled_start");
  if (iso) {
    const parsed = new Date(iso);
    if (Number.isNaN(parsed.getTime())) {
      throw new Error(
        `Invalid scheduled_start "${iso}" -- expected ISO 8601 with offset`,
      );
    }
    return parsed;
  }

  const date = readParam(body, "date");
  const time = readParam(body, "time");
  if (!date || !time) {
    throw new Error(
      "Provide either scheduled_start (ISO 8601 with offset) or both date and time",
    );
  }
  return instantFromClinicLocal(date, time, tzOffsetMinutes);
}

/**
 * The open slots on a grid across [dayOpen, dayClose), given the intervals
 * already taken.
 *
 * A slot is offered only when it fits entirely inside business hours,
 * overlaps nothing busy, and has not already started -- offering a caller
 * a time that has passed is worse than offering nothing.
 *
 * Kept pure (and exported via `__internal`) because this arithmetic is the
 * part most likely to be quietly wrong, and it should be testable without
 * standing up Firestore.
 */
export function computeOpenSlots(
  dayOpen: Date,
  dayClose: Date,
  slotMinutes: number,
  busy: Array<{start: number; end: number}>,
  nowMillis: number,
): Array<{start: string; end: string}> {
  const slots: Array<{start: string; end: string}> = [];
  const stepMillis = slotMinutes * 60_000;
  const closeMillis = dayClose.getTime();

  for (
    let slotStart = dayOpen.getTime();
    slotStart + stepMillis <= closeMillis;
    slotStart += stepMillis
  ) {
    const slotEnd = slotStart + stepMillis;
    if (slotStart <= nowMillis) continue;
    if (busy.some((b) => b.start < slotEnd && slotStart < b.end)) continue;

    slots.push({
      start: new Date(slotStart).toISOString(),
      end: new Date(slotEnd).toISOString(),
    });
  }
  return slots;
}

// ============================================================
// APPOINTMENT CREATION ENDPOINT (for AI Voice Receptionist)
// ============================================================

/**
 * REST endpoint for the AI voice receptionist to create appointments.
 *
 * Authenticates via a shared API key (`X-Api-Key` header) rather than
 * Firebase Auth, since the caller is a backend service, not a
 * browser/mobile client.
 *
 * Accepts either:
 *   - `scheduled_start`: ISO 8601 with offset (preferred, unambiguous), or
 *   - `date` + `time`:   clinic-local wall clock, resolved with
 *                        `tz_offset_minutes` (default +330 / IST).
 *
 * Flow:
 * 1. Validate required fields (patient_name, phone, start, doctor_id).
 * 2. Look up an existing patient by phone number for this doctor. If not
 *    found, create a minimal patient record.
 * 3. Write a document to the top-level `appointments` Firestore
 *    collection, matching the exact shape the Flutter app's
 *    `Visit.fromMap()` expects so it appears in real-time streams
 *    without any app-side changes.
 * 4. Return the new appointment and patient IDs.
 */
export const createAppointment = functions.onRequest(
  {
    region: "asia-south1",
    maxInstances: 10,
    cors: true,
    secrets: [voiceBotApiKeySecret, patientKekPepperSecret],
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({success: false, error: "Method not allowed"});
      return;
    }

    if (!authorizeVoiceBot(req, res)) return;

    const body = (req.body || {}) as Record<string, unknown>;

    const patientName = readParam(body, "patient_name");
    const phone = readParam(body, "phone");
    const doctorId = readParam(body, "doctor_id");
    const reason = readParam(body, "reason");
    const source = readParam(body, "source") || "ai_receptionist";
    const tzOffsetMinutes = readIntParam(
      body,
      "tz_offset_minutes",
      DEFAULT_TZ_OFFSET_MINUTES,
    );
    const durationMinutes = readIntParam(
      body,
      "duration_minutes",
      DEFAULT_SLOT_MINUTES,
    );

    if (!patientName) {
      res.status(400).json({success: false, error: "patient_name is required"});
      return;
    }
    if (!phone) {
      res.status(400).json({success: false, error: "phone is required"});
      return;
    }
    if (!doctorId) {
      res.status(400).json({success: false, error: "doctor_id is required"});
      return;
    }
    if (durationMinutes <= 0) {
      res
        .status(400)
        .json({success: false, error: "duration_minutes must be positive"});
      return;
    }

    let scheduledStart: Date;
    try {
      scheduledStart = resolveScheduledStart(body, tzOffsetMinutes);
    } catch (error) {
      res.status(400).json({
        success: false,
        error: error instanceof Error ? error.message : "Invalid date/time",
      });
      return;
    }

    try {
      // ---- Verify doctor exists ----
      const doctorDoc = await getDb().collection("users").doc(doctorId).get();
      if (!doctorDoc.exists) {
        res.status(404).json({success: false, error: "Doctor not found"});
        return;
      }
      // The doctor may work in someone else's clinic: records belong to the
      // clinic (its id is the owner's uid), the visit to this doctor.
      const clinicId = clinicOf(doctorId, doctorDoc.data());

      // ---- Find or create patient ----
      const patientId = await findOrCreatePatient(
        clinicId,
        patientName,
        phone,
      );

      // ---- Create appointment ----
      const now = admin.firestore.Timestamp.now();
      const appointmentData: Record<string, unknown> = {
        doctorId: clinicId,
        attendingDoctorUid: doctorId,
        createdByUid: "",
        patientId: patientId,
        scheduledStart: admin.firestore.Timestamp.fromDate(scheduledStart),
        durationMinutes: durationMinutes,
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
        source: source,
        createdAt: now,
        updatedAt: now,
      };

      // ---- Reject a slot that is already taken, and create ----
      // The voice platform documents the provider call as the real
      // availability check; its local UNIQUE(doctor_id, slot_start) cannot
      // see appointments booked inside the app. The check and the write
      // share one transaction so two concurrent callers cannot both get
      // the same slot (same approach as bookFollowUpAppointment).
      const scheduledEnd = new Date(
        scheduledStart.getTime() + durationMinutes * 60_000,
      );
      const appointmentRef = getDb().collection("appointments").doc();
      const conflictId = await getDb().runTransaction(async (tx) => {
        const snapshot = await tx.get(
          busyQuery(clinicId, scheduledStart, scheduledEnd),
        );
        const startMillis = scheduledStart.getTime();
        const endMillis = scheduledEnd.getTime();
        const clash = busyIntervalsFrom(snapshot.docs, clinicId, doctorId)
          .find((b) => b.start < endMillis && startMillis < b.end);
        if (clash) return clash.id;
        tx.set(appointmentRef, appointmentData);
        return null;
      });
      if (conflictId) {
        console.warn(
          `Rejected AI booking for doctor ${doctorId} at ` +
          `${scheduledStart.toISOString()} -- conflicts with ${conflictId}`,
        );
        res.status(409).json({
          success: false,
          error: "Slot no longer available",
          conflict_appointment_id: conflictId,
        });
        return;
      }

      console.log(
        `AI receptionist created appointment ${appointmentRef.id} ` +
        `for patient ${patientId} under doctor ${doctorId} ` +
        `at ${scheduledStart.toISOString()}`,
      );

      // No WhatsApp here. CruDoc sends one reminder the evening before, from
      // the scheduled sweep in whatsapp/reminders.ts, which picks this
      // appointment up like any other. Sending a confirmation at booking time
      // as well would be a second paid message and a second chance to annoy
      // someone into blocking the shared number.

      res.status(201).json({
        success: true,
        appointment_id: appointmentRef.id,
        patient_id: patientId,
        scheduled_start: scheduledStart.toISOString(),
        duration_minutes: durationMinutes,
      });
    } catch (error) {
      const message =
        error instanceof Error ? error.message : "Unknown error";
      console.error("createAppointment failed:", message);
      res.status(500).json({success: false, error: message});
    }
  },
);

// ============================================================
// AVAILABILITY ENDPOINT (for AI Voice Receptionist)
// ============================================================

/**
 * Returns the doctor's genuinely open slots for one clinic-local day.
 *
 * The voice bot must never invent availability, so this is the single
 * source of truth it reads: a slot grid across the clinic's business
 * hours, minus every appointment already on that doctor's calendar --
 * including ones the doctor booked inside the app, which is exactly what
 * a local-database-only view would miss.
 *
 * Accepts GET (query string) or POST (JSON body):
 *   doctor_id          required -- Firebase UID, matches `users/{uid}`
 *   date               required -- YYYY-MM-DD, clinic-local
 *   open_time          optional -- HH:MM, default 09:00
 *   close_time         optional -- HH:MM, default 18:00
 *   slot_minutes       optional -- default 30
 *   tz_offset_minutes  optional -- default +330 (IST)
 *
 * Responds `{success: true, slots: [{start, end}]}` with instants as UTC
 * ISO 8601 strings, so the caller never has to guess a zone.
 */
export const getAvailability = functions.onRequest(
  {
    region: "asia-south1",
    maxInstances: 10,
    cors: true,
    secrets: [voiceBotApiKeySecret],
  },
  async (req, res) => {
    if (req.method !== "GET" && req.method !== "POST") {
      res.status(405).json({success: false, error: "Method not allowed"});
      return;
    }

    if (!authorizeVoiceBot(req, res)) return;

    const src = (req.method === "GET" ?
      req.query :
      req.body || {}) as Record<string, unknown>;

    const doctorId = readParam(src, "doctor_id");
    const date = readParam(src, "date");

    if (!doctorId) {
      res.status(400).json({success: false, error: "doctor_id is required"});
      return;
    }
    if (!date) {
      res.status(400).json({
        success: false,
        error: "date is required (ISO format, e.g. 2026-10-03)",
      });
      return;
    }

    const tzOffsetMinutes = readIntParam(
      src,
      "tz_offset_minutes",
      DEFAULT_TZ_OFFSET_MINUTES,
    );
    const slotMinutes = readIntParam(src, "slot_minutes", DEFAULT_SLOT_MINUTES);
    const openTime = readParam(src, "open_time") || DEFAULT_OPEN_TIME;
    const closeTime = readParam(src, "close_time") || DEFAULT_CLOSE_TIME;

    if (slotMinutes <= 0) {
      res
        .status(400)
        .json({success: false, error: "slot_minutes must be positive"});
      return;
    }

    let dayOpen: Date;
    let dayClose: Date;
    try {
      dayOpen = instantFromClinicLocal(date, openTime, tzOffsetMinutes);
      dayClose = instantFromClinicLocal(date, closeTime, tzOffsetMinutes);
    } catch (error) {
      res.status(400).json({
        success: false,
        error: error instanceof Error ? error.message : "Invalid date/time",
      });
      return;
    }

    if (dayClose.getTime() <= dayOpen.getTime()) {
      res.status(400).json({
        success: false,
        error: `close_time (${closeTime}) must be after open_time (${openTime})`,
      });
      return;
    }

    try {
      const doctorDoc = await getDb().collection("users").doc(doctorId).get();
      if (!doctorDoc.exists) {
        res.status(404).json({success: false, error: "Doctor not found"});
        return;
      }

      const busy = await loadBusyIntervals(
        clinicOf(doctorId, doctorDoc.data()),
        doctorId,
        dayOpen,
        dayClose,
      );

      const slots = computeOpenSlots(
        dayOpen,
        dayClose,
        slotMinutes,
        busy,
        Date.now(),
      );

      res.status(200).json({
        success: true,
        doctor_id: doctorId,
        date: date,
        slot_minutes: slotMinutes,
        slots: slots,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Unknown error";
      console.error("getAvailability failed:", message);
      res.status(500).json({success: false, error: message});
    }
  },
);

// ============================================================
// CANCELLATION ENDPOINT (for AI Voice Receptionist)
// ============================================================

/**
 * Cancels an appointment the voice bot created.
 *
 * This is a soft delete -- `status: 'cancelled'` plus `isDeleted: true`,
 * matching what the Flutter app writes -- so the slot frees up and the
 * record stays auditable rather than vanishing.
 *
 * The voice platform calls this to unwind a booking when its own
 * double-booking guard rejects the local write *after* the provider
 * booking already succeeded. Without it, that race leaves an orphaned
 * appointment on the doctor's calendar that nobody is expecting.
 *
 * Idempotent: cancelling an already-cancelled appointment succeeds.
 */
export const cancelAppointment = functions.onRequest(
  {
    region: "asia-south1",
    maxInstances: 10,
    cors: true,
    secrets: [voiceBotApiKeySecret],
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({success: false, error: "Method not allowed"});
      return;
    }

    if (!authorizeVoiceBot(req, res)) return;

    const body = (req.body || {}) as Record<string, unknown>;
    const appointmentId = readParam(body, "appointment_id");
    const reason = readParam(body, "reason");

    if (!appointmentId) {
      res
        .status(400)
        .json({success: false, error: "appointment_id is required"});
      return;
    }

    try {
      const docRef = getDb().collection("appointments").doc(appointmentId);
      const snapshot = await docRef.get();

      if (!snapshot.exists) {
        res.status(404).json({success: false, error: "Appointment not found"});
        return;
      }

      const existing = snapshot.data() || {};
      const alreadyCancelled = existing.status === "cancelled";

      if (!alreadyCancelled) {
        await docRef.update({
          status: "cancelled",
          isDeleted: true,
          // Own field: therapistNotes is the clinician's, not ours to overwrite.
          cancelReason: reason ? `Cancelled by AI receptionist: ${reason}` : null,
          updatedAt: admin.firestore.Timestamp.now(),
        });
        console.log(
          `AI receptionist cancelled appointment ${appointmentId}` +
          (reason ? ` (${reason})` : ""),
        );
      }

      res.status(200).json({
        success: true,
        appointment_id: appointmentId,
        already_cancelled: alreadyCancelled,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Unknown error";
      console.error("cancelAppointment failed:", message);
      res.status(500).json({success: false, error: message});
    }
  },
);

// ============================================================
// HELPERS
// ============================================================

/**
 * The clinic a doctor's records belong to: the clinic they joined
 * (`users/{uid}.clinicId`), else their own (a clinic's id is its owner's uid).
 */
export function clinicOf(doctorId: string, user?: admin.firestore.DocumentData): string {
  const clinicId = user?.clinicId;
  return typeof clinicId === "string" && clinicId.length > 0 ? clinicId : doctorId;
}

/**
 * Loads the intervals on a doctor's calendar that actually occupy time,
 * over [from, until).
 *
 * Only `doctorId` and `scheduledStart` are in the Firestore query so one
 * composite index covers it; `isDeleted` and `status` are filtered here
 * rather than adding index permutations. The lookback widens the window by
 * MAX_APPOINTMENT_MINUTES so an appointment starting before `from` that
 * runs into it is still seen.
 *
 * The query is exposed on its own so a transaction can run it with `tx.get`.
 */
export function busyQuery(
  clinicId: string,
  from: Date,
  until: Date,
): admin.firestore.Query {
  const queryFrom = new Date(
    from.getTime() - MAX_APPOINTMENT_MINUTES * 60_000,
  );
  return getDb()
    .collection("appointments")
    .where("doctorId", "==", clinicId)
    .where("scheduledStart", ">=", admin.firestore.Timestamp.fromDate(queryFrom))
    .where("scheduledStart", "<", admin.firestore.Timestamp.fromDate(until));
}

/** The intervals in a `busyQuery` result that block this doctor's time. */
export function busyIntervalsFrom(
  docs: admin.firestore.QueryDocumentSnapshot[],
  clinicId: string,
  doctorId: string,
): Array<{id: string; start: number; end: number}> {
  const busy: Array<{id: string; start: number; end: number}> = [];
  for (const doc of docs) {
    const data = doc.data();
    if (data.isDeleted === true) continue;
    // Only this doctor's visits block their slots. Visits made before
    // clinics had more than one doctor carry no attending doctor: they
    // are the owner's.
    const attending =
      typeof data.attendingDoctorUid === "string" && data.attendingDoctorUid ?
        data.attendingDoctorUid :
        clinicId;
    if (attending !== doctorId) continue;

    const status = typeof data.status === "string" ? data.status : "scheduled";
    if (!BLOCKING_STATUSES.has(status)) continue;

    const startTs = data.scheduledStart as admin.firestore.Timestamp | undefined;
    if (!startTs || typeof startTs.toDate !== "function") continue;

    const start = startTs.toDate().getTime();
    const duration =
      typeof data.durationMinutes === "number" && data.durationMinutes > 0 ?
        data.durationMinutes :
        DEFAULT_SLOT_MINUTES;
    busy.push({id: doc.id, start, end: start + duration * 60_000});
  }
  return busy;
}

export async function loadBusyIntervals(
  clinicId: string,
  doctorId: string,
  from: Date,
  until: Date,
): Promise<Array<{id: string; start: number; end: number}>> {
  const snapshot = await busyQuery(clinicId, from, until).get();
  return busyIntervalsFrom(snapshot.docs, clinicId, doctorId);
}

/**
 * Books one appointment for an existing patient, refusing if the doctor's
 * calendar already has a blocking visit overlapping it.
 *
 * Used by the WhatsApp follow-up flow, where two patients can pick the same
 * slot a second apart. The conflict check and the write share one Firestore
 * transaction (a transaction re-runs if a competing write lands between the
 * read and the commit), as createAppointment's now does.
 *
 * Writes the same document shape as createAppointment, which carries every
 * field Visit.fromMap reads (lib/features/appointments/data/model/
 * visits_model.dart). Like it, this writes to `appointments` only.
 *
 * `id` makes the booking idempotent: when a document with that id already
 * exists its id is returned and nothing is written, so a retried webhook
 * cannot double-book. Returns null on a conflict.
 */
export async function bookFollowUpAppointment(params: {
  clinicId: string;
  attendingDoctorUid: string;
  patientId: string;
  start: Date;
  durationMinutes?: number;
  reason?: string;
  source: "whatsapp_followup";
  id?: string;
}): Promise<string | null> {
  const db = getDb();
  const duration = params.durationMinutes && params.durationMinutes > 0 ?
    params.durationMinutes :
    DEFAULT_SLOT_MINUTES;
  const startMillis = params.start.getTime();
  const endMillis = startMillis + duration * 60_000;
  const end = new Date(endMillis);
  const ref = params.id ?
    db.collection("appointments").doc(params.id) :
    db.collection("appointments").doc();

  return db.runTransaction(async (tx) => {
    if (params.id) {
      const existing = await tx.get(ref);
      if (existing.exists) return ref.id;
    }

    const snapshot = await tx.get(busyQuery(params.clinicId, params.start, end));
    const busy = busyIntervalsFrom(
      snapshot.docs, params.clinicId, params.attendingDoctorUid,
    );
    if (busy.some((b) => b.start < endMillis && startMillis < b.end)) {
      return null;
    }

    const now = admin.firestore.Timestamp.now();
    tx.set(ref, {
      doctorId: params.clinicId,
      attendingDoctorUid: params.attendingDoctorUid,
      createdByUid: "",
      patientId: params.patientId,
      scheduledStart: admin.firestore.Timestamp.fromDate(params.start),
      durationMinutes: duration,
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
      groupId: null,
      treatmentType: params.reason || null,
      therapistNotes: null,
      therapistNotesAt: null,
      reminderStatus: null,
      calendarEventId: null,
      source: params.source,
      createdAt: now,
      updatedAt: now,
    });
    return ref.id;
  });
}

let sharedKeyring: PatientKeyring | null = null;

/**
 * The clinic's patient with this phone and first name, or a new one, stored
 * encrypted like the app's own (see `book` in voice/routes.ts). A family often
 * shares one phone, so the phone alone is not enough.
 */
export async function findOrCreatePatient(
  clinicId: string,
  name: string,
  rawPhone: string,
  keyring: PatientKeyring = (sharedKeyring ??= new PatientKeyring(getDb())),
): Promise<string> {
  const dek = await keyring.getOrCreateDek(clinicId);
  const index = phoneIndexOf(rawPhone, dek);
  const [first, ...rest] = name.split(/\s+/).filter(Boolean);
  const patients = getDb().collection("patients");

  if (index) {
    const found = await patients
      .where("doctorId", "==", clinicId)
      .where("phoneIndex", "==", index)
      .limit(10)
      .get();
    const match = found.docs.find((d) => {
      const p = d.data();
      // Patients this endpoint made before had one plain `fullName`.
      const known = decryptField(p.firstName, dek) || decryptField(p.fullName, dek) || "";
      return p.isDeleted !== true &&
        known.trim().split(/\s+/)[0].toLowerCase() === first.toLowerCase();
    });
    if (match) return match.id;
  }

  const now = admin.firestore.Timestamp.now();
  // The app keeps an Indian mobile as its 10 digits.
  const phone = normalisePhone(rawPhone)?.slice(2) ?? rawPhone;
  const ref = await patients.add({
    doctorId: clinicId,
    firstName: encryptField(first, dek),
    lastName: encryptField(rest.join(" "), dek),
    phone: encryptField(phone, dek),
    ...(index ? {phoneIndex: index} : {}),
    email: "",
    gender: "",
    diagnosis: "[]",
    notes: "",
    packageBalance: 0,
    isArchived: false,
    source: "ai_receptionist",
    createdAt: now,
    updatedAt: now,
  });
  console.log(`AI receptionist created patient ${ref.id}`);
  return ref.id;
}

// ============================================================
// TEST SEAM
// ============================================================

/**
 * Pure helpers exposed for unit tests (see functions/test/).
 *
 * Not a Cloud Function: `firebase deploy` only picks up exports built by
 * the functions SDK, so this object is inert at deploy time.
 */
export const __internal = {
  normaliseTime,
  instantFromClinicLocal,
  computeOpenSlots,
};

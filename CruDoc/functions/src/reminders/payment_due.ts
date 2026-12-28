import * as admin from "firebase-admin";
import {recordApiUsage} from "../api-usage";
import {decryptField, PatientKeyring} from "../crypto/patientCipher";
import {getConfig, getMode, WhatsAppConfig} from "../whatsapp/config";
import {getDb} from "../whatsapp/db";
import {
  CLINIC_TIME_ZONE, firstNameOf, formatDate, istDateKey, normalisePhone,
} from "../whatsapp/format";
import {filterOptedOut} from "../whatsapp/optouts";
import {assessDoctor} from "../whatsapp/reminders";
import {sendTemplateMessage} from "../whatsapp/send";
import {PAYMENT_DUE, PAYMENT_DUE_AMOUNT} from "../whatsapp/templates";
import {getTenantConfig, getTenantCreds} from "../whatsapp/tenants";
import {readVisit} from "../whatsapp/visits";
import {deliver} from "./deliver";
import {formatRupees} from "./receipts";
import {readSettings} from "./settings";

/**
 * The WhatsApp reminder for a visit that is finished and still unpaid 30
 * minutes later.
 *
 * A trigger notes the reminder as due; a sweep every five minutes reads the
 * visit again and sends only if it is still completed, unpaid and wanted.
 * Anything that cannot be checked means no message.
 *
 *   payment_due/{clinicId}_{visitId}            the queue, server only
 *   clinics/{clinicId}/money/nudge_{visitId}    what the app sees (`state`,
 *                                               `dueAt`) and its "Don't send"
 *                                               (`off`)
 *
 * WhatsApp only, sent directly and never queued, so it cannot arrive late.
 * The reminder log id holds only the visit, so a visit is reminded once, ever.
 */

export const PAYMENT_DUE_COLLECTION = "payment_due";

/** The app's own 20-minute reminder to the doctor comes first. */
export const PAYMENT_DELAY_MS = 30 * 60 * 1000;

/** A visit booked longer ago than this is history, not today's money. */
const MAX_VISIT_AGE_MS = 24 * 60 * 60 * 1000;

/** A patient seen early: how far ahead the booked time may still be. */
const MAX_VISIT_EARLY_MS = 12 * 60 * 60 * 1000;

/** A reminder this long overdue (an outage, a failing read) is dropped. */
const GIVE_UP_MS = 2 * 60 * 60 * 1000;

/** No message from 9 pm to 8 am, clinic time. */
const QUIET_FROM_HOUR = 21;
const QUIET_UNTIL_HOUR = 8;

type Doc = admin.firestore.DocumentData | undefined;

export interface PaymentDueDeps {
  now?: () => Date;
  keyring?: PatientKeyring;
}

/** Meta has to approve the templates before anything is sent. */
function templatesApproved(): boolean {
  return (process.env.WHATSAPP_PAYMENT_TEMPLATES || "").trim() === "approved";
}

export function isQuietHour(at: Date, timeZone = CLINIC_TIME_ZONE): boolean {
  const hour = Number(new Intl.DateTimeFormat("en-GB", {
    hour: "2-digit", hourCycle: "h23", timeZone,
  }).format(at));
  return hour >= QUIET_FROM_HOUR || hour < QUIET_UNTIL_HOUR;
}

function msOf(value: unknown): number | null {
  const ms = (value as admin.firestore.Timestamp | undefined)?.toMillis?.() ??
    (typeof value === "number" ? value : null);
  return ms !== null && Number.isFinite(ms) ? ms : null;
}

const completed = (d: Doc) =>
  !!d && d.status === "completed" && d.isDeleted !== true;

/** Finished, and nothing on the visit itself says the money is dealt with. */
const unpaid = (d: Doc) => completed(d) && d?.isPaid !== true &&
  !d?.packageId && !d?.invoiceId;

function nudgeRef(clinicId: string, visitId: string) {
  return getDb().collection("clinics").doc(clinicId)
    .collection("money").doc(`nudge_${visitId}`);
}

function dueRef(clinicId: string, visitId: string) {
  return getDb().collection(PAYMENT_DUE_COLLECTION)
    .doc(`${clinicId}_${visitId}`);
}

/** Whether a prepaid session package pays for the visit (as the app reads it). */
function packageCovers(
  data: Record<string, unknown>,
  soldOnKey: string,
  visitKey: string,
): boolean {
  const day = (ms: unknown) => istDateKey(new Date(Number(ms)));
  const used = Array.isArray(data.used) ? data.used : [];
  if (used.some((u) => day(u) === visitKey)) return true;
  const left = (Number(data.total) || 0) - used.length;
  if (left <= 0 || soldOnKey > visitKey) return false;
  return !data.validUntil || day(data.validUntil) >= visitKey;
}

/**
 * Whether the clinic's books already account for this visit: a payment, a
 * bill or a package. `amount` is what is due, when it was noted.
 */
async function money(
  clinicId: string,
  visitId: string,
  patientId: string,
  startMs: number,
  dek: Buffer | null,
): Promise<{settled: boolean; amount: number | null}> {
  const db = getDb();
  const visitKey = istDateKey(new Date(startMs));
  const settled = {settled: true, amount: null};
  const mine = (d: admin.firestore.DocumentData) =>
    d.doctorId === clinicId && d.isDeleted !== true;

  const [byVisit, byPatient, invoices, dues, records] = await Promise.all([
    db.collection("revenue_entries").where("visitId", "==", visitId).get(),
    db.collection("revenue_entries").where("patientId", "==", patientId).get(),
    db.collection("invoices").where("patientId", "==", patientId).get(),
    db.collection("pending_payments").where("visitId", "==", visitId).get(),
    db.collection("dental_records").where("patientId", "==", patientId).get(),
  ]);

  if (byVisit.docs.some((d) => mine(d.data()))) return settled;
  const paidThatDay = byPatient.docs.some((d) => {
    const at = msOf(d.data().date);
    return mine(d.data()) && at !== null && istDateKey(new Date(at)) === visitKey;
  });
  if (paidThatDay) return settled;
  const billed = invoices.docs.some((d) => {
    const data = d.data();
    const at = msOf(data.date);
    return mine(data) &&
      String(data.status || "").toLowerCase() !== "cancelled" &&
      // A bill whose date cannot be read counts: fail closed.
      (at === null || istDateKey(new Date(at)) >= visitKey);
  });
  if (billed) return settled;

  for (const d of records.docs) {
    const record = d.data();
    if (!mine(record) || record.kind !== "physioPackage") continue;
    const soldMs = msOf(record.recordedAt);
    let data: Record<string, unknown>;
    try {
      data = JSON.parse(decryptField(record.data, dek) ?? "");
    } catch (_) {
      // A package that cannot be read may well cover the visit.
      return settled;
    }
    const soldOn = soldMs === null ? "" : istDateKey(new Date(soldMs));
    if (packageCovers(data, soldOn, visitKey)) return settled;
  }

  let amount: number | null = null;
  for (const d of dues.docs) {
    if (!mine(d.data())) continue;
    if (d.data().isPaid === true) return settled;
    const due = Number(decryptField(d.data().amount, dek));
    if (Number.isFinite(due) && due > 0) amount = due;
  }
  return {settled: false, amount};
}

interface Ready {
  skip: null;
  send: () => Promise<void>;
}
type Check = Ready | {skip: string};

/**
 * Everything that must hold for the reminder to go at `at`. Returns why not,
 * or how to send it. Run when the reminder is noted and again when it is due.
 */
async function check(
  clinicId: string,
  visitId: string,
  visit: Doc,
  at: Date,
  deps: PaymentDueDeps,
): Promise<Check> {
  const no = (skip: string) => ({skip});
  if (!visit || !unpaid(visit) || visit.doctorId !== clinicId) {
    return no("settled");
  }
  if (visit.reminderStatus === "imported") return no("imported");
  if (!templatesApproved()) return no("template_not_approved");

  const startMs = msOf(visit.scheduledStart);
  if (startMs === null || at.getTime() - startMs > MAX_VISIT_AGE_MS ||
      startMs - at.getTime() > MAX_VISIT_EARLY_MS) {
    return no("old_visit");
  }

  const db = getDb();
  const user = (await db.collection("users").doc(clinicId).get()).data();
  const profile = assessDoctor(clinicId, user, false);
  if (!profile.eligible) return no("not_eligible");
  if (!readSettings(user).paymentRemindersEnabled) return no("switched_off");
  if (!profile.clinicName) return no("no_clinic_name");

  const tenant = await getTenantConfig(clinicId);
  if (isQuietHour(at, tenant?.timezone || CLINIC_TIME_ZONE)) {
    return no("quiet_hours");
  }
  if ((await nudgeRef(clinicId, visitId).get()).data()?.off === true) {
    return no("stopped");
  }

  const patientId = String(visit.patientId || "");
  if (!patientId) return no("no_patient");
  const patient = (await db.collection("patients").doc(patientId).get()).data();
  if (!patient || patient.doctorId !== clinicId) return no("no_patient");

  const dek = await (deps.keyring ?? new PatientKeyring(db)).dekFor(clinicId);
  const plain = (v: unknown) => decryptField(v, dek) ?? "";
  const firstName = firstNameOf({
    firstName: plain(patient.firstName),
    lastName: plain(patient.lastName),
    fullName: plain(patient.fullName),
  });
  if (!firstName) return no("no_patient_name");
  const phone = normalisePhone(plain(patient.phone));
  if (!phone) return no("no_phone");
  if (patient.remindersOptOut === true ||
      (await filterOptedOut([phone])).has(phone)) {
    return no("opted_out");
  }

  const books = await money(clinicId, visitId, patientId, startMs, dek);
  if (books.settled) return no("settled");

  // The clinic's own number when connected, else the shared one. A number
  // waiting to be reconnected is not quietly swapped for the shared one.
  let config: WhatsAppConfig;
  if (tenant?.status === "reauth_required") return no("whatsapp_off");
  try {
    if (tenant?.status === "connected") {
      const creds = await getTenantCreds(clinicId);
      config = {
        token: creds.token,
        phoneNumberId: creds.phoneNumberId,
        graphVersion: (process.env.WHATSAPP_GRAPH_VERSION || "v23.0").trim(),
        templateName: "",
        mode: getMode(),
      };
    } else {
      config = getConfig();
    }
  } catch (err) {
    console.error(`[payment_due] no number for ${clinicId}`, err);
    return no("whatsapp_off");
  }

  const spec = books.amount === null ? PAYMENT_DUE : PAYMENT_DUE_AMOUNT;
  const params: Record<string, string> = {
    patientFirstName: firstName,
    clinicName: profile.clinicName,
    date: formatDate(new Date(startMs), tenant?.timezone || CLINIC_TIME_ZONE),
  };
  if (books.amount !== null) params.amount = formatRupees(books.amount);

  return {
    skip: null,
    send: async () => {
      await deliver(
        {
          clinicId,
          settings: {...readSettings(user), channelOrder: ["whatsapp"]},
          whatsappReady: true,
          gmail: null,
        },
        {patientId, phone, email: null, optedOut: false},
        "payment_due",
        {
          refId: visitId,
          // Not the date: a visit moved and finished again is still one visit.
          dayKey: "once",
          email: null,
          whatsapp: {
            templateKey: spec.key,
            params,
            direct: async () => {
              try {
                await sendTemplateMessage({
                  to: phone, spec, config, params,
                  idempotencyKey: `payment_due_${visitId}`,
                });
              } catch (err) {
                await recordApiUsage(
                  clinicId, "whatsapp", spec.key, {error: true},
                );
                throw err;
              }
              await recordApiUsage(clinicId, "whatsapp", spec.key);
              return "sent";
            },
          },
        },
      );
    },
  };
}

/** One write to one visit: notes the reminder, or drops a waiting one. */
export async function notePaymentDue(
  visitId: string,
  collection: string,
  before: Doc,
  after: Doc,
  deps: PaymentDueDeps = {},
): Promise<"scheduled" | "cancelled" | "ignored"> {
  const clinicId = String((after ?? before)?.doctorId || "");
  if (!clinicId) return "ignored";
  const finished = !completed(before) && unpaid(after);
  const gone = unpaid(before) && !unpaid(after);
  if (!finished && !gone) return "ignored";

  const ref = dueRef(clinicId, visitId);
  const known = (await ref.get()).data();

  if (gone) {
    if (known?.state !== "waiting") return "ignored";
    // The other collection may hold the visit now (clinic to home).
    if (unpaid(await readVisit(visitId, collection))) return "ignored";
    await ref.set({clinicId, visitId, collection, state: "cancelled"});
    await nudgeRef(clinicId, visitId).set({state: "cancelled"}, {merge: true});
    return "cancelled";
  }

  if (known?.state === "waiting" || known?.state === "sent") return "ignored";
  const now = deps.now?.() ?? new Date();
  const dueAt = new Date(now.getTime() + PAYMENT_DELAY_MS);
  const ready = await check(clinicId, visitId, after, dueAt, deps);
  if (ready.skip !== null) return "ignored";

  const due = admin.firestore.Timestamp.fromDate(dueAt);
  await ref.set(
    {clinicId, visitId, collection, state: "waiting", dueAt: due},
  );
  await nudgeRef(clinicId, visitId)
    .set({state: "waiting", dueAt: due}, {merge: true});
  return "scheduled";
}

/** Sends every reminder that is due and still wanted. */
export async function sweepPaymentsDue(
  deps: PaymentDueDeps = {},
): Promise<{due: number; sent: number; skipped: number}> {
  const now = deps.now?.() ?? new Date();
  const snap = await getDb().collection(PAYMENT_DUE_COLLECTION)
    .where("dueAt", "<=", admin.firestore.Timestamp.fromDate(now))
    .limit(200)
    .get();

  const counts = {due: snap.docs.length, sent: 0, skipped: 0};
  for (const doc of snap.docs) {
    const {clinicId, visitId, collection, dueAt} = doc.data();
    const close = async (state: "sent" | "skipped", reason?: string) => {
      await doc.ref.set({
        clinicId, visitId, collection, state, reason: reason ?? null,
      });
      await nudgeRef(clinicId, visitId).set({state}, {merge: true});
    };
    try {
      if (now.getTime() - (msOf(dueAt) ?? 0) > GIVE_UP_MS) {
        await close("skipped", "too_late");
        counts.skipped++;
        continue;
      }
      const visit = await readVisit(visitId, collection);
      const ready = await check(clinicId, visitId, visit, now, deps);
      if (ready.skip !== null) {
        await close("skipped", ready.skip);
        counts.skipped++;
        continue;
      }
      await ready.send();
      // Sent, or tried and logged: either way it is not tried again.
      await close("sent");
      counts.sent++;
    } catch (err) {
      // Left waiting for the next sweep, until GIVE_UP_MS.
      console.error(`[payment_due] ${visitId}: ${(err as Error)?.message}`);
    }
  }
  return counts;
}

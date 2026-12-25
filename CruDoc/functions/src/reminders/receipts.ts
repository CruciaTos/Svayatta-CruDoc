import * as admin from "firebase-admin";
import {getDb} from "../whatsapp/db";
import {
  CLINIC_TIME_ZONE, firstNameOf, formatDate, istDateKey, normalisePhone,
} from "../whatsapp/format";
import {assessDoctor} from "../whatsapp/reminders";
import {decryptField, PatientKeyring} from "../crypto/patientCipher";
import {buildClinicContext, deliver, logSkip} from "./deliver";
import {renderEmail} from "./settings";

/**
 * The receipt a patient gets once an invoice is fully paid.
 *
 * Unlike reminders and recalls there is no sweep: money is taken at the
 * counter and the confirmation is worth nothing an hour later, so this runs
 * from the invoice document itself, the moment the app marks it `Paid`.
 *
 * `invoices/{id}.status` is plain text; `amount`, `patientName`, `service`,
 * `notes` and `billJson` are encrypted with the clinic's own key, the same
 * one patient fields use (`crypto/patientCipher`).
 *
 * Email only, for now. A receipt is business-initiated and lands outside
 * WhatsApp's 24-hour window, so it needs a template Meta has approved;
 * until the clinic has one, `whatsapp: null` below makes deliver() fall
 * straight through to email rather than fail.
 *
 * Off unless the clinic turns receipts on. See settings.ts.
 */

/** Paid in full. Anything else the clinic is still chasing. */
const PAID = "paid";

export type ReceiptOutcome =
  | "sent" | "queued" | "failed" | "skipped" | "already_handled" | "ignored";

/** "₹1,20,000" — Indian grouping, no paise: a receipt is read, not audited. */
export function formatRupees(amount: number): string {
  const whole = Math.round(Math.abs(amount));
  const s = String(whole);
  // Last three digits, then pairs: 1234567 -> 12,34,567.
  const tail = s.slice(-3);
  const head = s.slice(0, -3);
  const grouped = head ?
    `${head.replace(/\B(?=(\d{2})+(?!\d))/g, ",")},${tail}` :
    tail;
  return `${amount < 0 ? "-" : ""}₹${grouped}`;
}

/** The moment the payment was recorded, falling back to the invoice date. */
function paidAtOf(data: admin.firestore.DocumentData): Date {
  const ms = Number(data.updatedAt ?? data.date ?? 0);
  return Number.isFinite(ms) && ms > 0 ? new Date(ms) : new Date();
}

/** An invoice first seen already paid is news for this long. */
const NEW_INVOICE_MAX_AGE_MS = 48 * 60 * 60 * 1000;

/**
 * Whether an invoice that arrived already paid was paid just now. A restored
 * backup, an import and an old bill typed in today arrive the same way, and
 * none of those is money the patient handed over this week.
 */
function paidJustNow(data: admin.firestore.DocumentData, now: Date): boolean {
  const recent = (value: unknown) => {
    const ms = Number(value ?? NaN);
    return Math.abs(now.getTime() - ms) <= NEW_INVOICE_MAX_AGE_MS;
  };
  return recent(data.createdAt) && recent(data.date);
}

/**
 * Sends the receipt for one invoice that has just been paid.
 *
 * `before` and `after` are the raw documents either side of the write. Only
 * the crossing into "Paid" sends: an edit to an invoice that was already
 * paid must not mail the patient a second time, and the reminder log's own
 * id guards the rest. An invoice created already paid has no `before`.
 */
export async function sendReceiptForInvoice(
  invoiceId: string,
  before: admin.firestore.DocumentData | undefined,
  after: admin.firestore.DocumentData | undefined,
  keyring?: PatientKeyring,
  now: Date = new Date(),
): Promise<ReceiptOutcome> {
  if (!after) return "ignored";
  const wasPaid = String(before?.status || "").toLowerCase() === PAID;
  const isPaid = String(after.status || "").toLowerCase() === PAID;
  if (!isPaid || wasPaid) return "ignored";
  if (!before && !paidJustNow(after, now)) return "ignored";

  const clinicId = String(after.doctorId || "");
  const patientId = String(after.patientId || "") || null;
  if (!clinicId) return "ignored";

  const db = getDb();
  const userSnap = await db.collection("users").doc(clinicId).get();
  const userData = userSnap.exists ? userSnap.data() : undefined;
  const profile = assessDoctor(clinicId, userData, false);
  if (!profile.eligible) return "skipped";

  const ctx = await buildClinicContext(clinicId, userData, profile.clinicPhone);
  if (!ctx.settings.receiptsEnabled) return "ignored";

  const paidAt = paidAtOf(after);
  const dayKey = istDateKey(paidAt);

  if (!patientId) {
    await logSkip(clinicId, "receipt", invoiceId, dayKey, null, "no_patient");
    return "skipped";
  }

  let dek: Buffer | null = null;
  try {
    dek = await (keyring ?? new PatientKeyring(db)).dekFor(clinicId);
  } catch (err) {
    console.error(
      `[receipts] cannot unwrap the key for ${clinicId}: ${(err as Error).message}`,
    );
  }
  const plain = (v: unknown) => decryptField(v, dek) ?? "";

  const patientSnap = await db.collection("patients").doc(patientId).get();
  const patient = patientSnap.exists ? patientSnap.data() : undefined;
  const firstName = patient ? firstNameOf({
    firstName: plain(patient.firstName),
    lastName: plain(patient.lastName),
    fullName: plain(patient.fullName),
  }) : "";
  if (!patient || !firstName) {
    await logSkip(
      clinicId, "receipt", invoiceId, dayKey, patientId, "no_patient_name",
    );
    return "skipped";
  }

  const amount = Number(plain(after.amount));
  if (!Number.isFinite(amount) || amount <= 0) {
    // An unreadable or zero amount would read as "we received ₹0". Say
    // nothing rather than something wrong about money.
    await logSkip(
      clinicId, "receipt", invoiceId, dayKey, patientId, "no_amount",
    );
    return "skipped";
  }

  const vars = {
    patient: firstName,
    date: formatDate(paidAt, CLINIC_TIME_ZONE),
    time: "",
    clinic: profile.clinicName,
    doctor: profile.doctorName,
    amount: formatRupees(amount),
    invoice: String(after.invoiceNumber || "").trim(),
  };

  const result = await deliver(
    ctx,
    {
      patientId,
      phone: normalisePhone(plain(patient.phone)),
      email: plain(patient.email).trim().toLowerCase() || null,
      optedOut: patient.remindersOptOut === true,
    },
    "receipt",
    {
      refId: invoiceId,
      dayKey,
      // Email only until Meta approves a receipt template. See the note above.
      whatsapp: null,
      email: renderEmail(ctx.settings.email.receipt, vars, "receipt"),
    },
  );

  if (result.status === "already_handled") return "already_handled";
  if (result.status === "sent") return "sent";
  if (result.status === "queued") return "queued";
  if (result.status === "failed") return "failed";
  return "skipped";
}

import * as admin from "firebase-admin";

/**
 * A clinic's reminder settings and message wording.
 *
 * Stored on the owner's `users/{uid}` document, next to the existing
 * `whatsappRemindersEnabled` switch the app already writes:
 *
 *   whatsappRemindersEnabled  appointment reminders on/off (absent = on)
 *   recallsEnabled            automatic recalls on/off (absent = off)
 *   receiptsEnabled           payment receipts on/off (absent = off)
 *   visitUpdatesEnabled       booked, moved, cancelled and on-the-way
 *                             messages on/off (absent = off)
 *   paymentRemindersEnabled   WhatsApp reminder for an unpaid visit
 *                             (absent = on)
 *   reminderChannelOrder      ["whatsapp", "email"] in the clinic's order
 *   reminderTemplates         { reminder: {emailSubject, emailBody},
 *                               recall:   {emailSubject, emailBody},
 *                               receipt:  {emailSubject, emailBody} }
 *
 * WhatsApp wording is not editable: Meta approves a template once, so the
 * clinic only ever uses CruDoc's approved names.
 */

/** The kinds a clinic can reword. */
export type WordedKind = "reminder" | "recall" | "receipt";
/** News about one visit, in CruDoc's own words. See visit_updates.ts. */
export type VisitKind = "booked" | "moved" | "cancelled" | "on_the_way";
/** An unpaid visit, by WhatsApp only. See payment_due.ts. */
export type ReminderKind = WordedKind | VisitKind | "payment_due";
export type Channel = "whatsapp" | "email";

export interface EmailTemplate {
  subject: string;
  body: string;
}

export interface ReminderSettings {
  remindersEnabled: boolean;
  recallsEnabled: boolean;
  receiptsEnabled: boolean;
  visitUpdatesEnabled: boolean;
  paymentRemindersEnabled: boolean;
  channelOrder: Channel[];
  email: Record<WordedKind, EmailTemplate>;
}

export interface TemplateVars {
  patient: string;
  date: string;
  time: string;
  clinic: string;
  doctor: string;
  /** Recall only: the reason on the recall, e.g. "check-up and cleaning". */
  reason?: string;
  /** Receipt only: what was paid, already formatted, e.g. "Rs. 1,200". */
  amount?: string;
  /** Receipt only: the clinic's own invoice number, blank if it has none. */
  invoice?: string;
}

export const DEFAULT_EMAIL_TEMPLATES: Record<WordedKind, EmailTemplate> = {
  reminder: {
    subject: "Appointment reminder from {clinic}",
    body:
      "Hi {patient},\n\n" +
      "This is a reminder of your appointment with {doctor} at {clinic} " +
      "on {date} at {time}.\n\n" +
      "If you need to reschedule, please call the clinic.\n\n" +
      "See you soon,\n{clinic}",
  },
  recall: {
    subject: "Time for your next visit to {clinic}",
    body:
      "Hi {patient},\n\n" +
      "It is time to book your next visit with {doctor} at {clinic}. " +
      "Your recall is due on {date}.\n\n" +
      "Please call the clinic to pick a time that suits you.\n\n" +
      "Thank you,\n{clinic}",
  },
  receipt: {
    subject: "Payment received by {clinic}",
    body:
      "Hi {patient},\n\n" +
      "We have received {amount} on {date}. Thank you.\n\n" +
      "This email confirms the payment. Please keep it for your records.\n\n" +
      "{clinic}",
  },
};

export const EMAIL_FOOTER =
  "You're receiving this because you're a patient of {clinic}. " +
  "To stop these reminders, reply to this email or let the clinic know.";

/**
 * A receipt is a record of money taken, not a reminder, so it does not
 * invite the patient to turn anything off: a clinic that stopped sending
 * these would still have taken the payment.
 */
export const RECEIPT_FOOTER =
  "This is a record of a payment to {clinic}. " +
  "If anything here looks wrong, please contact the clinic.";

const MAX_SUBJECT = 200;
const MAX_BODY = 3000;

function cleanText(value: unknown, max: number, fallback: string): string {
  if (typeof value !== "string") return fallback;
  const trimmed = value.trim();
  return trimmed ? trimmed.slice(0, max) : fallback;
}

/** Reads settings off the owner's profile, falling back to the defaults. */
export function readSettings(
  data: admin.firestore.DocumentData | undefined,
): ReminderSettings {
  const d = data || {};

  const rawOrder = Array.isArray(d.reminderChannelOrder) ?
    d.reminderChannelOrder.map((c: unknown) => String(c)) :
    [];
  const order: Channel[] = [];
  for (const c of rawOrder) {
    if ((c === "whatsapp" || c === "email") && !order.includes(c)) {
      order.push(c);
    }
  }
  for (const c of ["whatsapp", "email"] as Channel[]) {
    if (!order.includes(c)) order.push(c);
  }

  const stored = (d.reminderTemplates && typeof d.reminderTemplates === "object") ?
    d.reminderTemplates as Record<string, Record<string, unknown>> :
    {};
  const email = {} as Record<WordedKind, EmailTemplate>;
  for (const kind of ["reminder", "recall", "receipt"] as WordedKind[]) {
    const def = DEFAULT_EMAIL_TEMPLATES[kind];
    const mine = stored[kind] || {};
    email[kind] = {
      subject: cleanText(mine.emailSubject, MAX_SUBJECT, def.subject),
      body: cleanText(mine.emailBody, MAX_BODY, def.body),
    };
  }

  return {
    remindersEnabled: d.whatsappRemindersEnabled !== false,
    recallsEnabled: d.recallsEnabled === true,
    // Off unless the clinic turns it on. Receipts go to real patients the
    // moment money is taken, so no clinic starts sending them by surprise.
    receiptsEnabled: d.receiptsEnabled === true,
    // Off for the same reason: the first booking after an update would
    // otherwise mail a patient nobody meant to mail.
    visitUpdatesEnabled: d.visitUpdatesEnabled === true,
    paymentRemindersEnabled: d.paymentRemindersEnabled !== false,
    channelOrder: order,
    email,
  };
}

/** Replaces {patient}, {date}, {time}, {clinic}, {doctor}, {reason}, {amount} and {invoice}. */
export function fill(template: string, vars: TemplateVars): string {
  return template.replace(
    /\{(patient|date|time|clinic|doctor|reason|amount|invoice)\}/g,
    (_, key: keyof TemplateVars) => (vars[key] ?? "").toString(),
  );
}

/** The email as sent: the clinic's wording plus the fixed footer. */
export function renderEmail(
  template: EmailTemplate,
  vars: TemplateVars,
  kind: WordedKind = "reminder",
): EmailTemplate {
  const footer = kind === "receipt" ? RECEIPT_FOOTER : EMAIL_FOOTER;
  return {
    subject: fill(template.subject, vars),
    body: `${fill(template.body, vars)}\n\n--\n${fill(footer, vars)}`,
  };
}

export const VISIT_FOOTER =
  "You're receiving this because you're a patient of {clinic}. " +
  "To stop these messages, reply to this email or let the clinic know.";

/**
 * The email for a change to one visit. Names no treatment and no address: it
 * may be read on a locked screen.
 */
export function visitEmail(
  kind: VisitKind,
  vars: TemplateVars & {
    /** Moved only: the time they had before, e.g. "Tue, 6 Oct at 11:00 AM". */
    was?: string;
  },
): EmailTemplate {
  const {patient, date, time, clinic, doctor, was} = vars;
  const change = "If this does not suit you, please call the clinic.";
  const text: Record<VisitKind, [string, string[]]> = {
    booked: [
      `Your appointment at ${clinic} is booked`,
      [
        `Your appointment with ${doctor} at ${clinic} is booked for ${date} at ${time}.`,
        change,
      ],
    ],
    moved: [
      `Your appointment at ${clinic} has a new time`,
      [
        `Your appointment with ${doctor} at ${clinic} is now on ${date} at ${time}.` +
          (was ? ` It was on ${was}.` : ""),
        change,
      ],
    ],
    cancelled: [
      `Your appointment at ${clinic} is cancelled`,
      [
        `Your appointment with ${doctor} at ${clinic} on ${date} at ${time} is cancelled.`,
        "To book another time, please call the clinic.",
      ],
    ],
    on_the_way: [
      `Your home visit from ${clinic} is on the way`,
      [`${doctor} from ${clinic} has left for your home visit.`],
    ],
  };
  const [subject, lines] = text[kind];
  return {
    subject,
    body: `Hi ${patient},\n\n${lines.join("\n\n")}\n\n${clinic}` +
      `\n\n--\n${fill(VISIT_FOOTER, vars)}`,
  };
}

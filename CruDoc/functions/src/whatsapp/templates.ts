/**
 * The message templates CruDoc sends.
 *
 * Meta requires every business-initiated message to use a template approved in
 * advance. Free text only reaches a patient inside the 24-hour window their own
 * reply opens, which is not how a reminder is triggered.
 *
 * Launch sends one template from one shared CruDoc number, so there is exactly
 * one entry here. Per-clinic numbers and the wider catalogue are the upgrade
 * path (see docs/whatsapp-meta-status.md); this file is where they would
 * return, which is why it is still a registry rather than a single constant.
 *
 * Writing bodies that pass review:
 *  - A body may not start or end with a variable, and two variables may not sit
 *    next to each other.
 *  - Variables are numbered from 1, in the order they appear.
 *  - A body that is mostly one big variable gets rejected.
 *  - UTILITY is for messages about something the patient already did. Anything
 *    that reads promotional gets re-categorised as MARKETING, which costs more
 *    and needs its own opt-in.
 */

export type TemplateCategory = "UTILITY" | "MARKETING";

export interface TemplateSpec {
  /** Stable internal key. Never sent to Meta. */
  key: string;
  /** The name registered in WhatsApp Manager. */
  name: string;
  category: TemplateCategory;
  /** Language code. Must match how the template was created. */
  language: string;
  /** Named parameters, in the positional order the body expects. */
  paramOrder: string[];
  /** Body text as submitted to Meta, with {{n}} placeholders. */
  body: string;
  /** Sample values Meta shows reviewers. */
  example: Record<string, string>;
  /**
   * A DOCUMENT header, for a template that carries a PDF.
   *
   * Meta wants the header declared when the template is created and filled
   * with a media id at send time. The id comes from uploading the file to
   * the /media endpoint, so the PDF never has to sit at a public URL.
   */
  documentHeader?: boolean;
}

/**
 * The day-before appointment reminder.
 *
 * Deliberately carries no medical information. A reminder naming a procedure
 * would disclose health data to anyone who glances at the patient's phone, and
 * would also read as something other than a utility message to Meta.
 */
export const APPOINTMENT_REMINDER: TemplateSpec = {
  key: "appointment_reminder",
  name: "appointment_reminder_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: [
    "patientFirstName",
    "clinicName",
    "doctorName",
    "date",
    "time",
    "clinicPhone",
  ],
  body:
    "Hi {{1}}, this is a reminder of your appointment at {{2}} with {{3}} on " +
    "{{4}} at {{5}}. To reschedule, please call the clinic on {{6}}. " +
    "Reply STOP to stop these reminders.",
  example: {
    patientFirstName: "Rahul",
    clinicName: "Smile Dental Clinic",
    doctorName: "Dr. Mehta",
    date: "Tue, 6 Oct",
    time: "11:00 AM",
    clinicPhone: "9812345678",
  },
};

/**
 * The recall: a patient the clinic asked to see again by a given date.
 *
 * Like the reminder it names no treatment, so nothing about the patient's
 * health shows on a locked screen. Meta may treat a recall as MARKETING; if it
 * does, resubmit under that category and change it here to match.
 */
export const RECALL_REMINDER: TemplateSpec = {
  key: "recall_reminder",
  name: "recall_reminder_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: [
    "patientFirstName",
    "clinicName",
    "doctorName",
    "date",
    "clinicPhone",
  ],
  body:
    "Hi {{1}}, it is time to book your next visit to {{2}} with {{3}}. " +
    "Your check-up is due on {{4}}. To book, please call the clinic on {{5}}. " +
    "Reply STOP to stop these reminders.",
  example: {
    patientFirstName: "Rahul",
    clinicName: "Smile Dental Clinic",
    doctorName: "Dr. Mehta",
    date: "Tue, 6 Oct",
    clinicPhone: "9812345678",
  },
};

/**
 * The follow-up slot request: the doctor's note named a day to come back, and
 * about five days before it we ask the patient which time suits them. The
 * patient's reply (free text, or a pick from a list of free slots) is then
 * booked by the server (src/followups).
 *
 * Names no treatment, like the reminder and the recall. It reads as a
 * utility message about a visit the patient already had; if Meta
 * re-categorises it as MARKETING, resubmit under that category and change it
 * here to match.
 */
export const FOLLOWUP_SLOT_REQUEST: TemplateSpec = {
  key: "followup_slot_request",
  name: "followup_slot_request_v1",
  category: "UTILITY",
  language: "en",
  // Doctor before clinic so the variables are numbered in order of appearance
  // ("{{2}} at {{3}}"), which the template tests hold every body to.
  paramOrder: ["patientFirstName", "doctorName", "clinicName", "date"],
  body:
    "Hi {{1}}, {{2}} at {{3}} would like to see you again on {{4}}. " +
    "Please reply with the time that suits you best (for example 5 PM) and " +
    "we will book it for you. Reply STOP to stop messages.",
  example: {
    patientFirstName: "Rahul",
    clinicName: "Smile Dental Clinic",
    doctorName: "Dr. Mehta",
    date: "Mon, 21 Dec",
  },
};

/**
 * A general clinic campaign — a health advisory, a camp, a vaccination drive,
 * a reopening notice.
 *
 * MARKETING, because it is business-initiated outreach rather than a message
 * about something the patient already did; it therefore needs its own opt-in
 * and carries a "Stop promotions" button (added by {@link buildCreationPayload}).
 *
 * The doctor's composed note becomes the single {{3}} variable, held between a
 * fixed sender line and a fixed opt-out line. That keeps the body from being
 * "mostly one variable" — which Meta rejects — and guarantees every campaign
 * message tells the patient how to stop.
 *
 * NOTE: the body here must be submitted to and approved by Meta before it can
 * send, and the registered name/language/category must match this spec. Refine
 * the wording with the clinic before submitting.
 */
export const CLINIC_CAMPAIGN: TemplateSpec = {
  key: "clinic_campaign",
  name: "clinic_campaign_v1",
  category: "MARKETING",
  language: "en",
  paramOrder: ["patientFirstName", "clinicName", "message", "clinicPhone"],
  body:
    "Hi {{1}}, an update from {{2}}. {{3}} For any questions or to book, " +
    "call us on {{4}}. Reply STOP to opt out of these updates.",
  example: {
    patientFirstName: "Rahul",
    clinicName: "Smile Dental Clinic",
    message:
      "We are holding a free dental check-up camp this Sunday, 10 AM to 2 PM.",
    clinicPhone: "9812345678",
  },
};

/**
 * The low Sarvam page credits notice, sent to the clinic OWNER (not a patient)
 * from src/scan-credits-nudge.ts when the balance falls below 10, below 5 and
 * to 0.
 *
 * REGISTER THIS IN WHATSAPP MANAGER BEFORE IT CAN SEND:
 *   Name      scan_credits_low_v1
 *   Category  UTILITY
 *   Language  en
 *   Body      Your CruDoc Sarvam page credits are low: you have {{1}} left.
 *             {{2}} Reply STOP to stop these notices.
 *   Samples   {{1}} = 5 credits    {{2}} = Buy more in Subscription & Billing.
 *
 * {{1}} is "N credits" ("1 credit", "no credits" at zero); {{2}} is the buy
 * hint. The body names no patient or treatment. Reply STOP reaches the usual
 * whatsapp_optouts list, which the nudge honours.
 */
export const SCAN_CREDITS_LOW: TemplateSpec = {
  key: "scan_credits_low",
  name: "scan_credits_low_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: ["creditsLeft", "buyHint"],
  body:
    "Your CruDoc Sarvam page credits are low: you have {{1}} left. {{2}} " +
    "Reply STOP to stop these notices.",
  example: {
    creditsLeft: "5 credits",
    buyHint: "Buy more in Subscription & Billing.",
  },
};

/**
 * News about one visit: booked, moved, cancelled, and the doctor setting off
 * for a home visit (src/reminders/visit_updates.ts).
 *
 * REGISTER ALL FOUR IN WHATSAPP MANAGER (UTILITY, en), then set
 * WHATSAPP_VISIT_TEMPLATES=approved. Until then these go by email, and a
 * moved visit uses the appointment reminder template.
 */
const VISIT_EXAMPLE = {
  patientFirstName: "Rahul",
  clinicName: "Smile Dental Clinic",
  doctorName: "Dr. Mehta",
  date: "Tue, 6 Oct",
  time: "11:00 AM",
  clinicPhone: "9812345678",
};
const VISIT_PARAMS = [
  "patientFirstName", "clinicName", "doctorName", "date", "time", "clinicPhone",
];

export const VISIT_BOOKED: TemplateSpec = {
  key: "visit_booked",
  name: "visit_booked_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: VISIT_PARAMS,
  body:
    "Hi {{1}}, your appointment at {{2}} with {{3}} is booked for {{4}} at " +
    "{{5}}. To change it, please call the clinic on {{6}}. " +
    "Reply STOP to stop these messages.",
  example: VISIT_EXAMPLE,
};

export const VISIT_MOVED: TemplateSpec = {
  key: "visit_moved",
  name: "visit_moved_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: VISIT_PARAMS,
  body:
    "Hi {{1}}, your appointment at {{2}} with {{3}} has moved. It is now on " +
    "{{4}} at {{5}}. If this does not suit you, please call the clinic on " +
    "{{6}}. Reply STOP to stop these messages.",
  example: VISIT_EXAMPLE,
};

export const VISIT_CANCELLED: TemplateSpec = {
  key: "visit_cancelled",
  name: "visit_cancelled_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: VISIT_PARAMS,
  body:
    "Hi {{1}}, your appointment at {{2}} with {{3}} on {{4}} at {{5}} is " +
    "cancelled. To book another time, please call the clinic on {{6}}. " +
    "Reply STOP to stop these messages.",
  example: VISIT_EXAMPLE,
};

export const VISIT_ON_THE_WAY: TemplateSpec = {
  key: "visit_on_the_way",
  name: "visit_on_the_way_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: [
    "patientFirstName", "doctorName", "clinicName", "clinicPhone",
  ],
  body:
    "Hi {{1}}, {{2}} from {{3}} has left for your home visit. If you need to " +
    "reach us, please call {{4}}. Reply STOP to stop these messages.",
  example: VISIT_EXAMPLE,
};

/**
 * The receipt for a payment the patient has just made.
 *
 * Carries the money and nothing clinical: an amount and a clinic name say
 * only that the patient paid, which is what a receipt is for, and nothing
 * about their health shows on a locked screen. UTILITY, because it is about
 * something the patient has already done.
 *
 * The PDF rides in a DOCUMENT header, so the receipt is the attachment
 * rather than a link the patient has to trust and open.
 */
export const PAYMENT_RECEIPT: TemplateSpec = {
  key: "payment_receipt",
  name: "payment_receipt_v1",
  category: "UTILITY",
  language: "en",
  documentHeader: true,
  paramOrder: ["patientFirstName", "amount", "clinicName"],
  body:
    "Hi {{1}}, we have received {{2}}. Your receipt from {{3}} is attached. " +
    "Reply STOP to stop these messages.",
  example: {
    patientFirstName: "Rahul",
    amount: "\u20B9500",
    clinicName: "Smile Dental Clinic",
  },
};

/**
 * A visit finished 30 minutes ago with no payment recorded
 * (reminders/payment_due.ts). Names no treatment. Sent only once Meta has
 * approved it: set WHATSAPP_PAYMENT_TEMPLATES=approved.
 */
export const PAYMENT_DUE: TemplateSpec = {
  key: "payment_due",
  name: "payment_due_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: ["patientFirstName", "clinicName", "date"],
  body:
    "Hi {{1}}, thank you for visiting {{2}} on {{3}}. The payment for this " +
    "visit is still pending. If you have already paid, please ignore this " +
    "message. Reply STOP to stop these reminders.",
  example: {
    patientFirstName: "Rahul",
    clinicName: "Smile Dental Clinic",
    date: "Tue, 6 Oct",
  },
};

/** The same, for when the amount due is on record. */
export const PAYMENT_DUE_AMOUNT: TemplateSpec = {
  key: "payment_due_amount",
  name: "payment_due_amount_v1",
  category: "UTILITY",
  language: "en",
  paramOrder: ["patientFirstName", "clinicName", "date", "amount"],
  body:
    "Hi {{1}}, thank you for visiting {{2}} on {{3}}. A payment of {{4}} for " +
    "this visit is still pending. If you have already paid, please ignore " +
    "this message. Reply STOP to stop these reminders.",
  example: {
    patientFirstName: "Rahul",
    clinicName: "Smile Dental Clinic",
    date: "Tue, 6 Oct",
    amount: "\u20B9500",
  },
};

export const TEMPLATES: Record<string, TemplateSpec> = {
  [PAYMENT_DUE.key]: PAYMENT_DUE,
  [PAYMENT_DUE_AMOUNT.key]: PAYMENT_DUE_AMOUNT,
  [APPOINTMENT_REMINDER.key]: APPOINTMENT_REMINDER,
  [RECALL_REMINDER.key]: RECALL_REMINDER,
  [FOLLOWUP_SLOT_REQUEST.key]: FOLLOWUP_SLOT_REQUEST,
  [CLINIC_CAMPAIGN.key]: CLINIC_CAMPAIGN,
  [SCAN_CREDITS_LOW.key]: SCAN_CREDITS_LOW,
  [PAYMENT_RECEIPT.key]: PAYMENT_RECEIPT,
  [VISIT_BOOKED.key]: VISIT_BOOKED,
  [VISIT_MOVED.key]: VISIT_MOVED,
  [VISIT_CANCELLED.key]: VISIT_CANCELLED,
  [VISIT_ON_THE_WAY.key]: VISIT_ON_THE_WAY,
};

export const TEMPLATE_KEYS = Object.keys(TEMPLATES);

export function templateFor(key: string): TemplateSpec {
  const t = TEMPLATES[key];
  if (!t) throw new Error(`Unknown WhatsApp template: ${key}`);
  return t;
}

/** Strips what Meta rejects: newlines, tabs, and long runs of spaces. */
export function sanitiseParam(value: string | null | undefined): string {
  if (!value) return "";
  return value.replace(/[\r\n\t]+/g, " ").replace(/ {4,}/g, "   ").trim();
}

/**
 * Turns named parameters into the positional array Meta expects.
 *
 * Parameters stay named everywhere else and only become positional here. The
 * old code passed six positional strings straight from the call site, so the
 * clinic name and the doctor name could be — and were — the wrong way round
 * without anything failing: the patient simply received a plausible message
 * with the wrong words in it.
 *
 * A missing value throws rather than sending a blank, because Meta accepts an
 * empty parameter and the patient gets "your appointment at  with ".
 */
export function toPositionalParams(
  spec: TemplateSpec,
  params: Record<string, string>,
): string[] {
  const missing: string[] = [];
  const ordered = spec.paramOrder.map((name) => {
    const value = sanitiseParam(params[name]);
    if (!value) missing.push(name);
    return value;
  });

  if (missing.length) {
    throw new Error(`Template ${spec.key} is missing: ${missing.join(", ")}`);
  }
  return ordered;
}

/** The `components` array for a send. */
export function buildMessageComponents(
  spec: TemplateSpec,
  params: Record<string, string>,
  mediaId?: string,
): Array<Record<string, unknown>> {
  const components: Array<Record<string, unknown>> = [];

  if (spec.documentHeader) {
    if (!mediaId) {
      throw new Error(
        `Template ${spec.key} carries a document header but no media id`,
      );
    }
    components.push({
      type: "header",
      parameters: [{
        type: "document",
        document: {id: mediaId, filename: params.fileName || "receipt.pdf"},
      }],
    });
  }

  components.push({
    type: "body",
    parameters: toPositionalParams(spec, params).map((text) => ({
      type: "text",
      text,
    })),
  });
  return components;
}

/**
 * The payload for creating this template in WhatsApp Manager.
 *
 * The template is registered by hand once (see whatsapp_shared_number.md
 * section 3), so this is not called in production. It exists so the body and
 * the examples that were submitted live beside the code that sends them, and
 * so the tests can check the body against Meta's formatting rules.
 */
export function buildCreationPayload(
  spec: TemplateSpec,
): Record<string, unknown> {
  const components: Array<Record<string, unknown>> = [];

  if (spec.documentHeader) {
    // Meta wants a sample file at review time; the handle comes from the
    // resumable upload API and is pasted in when the template is submitted.
    components.push({
      type: "HEADER",
      format: "DOCUMENT",
      example: {header_handle: ["<sample-pdf-handle>"]},
    });
  }

  components.push({
    type: "BODY",
    text: spec.body,
    example: {
      body_text: [spec.paramOrder.map((n) => spec.example[n] || n)],
    },
  });

  if (spec.category === "MARKETING") {
    components.push({
      type: "BUTTONS",
      buttons: [{type: "QUICK_REPLY", text: "Stop promotions"}],
    });
  }

  return {
    name: spec.name,
    language: spec.language,
    category: spec.category,
    components,
  };
}

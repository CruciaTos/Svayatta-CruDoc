/**
 * Constants for the WhatsApp follow-up booking flow.
 *
 * Working hours are not constants here: the app already stores each doctor's
 * hours, slot length and days off on `users/{uid}.aiReceptionist` (read with
 * scheduleFrom in voice/schedule.ts), and that is what the free-slot list is
 * built from. Its default (09:00-18:00, Sunday closed, 30-minute slots) applies
 * to a doctor who never set any, so there is one source of truth for "when is
 * this doctor free" instead of a second one that could disagree.
 */

/** One request per visit; the document id is the visit id. */
export const REQUESTS_COLLECTION = "followup_requests";

/** Open conversations, keyed by the patient's digits-only phone number. */
export const THREADS_COLLECTION = "followup_threads";

export type FollowUpStatus =
  | "pending"
  /** Claimed by a sweep run, send in flight. */
  | "asking"
  | "asked"
  /** Claimed by a reply handler, booking in flight. */
  | "booking"
  | "booked"
  | "needs_clinic"
  | "expired"
  | "cancelled";

/** The patient is asked this many days before the follow-up date. */
export const ASK_LEAD_DAYS = 5;

/** A follow-up must be at least this many days away to be worth a request. */
export const MIN_DAYS_AHEAD = 2;
export const MAX_DAYS_AHEAD = 400;

/** Cap on asks per clinic per daily run, so one clinic cannot flood the number. */
export const MAX_ASKS_PER_CLINIC = 100;

/** A failed send is tried once more by the next sweep, then handed to the clinic. */
export const MAX_ASK_ATTEMPTS = 2;

/** Replies the bot could not understand before it hands over to the clinic. */
export const MAX_UNRESOLVED_REPLIES = 3;

/** A claim older than this is treated as a crashed run and may be retaken. */
export const STALE_CLAIM_MS = 10 * 60_000;

/**
 * Free-text messages are only legal for 24 hours after the patient's last
 * message; a few minutes short of it leaves room for clock skew.
 */
export const SESSION_WINDOW_MS = 24 * 60 * 60_000 - 5 * 60_000;

/** Meta lists hold at most ten rows. */
export const LIST_ROWS = 10;

/** Rows offered when the patient's exact time is taken. */
export const NEAREST_ROWS = 5;

/** Clock windows for "morning", "afternoon", "evening" (start inclusive, end exclusive). */
export const DAY_PARTS = {
  morning: ["09:00", "12:00"],
  afternoon: ["12:00", "17:00"],
  evening: ["17:00", "20:00"],
} as const;

export type DayPart = keyof typeof DAY_PARTS;

export const LIST_BUTTON_LABEL = "Choose a time";
export const LIST_SECTION_TITLE = "Free times";

export const CLINIC_WILL_CALL_TEXT =
  "No problem, the clinic will contact you to find a day that works.";

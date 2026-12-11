import {DEFAULT_TZ_OFFSET_MINUTES, instantFromClinicLocal} from "../appointments";
import {addDays, daysBetween, resolveDate, spread} from "../voice/schedule";
import {formatDate, formatTime} from "../whatsapp/format";
import type {ListRow} from "../whatsapp/send";
import {
  ASK_LEAD_DAYS, DAY_PARTS, DayPart, LIST_ROWS, MAX_DAYS_AHEAD, MIN_DAYS_AHEAD,
  NEAREST_ROWS,
} from "./config";

/**
 * Pure helpers for the follow-up flow: dates, reply parsing, slot choice.
 * No Firestore and no network, so every rule here is a plain unit test.
 * Times are clinic-local "HH:MM" strings and dates "YYYY-MM-DD" (IST).
 */

// ------------------------------------------------------------------- dates

/**
 * The day the patient is asked: five days ahead, but never in the past
 * (a follow-up set for next week is asked today). ISO dates sort as text.
 */
export function askOnFor(targetDate: string, today: string): string {
  const lead = addDays(targetDate, -ASK_LEAD_DAYS);
  return lead > today ? lead : today;
}

export type TargetCheck =
  | {ok: true; date: string}
  | {ok: false; reason: "invalid" | "too_soon" | "too_far"};

/** A real calendar date, 2 to 400 days after today. */
export function checkTargetDate(raw: unknown, today: string): TargetCheck {
  // resolveDate also accepts "today"/"tomorrow"; the contract is a plain date.
  if (typeof raw !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(raw)) {
    return {ok: false, reason: "invalid"};
  }
  const date = resolveDate(raw, new Date());
  if (!date) return {ok: false, reason: "invalid"};
  const ahead = daysBetween(today, date);
  if (ahead < MIN_DAYS_AHEAD) return {ok: false, reason: "too_soon"};
  if (ahead > MAX_DAYS_AHEAD) return {ok: false, reason: "too_far"};
  return {ok: true, date};
}

/** The instant of a clinic-local date and time. */
export function instantOf(date: string, time: string): Date {
  return instantFromClinicLocal(date, time, DEFAULT_TZ_OFFSET_MINUTES);
}

/** [start, end) of a clinic-local day. */
export function dayBounds(date: string): {start: Date; end: Date} {
  const start = instantOf(date, "00:00");
  return {start, end: new Date(start.getTime() + 24 * 60 * 60_000)};
}

// ----------------------------------------------------------- reply parsing

export type SlotReply =
  /** A pick from the list we sent. */
  | {kind: "slot"; visitId: string; startMs: number}
  /** A clock time typed by the patient, "HH:MM". */
  | {kind: "time"; time: string}
  | {kind: "part"; part: DayPart}
  | {kind: "any"}
  | {kind: "refuse"}
  | {kind: "unclear"};

const LIST_ID = /^fu:(.+):(\d{10,14})$/;

function normalise(text: string): string {
  return text
    .toLowerCase()
    .replace(/[‘’ʼ]/g, "'")
    .replace(/\b([ap])\.\s?m\.?/g, "$1m")
    .replace(/\s+/g, " ")
    .trim();
}

function hhmm(h: number, m: number): string | null {
  if (!Number.isInteger(h) || !Number.isInteger(m)) return null;
  if (h < 0 || h > 23 || m < 0 || m > 59) return null;
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}`;
}

/** With "am"/"pm" the hour must be 1-12. */
function withMeridiem(h: number, m: number, meridiem: string): string | null {
  if (h < 1 || h > 12) return null;
  const h24 = meridiem === "am" ? (h === 12 ? 0 : h) : (h === 12 ? 12 : h + 12);
  return hhmm(h24, m);
}

/**
 * No am/pm given: clinics are open in daytime, so 1-7 means afternoon or
 * evening ("at 5" is 17:00), 8-11 morning, 12 noon, 13-23 is 24-hour time.
 */
function guessMeridiem(h: number, m: number): string | null {
  if (h >= 1 && h <= 7) return hhmm(h + 12, m);
  return hhmm(h, m);
}

/** The clock time in a message, as "HH:MM", or null. */
export function parseClockTime(raw: string): string | null {
  const t = normalise(raw);

  let m = t.match(/(?<![\d:.])(\d{1,2}):(\d{2})\s*(am|pm)?(?![\d])/);
  if (m) {
    const h = Number(m[1]);
    const min = Number(m[2]);
    return m[3] ? withMeridiem(h, min, m[3]) : guessMeridiem(h, min);
  }

  // "5.30 pm": the dot form needs am/pm, or "21.12" (a date) would read as a time.
  m = t.match(/(?<![\d:.])(\d{1,2})\.(\d{2})\s*(am|pm)\b/);
  if (m) return withMeridiem(Number(m[1]), Number(m[2]), m[3]);

  m = t.match(/(?<![\d:.])(\d{1,2})\s*(am|pm)\b/);
  if (m) return withMeridiem(Number(m[1]), 0, m[2]);

  m = t.match(/(?<![\d:.])(\d{1,2})\s*(?:o'?clock|baje|bje)\b/);
  if (m) return guessMeridiem(Number(m[1]), 0);

  // "at 5", "at 1730".
  m = t.match(/(?:\b(?:at|around|by)|@)\s*(\d{3,4})\b/);
  if (m) {
    const n = m[1].padStart(4, "0");
    return hhmm(Number(n.slice(0, 2)), Number(n.slice(2)));
  }
  m = t.match(/(?:\b(?:at|around|by)|@)\s*(\d{1,2})\b(?!\s*(?:st|nd|rd|th|\/|-))/);
  if (m) return guessMeridiem(Number(m[1]), 0);

  // The whole message is just a number: "5", "1730".
  m = t.match(/^(\d{3,4})$/);
  if (m) {
    const n = m[1].padStart(4, "0");
    return hhmm(Number(n.slice(0, 2)), Number(n.slice(2)));
  }
  m = t.match(/^(\d{1,2})$/);
  if (m) return guessMeridiem(Number(m[1]), 0);

  return null;
}

const REFUSAL =
  new RegExp(
    "\\b(no|nope|nah|not|cant|can't|cannot|can not|unable|nahi|nahin|nako|" +
    "reschedule|postpone)\\b|" +
    "\\b(another|different|other|some other) (day|date)\\b|" +
    "\\bcall me\\b|\\bchange (the )?date\\b",
  );

const PART_WORDS: Array<[RegExp, DayPart]> = [
  [/\b(morning|subah|sakal)\b/, "morning"],
  [/\b(afternoon|dopahar|noon)\b/, "afternoon"],
  [/\b(evening|shaam|sham|sandhyakal)\b/, "evening"],
];

const AFFIRMATIVE =
  /\b(yes|yeah|yep|yup|ok|okay|sure|fine|haan|han|ha|any ?time|anything|any|whenever|kabhi bhi|chalega)\b/;

/**
 * What a patient's reply means. Deterministic, no model: a clinic's calendar
 * is booked from this, so every rule must be explainable.
 *
 * A refusal wins over a time: "no, 5 pm does not work" must reach the clinic,
 * not book 5 pm.
 */
export function parseSlotReply(
  text: string | null | undefined,
  listReplyId?: string | null,
): SlotReply {
  if (listReplyId) {
    const m = listReplyId.match(LIST_ID);
    if (m) return {kind: "slot", visitId: m[1], startMs: Number(m[2])};
  }

  const t = normalise(text || "");
  if (!t) return {kind: "unclear"};

  // "no problem" / "no preference" are agreement, not refusal.
  const forRefusal = t.replace(/\bno (problem|issue|preference|worries|worry)\b/g, " ");
  if (REFUSAL.test(forRefusal)) return {kind: "refuse"};

  const time = parseClockTime(t);
  if (time) return {kind: "time", time};

  for (const [re, part] of PART_WORDS) {
    if (re.test(t)) return {kind: "part", part};
  }

  if (AFFIRMATIVE.test(t) || /\bno (problem|issue|preference)\b/.test(t)) {
    return {kind: "any"};
  }
  return {kind: "unclear"};
}

// ---------------------------------------------------------- slot selection

export function toMinutes(time: string): number {
  const [h, m] = time.split(":").map(Number);
  return h * 60 + m;
}

/** The `n` free times closest to `time`, in clock order. */
export function nearestTimes(
  free: string[],
  time: string,
  n: number = NEAREST_ROWS,
): string[] {
  const target = toMinutes(time);
  return [...free]
    .sort((a, b) => {
      const da = Math.abs(toMinutes(a) - target);
      const db = Math.abs(toMinutes(b) - target);
      return da - db || toMinutes(a) - toMinutes(b);
    })
    .slice(0, n)
    .sort((a, b) => toMinutes(a) - toMinutes(b));
}

/** The free times inside a part of the day (all of them if few, else spread). */
export function timesInPart(
  free: string[],
  part: DayPart,
  max: number = LIST_ROWS,
): {times: string[]; inWindow: boolean} {
  const [from, to] = DAY_PARTS[part];
  const inside = free.filter(
    (t) => toMinutes(t) >= toMinutes(from) && toMinutes(t) < toMinutes(to),
  );
  if (inside.length) return {times: spread(inside, max), inWindow: true};
  // Nothing in the window: the nearest others, so the patient still has a choice.
  return {times: nearestTimes(free, from, max), inWindow: false};
}

/** The first `n` free times of the day. */
export function firstTimes(free: string[], n: number = LIST_ROWS): string[] {
  return free.slice(0, n);
}

/** One list row: id carries the request and the slot's start instant. */
export function rowFor(visitId: string, date: string, time: string): ListRow {
  const start = instantOf(date, time);
  return {
    id: `fu:${visitId}:${start.getTime()}`,
    title: formatTime(start),
    description: formatDate(start),
  };
}

/** "Mon, 21 Dec" for a clinic-local date. */
export function dateLabel(date: string): string {
  return formatDate(instantOf(date, "12:00"));
}

export function timeLabel(date: string, time: string): string {
  return formatTime(instantOf(date, time));
}

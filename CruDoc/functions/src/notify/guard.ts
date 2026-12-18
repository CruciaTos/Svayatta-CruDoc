import * as admin from "firebase-admin";
import {pushTo} from "./push";
import {localDateOf, rangesOn, scheduleFrom} from "../voice/schedule";

/**
 * The one gate every doctor-facing notification passes through.
 *
 * Nothing should call pushTo() directly any more: a notification that skips
 * this gate can arrive at 2 am, arrive twice, or arrive after the doctor
 * already dealt with the thing it is about. Not irritating a doctor is a
 * property of the sending path, not of every caller remembering to be
 * polite.
 *
 * Four checks:
 *
 *   muted    the doctor pressed "Not interested" on this kind.
 *   closed   outside the clinic's own working hours, or a day off. The
 *            morning summary passes `ignoreHours` because it is meant to
 *            land just before the doors open.
 *   capped   he has already had DAILY_CAP buzzes in this clinic day.
 *   dupe     this exact thing has been said before.
 *
 * `key` decides what "this exact thing" means: put the day in it for
 * something that may repeat daily ("summary_2026-12-08"), leave it out for
 * something that must only ever be said once ("plan_expired_2026-12-31").
 *
 * Holding is not the same as dropping. Only a notification that actually
 * went out consumes its key; "closed" and "capped" leave it free, so the
 * next sweep can send it when the clinic opens or the day resets. That is
 * why the senders run a few times a day rather than once.
 *
 * State under users/{uid}:
 *   notify_log/{key}        one doc per thing actually said, created with
 *                           create() so two overlapping runs cannot both
 *                           win the race.
 *   notify_log/{key}~...    a held attempt, kept for the review below.
 *   notify_state/{dayKey}   { count } for the cap.
 *   notify_state/mutes      { types: string[] }.
 *
 * DRY_RUN is the safety catch. While it is true nothing reaches a phone,
 * but every decision is still written down, so a week of real traffic can
 * be read back and counted before this is pointed at real doctors.
 */

/**
 * No phone is touched while this is true, which is the default everywhere.
 * Set NOTIFY_DRY_RUN=false to let notifications actually go out: that is
 * how a test run on a device is done, and how this is switched on for real
 * once a week of logged decisions looks sane.
 */
export const DRY_RUN = process.env.NOTIFY_DRY_RUN !== "false";

/** Buzzes allowed in one clinic day. The summary does not count. */
export const DAILY_CAP = 4;

export const NOTIFY_LOG = "notify_log";
export const NOTIFY_STATE = "notify_state";
export const NOTIFY_QUEUE = "notify_queue";
const MUTES_DOC = "mutes";

export type NotifyOutcome =
  | "sent"
  | "dry_run"
  | "duplicate"
  | "closed"
  | "capped"
  | "muted"
  | "error";

export interface NotifyRequest {
  /** Who is being told. */
  uid: string;
  /** What is being said, as a stable id. See the note on keys above. */
  key: string;
  /** The kind, for muting and for counting in the review. */
  type: string;
  title: string;
  body: string;
  data?: Record<string, string>;
  /** An Android channel the app already creates. */
  channelId?: string;
  /**
   * True to send the message as data only, so the app draws it and can
   * give it buttons. Opt-in per type: a data-only message is more easily
   * delayed or dropped by a phone's battery manager than one Android
   * draws itself, and that is a poor trade for a notification nobody can
   * act on from the shade anyway.
   */
  dataOnly?: boolean;
  /** False for the morning summary, which is not an interruption. */
  countsTowardCap?: boolean;
  /** True for the morning summary, which lands before the doors open. */
  ignoreHours?: boolean;
  /**
   * True for a notification raised by an event rather than a sweep.
   *
   * A sweep that is held simply runs again an hour later. A referral that
   * arrives at nine at night has nothing to run again: holding it would
   * mean losing it. Those ask to be queued, and notify/queue.ts retries
   * them once the clinic opens.
   */
  queueIfHeld?: boolean;
}

export interface NotifyResult {
  outcome: NotifyOutcome;
  /** Whether this may be tried again later. */
  retryable: boolean;
  detail?: string;
}

/**
 * Whether [uid]'s clinic is open at [now], by the hours the doctor set for
 * the AI receptionist (the only working hours the app stores). A doctor who
 * never set them gets the 9-to-6 default, the same assumption the
 * receptionist already makes.
 */
export function isOpenAt(
  profile: admin.firestore.DocumentData | undefined,
  now: Date,
): boolean {
  const schedule = scheduleFrom(profile?.aiReceptionist);
  const date = localDateOf(now);
  if (schedule.daysOff.includes(date)) return false;
  return rangesOn(schedule, date)
    .some(([start, end]) => now >= start && now < end);
}

/**
 * Sends a notification, or explains why it was held back. Never throws: a
 * notification is never worth failing the job that produced it.
 */
export async function notify(
  req: NotifyRequest,
  now: Date = new Date(),
): Promise<NotifyResult> {
  try {
    return await run(req, now);
  } catch (err) {
    console.warn(`[notify] ${req.type} for ${req.uid} failed`, err);
    return {outcome: "error", retryable: true};
  }
}

async function run(req: NotifyRequest, now: Date): Promise<NotifyResult> {
  const db = admin.firestore();
  const user = db.collection("users").doc(req.uid);
  const dayKey = localDateOf(now);
  const counts = req.countsTowardCap !== false;

  const [profileSnap, mutesSnap] = await Promise.all([
    user.get(),
    user.collection(NOTIFY_STATE).doc(MUTES_DOC).get(),
  ]);

  const muted = mutesSnap.get("types");
  if (Array.isArray(muted) && muted.includes(req.type)) {
    // Not retryable, but the key stays free: unmuting should not be
    // undone by a refusal recorded while it was muted.
    return hold(user, req, now, dayKey, "muted", false);
  }

  if (!req.ignoreHours && !isOpenAt(profileSnap.data(), now)) {
    return hold(user, req, now, dayKey, "closed", true);
  }

  // Claim the key before spending a slot, so a duplicate costs nothing.
  const logRef = user.collection(NOTIFY_LOG).doc(req.key);
  try {
    await logRef.create({
      type: req.type,
      title: req.title,
      body: req.body,
      countsTowardCap: counts,
      dryRun: DRY_RUN,
      at: admin.firestore.Timestamp.fromDate(now),
      outcome: "pending",
    });
  } catch (err) {
    const code = (err as {code?: number | string}).code;
    if (code === 6 || code === "already-exists") {
      await clearQueued(user, req.key);
      return {outcome: "duplicate", retryable: false};
    }
    throw err;
  }

  if (counts && !(await takeSlot(user, dayKey))) {
    // Give the key back: tomorrow this is worth saying again.
    await logRef.delete();
    return hold(user, req, now, dayKey, "capped", true);
  }

  if (DRY_RUN) {
    await logRef.set({outcome: "dry_run"}, {merge: true});
    await clearQueued(user, req.key);
    return {outcome: "dry_run", retryable: false};
  }

  await pushTo(
    req.uid,
    req.title,
    req.body,
    {type: req.type, ...(req.data ?? {})},
    req.channelId ?? "referrals",
    req.dataOnly === true,
  );
  await logRef.set({outcome: "sent"}, {merge: true});
  await clearQueued(user, req.key);
  return {outcome: "sent", retryable: false};
}

/**
 * Takes one of the day's buzz slots. False when they are gone. A
 * transaction because two senders can fire in the same second.
 */
async function takeSlot(
  user: admin.firestore.DocumentReference,
  dayKey: string,
): Promise<boolean> {
  const ref = user.collection(NOTIFY_STATE).doc(dayKey);
  return admin.firestore().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const raw = snap.get("count");
    const used = typeof raw === "number" ? raw : 0;
    if (used >= DAILY_CAP) return false;
    tx.set(ref, {count: used + 1}, {merge: true});
    return true;
  });
}

/**
 * Records an attempt that was held back, under an id of its own so the
 * real key stays free for a later sweep. One entry per key per day per
 * reason, so an hourly sweep against a closed clinic writes one document,
 * not twelve.
 */
async function hold(
  user: admin.firestore.DocumentReference,
  req: NotifyRequest,
  now: Date,
  dayKey: string,
  outcome: NotifyOutcome,
  retryable: boolean,
): Promise<NotifyResult> {
  await user.collection(NOTIFY_LOG).doc(`${req.key}~${outcome}~${dayKey}`).set({
    type: req.type,
    title: req.title,
    body: req.body,
    hold: true,
    dryRun: DRY_RUN,
    at: admin.firestore.Timestamp.fromDate(now),
    outcome,
  });

  if (retryable && req.queueIfHeld) {
    // Everything needed to say the same thing again later. set() rather
    // than create() so a second event for the same key just refreshes it.
    await user.collection(NOTIFY_QUEUE).doc(req.key).set({
      // Carried on the document rather than read back off its path: the
      // retry sweep then needs nothing but the document itself.
      uid: req.uid,
      key: req.key,
      type: req.type,
      title: req.title,
      body: req.body,
      data: req.data ?? {},
      channelId: req.channelId ?? "referrals",
      countsTowardCap: req.countsTowardCap !== false,
      ignoreHours: req.ignoreHours === true,
      dataOnly: req.dataOnly === true,
      queuedAt: admin.firestore.Timestamp.fromDate(now),
    }, {merge: true});
  } else if (!retryable) {
    await clearQueued(user, req.key);
  }

  return {outcome, retryable};
}

/**
 * Drops any queued copy of [key]. Called once the thing has been said, or
 * once it is clear it never will be, so the retry sweep stops carrying it.
 */
async function clearQueued(
  user: admin.firestore.DocumentReference,
  key: string,
): Promise<void> {
  try {
    await user.collection(NOTIFY_QUEUE).doc(key).delete();
  } catch (err) {
    console.warn("[notify] clearing the queue failed", err);
  }
}

/** Stops every notification of [type] for [uid]. "Not interested". */
export async function mute(uid: string, type: string): Promise<void> {
  await admin.firestore()
    .collection("users").doc(uid)
    .collection(NOTIFY_STATE).doc(MUTES_DOC)
    .set(
      {types: admin.firestore.FieldValue.arrayUnion(type)},
      {merge: true},
    );
}

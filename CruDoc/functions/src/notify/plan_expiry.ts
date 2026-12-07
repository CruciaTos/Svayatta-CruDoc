import * as admin from "firebase-admin";
import {onSchedule} from "firebase-functions/v2/scheduler";
import {notify, NotifyOutcome} from "./guard";
import {addDays, localDateOf} from "../voice/schedule";

/**
 * Tells a doctor his plan is about to end, and that it has ended.
 *
 * Two buzzes per cycle at most, by design: money is the fastest thing to
 * become nagging. The seven-day and three-day notices are deliberately not
 * here; they are quiet lines in the morning summary.
 *
 * The plan sits on the owner's own users/{uid} document (`expiresDate`,
 * `status`), and a clinic owner's uid is the clinic id, so querying on
 * expiresDate finds exactly the people who pay. Staff are members under
 * clinics/{clinicId}/members and never see this.
 *
 * It sweeps every two hours through the day rather than once, because the
 * gate holds anything that falls outside a clinic's working hours. A
 * single morning run would be dropped for a clinic that opens at noon;
 * repeated runs simply find the key already used once one of them lands.
 */

/** How far either side of now to look, in hours. Wider than one sweep. */
const BEHIND_HOURS = 26;
const AHEAD_HOURS = 50;

export interface SweepCounts {
  considered: number;
  outcomes: Partial<Record<NotifyOutcome, number>>;
}

interface Message {
  key: string;
  title: string;
  body: string;
}

/**
 * What to say about a plan, or null when today is not one of the two days
 * worth a buzz.
 */
export function messageFor(
  expiresAt: Date,
  status: string,
  now: Date,
): Message | null {
  const expiryKey = localDateOf(expiresAt);
  const trial = status === "trial";
  const what = trial ? "free trial" : "CruDoc plan";

  if (expiresAt <= now) {
    return {
      key: `plan_ended_${expiryKey}`,
      title: `Your ${what} has ended`,
      body: "Your records are safe. Renew to add new visits.",
    };
  }

  if (expiryKey === addDays(localDateOf(now), 1)) {
    return {
      key: `plan_ends_tomorrow_${expiryKey}`,
      title: `Your ${what} ends tomorrow`,
      body: "Renew to keep adding visits. Your records stay safe either way.",
    };
  }

  return null;
}

/** Runs the sweep. `now` is overridable so a test need not wait for a date. */
export async function sweepPlanExpiry(
  now: Date = new Date(),
): Promise<SweepCounts> {
  const db = admin.firestore();
  const from = new Date(now.getTime() - BEHIND_HOURS * 3600_000);
  const to = new Date(now.getTime() + AHEAD_HOURS * 3600_000);

  const snap = await db.collection("users")
    .where("expiresDate", ">=", admin.firestore.Timestamp.fromDate(from))
    .where("expiresDate", "<=", admin.firestore.Timestamp.fromDate(to))
    .get();

  const counts: SweepCounts = {considered: 0, outcomes: {}};

  for (const doc of snap.docs) {
    const data = doc.data();
    if (data.isDeleted === true) continue;
    const status = typeof data.status === "string" ? data.status : "";
    // A suspended account is Super Admin's doing, not a lapsed payment:
    // telling them to renew would be wrong and a little insulting.
    if (status === "suspended") continue;

    const expiresAt = data.expiresDate?.toDate?.();
    if (!(expiresAt instanceof Date)) continue;

    const message = messageFor(expiresAt, status, now);
    if (!message) continue;

    counts.considered += 1;
    const result = await notify({
      uid: doc.id,
      key: message.key,
      type: "plan_expiry",
      title: message.title,
      body: message.body,
      data: {type: "plan_expiry"},
      channelId: "tasks",
    }, now);

    counts.outcomes[result.outcome] =
      (counts.outcomes[result.outcome] ?? 0) + 1;
  }

  console.log("[plan_expiry]", JSON.stringify(counts));
  return counts;
}

export const sweepPlanExpiryNotices = onSchedule(
  {
    // Through the working day, so every clinic gets one run while open.
    schedule: "0 8-20/2 * * *",
    timeZone: "Asia/Kolkata",
    region: "asia-south1",
    maxInstances: 1,
    timeoutSeconds: 300,
    retryCount: 0,
  },
  async () => {
    await sweepPlanExpiry();
  },
);

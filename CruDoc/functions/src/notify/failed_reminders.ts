import * as admin from "firebase-admin";
import {onSchedule} from "firebase-functions/v2/scheduler";
import {notify} from "./guard";
import {REMINDER_LOG} from "../reminders/deliver";
import {istDateKey} from "../whatsapp/format";

/**
 * Tells a doctor, the same day, when his patients will not get their
 * appointment reminder.
 *
 * This is the one notification here that costs real money when it is
 * missed. The evening sweep sends tomorrow's reminders at 18:00; if a
 * patient has no usable phone or address, or the send failed outright,
 * nothing visible happens at all. The first anyone learns of it is an
 * empty chair tomorrow, and by then the slot is gone.
 *
 * So this runs after each reminder sweep and reports what could not be
 * delivered, while there is still time to ring the patient.
 *
 * It reports only what the doctor can act on:
 *   failed      the send itself went wrong.
 *   no_channel  no phone and no email on the patient — fix the record.
 * "opted_out" is deliberately not reported: the patient asked for silence
 * and that is not a fault to chase. Recalls are left out too; a missed
 * recall costs nobody their slot tomorrow.
 */

/** Reasons that are the clinic's to fix. */
const ACTIONABLE_SKIPS = ["no_channel"];

/** Appointment reminders only. A recall is not a booked chair. */
const REMINDER_KIND = "reminder";

export interface FailureCounts {
  clinics: number;
  told: number;
}

/**
 * Which clinic-local day a run is about. The evening run follows the
 * 18:00 sweep and is about tomorrow; the morning run follows the 08:00
 * catch-up and is about today.
 */
export function targetDayKey(now: Date): string {
  const istHour = Number(
    new Date(now.getTime() + 330 * 60_000).toISOString().slice(11, 13),
  );
  return istDateKey(
    istHour >= 12 ? new Date(now.getTime() + 86_400_000) : now,
  );
}

/** How many of a clinic's reminders for [dayKey] will not arrive. */
export async function failureCount(
  clinicId: string,
  dayKey: string,
): Promise<number> {
  const snap = await admin.firestore()
    .collection("clinics").doc(clinicId).collection(REMINDER_LOG)
    .where("dayKey", "==", dayKey)
    .get();

  let count = 0;
  for (const doc of snap.docs) {
    const data = doc.data();
    if (data.kind !== REMINDER_KIND) continue;
    if (data.status === "failed") count += 1;
    else if (
      data.status === "skipped" &&
      ACTIONABLE_SKIPS.includes(String(data.reason ?? ""))
    ) count += 1;
  }
  return count;
}

/** What to say, or null when every reminder is on its way. */
export function messageFor(
  count: number,
  dayKey: string,
  now: Date,
): {title: string; body: string} | null {
  if (count <= 0) return null;
  const when = dayKey === istDateKey(now) ? "today" : "tomorrow";
  return {
    title: count === 1 ?
      "1 patient won't get their reminder" :
      `${count} patients won't get their reminder`,
    body: "Their phone or email is missing or wrong. " +
      `They are booked for ${when}.`,
  };
}

export async function sweepFailedReminders(
  now: Date = new Date(),
): Promise<FailureCounts> {
  const db = admin.firestore();
  const counts: FailureCounts = {clinics: 0, told: 0};
  const dayKey = targetDayKey(now);

  const doctors = await db.collection("users")
    .where("expiresDate", ">", admin.firestore.Timestamp.fromDate(now))
    .get();

  for (const doc of doctors.docs) {
    const data = doc.data();
    if (data.isDeleted === true) continue;
    if (data.status === "suspended") continue;
    // A clinic that turned reminders off has nothing failing.
    if (data.whatsappRemindersEnabled === false) continue;

    counts.clinics += 1;
    const failures = await failureCount(doc.id, dayKey);
    const message = messageFor(failures, dayKey, now);
    if (!message) continue;

    const result = await notify({
      uid: doc.id,
      key: `reminders_failed_${dayKey}`,
      type: "reminders_failed",
      title: message.title,
      body: message.body,
      data: {
        type: "reminders_failed",
        dayKey,
        // What the app offers on the notification, and what the task it
        // makes should say. The count travels, never a patient's name:
        // this is read off a lock screen.
        actions: "create_task",
        taskTitle: `Fix contact details for ${failures} ` +
          `${failures === 1 ? "patient" : "patients"}`,
        // One task per clinic per day of failures, however many times the
        // button is pressed or the notification is redelivered.
        taskKey: `reminders_failed_${dayKey}`,
      },
      channelId: "tasks",
      // Sent as data so the app can draw it with a Create task button.
      // Nothing can be acted on from the shade otherwise.
      dataOnly: true,
      // The evening run lands after many clinics have shut, and this is
      // worth saying first thing rather than not at all.
      queueIfHeld: true,
    }, now);

    if (result.outcome === "sent" || result.outcome === "dry_run") {
      counts.told += 1;
    }
  }

  console.log("[failed_reminders]", JSON.stringify(counts));
  return counts;
}

export const sweepFailedReminderNotices = onSchedule(
  {
    // Shortly after the 18:00 evening sweep and the 08:00 catch-up.
    schedule: "45 8,18 * * *",
    timeZone: "Asia/Kolkata",
    region: "asia-south1",
    maxInstances: 1,
    timeoutSeconds: 540,
    memory: "512MiB",
    retryCount: 0,
  },
  async () => {
    await sweepFailedReminders();
  },
);

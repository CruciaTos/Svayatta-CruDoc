import * as admin from "firebase-admin";
import {onSchedule} from "firebase-functions/v2/scheduler";
import {notify, NOTIFY_QUEUE} from "./guard";

/**
 * The second chance for notifications raised by an event.
 *
 * A sweep that gets held simply runs again later. An event does not: a
 * referral that arrives at nine at night, or the fifth task of a busy day,
 * has nothing to run it again. Without this those would be silently lost,
 * which is worse than the hammering the gate exists to prevent — a doctor
 * can forgive a late notification, not a missing one.
 *
 * So the gate parks them in users/{uid}/notify_queue, and this hourly
 * sweep offers each one to the gate again. The gate still decides: a
 * queued referral stays queued until the clinic opens, then goes out once
 * and is dropped from the queue.
 *
 * Anything older than MAX_AGE_HOURS is thrown away unsent. A referral from
 * yesterday evening is worth a buzz this morning; one from last week is
 * not, and the app has been showing it in the feed the whole time anyway.
 */

/** How long a queued notification is still worth saying. */
const MAX_AGE_HOURS = 24;

/** Queue entries handled in one run, oldest first. */
const BATCH = 300;

export interface QueueCounts {
  considered: number;
  sent: number;
  stillHeld: number;
  expired: number;
}

export async function retryQueued(
  now: Date = new Date(),
): Promise<QueueCounts> {
  const db = admin.firestore();
  const counts: QueueCounts = {
    considered: 0, sent: 0, stillHeld: 0, expired: 0,
  };

  // No orderBy: a collection-group query that sorts needs its own
  // COLLECTION_GROUP_ASC index, and without one Firestore rejects the
  // whole query — which silently broke every retry until it was caught on
  // a device. Order buys nothing here anyway, since the batch is handled
  // in full and each entry carries the age it is judged by.
  const snap = await db.collectionGroup(NOTIFY_QUEUE)
    .limit(BATCH)
    .get();

  for (const doc of snap.docs) {
    counts.considered += 1;
    const data = doc.data();
    const uid = typeof data.uid === "string" ? data.uid : null;
    const queuedAt = data.queuedAt?.toDate?.();
    if (!uid || !(queuedAt instanceof Date)) {
      await doc.ref.delete();
      continue;
    }

    const ageHours = (now.getTime() - queuedAt.getTime()) / 3_600_000;
    if (ageHours > MAX_AGE_HOURS) {
      counts.expired += 1;
      await doc.ref.delete();
      continue;
    }

    const result = await notify({
      uid,
      key: String(data.key ?? doc.id),
      type: String(data.type ?? "other"),
      title: String(data.title ?? ""),
      body: String(data.body ?? ""),
      data: (data.data ?? {}) as Record<string, string>,
      channelId: String(data.channelId ?? "referrals"),
      countsTowardCap: data.countsTowardCap !== false,
      ignoreHours: data.ignoreHours === true,
      dataOnly: data.dataOnly === true,
      // Already queued: the gate must not queue it a second time.
      queueIfHeld: false,
    }, now);

    if (result.outcome === "sent" || result.outcome === "dry_run") {
      counts.sent += 1;
      // The gate clears the queue entry itself once it goes out.
    } else if (result.retryable) {
      counts.stillHeld += 1;
    } else {
      // Muted, or already said another way. Stop carrying it.
      await doc.ref.delete();
    }
  }

  console.log("[notify_queue]", JSON.stringify(counts));
  return counts;
}

export const retryQueuedNotices = onSchedule(
  {
    schedule: "15 * * * *",
    timeZone: "Asia/Kolkata",
    region: "asia-south1",
    maxInstances: 1,
    timeoutSeconds: 300,
    retryCount: 0,
  },
  async () => {
    await retryQueued();
  },
);

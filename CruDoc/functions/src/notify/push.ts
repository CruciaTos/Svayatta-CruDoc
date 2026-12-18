import * as admin from "firebase-admin";

/**
 * The last step of sending: handing a notification to Firebase Cloud
 * Messaging.
 *
 * It lives here rather than in referrals.ts, where it grew up, because the
 * gate is now the only thing that calls it and referrals.ts is one of the
 * callers that goes through the gate. Leaving it where it was would have
 * made the two files import each other.
 *
 * This decides nothing. Whether a doctor should be disturbed at all is
 * notify()'s business in guard.ts; this only delivers what was already
 * allowed.
 */

const DEAD_TOKEN_CODES = [
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
];

/**
 * A push notification to every device [uid] signed in on (Android, iOS).
 * Never says anything about the patient: it shows on a lock screen. Never
 * throws: a referral is sent whether or not the push gets through, and the
 * app shows it the next time it opens either way. [channelId] is an Android
 * channel the app creates (push_notifications.dart).
 */
export async function pushTo(uid: string, title: string, body: string,
  data: Record<string, string>, channelId = "referrals",
  dataOnly = false): Promise<void> {
  try {
    const col = admin.firestore().collection("users").doc(uid).collection("device_tokens");
    const snap = await col.get();
    const docs = snap.docs.filter((d) => typeof d.data()?.token === "string");
    if (docs.length === 0) return;
    // Data-only: Android hands the message to the app instead of drawing
    // it, which is the only way the app can put buttons on it. The title
    // and body travel as data so the app has them to draw with.
    const res = await admin.messaging().sendEachForMulticast(dataOnly ? {
      tokens: docs.map((d) => d.data().token as string),
      data: {...data, title, body, channelId},
      android: {priority: "high"},
      apns: {payload: {aps: {"content-available": 1}}},
    } : {
      tokens: docs.map((d) => d.data().token as string),
      notification: {title, body},
      data,
      android: {priority: "high", notification: {channelId}},
      apns: {payload: {aps: {sound: "default"}}},
    });
    await Promise.all(res.responses.map((r, i) =>
      !r.success && DEAD_TOKEN_CODES.includes(r.error?.code ?? "") ?
        docs[i].ref.delete() : Promise.resolve()));
  } catch (err) {
    console.warn(`[notify] push to ${uid} failed`, err);
  }
}

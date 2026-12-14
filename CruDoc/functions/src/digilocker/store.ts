import {Timestamp} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";
import {getDb} from "../whatsapp/db";

/**
 * Where a "fill from DigiLocker" lives. The clinic id is the owner's uid.
 *
 *   server_config/digilocker           server only: our app's credentials
 *   app_config/digilocker              {enabled}, read by the app
 *   digilocker_sessions/{sid}          server only: state hash, sealed PKCE
 *   clinics/{id}/digilocker_requests/{sid}  what the desk waits on
 */

export type RequestStatus =
  "waiting" | "received" | "denied" | "expired" | "failed";

export const SESSION_MS = 10 * 60 * 1000;
export const STARTS_PER_HOUR = 60;
const HOUR_MS = 60 * 60 * 1000;
const SWEEP_LIMIT = 50;

export interface AppConfig {
  clientId: string;
  clientSecret: string;
  redirectUri: string;
}

/** Null until the credentials are saved and switched on. */
export async function loadConfig(): Promise<AppConfig | null> {
  const data = (await getDb().collection("server_config").doc("digilocker")
    .get()).data();
  if (data?.enabled !== true) return null;
  const {clientId, clientSecret, redirectUri} = data;
  const filled = [clientId, clientSecret, redirectUri]
    .every((v) => typeof v === "string" && v.length > 0);
  return filled ? {clientId, clientSecret, redirectUri} : null;
}

export function sessionRef(sessionId: string) {
  return getDb().collection("digilocker_sessions").doc(sessionId);
}

export function requests(clinicId: string) {
  return getDb().collection("clinics").doc(clinicId)
    .collection("digilocker_requests");
}

/** Counts a start against the clinic's hourly allowance. */
export async function countStart(clinicId: string): Promise<void> {
  const ref = getDb().collection("rate_limits").doc(`digilocker_${clinicId}`);
  await getDb().runTransaction(async (tx) => {
    const data = (await tx.get(ref)).data();
    const now = Date.now();
    const running = data && now - data.windowStart < HOUR_MS;
    const count = running ? data.count : 0;
    if (count >= STARTS_PER_HOUR) {
      throw new HttpsError(
        "resource-exhausted",
        "Too many DigiLocker requests this hour. Try again later.",
      );
    }
    tx.set(ref, {
      windowStart: running ? data.windowStart : now,
      count: count + 1,
    });
  });
}

/**
 * Clears out what was left behind: expired sessions, and this clinic's
 * requests (which may hold details the app never collected). Runs on each
 * start instead of on a schedule.
 */
export async function sweep(clinicId: string): Promise<void> {
  try {
    const before = Timestamp.fromMillis(Date.now() - SESSION_MS);
    const stale = await Promise.all([
      getDb().collection("digilocker_sessions")
        .where("expiresAt", "<", before).limit(SWEEP_LIMIT).get(),
      requests(clinicId)
        .where("expiresAt", "<", before).limit(SWEEP_LIMIT).get(),
    ]);
    await Promise.all(
      stale.flatMap((found) => found.docs.map((doc) => doc.ref.delete())),
    );
  } catch (err) {
    console.warn("[DigiLocker] sweep failed", err);
  }
}

/**
 * Takes a waiting request to its end state. False when the desk has already
 * cancelled it; a deleted request is never brought back.
 */
export async function settle(
  clinicId: string,
  sessionId: string,
  status: RequestStatus,
  extra: Record<string, unknown> = {},
): Promise<boolean> {
  const ref = requests(clinicId).doc(sessionId);
  return getDb().runTransaction(async (tx) => {
    if ((await tx.get(ref)).data()?.status !== "waiting") return false;
    tx.update(ref, {status, ...extra});
    return true;
  });
}

import {CallableRequest, HttpsError, onCall} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
import {createHash} from "crypto";
import {rejectSuperAdmin} from "./clinic-app-guard";

/**
 * Deletes the caller's CruDoc account (App Store Review 5.1.1(v), Play's
 * account-deletion rule, DPDP erasure). Called from Settings > Delete account
 * (lib/features/settings/presentation/delete_account_dialog.dart).
 *
 * What goes:
 *   - every document in any top-level collection whose doctorId or clinicId is
 *     the caller (for a clinic owner that is the whole clinic: the clinic id is
 *     the owner's uid), and any document whose id is the caller's uid, each
 *     with its subcollections
 *   - the caller's CruDoc ID and handle
 *   - the caller's storage folders
 *   - for a member of someone else's clinic: their member record and devices
 *     there (the clinic's own records stay with the clinic)
 *   - finally the Firebase Auth user, so a run that fails part way can simply
 *     be retried by the same person
 *
 * What stays: CruDoc's own billing records (tax law), and one record that an
 * account was deleted, keyed by a hash of the uid, with no personal data.
 */

const REGION = "asia-south1";

/** Firebase must have seen a sign-in this recently. */
const RECENT_LOGIN_SECONDS = 10 * 60;

/** CruDoc's own billing records: kept for tax law, never swept. */
const KEEP_COLLECTIONS = new Set([
  "plan_payments",
  "payment_transactions",
  "upgrade_requests",
  "account_deletions",
]);

/**
 * Collections of other people's own records: only the caller's document (by
 * id) goes, never one that merely points at the caller's clinic.
 */
const NO_FIELD_SWEEP = new Set(["users"]);

/** Documents that point at their owner by a `uid` field. */
const UID_FIELD_COLLECTIONS = ["crudoc_ids", "doctor_handles"];

/** Storage folders, by owner uid. */
function storagePrefixes(uid: string): string[] {
  return [
    `doctors/${uid}/`,
    `patient-files/${uid}/`,
    `clinic-blobs/${uid}/`,
    `voice-scratch/doctors/${uid}/`,
    `referral_uploads/${uid}/`,
  ];
}

function requireRecentLogin(request: CallableRequest): void {
  const authTime = Number(request.auth?.token.auth_time ?? 0);
  const age = Date.now() / 1000 - authTime;
  if (!authTime || age > RECENT_LOGIN_SECONDS) {
    // The app matches this text and signs the person in again.
    throw new HttpsError("failed-precondition", "requires-recent-login");
  }
}

async function deleteQuery(
  writer: admin.firestore.BulkWriter,
  query: admin.firestore.Query,
): Promise<number> {
  const db = admin.firestore();
  let count = 0;
  for (;;) {
    const page = await query.limit(400).get();
    if (page.empty) return count;
    for (const doc of page.docs) {
      const subs = await doc.ref.listCollections();
      if (subs.length > 0) {
        await db.recursiveDelete(doc.ref, writer);
      } else {
        writer.delete(doc.ref);
      }
      count++;
    }
    await writer.flush();
  }
}

/** Unlinks the members of the caller's clinic and signs them out of it. */
async function releaseMembers(clinicId: string): Promise<string[]> {
  const db = admin.firestore();
  const members = await db.collection("clinics").doc(clinicId)
    .collection("members").get();
  const uids: string[] = [];
  for (const m of members.docs) {
    if (m.id === clinicId) continue;
    uids.push(m.id);
    const userRef = db.collection("users").doc(m.id);
    const user = await userRef.get();
    if (user.exists && user.data()?.clinicId === clinicId) {
      await userRef.update({
        clinicId: admin.firestore.FieldValue.delete(),
        memberKind: admin.firestore.FieldValue.delete(),
      });
    }
  }
  return uids;
}

/** Removes the caller from a clinic someone else owns. */
async function leaveClinic(clinicId: string, uid: string): Promise<void> {
  const db = admin.firestore();
  const clinic = db.collection("clinics").doc(clinicId);
  const batch = db.batch();
  batch.delete(clinic.collection("members").doc(uid));
  const devices = await clinic.collection("devices").where("uid", "==", uid).get();
  for (const d of devices.docs) batch.delete(d.ref);
  batch.set(db.collection("access_logs").doc(), {
    doctorId: clinicId,
    actorUid: uid,
    action: "team.account_deleted",
    target: uid,
    timestamp: admin.firestore.FieldValue.serverTimestamp(),
  });
  await batch.commit();
}

async function deleteStorage(uid: string): Promise<void> {
  const bucket = admin.storage().bucket();
  for (const prefix of storagePrefixes(uid)) {
    await bucket.deleteFiles({prefix, force: true});
  }
}

export const deleteAccount = onCall(
  {region: REGION, timeoutSeconds: 540, memory: "1GiB", maxInstances: 10},
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
    rejectSuperAdmin(request);

    const db = admin.firestore();
    const me = (await db.collection("users").doc(uid).get()).data() ?? {};
    rejectSuperAdmin(request, me);
    requireRecentLogin(request);

    const memberOf = typeof me.clinicId === "string" && me.clinicId !== uid ?
      me.clinicId : "";

    let released: string[] = [];
    if (memberOf) {
      await leaveClinic(memberOf, uid);
    } else {
      released = await releaseMembers(uid);
    }

    // Visits go before the clinic does. Without this, patients would be told
    // each one is cancelled (src/reminders/visit_updates.ts).
    if (!memberOf) {
      await db.collection("users").doc(uid).set({
        visitUpdatesEnabled: false, whatsappRemindersEnabled: false,
      }, {merge: true});
    }

    const writer = db.bulkWriter();
    let documents = 0;
    const roots = await db.listCollections();
    for (const col of roots) {
      if (KEEP_COLLECTIONS.has(col.id)) continue;
      if (!NO_FIELD_SWEEP.has(col.id)) {
        documents += await deleteQuery(writer, col.where("doctorId", "==", uid));
        documents += await deleteQuery(writer, col.where("clinicId", "==", uid));
      }
      const own = col.doc(uid);
      if ((await own.get()).exists || (await own.listCollections()).length > 0) {
        await db.recursiveDelete(own, writer);
        documents++;
      }
    }
    for (const name of UID_FIELD_COLLECTIONS) {
      documents += await deleteQuery(
        writer, db.collection(name).where("uid", "==", uid),
      );
    }
    await writer.close();

    await deleteStorage(uid);

    await db.collection("account_deletions").add({
      uidHash: createHash("sha256").update(uid).digest("hex"),
      kind: memberOf ? "member" : "owner",
      documents,
      membersReleased: released.length,
      deletedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    for (const m of released) {
      await admin.auth().revokeRefreshTokens(m).catch(() => undefined);
    }
    await admin.auth().deleteUser(uid);
    return {ok: true};
  },
);

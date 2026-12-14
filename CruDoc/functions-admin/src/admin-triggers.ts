import * as admin from "firebase-admin";
import {
  onDocumentDeleted,
  onDocumentWritten,
} from "firebase-functions/v2/firestore";
import {
  logAlert,
  normalizeAdminEmail,
  revokeSuperAdminAccess,
} from "./admin-guard";

/**
 * Revokes Super Admin custom claims and refresh tokens whenever an email
 * is removed from `superAdminAllowlist`.
 */
export const onSuperAdminAllowlistDeleted = onDocumentDeleted(
  {document: "superAdminAllowlist/{emailId}", region: "asia-south1"},
  async (event) => {
    const email = normalizeAdminEmail(event.params.emailId);
    if (!email) return;

    const uids = new Set<string>();
    try {
      const authUser = await admin.auth().getUserByEmail(email);
      uids.add(authUser.uid);
    } catch (err) {
      const code = (err as {code?: string})?.code;
      if (code !== "auth/user-not-found") {
        throw err;
      }
    }

    const userSnap = await admin
      .firestore()
      .collection("users")
      .where("email", "==", email)
      .where("role", "==", "superAdmin")
      .get();
    for (const doc of userSnap.docs) {
      uids.add(doc.id);
    }

    for (const uid of uids) {
      await revokeSuperAdminAccess(uid);
      try {
        await admin
          .firestore()
          .collection("users")
          .doc(uid)
          .update({isTwoFAVerified: false});
      } catch (err) {
        const code = (err as {code?: number})?.code;
        if (code !== 5) {
          console.error("Failed to clear isTwoFAVerified on user doc:", err);
        }
      }
      await logAlert("allowlist_revoked", "system", {email, uid});
    }
  },
);

/**
 * Revokes Super Admin custom claims and refresh tokens whenever a Super
 * Admin's `users/{uid}.isActive` turns false (or their profile is deleted).
 */
export const onSuperAdminDeactivated = onDocumentWritten(
  {document: "users/{uid}", region: "asia-south1"},
  async (event) => {
    const uid = event.params.uid;
    const before = event.data?.before.data();
    const after = event.data?.after.data();

    const deactivated =
      after !== undefined &&
      before?.isActive !== false &&
      after.isActive === false;
    const deletedSuperAdmin =
      after === undefined && before?.role === "superAdmin";

    if (!deactivated && !deletedSuperAdmin) return;

    let isSuperAdminAccount =
      before?.role === "superAdmin" || after?.role === "superAdmin";
    if (!isSuperAdminAccount && deactivated) {
      try {
        const authUser = await admin.auth().getUser(uid);
        isSuperAdminAccount = authUser.customClaims?.role === "superAdmin";
      } catch (err) {
        const code = (err as {code?: string})?.code;
        if (code !== "auth/user-not-found") throw err;
      }
    }

    if (!isSuperAdminAccount) return;

    await revokeSuperAdminAccess(uid);
    await logAlert("admin_deactivated", "system", {
      uid,
      email: after?.email ?? before?.email ?? null,
    });
  },
);

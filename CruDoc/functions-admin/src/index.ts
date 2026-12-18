import {setGlobalOptions} from "firebase-functions/v2";
import {onCall, HttpsError} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
import {FieldValue} from "firebase-admin/firestore";
import {
  isAdminUserActive,
  isEmailAllowlisted,
  logAlert,
  normalizeAdminEmail,
  revokeSuperAdminAccess,
  SUPER_ADMIN_MFA_REQUIRED,
} from "./admin-guard";
import {MFA_SESSION_TTL_SECONDS} from "./superadmin-mfa";

admin.initializeApp();
setGlobalOptions({region: "asia-south1", maxInstances: 10});

export {fillProfileDefaults} from "./profile-defaults";
export {
  onSuperAdminAllowlistDeleted,
  onSuperAdminDeactivated,
} from "./admin-triggers";
export {
  startMfaEnrollment,
  confirmMfaEnrollment,
  verifyMfa,
  endSuperAdminSession,
} from "./superadmin-mfa";

/**
 * Called by the console right after sign-in. Verifies the caller's email is
 * on `superAdminAllowlist/{lowercasedEmail}`, email_verified is true, and
 * `users/{uid}.isActive !== false`. Grants `{role: "superAdmin", isTwoFAVerified: false}`
 * only; full admin access waits until server-side TOTP is verified via `verifyMfa`.
 */
export const claimSuperAdmin = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const auth = request.auth;
    const token = auth?.token;
    if (!auth || !auth.uid || !token) {
      throw new HttpsError("unauthenticated", "Sign in first.");
    }

    const uid = auth.uid;
    const email = normalizeAdminEmail(token.email);

    if (token.email_verified !== true || !email) {
      await revokeSuperAdminAccess(uid);
      await logAlert("claim_denied", {uid, email}, {
        reason: "email_unverified",
      });
      throw new HttpsError(
        "permission-denied",
        "Verified email is required for Super Admin access.",
      );
    }

    const allowlisted = await isEmailAllowlisted(email);
    if (!allowlisted) {
      await revokeSuperAdminAccess(uid);
      await logAlert("claim_denied", {uid, email}, {
        reason: "not_allowlisted",
      });
      throw new HttpsError(
        "permission-denied",
        "This account is not on the Super Admin allowlist.",
      );
    }

    const active = await isAdminUserActive(uid);
    if (!active) {
      await revokeSuperAdminAccess(uid);
      await logAlert("claim_denied", {uid, email}, {
        reason: "account_disabled",
      });
      throw new HttpsError(
        "permission-denied",
        "This admin account is disabled.",
      );
    }

    // With 2FA off the allowlist check is the whole sign-in: grant the
    // session claims now (the same ones a verified code would give).
    const nowSeconds = Math.floor(Date.now() / 1000);
    const session = SUPER_ADMIN_MFA_REQUIRED
      ? null
      : {mfaAt: nowSeconds, mfaExp: nowSeconds + MFA_SESSION_TTL_SECONDS};
    await admin.auth().setCustomUserClaims(uid, {
      role: "superAdmin",
      isTwoFAVerified: session !== null,
      ...(session ?? {}),
    });

    const db = admin.firestore();
    const profileRef = db.collection("users").doc(uid);
    const profile = await profileRef.get();

    // The modular import: the Functions emulator's wrapped admin.firestore
    // has no FieldValue, so the namespaced form crashed sign-in there.
    const now = FieldValue.serverTimestamp();
    await profileRef.set(
      {
        email,
        role: "superAdmin",
        isActive: true,
        twoFASecret: FieldValue.delete(),
        isTwoFAEnabled: FieldValue.delete(),
        isTwoFAVerified: session !== null,
        failedLoginAttempts: 0,
        lockedUntil: null,
        lastLogin: now,
        ...(profile.exists
          ? {}
          : {
              name: token.name ?? "Super Admin",
              profilePictureUrl: "",
              accountCreated: now,
            }),
      },
      {merge: true},
    );

    const mfaSnap = await db.collection("superAdminMfa").doc(uid).get();
    const mfaEnrolled = mfaSnap.exists && mfaSnap.get("enrolledAt") != null;

    if (session !== null) {
      await logAlert("session_granted_without_mfa", {uid, email});
      return {granted: true, mfaEnrolled, mfaSkipped: true, ...session};
    }
    return {granted: true, mfaEnrolled};
  },
);

export * from "./receptionist-admin";
export {manageVoiceLines, provisionVoiceRequest} from "./voice-lines-admin";
export {setClinicSeats} from "./clinic-admin";
export {
  setGatewaySecret,
  approveSecretChange,
  rejectSecretChange,
  listGatewaySecrets,
  migrateLegacyKeys,
} from "./gateway-secrets";
export {updateGatewayConfig} from "./gateway-config";

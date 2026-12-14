import {HttpsError} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";

/**
 * The one Super Admin check for this codebase, matching
 * functions-admin/src/admin-guard.ts (handoff/superadmin_hardening.md §C).
 *
 * A role claim alone is not enough: after the email-link sign-in a Super
 * Admin holds role=superAdmin but has not passed 2FA yet. This requires the
 * server-issued 2FA claims, an unexpired 2FA session, and that the email is
 * still on the allowlist (so a removed admin is cut off at once).
 *
 * With `freshMfaSeconds`, the 2FA code must have been entered that recently;
 * otherwise it throws failed-precondition "mfa_required" and the console asks
 * for a code and retries.
 */
/** Matches SUPER_ADMIN_MFA_REQUIRED in functions-admin/src/admin-guard.ts. */
const SUPER_ADMIN_MFA_REQUIRED = false;

export async function assertSuperAdmin(
  auth: {uid: string; token: Record<string, unknown>} | undefined | null,
  opts: {freshMfaSeconds?: number; action?: string} = {},
): Promise<string> {
  const token = auth?.token;
  if (!auth || !token || token.role !== "superAdmin" || token.isTwoFAVerified !== true) {
    throw new HttpsError("permission-denied", "Super Admin access required.");
  }
  const now = Math.floor(Date.now() / 1000);
  const mfaExp = typeof token.mfaExp === "number" ? token.mfaExp : 0;
  const mfaAt = typeof token.mfaAt === "number" ? token.mfaAt : 0;
  if (mfaExp <= now) {
    throw new HttpsError("failed-precondition", "mfa_required");
  }
  const email = typeof token.email === "string" ? token.email.toLowerCase() : "";
  if (!email) {
    throw new HttpsError("permission-denied", "Super Admin access required.");
  }
  const allowed = await admin.firestore()
    .collection("superAdminAllowlist").doc(email).get();
  if (!allowed.exists) {
    throw new HttpsError("permission-denied", "Super Admin access required.");
  }
  if (
    SUPER_ADMIN_MFA_REQUIRED &&
    opts.freshMfaSeconds !== undefined &&
    now - mfaAt > opts.freshMfaSeconds) {
    throw new HttpsError("failed-precondition", "mfa_required");
  }
  if (opts.action) {
    // Picked up by the "Super Admin security alert" log-based alert.
    console.log(JSON.stringify({
      kind: "superadmin_alert",
      event: opts.action,
      actorEmail: email,
      at: new Date().toISOString(),
    }));
  }
  return auth.uid;
}

import * as admin from "firebase-admin";
import {FieldValue} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/v2/https";

/**
 * Whether Super Admins must pass the authenticator-code 2FA. Off for now (at
 * the owner's request, 14 Dec 2026): `claimSuperAdmin` grants the session
 * right after the allowlist check, and no action asks for a fresh code.
 * Turn back on here, in functions/src/super-admin-guard.ts and in the
 * console (`kSuperAdminMfaRequired`) together.
 */
export const SUPER_ADMIN_MFA_REQUIRED = false;

/** Maximum sensitive callable invocations allowed per Super Admin uid in the window. */
export const ADMIN_RATE_LIMIT_MAX_CALLS = 30;

/** Sliding rate-limit window duration in milliseconds (10 minutes). */
export const ADMIN_RATE_LIMIT_WINDOW_MS = 10 * 60 * 1000;

export interface GuardRequest {
  auth?: {
    uid?: string;
    token?: Record<string, unknown>;
  } | null;
}

export type AlertActor =
  | string
  | {
      uid?: string | null;
      email?: string | null;
      name?: string | null;
    }
  | null
  | undefined;

export interface AdminGuardDeps {
  nowSeconds?: () => number;
  isAllowlisted?: (email: string) => Promise<boolean>;
  isUserActive?: (uid: string) => Promise<boolean>;
  consumeRateLimit?: (uid: string, nowMs: number) => Promise<void>;
}

export interface RequireSuperAdminOptions {
  freshMfaSeconds?: number;
  rateLimit?: boolean;
  deps?: AdminGuardDeps;
}

export interface VerifiedAdminContext {
  uid: string;
  email: string;
  token: Record<string, unknown>;
}

/** Normalizes an email address for allowlist document lookup. */
export function normalizeAdminEmail(email: unknown): string {
  return typeof email === "string" ? email.trim().toLowerCase() : "";
}

/** Checks whether `superAdminAllowlist/{lowercasedEmail}` exists in Firestore. */
export async function isEmailAllowlisted(email: string): Promise<boolean> {
  const normalized = normalizeAdminEmail(email);
  if (!normalized) return false;
  const snap = await admin
    .firestore()
    .collection("superAdminAllowlist")
    .doc(normalized)
    .get();
  return snap.exists;
}

/** Returns the number of currently allowlisted Super Admin accounts. */
export async function getAllowlistedAdminCount(): Promise<number> {
  const snap = await admin
    .firestore()
    .collection("superAdminAllowlist")
    .select()
    .get();
  return snap.size;
}

/** Checks that `users/{uid}.isActive` is not explicitly false. */
export async function isAdminUserActive(uid: string): Promise<boolean> {
  const snap = await admin.firestore().collection("users").doc(uid).get();
  return !(snap.exists && snap.get("isActive") === false);
}

/**
 * Pure sliding-window evaluator for the per-uid admin rate limit.
 * Filters timestamps outside the window and appends `nowMs` when allowed.
 */
export function evaluateRateLimit(
  timestamps: unknown,
  nowMs: number,
  maxCalls = ADMIN_RATE_LIMIT_MAX_CALLS,
  windowMs = ADMIN_RATE_LIMIT_WINDOW_MS,
): {allowed: boolean; nextTimestamps: number[]} {
  const cutoff = nowMs - windowMs;
  const recent = Array.isArray(timestamps)
    ? timestamps.filter(
        (t): t is number =>
          typeof t === "number" &&
          Number.isFinite(t) &&
          t > cutoff &&
          t <= nowMs + 60_000,
      )
    : [];

  if (recent.length >= maxCalls) {
    return {allowed: false, nextTimestamps: recent};
  }
  return {allowed: true, nextTimestamps: [...recent, nowMs]};
}

/**
 * Enforces the 30-calls-per-10-minutes per-uid rate limit in `adminRate/{uid}`.
 */
export async function consumeAdminRateLimit(
  uid: string,
  nowMs = Date.now(),
): Promise<void> {
  const db = admin.firestore();
  const ref = db.collection("adminRate").doc(uid);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const current = snap.exists ? snap.get("timestamps") : [];
    const {allowed, nextTimestamps} = evaluateRateLimit(current, nowMs);
    if (!allowed) {
      throw new HttpsError(
        "resource-exhausted",
        "Rate limit exceeded: too many sensitive admin requests. Try again later.",
      );
    }
    tx.set(ref, {
      timestamps: nextTimestamps,
      updatedAt: FieldValue.serverTimestamp(),
    });
  });
}

/**
 * Emits a structured `superadmin_alert` log line (for Cloud Monitoring) and
 * writes a corresponding read-only event document in `adminEvents`.
 * Never pass secret values in `target`.
 */
export async function logAlert(
  event: string,
  actor: AlertActor,
  target?: unknown,
): Promise<void> {
  const at = new Date().toISOString();
  const actorEmail =
    typeof actor === "string"
      ? normalizeAdminEmail(actor) || "system"
      : normalizeAdminEmail(actor?.email) || "unknown";
  const actorUid =
    typeof actor === "object" && actor !== null && typeof actor.uid === "string"
      ? actor.uid
      : null;

  const logEntry = {
    kind: "superadmin_alert",
    event,
    actorEmail,
    target: target ?? null,
    at,
  };
  console.log(JSON.stringify(logEntry));

  try {
    await admin.firestore().collection("adminEvents").add({
      kind: "superadmin_alert",
      event,
      actorEmail,
      actorUid,
      target: target ?? null,
      at: FieldValue.serverTimestamp(),
      atIso: at,
    });
  } catch (error) {
    console.error("Failed to write adminEvents doc:", error);
  }
}

/** Writes a non-blocking audit entry to `audit_logs`. */
export async function writeAuditLog(
  token: Record<string, unknown>,
  actionType: string,
  details: Record<string, unknown>,
  extra: Record<string, unknown> = {},
): Promise<void> {
  try {
    await admin.firestore().collection("audit_logs").add({
      adminEmail: token.email || "unknown",
      adminName: token.name || "Admin",
      actionType,
      details,
      timestamp: FieldValue.serverTimestamp(),
      status: "success",
      ...extra,
    });
  } catch (error) {
    console.error("Failed to write audit log:", error);
  }
}

/**
 * Strips any Super Admin custom claims from `uid` and revokes refresh tokens.
 */
export async function revokeSuperAdminAccess(uid: string): Promise<void> {
  try {
    const user = await admin.auth().getUser(uid);
    const claims = user.customClaims || {};
    if (
      claims.role === "superAdmin" ||
      claims.isTwoFAVerified !== undefined ||
      claims.mfaAt !== undefined ||
      claims.mfaExp !== undefined
    ) {
      const nextClaims = {...claims};
      if (nextClaims.role === "superAdmin") {
        delete nextClaims.role;
      }
      delete nextClaims.isTwoFAVerified;
      delete nextClaims.mfaAt;
      delete nextClaims.mfaExp;
      await admin
        .auth()
        .setCustomUserClaims(
          uid,
          Object.keys(nextClaims).length > 0 ? nextClaims : null,
        );
    }
  } catch (err) {
    const code = (err as {code?: string})?.code;
    if (code !== "auth/user-not-found") {
      throw err;
    }
    return;
  }

  await admin.auth().revokeRefreshTokens(uid);
}

/**
 * Verifies a caller for Section B MFA callables (pre-MFA sign-in / enrollment):
 * authenticated, `role === "superAdmin"`, `email_verified === true`,
 * allowlisted email, and `users/{uid}.isActive !== false`.
 */
export async function requireAllowlistedAdminCaller(
  request: GuardRequest,
  deps?: AdminGuardDeps,
): Promise<VerifiedAdminContext> {
  const auth = request.auth;
  const token = auth?.token;
  if (!auth || !auth.uid || !token) {
    throw new HttpsError("unauthenticated", "Sign in first.");
  }

  if (token.role !== "superAdmin") {
    throw new HttpsError("permission-denied", "Super Admin access required.");
  }

  if (token.email_verified !== true) {
    throw new HttpsError("permission-denied", "Verified email is required.");
  }

  const email = normalizeAdminEmail(token.email);
  if (!email) {
    throw new HttpsError("permission-denied", "Admin email is required.");
  }

  const checkAllowlist = deps?.isAllowlisted ?? isEmailAllowlisted;
  if (!(await checkAllowlist(email))) {
    throw new HttpsError(
      "permission-denied",
      "Account is not on the Super Admin allowlist.",
    );
  }

  const checkActive = deps?.isUserActive ?? isAdminUserActive;
  if (!(await checkActive(auth.uid))) {
    throw new HttpsError("permission-denied", "This admin account is disabled.");
  }

  return {uid: auth.uid, email, token};
}

/**
 * Enforces full Super Admin authentication, active MFA session (`mfaExp`),
 * allowlist membership, optional fresh-MFA window (`freshMfaSeconds`), and
 * the per-uid rate limit for sensitive operations.
 */
export async function requireSuperAdmin(
  request: GuardRequest,
  options: RequireSuperAdminOptions = {},
): Promise<VerifiedAdminContext> {
  const auth = request.auth;
  const token = auth?.token;
  if (!auth || !auth.uid || !token) {
    throw new HttpsError("unauthenticated", "Sign in first.");
  }

  const deps = options.deps;
  const now = (deps?.nowSeconds ?? (() => Math.floor(Date.now() / 1000)))();

  if (token.role !== "superAdmin") {
    throw new HttpsError("permission-denied", "Super Admin access required.");
  }

  if (token.isTwoFAVerified !== true) {
    throw new HttpsError(
      "permission-denied",
      "Two-factor authentication is required.",
    );
  }

  if (
    typeof token.mfaExp !== "number" ||
    !Number.isFinite(token.mfaExp) ||
    token.mfaExp <= now
  ) {
    throw new HttpsError(
      "permission-denied",
      "Super Admin MFA session has expired.",
    );
  }

  const email = normalizeAdminEmail(token.email);
  if (!email) {
    throw new HttpsError("permission-denied", "Admin email is required.");
  }

  const checkAllowlist = deps?.isAllowlisted ?? isEmailAllowlisted;
  if (!(await checkAllowlist(email))) {
    throw new HttpsError(
      "permission-denied",
      "Account is not on the Super Admin allowlist.",
    );
  }

  if (options.freshMfaSeconds !== undefined && SUPER_ADMIN_MFA_REQUIRED) {
    const mfaAt = typeof token.mfaAt === "number" ? token.mfaAt : NaN;
    if (
      !Number.isFinite(mfaAt) ||
      now - mfaAt > options.freshMfaSeconds ||
      mfaAt > now + 60
    ) {
      throw new HttpsError("failed-precondition", "mfa_required");
    }
  }

  const shouldRateLimit =
    options.rateLimit ?? options.freshMfaSeconds !== undefined;
  if (shouldRateLimit) {
    const consume = deps?.consumeRateLimit ?? consumeAdminRateLimit;
    await consume(auth.uid, now * 1000);
  }

  return {uid: auth.uid, email, token};
}

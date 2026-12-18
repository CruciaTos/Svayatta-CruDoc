import {onCall, HttpsError} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
// Imported directly rather than read off admin.firestore: the Functions
// emulator wraps admin.firestore in a bound copy that drops these
// statics, so admin.firestore.Timestamp / .FieldValue are undefined there
// (production is unaffected; the classes are the same either way).
import {Timestamp} from "firebase-admin/firestore";
import {decryptProfileField} from "./crypto/profileCipher";
import {rejectSuperAdmin} from "./clinic-app-guard";

// Features a doctor always keeps, even once a plan expires. Mirrors
// DoctorFeatureGuard.baseModules in the Flutter app.
export const BASE_MODULES = ["dashboard", "patients", "appointments", "inventory"];

// Every module key the app recognises. Anything outside this set is ignored
// so a tampered client cannot smuggle in unknown entitlements. Keep in sync
// with crudoc_shared/subscription/feature_catalog.dart and
// DoctorFeatureGuard.defaultModules.
export const VALID_MODULES = new Set<string>([
  ...BASE_MODULES,
  "revenue",
  "home_visits",
  "omnichannel_messaging",
  "ai_assistant",
  "ai_agentic_calling",
  "multi_device_access",
  "queue",
  "campaigns",
  "scribe",
]);

/** Returns true if [key] is a recognised paid (non-base) module key. */
export function isPaidModule(key: string): boolean {
  const k = key.toLowerCase().trim();
  return VALID_MODULES.has(k) && !BASE_MODULES.includes(k);
}

// One paid cycle, and the trial, both run 30 days.
const PLAN_DAYS = 30;

/** Normalises a client-supplied module list: lowercased, known keys only,
 * base modules always included, de-duplicated. */
export function sanitiseModules(raw: unknown): string[] {
  const picked = Array.isArray(raw) ?
    raw
      .map((m) => String(m).toLowerCase().trim())
      .filter((m) => VALID_MODULES.has(m)) :
    [];
  return Array.from(new Set<string>([...BASE_MODULES, ...picked]));
}

/** What a verified payment bought, for [writePaidPlan]. */
export interface PaidPlan {
  /** The paid modules bought; the base modules are added here. */
  modules: string[];
  amountInr: number;
  paymentMethod: string;
  /** The bank's reference for the transfer (the UTR, for UPI). */
  transactionReference: string;
  /** Extra fields for the receipt, e.g. the gateway's payment id. */
  receipt?: Record<string, unknown>;
}

/**
 * Activates [plan] for 30 days on [uid]'s profile, inside a transaction.
 *
 * Only ever called once a payment has been verified (see plan-payments.ts);
 * there is deliberately no callable that does this on a client's say-so. The
 * previous `activateDoctorFeatures` callable trusted the amount the app sent,
 * so anyone signed in could unlock every module for nothing.
 *
 * [user] is users/{uid} as read in the same transaction, for the receipt.
 */
export function writePaidPlan(
  tx: admin.firestore.Transaction,
  uid: string,
  user: admin.firestore.DocumentData,
  plan: PaidPlan,
): {transactionId: string; validUntil: Timestamp} {
  const db = admin.firestore();
  const modules = sanitiseModules(plan.modules);
  const now = Timestamp.now();
  const validUntil = Timestamp.fromDate(
    new Date(Date.now() + PLAN_DAYS * 24 * 60 * 60 * 1000),
  );
  const transactionId =
    `TXN_${Date.now()}_${Math.random().toString(36).slice(2, 8).toUpperCase()}`;
  const allowMultiDevice = modules.includes("multi_device_access");

  // What this payment changed, for the Super Admin's Upgrades page. Only a
  // paid plan that is still running counts as already owned: trial modules
  // were free, and an expired plan has lost them.
  const previousStatus = String(user.status ?? "").toLowerCase();
  const previousExpires =
    user.expiresDate instanceof Timestamp ? user.expiresDate.toMillis() : 0;
  const owned = new Set<string>(
    previousStatus === "active" && previousExpires > Date.now() &&
      Array.isArray(user.enabledModules) ?
      user.enabledModules.map((m: unknown) => String(m).toLowerCase()) :
      [],
  );
  const paidModules = modules.filter((m) => !BASE_MODULES.includes(m));
  const addedModules = paidModules.filter((m) => !owned.has(m));
  const renewedModules = paidModules.filter((m) => owned.has(m));

  tx.set(
    db.collection("users").doc(uid),
    {
      enabledModules: modules,
      status: "active",
      expiresDate: validUntil,
      paidPlanModules: modules,
      paidPlanExpires: validUntil,
      allowMultiDevice,
      lastPaymentDate: now,
      lastTransactionId: transactionId,
      lastPaymentAmount: plan.amountInr,
      lastPaymentMethod: plan.paymentMethod,
    },
    {merge: true},
  );
  tx.set(
    db.collection("doctor_settings").doc(uid),
    {
      doctorId: uid,
      enabledModules: modules,
      allowMultiDevice,
      lastModified: now,
    },
    {merge: true},
  );
  tx.set(db.collection("payment_transactions").doc(transactionId), {
    transactionId,
    doctorId: uid,
    doctorEmail: String(user.email ?? ""),
    doctorName: decryptProfileField(user.name, uid) ||
      decryptProfileField(user.displayName, uid) || "Doctor",
    amount: plan.amountInr,
    currency: "INR",
    paymentMethod: plan.paymentMethod,
    transactionReference: plan.transactionReference,
    activatedModules: modules,
    addedModules,
    renewedModules,
    previousStatus,
    validUntil,
    status: "success",
    timestamp: now,
    ...(plan.receipt ?? {}),
  });

  return {transactionId, validUntil};
}

/**
 * Pure entitlement merger combining a UPI paid plan and per-module Apple
 * App Store subscriptions. Base modules are always retained.
 */
export function mergeEntitlements(input: {
  nowMs: number;
  paidPlanModules?: string[];
  paidPlanExpiresMs?: number;
  appleSubs?: Record<string, {expiresMs: number}>;
}): {modules: string[]; expiresMs: number; active: boolean} {
  const {nowMs, paidPlanModules, paidPlanExpiresMs, appleSubs} = input;
  const raw: string[] = [];
  let latest = 0;

  if (typeof paidPlanExpiresMs === "number" && paidPlanExpiresMs > nowMs) {
    if (Array.isArray(paidPlanModules)) {
      raw.push(...paidPlanModules);
    }
    if (paidPlanExpiresMs > latest) latest = paidPlanExpiresMs;
  }

  if (appleSubs && typeof appleSubs === "object") {
    for (const [mod, sub] of Object.entries(appleSubs)) {
      if (sub && typeof sub.expiresMs === "number" && sub.expiresMs > nowMs) {
        raw.push(mod);
        if (sub.expiresMs > latest) latest = sub.expiresMs;
      }
    }
  }

  const modules = sanitiseModules(raw);
  return {
    modules,
    expiresMs: latest,
    active: latest > nowMs,
  };
}

/**
 * Recomputes and writes a doctor's active modules and expiry from both their
 * UPI paid plan and their Apple subscriptions, inside [tx].
 */
export function applyEntitlements(
  tx: admin.firestore.Transaction,
  uid: string,
  user: admin.firestore.DocumentData,
  appleSubs?: Record<string, {expiresMs: number}>,
): {modules: string[]; expiresMs: number; active: boolean} {
  const db = admin.firestore();
  let paidPlanModules = Array.isArray(user.paidPlanModules) ?
    user.paidPlanModules.map((m: unknown) => String(m)) :
    undefined;
  let paidPlanExpiresMs =
    user.paidPlanExpires instanceof Timestamp ?
      user.paidPlanExpires.toMillis() :
      0;
  // A plan or trial from before paidPlanModules existed: its modules are the
  // current enabledModules until the current expiresDate. Without this, a
  // first Apple purchase would switch the rest of a running plan off.
  if (
    paidPlanModules === undefined &&
    String(user.lastPaymentMethod ?? "") !== "apple" &&
    ["active", "trial"].includes(String(user.status ?? "").toLowerCase()) &&
    user.expiresDate instanceof Timestamp &&
    user.expiresDate.toMillis() > Date.now() &&
    Array.isArray(user.enabledModules)
  ) {
    paidPlanModules = user.enabledModules.map((m: unknown) => String(m));
    paidPlanExpiresMs = user.expiresDate.toMillis();
  }
  const effectiveAppleSubs = appleSubs ??
    (user.appleSubs && typeof user.appleSubs === "object" ?
      user.appleSubs as Record<string, {expiresMs: number}> :
      undefined);

  const result = mergeEntitlements({
    nowMs: Date.now(),
    paidPlanModules,
    paidPlanExpiresMs,
    appleSubs: effectiveAppleSubs,
  });
  const allowMultiDevice = result.modules.includes("multi_device_access");
  const expiresDate = Timestamp.fromMillis(result.expiresMs);
  const now = Timestamp.now();

  tx.set(
    db.collection("users").doc(uid),
    {
      enabledModules: result.modules,
      expiresDate,
      status: result.active ? "active" : "expired",
      allowMultiDevice,
    },
    {merge: true},
  );
  tx.set(
    db.collection("doctor_settings").doc(uid),
    {
      doctorId: uid,
      enabledModules: result.modules,
      allowMultiDevice,
      lastModified: now,
    },
    {merge: true},
  );

  return result;
}

/**
 * Starts (or returns) a doctor's free trial during onboarding.
 *
 * Like paid activation, the trial window is computed server-side so the
 * client cannot grant itself an arbitrarily long trial. It is idempotent:
 * once a doctor has an active trial or paid plan the existing expiry is
 * returned unchanged rather than extended.
 */
export const startDoctorTrial = onCall(
  {region: "asia-south1", maxInstances: 10},
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError("unauthenticated", "Authentication required.");
    }
    const uid = request.auth.uid;
    const data = request.data || {};
    const modules = sanitiseModules(data.modules);
    const allowMultiDevice = modules.includes("multi_device_access");

    const db = admin.firestore();
    const userRef = db.collection("users").doc(uid);
    const snap = await userRef.get();
    const existing = snap.data() || {};
    rejectSuperAdmin(request, existing);
    // A deleted account never gets a new trial (that would undo the delete).
    if (existing.isDeleted === true) {
      throw new HttpsError("permission-denied", "This account has been deleted.");
    }

    // Clinic staff work under the clinic's plan and are not doctors: no
    // doctor role, trial or claims for them. Older apps still ask.
    if (existing.memberKind === "staff") {
      return {started: false, alreadyActive: false, staff: true};
    }

    // Don't re-grant or extend an already active plan/trial.
    const status = String(existing.status ?? "").toLowerCase();
    const rawExpires = existing.expiresDate;
    const expiresMs =
      rawExpires instanceof Timestamp ?
        rawExpires.toMillis() :
        0;
    if (
      (status === "trial" || status === "active") &&
      expiresMs > Date.now()
    ) {
      const patch: Record<string, unknown> = {};
      if (existing.role !== "doctor") patch.role = "doctor";
      if (existing.isDeleted !== false) patch.isDeleted = false;
      if (Object.keys(patch).length > 0) {
        await userRef.set(patch, {merge: true});
      }

      return {
        started: false,
        alreadyActive: true,
        validUntil: new Date(expiresMs).toISOString(),
        enabledModules: Array.isArray(existing.enabledModules) ?
          existing.enabledModules :
          [],
      };
    }

    // One trial per account: an expired or cancelled trial is not restarted.
    if (existing.trialStartedAt) {
      return {started: false, alreadyActive: false, trialUsed: true};
    }

    const now = Timestamp.now();
    const validUntil = Timestamp.fromDate(
      new Date(Date.now() + PLAN_DAYS * 24 * 60 * 60 * 1000),
    );

    await userRef.set(
      {
        role: "doctor",
        isDeleted: false,
        status: "trial",
        subscriptionPlan: "Trial",
        expiresDate: validUntil,
        enabledModules: modules,
        allowMultiDevice,
        trialStartedAt: now,
      },
      {merge: true},
    );

    try {
      // Merge so other claims (e.g. nonClinicalOwner) survive.
      const authUser = await admin.auth().getUser(uid);
      await admin.auth().setCustomUserClaims(uid, {
        ...(authUser.customClaims ?? {}),
        role: "doctor",
        enabledModules: modules,
      });
    } catch (err) {
      console.warn("Failed to set custom claims for doctor:", err);
    }

    return {
      started: true,
      alreadyActive: false,
      validUntil: validUntil.toDate().toISOString(),
      enabledModules: modules,
    };
  },
);

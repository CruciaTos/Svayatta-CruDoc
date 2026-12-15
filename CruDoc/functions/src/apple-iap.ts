import * as fs from "fs";
import * as path from "path";
import * as admin from "firebase-admin";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {HttpsError, onCall, onRequest} from "firebase-functions/v2/https";
import {
  Environment,
  JWSTransactionDecodedPayload,
  NotificationTypeV2,
  ResponseBodyV2DecodedPayload,
  SignedDataVerifier,
} from "@apple/app-store-server-library";
import {rejectSuperAdmin} from "./clinic-app-guard";
import {decryptProfileField} from "./crypto/profileCipher";
import {applyEntitlements, isPaidModule} from "./subscription";

const REGION = "asia-south1";
const APPLE_BUNDLE_ID = "com.crudoc.app";
const PRODUCT_ID_RE = /^com\.crudoc\.app\.([a-z_]+)\.monthly$/;
const SAFE_DOC_ID_RE = /^[A-Za-z0-9._-]{1,128}$/;

export const APPLE_TRANSACTIONS = "apple_transactions";

/** Narrow interface for JWS verification so unit tests can substitute a stub. */
export interface AppleJwsVerifier {
  verifyAndDecodeTransaction(
    signedTransactionInfo: string,
  ): Promise<JWSTransactionDecodedPayload>;
  verifyAndDecodeNotification(
    signedPayload: string,
  ): Promise<ResponseBodyV2DecodedPayload>;
}

let cachedRootCerts: Buffer[] | null = null;
let verifierOverrideForTesting: AppleJwsVerifier | null = null;

/** Overrides the JWS verifier in unit tests (pass null to restore default). */
export function setAppleVerifierForTesting(verifier: AppleJwsVerifier | null): void {
  verifierOverrideForTesting = verifier;
}

function loadAppleRootCerts(): Buffer[] {
  if (cachedRootCerts && cachedRootCerts.length > 0) return cachedRootCerts;
  const certsDir = path.resolve(__dirname, "..", "certs", "apple");
  if (!fs.existsSync(certsDir)) {
    throw new HttpsError("failed-precondition", "Apple purchases aren't set up yet.");
  }
  const files = fs
    .readdirSync(certsDir)
    .filter((f) => f.toLowerCase().endsWith(".cer"))
    .sort();
  if (files.length === 0) {
    throw new HttpsError("failed-precondition", "Apple purchases aren't set up yet.");
  }
  cachedRootCerts = files.map((f) => fs.readFileSync(path.join(certsDir, f)));
  return cachedRootCerts;
}

function getAppleEnvironment(): {environment: Environment; appAppleId?: number} {
  const rawEnv = (process.env.APPLE_IAP_ENVIRONMENT || "").trim();
  const isProd = rawEnv.toLowerCase() === "production";
  if (!isProd) {
    return {environment: Environment.SANDBOX};
  }
  const rawAppId = (process.env.APPLE_APP_APPLE_ID || "").trim();
  const appAppleId = Number(rawAppId);
  if (!rawAppId || !Number.isInteger(appAppleId) || appAppleId <= 0) {
    throw new HttpsError("failed-precondition", "Apple purchases aren't set up yet.");
  }
  return {environment: Environment.PRODUCTION, appAppleId};
}

function getVerifier(): AppleJwsVerifier {
  if (verifierOverrideForTesting) return verifierOverrideForTesting;
  const certs = loadAppleRootCerts();
  const {environment, appAppleId} = getAppleEnvironment();
  return new SignedDataVerifier(
    certs,
    true,
    environment,
    APPLE_BUNDLE_ID,
    appAppleId,
  );
}

function isJws(value: unknown): value is string {
  if (typeof value !== "string") return false;
  const parts = value.trim().split(".");
  return parts.length === 3 && parts.every((p) => p.length > 0);
}

/**
 * Verifies a StoreKit 2 signed transaction JWS from the iOS/macOS app and
 * activates the purchased paid module in Firestore.
 */
export const verifyApplePurchase = onCall(
  {region: REGION, maxInstances: 10},
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) {
      throw new HttpsError("unauthenticated", "Sign in first.");
    }
    rejectSuperAdmin(request);

    const data = (request.data || {}) as {
      productId?: unknown;
      transactionId?: unknown;
      receipt?: unknown;
    };
    if (!isJws(data.receipt)) {
      throw new HttpsError("invalid-argument", "Update CruDoc and try again.");
    }
    const requestedProductId =
      typeof data.productId === "string" ? data.productId.trim() : "";
    const requestedTxId =
      typeof data.transactionId === "string" ? data.transactionId.trim() : "";

    const verifier = getVerifier();

    let payload: JWSTransactionDecodedPayload;
    try {
      payload = await verifier.verifyAndDecodeTransaction(data.receipt.trim());
    } catch (_) {
      throw new HttpsError(
        "failed-precondition",
        "Could not verify this Apple purchase.",
      );
    }

    if (payload.bundleId !== APPLE_BUNDLE_ID) {
      throw new HttpsError(
        "failed-precondition",
        "This purchase is not for CruDoc.",
      );
    }
    if (!requestedProductId || payload.productId !== requestedProductId) {
      throw new HttpsError(
        "failed-precondition",
        "Product does not match the verified purchase.",
      );
    }
    const match = PRODUCT_ID_RE.exec(payload.productId ?? "");
    const moduleKey = match ? match[1] : "";
    if (!moduleKey || !isPaidModule(moduleKey)) {
      throw new HttpsError(
        "failed-precondition",
        "This product is not a valid CruDoc module.",
      );
    }
    if (payload.revocationDate !== undefined && payload.revocationDate !== null) {
      throw new HttpsError(
        "failed-precondition",
        "This purchase has been revoked or refunded.",
      );
    }
    const expiresMs = payload.expiresDate;
    if (typeof expiresMs !== "number" || expiresMs <= Date.now()) {
      throw new HttpsError(
        "failed-precondition",
        "This subscription has already expired.",
      );
    }

    const originalTransactionId = (payload.originalTransactionId || "").trim();
    const txId = (payload.transactionId || requestedTxId).trim();
    if (
      !SAFE_DOC_ID_RE.test(originalTransactionId) ||
      !SAFE_DOC_ID_RE.test(txId)
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Invalid Apple transaction identifier.",
      );
    }

    const db = admin.firestore();
    const appleTxRef = db.collection(APPLE_TRANSACTIONS).doc(originalTransactionId);
    const userRef = db.collection("users").doc(uid);
    const receiptId = `apple_${txId}`;
    const receiptRef = db.collection("payment_transactions").doc(receiptId);

    await db.runTransaction(async (tx) => {
      const [appleTxSnap, userSnap] = await Promise.all([
        tx.get(appleTxRef),
        tx.get(userRef),
      ]);
      const user = userSnap.data() || {};
      rejectSuperAdmin(request, user);

      if (appleTxSnap.exists) {
        const existingOwner = String(appleTxSnap.data()?.uid ?? "");
        if (existingOwner && existingOwner !== uid) {
          throw new HttpsError(
            "permission-denied",
            "This purchase belongs to another CruDoc account.",
          );
        }
      }

      const existingSubs =
        user.appleSubs && typeof user.appleSubs === "object" ?
          {
            ...(user.appleSubs as Record<
              string,
              {expiresMs: number; originalTransactionId?: string}
            >),
          } :
          {};
      existingSubs[moduleKey] = {expiresMs, originalTransactionId};

      const previousStatus = String(user.status ?? "").toLowerCase();
      const previousExpires =
        user.expiresDate instanceof Timestamp ? user.expiresDate.toMillis() : 0;
      const owned = new Set<string>(
        previousStatus === "active" &&
          previousExpires > Date.now() &&
          Array.isArray(user.enabledModules) ?
          user.enabledModules.map((m: unknown) => String(m).toLowerCase()) :
          [],
      );

      tx.set(
        appleTxRef,
        {
          uid,
          productId: payload.productId,
          moduleKey,
          expiresMs,
          environment: String(
            payload.environment ?? getAppleEnvironment().environment,
          ),
          updatedAt: FieldValue.serverTimestamp(),
        },
        {merge: true},
      );

      tx.set(
        userRef,
        {
          appleSubs: {
            [moduleKey]: {expiresMs, originalTransactionId},
          },
        },
        {merge: true},
      );

      const entitlements = applyEntitlements(tx, uid, user, existingSubs);
      const now = Timestamp.now();

      tx.set(receiptRef, {
        transactionId: receiptId,
        doctorId: uid,
        doctorEmail: String(user.email ?? ""),
        doctorName:
          decryptProfileField(user.name, uid) ||
          decryptProfileField(user.displayName, uid) ||
          "Doctor",
        amount: typeof payload.price === "number" ? payload.price / 1000 : 0,
        currency: String(payload.currency ?? ""),
        paymentMethod: "apple",
        transactionReference: txId,
        activatedModules: entitlements.modules,
        addedModules: owned.has(moduleKey) ? [] : [moduleKey],
        renewedModules: owned.has(moduleKey) ? [moduleKey] : [],
        previousStatus,
        validUntil: Timestamp.fromMillis(expiresMs),
        status: "success",
        timestamp: now,
        originalTransactionId,
        productId: payload.productId,
        moduleKey,
      });
    });

    return {ok: true};
  },
);

const RENEW_OR_EXPIRE_TYPES = new Set<string>([
  NotificationTypeV2.SUBSCRIBED,
  NotificationTypeV2.DID_RENEW,
  "DID_RECOVER",
  NotificationTypeV2.EXPIRED,
  NotificationTypeV2.GRACE_PERIOD_EXPIRED,
]);

const REVOKE_TYPES = new Set<string>([
  NotificationTypeV2.REFUND,
  NotificationTypeV2.REVOKE,
]);

/**
 * App Store Server Notifications V2 webhook: updates Apple module expiry on
 * renewals, expirations, refunds and revocations.
 */
export const appStoreNotifications = onRequest(
  {region: REGION, maxInstances: 10},
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).send("Method not allowed");
      return;
    }

    const body =
      req.body && typeof req.body === "object" ?
        (req.body as Record<string, unknown>) :
        {};
    const signedPayload =
      typeof body.signedPayload === "string" ? body.signedPayload.trim() : "";
    if (!signedPayload) {
      res.status(400).send("Invalid signedPayload");
      return;
    }

    let verifier: AppleJwsVerifier;
    try {
      verifier = getVerifier();
    } catch (err) {
      console.error("[appStoreNotifications] verifier setup failed:", err);
      res.status(500).send("Not configured");
      return;
    }

    let notification: ResponseBodyV2DecodedPayload;
    try {
      notification = await verifier.verifyAndDecodeNotification(signedPayload);
    } catch (_) {
      res.status(400).send("Invalid signature");
      return;
    }

    const signedTransactionInfo = notification.data?.signedTransactionInfo;
    if (!signedTransactionInfo) {
      res.status(200).json({ok: true});
      return;
    }

    let txInfo: JWSTransactionDecodedPayload;
    try {
      txInfo = await verifier.verifyAndDecodeTransaction(signedTransactionInfo);
    } catch (_) {
      res.status(400).send("Invalid transaction signature");
      return;
    }

    const notificationType = String(notification.notificationType ?? "");
    let newExpiresMs: number;
    if (RENEW_OR_EXPIRE_TYPES.has(notificationType)) {
      newExpiresMs = typeof txInfo.expiresDate === "number" ? txInfo.expiresDate : 0;
    } else if (REVOKE_TYPES.has(notificationType)) {
      newExpiresMs = 0;
    } else {
      res.status(200).json({ok: true});
      return;
    }

    const originalTransactionId = (txInfo.originalTransactionId || "").trim();
    if (!SAFE_DOC_ID_RE.test(originalTransactionId)) {
      res.status(200).json({ok: true});
      return;
    }

    const notificationUUID =
      typeof notification.notificationUUID === "string" ?
        notification.notificationUUID.trim() :
        "";

    const db = admin.firestore();
    const appleTxRef = db.collection(APPLE_TRANSACTIONS).doc(originalTransactionId);

    await db.runTransaction(async (tx) => {
      const appleTxSnap = await tx.get(appleTxRef);
      if (!appleTxSnap.exists) return;

      const appleTx = appleTxSnap.data() || {};
      if (
        notificationUUID &&
        appleTx.lastNotificationUUID === notificationUUID
      ) {
        return;
      }

      const uid = typeof appleTx.uid === "string" ? appleTx.uid : "";
      const moduleKey =
        typeof appleTx.moduleKey === "string" ? appleTx.moduleKey : "";
      if (!uid || !moduleKey) return;

      const userRef = db.collection("users").doc(uid);
      const userSnap = await tx.get(userRef);
      const user = userSnap.data() || {};

      const existingSubs =
        user.appleSubs && typeof user.appleSubs === "object" ?
          {
            ...(user.appleSubs as Record<
              string,
              {expiresMs: number; originalTransactionId?: string}
            >),
          } :
          {};
      existingSubs[moduleKey] = {
        expiresMs: newExpiresMs,
        originalTransactionId,
      };

      tx.set(
        appleTxRef,
        {
          expiresMs: newExpiresMs,
          ...(notificationUUID ? {lastNotificationUUID: notificationUUID} : {}),
          updatedAt: FieldValue.serverTimestamp(),
        },
        {merge: true},
      );

      tx.set(
        userRef,
        {
          appleSubs: {
            [moduleKey]: {expiresMs: newExpiresMs, originalTransactionId},
          },
        },
        {merge: true},
      );

      applyEntitlements(tx, uid, user, existingSubs);
    });

    res.status(200).json({ok: true});
  },
);

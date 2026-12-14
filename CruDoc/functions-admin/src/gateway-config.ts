import * as admin from "firebase-admin";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {
  getAllowlistedAdminCount,
  logAlert,
  requireSuperAdmin,
  writeAuditLog,
} from "./admin-guard";

/** Vendors listed in `handoff/api_gateway_contract.md` §4. */
export const GATEWAY_VENDORS = [
  "gemini",
  "sarvam",
  "whatsapp",
  "gmail",
  "google",
  "places",
  "abdm",
  "voicebot",
  "youpi",
  "razorpay",
  "digilocker",
  "github",
] as const;

export type GatewayVendor = (typeof GATEWAY_VENDORS)[number];
export type GatewayConfigDocId = "global" | GatewayVendor;

const ALLOWED_VENDORS = new Set<string>(GATEWAY_VENDORS);
const GLOBAL_ALLOWED_FIELDS = new Set(["enforceAppCheck", "maskingEnabled"]);
const VENDOR_ALLOWED_FIELDS = new Set([
  "enabled",
  "disabledOps",
  "rateLimits",
  "timeoutMs",
  "maxBodyBytes",
]);
const RATE_LIMIT_ALLOWED_FIELDS = new Set([
  "perUserPerMin",
  "perClinicPerMin",
  "globalPerMin",
]);

function isPlainObject(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function assertPositiveInt(value: unknown, field: string, max: number): number {
  if (
    typeof value !== "number" ||
    !Number.isInteger(value) ||
    value < 1 ||
    value > max
  ) {
    throw new HttpsError(
      "invalid-argument",
      `${field} must be a whole number between 1 and ${max}.`,
    );
  }
  return value;
}

function assertNonNegativeInt(
  value: unknown,
  field: string,
  max: number,
): number {
  if (
    typeof value !== "number" ||
    !Number.isInteger(value) ||
    value < 0 ||
    value > max
  ) {
    throw new HttpsError(
      "invalid-argument",
      `${field} must be a whole number between 0 and ${max}.`,
    );
  }
  return value;
}

/** Returns true when two-person approval is active (2+ allowlisted admins). */
export function needsSecondApprover(allowlistCount: number): boolean {
  return allowlistCount >= 2;
}

/**
 * Returns true when a `gatewayConfig` update must wait for a second admin:
 * turning `enforceAppCheck` or `maskingEnabled` OFF when 2+ admins exist.
 * Vendor kill-switches (ON or OFF) and enabling protections are immediate.
 */
export function configPatchNeedsSecondApprover(
  docId: GatewayConfigDocId,
  patch: Record<string, unknown>,
  allowlistCount: number,
): boolean {
  if (!needsSecondApprover(allowlistCount)) return false;
  if (docId !== "global") return false;
  return patch.enforceAppCheck === false || patch.maskingEnabled === false;
}

/**
 * Validates `doc` and `patch` against `handoff/api_gateway_contract.md` §4,
 * rejecting unknown document names, unknown fields, and invalid field types.
 */
export function validateGatewayConfigUpdate(
  doc: unknown,
  patch: unknown,
): {docId: GatewayConfigDocId; sanitizedPatch: Record<string, unknown>} {
  if (typeof doc !== "string" || (doc !== "global" && !ALLOWED_VENDORS.has(doc))) {
    throw new HttpsError("invalid-argument", "Invalid gatewayConfig document.");
  }
  const docId = doc as GatewayConfigDocId;

  if (!isPlainObject(patch)) {
    throw new HttpsError("invalid-argument", "patch must be an object.");
  }
  const keys = Object.keys(patch);
  if (keys.length === 0) {
    throw new HttpsError("invalid-argument", "patch must not be empty.");
  }

  const sanitizedPatch: Record<string, unknown> = {};

  if (docId === "global") {
    for (const key of keys) {
      if (!GLOBAL_ALLOWED_FIELDS.has(key)) {
        throw new HttpsError(
          "invalid-argument",
          `Unknown gatewayConfig/global field: ${key}.`,
        );
      }
      const val = patch[key];
      if (typeof val !== "boolean") {
        throw new HttpsError("invalid-argument", `${key} must be a boolean.`);
      }
      sanitizedPatch[key] = val;
    }
    return {docId, sanitizedPatch};
  }

  for (const key of keys) {
    if (!VENDOR_ALLOWED_FIELDS.has(key)) {
      throw new HttpsError(
        "invalid-argument",
        `Unknown gatewayConfig vendor field: ${key}.`,
      );
    }
    const val = patch[key];
    switch (key) {
    case "enabled":
      if (typeof val !== "boolean") {
        throw new HttpsError("invalid-argument", "enabled must be a boolean.");
      }
      sanitizedPatch.enabled = val;
      break;
    case "disabledOps":
      if (!Array.isArray(val) || val.length > 200) {
        throw new HttpsError(
          "invalid-argument",
          "disabledOps must be an array of up to 200 operation names.",
        );
      }
      sanitizedPatch.disabledOps = val.map((item) => {
        if (typeof item !== "string" || !item.trim() || item.trim().length > 128) {
          throw new HttpsError(
            "invalid-argument",
            "disabledOps entries must be non-empty strings (<= 128 chars).",
          );
        }
        return item.trim();
      });
      break;
    case "rateLimits": {
      if (!isPlainObject(val) || Object.keys(val).length === 0) {
        throw new HttpsError(
          "invalid-argument",
          "rateLimits must be a non-empty object.",
        );
      }
      const cleanLimits: Record<string, number> = {};
      for (const [rlKey, rlVal] of Object.entries(val)) {
        if (!RATE_LIMIT_ALLOWED_FIELDS.has(rlKey)) {
          throw new HttpsError(
            "invalid-argument",
            `Unknown rateLimits field: ${rlKey}.`,
          );
        }
        cleanLimits[rlKey] = assertNonNegativeInt(
          rlVal,
          `rateLimits.${rlKey}`,
          1_000_000,
        );
      }
      sanitizedPatch.rateLimits = cleanLimits;
      break;
    }
    case "timeoutMs":
      sanitizedPatch.timeoutMs = assertPositiveInt(val, "timeoutMs", 600_000);
      break;
    case "maxBodyBytes":
      sanitizedPatch.maxBodyBytes = assertPositiveInt(
        val,
        "maxBodyBytes",
        100_000_000,
      );
      break;
    }
  }

  return {docId, sanitizedPatch};
}

/** Merges a validated patch onto `gatewayConfig/{docId}` with audit metadata. */
export async function applyGatewayConfigPatch(
  docId: GatewayConfigDocId,
  sanitizedPatch: Record<string, unknown>,
  updatedByEmail: string,
): Promise<void> {
  await admin
    .firestore()
    .collection("gatewayConfig")
    .doc(docId)
    .set(
      {
        ...sanitizedPatch,
        updatedAt: FieldValue.serverTimestamp(),
        updatedBy: updatedByEmail,
      },
      {merge: true},
    );
}

/**
 * Updates `gatewayConfig/{doc}` after validating the patch against §4 of the
 * gateway contract. Disabling `enforceAppCheck` or `maskingEnabled` with 2+
 * allowlisted admins creates a 30-minute pending request for a second admin.
 */
export const updateGatewayConfig = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email, token} = await requireSuperAdmin(request, {
      freshMfaSeconds: 300,
    });
    const data = (request.data || {}) as Record<string, unknown>;
    const {docId, sanitizedPatch} = validateGatewayConfigUpdate(
      data.doc,
      data.patch,
    );

    const allowlistCount = await getAllowlistedAdminCount();
    const db = admin.firestore();

    if (configPatchNeedsSecondApprover(docId, sanitizedPatch, allowlistCount)) {
      const ref = await db.collection("pendingSecretChanges").add({
        kind: "gatewayConfig",
        name: `gatewayConfig/${docId}`,
        doc: docId,
        patch: sanitizedPatch,
        requestedBy: email,
        requestedByUid: uid,
        requestedAt: FieldValue.serverTimestamp(),
        expiresAt: Timestamp.fromMillis(Date.now() + 30 * 60 * 1000),
        status: "pending",
      });

      await logAlert("gateway_protection_change_requested", {uid, email}, {
        id: ref.id,
        doc: docId,
        patch: sanitizedPatch,
      });
      await writeAuditLog(
        token,
        "requestedGatewayConfigChange",
        {id: ref.id, doc: docId, patch: sanitizedPatch},
        {status: "pending"},
      );

      return {
        updated: false,
        pending: true,
        id: ref.id,
        doc: docId,
        patch: sanitizedPatch,
      };
    }

    await applyGatewayConfigPatch(docId, sanitizedPatch, email);
    await logAlert("gateway_config_updated", {uid, email}, {
      doc: docId,
      patch: sanitizedPatch,
      immediate: true,
    });
    await writeAuditLog(token, "updatedGatewayConfig", {
      doc: docId,
      patch: sanitizedPatch,
    });

    return {
      updated: true,
      pending: false,
      doc: docId,
      patch: sanitizedPatch,
    };
  },
);

import * as admin from "firebase-admin";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {
  getAllowlistedAdminCount,
  logAlert,
  normalizeAdminEmail,
  requireSuperAdmin,
  writeAuditLog,
} from "./admin-guard";
import {
  applyGatewayConfigPatch,
  needsSecondApprover,
  validateGatewayConfigUpdate,
} from "./gateway-config";
import {getProjectId, getSecretManagerClient} from "./secret-manager";

/**
 * Secret Manager allowlist from `handoff/api_gateway_contract.md` §5,
 * excluding `PLACES_API_KEY` (Maps/Places uses `system_config/client_keys.googleMapsApiKey`).
 */
export const GATEWAY_SECRET_NAMES = [
  "GEMINI_API_KEY",
  "SARVAM_API_KEY",
  "SARVAM_WEBHOOK_SECRET",
  "WHATSAPP_ACCESS_TOKEN",
  "WHATSAPP_APP_SECRET",
  "WHATSAPP_WEBHOOK_VERIFY_TOKEN",
  "GMAIL_OAUTH_CLIENT_ID",
  "GMAIL_OAUTH_CLIENT_SECRET",
  "GOOGLE_DESKTOP_CLIENT_ID",
  "GOOGLE_DESKTOP_CLIENT_SECRET",
  "ABDM_CLIENT_ID",
  "ABDM_CLIENT_SECRET",
  "ABDM_CALLBACK_KEY",
  "VOICE_BOT_API_KEY",
  "VOICE_SERVICE_ADMIN_KEY",
  "RAZORPAY_KEY_ID",
  "RAZORPAY_KEY_SECRET",
  "RAZORPAY_WEBHOOK_SECRET",
  "DIGILOCKER_CLIENT_ID",
  "DIGILOCKER_CLIENT_SECRET",
] as const;

export type GatewaySecretName = (typeof GATEWAY_SECRET_NAMES)[number];

const ALLOWED_SECRET_NAMES = new Set<string>(GATEWAY_SECRET_NAMES);

const MAX_SECRET_VALUE_LENGTH = 4096;

/** Pending two-person change validity window (30 minutes). */
export const PENDING_CHANGE_TTL_MS = 30 * 60 * 1000;

/** Legacy `system_config/api_keys_config` field -> Secret Manager name mapping. */
export const LEGACY_KEY_MAP: Readonly<Record<string, GatewaySecretName>> = {
  chatbotGeminiApiKey: "GEMINI_API_KEY",
  sarvamApiKey: "SARVAM_API_KEY",
  whatsappAccessToken: "WHATSAPP_ACCESS_TOKEN",
  whatsappVerifyToken: "WHATSAPP_WEBHOOK_VERIFY_TOKEN",
  voiceBotApiKey: "VOICE_BOT_API_KEY",
};

export interface LegacyKeyEntry {
  docField: string;
  secretName: GatewaySecretName;
  value: string;
}

export interface GatewaySecretStatus {
  name: GatewaySecretName;
  set: boolean;
  version: string | null;
  updatedAt: string | null;
}

/** Validates that `name` is in the §5 gateway secret allowlist. */
export function validateSecretName(name: unknown): GatewaySecretName {
  if (typeof name !== "string" || !ALLOWED_SECRET_NAMES.has(name)) {
    throw new HttpsError("invalid-argument", "Invalid gateway secret name.");
  }
  return name as GatewaySecretName;
}

/** Trims and validates a secret value (non-empty, <= 4096 chars, no newlines). */
export function validateSecretValue(value: unknown): string {
  if (typeof value !== "string") {
    throw new HttpsError("invalid-argument", "Secret value must be a string.");
  }
  const trimmed = value.trim();
  if (!trimmed) {
    throw new HttpsError("invalid-argument", "Secret value must not be empty.");
  }
  if (trimmed.length > MAX_SECRET_VALUE_LENGTH) {
    throw new HttpsError(
      "invalid-argument",
      `Secret value must be at most ${MAX_SECRET_VALUE_LENGTH} characters.`,
    );
  }
  if (/[\r\n]/.test(trimmed)) {
    throw new HttpsError(
      "invalid-argument",
      "Secret value must not contain newlines.",
    );
  }
  return trimmed;
}

/** Extracts non-empty mapped legacy keys from `system_config/api_keys_config`. */
export function extractLegacyKeys(
  data: Record<string, unknown>,
): LegacyKeyEntry[] {
  const entries: LegacyKeyEntry[] = [];
  for (const [docField, secretName] of Object.entries(LEGACY_KEY_MAP)) {
    const raw = data[docField];
    if (typeof raw !== "string") continue;
    if (!raw.trim()) continue;
    entries.push({
      docField,
      secretName,
      value: validateSecretValue(raw),
    });
  }
  return entries;
}

function isEnabledState(state: unknown): boolean {
  return state === "ENABLED" || state === 1;
}

function versionNumberOf(resourceName?: string | null): string {
  return resourceName?.split("/").pop() || "";
}

function formatProtoTimestamp(
  ts?: {
    seconds?: number | string | {toNumber?: () => number} | null;
    nanos?: number | null;
  } | null,
): string | null {
  if (!ts || ts.seconds === undefined || ts.seconds === null) return null;
  const sec =
    typeof ts.seconds === "object" && typeof ts.seconds.toNumber === "function" ?
      ts.seconds.toNumber() :
      Number(ts.seconds);
  if (!Number.isFinite(sec)) return null;
  const ms = sec * 1000 + Math.floor((ts.nanos ?? 0) / 1_000_000);
  return new Date(ms).toISOString();
}

async function ensureSecretExists(name: GatewaySecretName): Promise<string> {
  const client = getSecretManagerClient();
  const parent = `projects/${getProjectId()}`;
  const secretName = `${parent}/secrets/${name}`;

  try {
    await client.createSecret({
      parent,
      secretId: name,
      secret: {
        replication: {automatic: {}},
        labels: {app: "crudoc", kind: "gateway-secret"},
      },
    });
  } catch (err) {
    // 6 = ALREADY_EXISTS
    const code = (err as {code?: number})?.code;
    if (code !== 6) throw err;
  }

  return secretName;
}

async function disableOtherEnabledVersions(
  secretName: string,
  keepVersionName: string,
): Promise<void> {
  const client = getSecretManagerClient();
  const [versions] = await client.listSecretVersions({
    parent: secretName,
    filter: "state:ENABLED",
  });

  // Compare version numbers, not full names: the API lists versions under the
  // project number while callers build names with the project ID.
  const keepVersion = versionNumberOf(keepVersionName);
  const olderEnabled = versions.filter(
    (v) =>
      v.name &&
      versionNumberOf(v.name) !== keepVersion &&
      isEnabledState(v.state),
  );
  await Promise.all(
    olderEnabled.map(async (v) => {
      try {
        await client.disableSecretVersion({name: v.name!});
      } catch (err) {
        // 9 = FAILED_PRECONDITION (already disabled/destroyed concurrently)
        const code = (err as {code?: number})?.code;
        if (code !== 9) throw err;
      }
    }),
  );
}

/**
 * Adds a new Secret Manager version in `DISABLED` state for two-person
 * approval, leaving older enabled versions untouched until approved.
 */
async function addDisabledSecretVersion(
  name: GatewaySecretName,
  trimmedValue: string,
): Promise<string> {
  const client = getSecretManagerClient();
  const secretName = await ensureSecretExists(name);
  const [added] = await client.addSecretVersion({
    parent: secretName,
    payload: {data: Buffer.from(trimmedValue, "utf8")},
  });

  const newVersionName = added.name || "";
  if (newVersionName) {
    await client.disableSecretVersion({name: newVersionName});
  }
  return versionNumberOf(newVersionName) || "1";
}

/**
 * Creates the Secret Manager secret if missing, adds a new version, and
 * disables all older ENABLED versions. Returns the new version number string.
 */
async function storeSecretVersion(
  name: GatewaySecretName,
  trimmedValue: string,
): Promise<string> {
  const client = getSecretManagerClient();
  const secretName = await ensureSecretExists(name);

  const [added] = await client.addSecretVersion({
    parent: secretName,
    payload: {data: Buffer.from(trimmedValue, "utf8")},
  });

  const newVersionName = added.name || "";
  const newVersion = versionNumberOf(newVersionName) || "1";
  await disableOtherEnabledVersions(secretName, newVersionName);
  return newVersion;
}

/**
 * Updates `gatewayConfig/global` with `secretsUpdatedAt` and dotted
 * `secretVersions.{name}` field paths so other secret names are preserved.
 */
async function recordSecretVersions(
  versionsByName: Record<string, string>,
): Promise<void> {
  const globalRef = admin.firestore().collection("gatewayConfig").doc("global");
  const updatePayload: Record<string, unknown> = {
    secretsUpdatedAt: FieldValue.serverTimestamp(),
  };
  for (const [name, version] of Object.entries(versionsByName)) {
    updatePayload[`secretVersions.${name}`] = version;
  }

  try {
    await globalRef.update(updatePayload);
  } catch (err) {
    // 5 = NOT_FOUND if gatewayConfig/global has not been created yet.
    const code = (err as {code?: number})?.code;
    if (code !== 5) throw err;
    await globalRef.set(
      {
        secretsUpdatedAt: FieldValue.serverTimestamp(),
        secretVersions: versionsByName,
      },
      {merge: true},
    );
  }
}

function pendingDocId(rawId: unknown): string {
  const id = typeof rawId === "string" ? rawId.trim() : "";
  if (!id) {
    throw new HttpsError("invalid-argument", "id is required.");
  }
  return id;
}

/**
 * Stores a gateway secret in Google Secret Manager.
 * With 2+ allowlisted admins, adds the version disabled and creates a 30-minute
 * `pendingSecretChanges` document for a second admin to approve. With 1 admin,
 * applies immediately and raises an alert. Never stores values in Firestore.
 */
export const setGatewaySecret = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email, token} = await requireSuperAdmin(request, {
      freshMfaSeconds: 300,
    });
    const data = (request.data || {}) as Record<string, unknown>;
    const name = validateSecretName(data.name);
    const value = validateSecretValue(data.value);

    const allowlistCount = await getAllowlistedAdminCount();
    if (needsSecondApprover(allowlistCount)) {
      const version = await addDisabledSecretVersion(name, value);
      const ref = await admin
        .firestore()
        .collection("pendingSecretChanges")
        .add({
          kind: "secret",
          name,
          version,
          requestedBy: email,
          requestedByUid: uid,
          requestedAt: FieldValue.serverTimestamp(),
          expiresAt: Timestamp.fromMillis(Date.now() + PENDING_CHANGE_TTL_MS),
          status: "pending",
        });
      await writeAuditLog(
        token,
        "requestedGatewaySecret",
        {id: ref.id, name, version},
        {status: "pending"},
      );
      await logAlert("secret_change_requested", {uid, email}, {
        id: ref.id,
        name,
        version,
      });
      return {id: ref.id, name, version, pending: true};
    }

    const version = await storeSecretVersion(name, value);
    await recordSecretVersions({[name]: version});
    await writeAuditLog(token, "setGatewaySecret", {name, version});
    await logAlert("secret_updated", {uid, email}, {
      name,
      version,
      immediate: true,
    });

    return {name, version, pending: false};
  },
);

/**
 * Approves a pending two-person change (`pendingSecretChanges/{id}`).
 * Must be called by a different Super Admin with fresh MFA before expiry.
 */
export const approveSecretChange = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email, token} = await requireSuperAdmin(request, {
      freshMfaSeconds: 300,
    });
    const data = (request.data || {}) as Record<string, unknown>;
    const id = pendingDocId(data.id);

    const ref = admin.firestore().collection("pendingSecretChanges").doc(id);
    const snap = await ref.get();
    if (!snap.exists) {
      throw new HttpsError("not-found", "Pending change not found.");
    }

    const docData = (snap.data() || {}) as Record<string, unknown>;
    if (docData.status && docData.status !== "pending") {
      throw new HttpsError(
        "failed-precondition",
        `Pending change is already ${String(docData.status)}.`,
      );
    }

    const expiresAt = docData.expiresAt as Timestamp | undefined;
    if (!expiresAt || typeof expiresAt.toMillis !== "function") {
      throw new HttpsError("failed-precondition", "Pending change has no expiry.");
    }
    if (expiresAt.toMillis() <= Date.now()) {
      await ref.update({status: "expired"});
      throw new HttpsError("failed-precondition", "Pending change has expired.");
    }

    const requestedBy = normalizeAdminEmail(docData.requestedBy);
    const requestedByUid =
      typeof docData.requestedByUid === "string" ? docData.requestedByUid : "";
    if (requestedBy === email || (requestedByUid && requestedByUid === uid)) {
      throw new HttpsError(
        "permission-denied",
        "A different Super Admin must approve this change.",
      );
    }

    if (docData.kind === "gatewayConfig") {
      const {docId, sanitizedPatch} = validateGatewayConfigUpdate(
        docData.doc,
        docData.patch,
      );
      await applyGatewayConfigPatch(docId, sanitizedPatch, email);
      await ref.update({
        status: "approved",
        approvedBy: email,
        approvedByUid: uid,
        approvedAt: FieldValue.serverTimestamp(),
      });
      await writeAuditLog(token, "approvedGatewayConfigChange", {
        id,
        doc: docId,
        patch: sanitizedPatch,
        requestedBy,
      });
      await logAlert("gateway_config_updated", {uid, email}, {
        id,
        doc: docId,
        patch: sanitizedPatch,
        requestedBy,
      });
      return {approved: true, id, kind: "gatewayConfig", doc: docId};
    }

    const name = validateSecretName(docData.name);
    const version =
      typeof docData.version === "string" ? docData.version.trim() : "";
    if (!version) {
      throw new HttpsError("failed-precondition", "Pending secret version missing.");
    }

    const client = getSecretManagerClient();
    const secretName = `projects/${getProjectId()}/secrets/${name}`;
    const versionName = `${secretName}/versions/${version}`;
    await client.enableSecretVersion({name: versionName});
    await disableOtherEnabledVersions(secretName, versionName);
    await recordSecretVersions({[name]: version});

    await ref.update({
      status: "approved",
      approvedBy: email,
      approvedByUid: uid,
      approvedAt: FieldValue.serverTimestamp(),
    });
    await writeAuditLog(token, "approvedGatewaySecret", {
      id,
      name,
      version,
      requestedBy,
    });
    await logAlert("secret_updated", {uid, email}, {
      id,
      name,
      version,
      requestedBy,
    });

    return {approved: true, id, name, version};
  },
);

/**
 * Rejects a pending two-person change and destroys any pending Secret Manager
 * version.
 */
export const rejectSecretChange = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email, token} = await requireSuperAdmin(request);
    const data = (request.data || {}) as Record<string, unknown>;
    const id = pendingDocId(data.id);

    const ref = admin.firestore().collection("pendingSecretChanges").doc(id);
    const snap = await ref.get();
    if (!snap.exists) {
      throw new HttpsError("not-found", "Pending change not found.");
    }

    const docData = (snap.data() || {}) as Record<string, unknown>;
    if (docData.status && docData.status !== "pending") {
      throw new HttpsError(
        "failed-precondition",
        `Pending change is already ${String(docData.status)}.`,
      );
    }

    if (docData.kind !== "gatewayConfig") {
      const name = validateSecretName(docData.name);
      const version =
        typeof docData.version === "string" ? docData.version.trim() : "";
      if (version) {
        const versionName = `projects/${getProjectId()}/secrets/${name}/versions/${version}`;
        try {
          await getSecretManagerClient().destroySecretVersion({name: versionName});
        } catch (err) {
          // 5 = NOT_FOUND, 9 = FAILED_PRECONDITION (already destroyed)
          const code = (err as {code?: number})?.code;
          if (code !== 5 && code !== 9) throw err;
        }
      }
    }

    await ref.update({
      status: "rejected",
      rejectedBy: email,
      rejectedByUid: uid,
      rejectedAt: FieldValue.serverTimestamp(),
    });
    await writeAuditLog(token, "rejectedSecretChange", {
      id,
      name: docData.name ?? null,
      version: docData.version ?? null,
    });
    await logAlert("secret_change_rejected", {uid, email}, {
      id,
      name: docData.name ?? null,
      version: docData.version ?? null,
    });

    return {rejected: true, id};
  },
);

/**
 * Lists metadata (set status, latest enabled version, createTime) for every
 * allowed gateway secret without ever accessing secret payloads.
 */
export const listGatewaySecrets = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    await requireSuperAdmin(request);
    const client = getSecretManagerClient();
    const parent = `projects/${getProjectId()}`;

    return Promise.all(
      GATEWAY_SECRET_NAMES.map(async (name): Promise<GatewaySecretStatus> => {
        const secretName = `${parent}/secrets/${name}`;
        try {
          const [versions] = await client.listSecretVersions({
            parent: secretName,
            filter: "state:ENABLED",
          });
          const enabled = versions
            .filter((v) => isEnabledState(v.state))
            .sort(
              (a, b) =>
                Number(versionNumberOf(b.name)) - Number(versionNumberOf(a.name)),
            );
          const latest = enabled[0];
          if (!latest) {
            return {name, set: false, version: null, updatedAt: null};
          }
          return {
            name,
            set: true,
            version: versionNumberOf(latest.name) || null,
            updatedAt: formatProtoTimestamp(latest.createTime),
          };
        } catch (err) {
          // 5 = NOT_FOUND when the secret has not been created yet.
          const code = (err as {code?: number})?.code;
          if (code === 5) {
            return {name, set: false, version: null, updatedAt: null};
          }
          throw err;
        }
      }),
    );
  },
);

/**
 * Migrates legacy vendor keys from Firestore `system_config/api_keys_config`
 * into Secret Manager, deletes only the migrated fields (keeping
 * `googleMapsApiKey` and any unmapped fields), and returns `{moved: [names]}`.
 */
export const migrateLegacyKeys = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email, token} = await requireSuperAdmin(request, {
      freshMfaSeconds: 300,
    });
    const legacyRef = admin
      .firestore()
      .collection("system_config")
      .doc("api_keys_config");
    const snap = await legacyRef.get();
    if (!snap.exists) {
      return {moved: [] as GatewaySecretName[]};
    }

    const entries = extractLegacyKeys(
      (snap.data() || {}) as Record<string, unknown>,
    );
    if (entries.length === 0) {
      return {moved: [] as GatewaySecretName[]};
    }

    const versionsByName: Record<string, string> = {};
    const deletes: Record<string, FieldValue> = {};
    const moved: GatewaySecretName[] = [];

    for (const entry of entries) {
      const version = await storeSecretVersion(entry.secretName, entry.value);
      versionsByName[entry.secretName] = version;
      deletes[entry.docField] = FieldValue.delete();
      moved.push(entry.secretName);
    }

    await recordSecretVersions(versionsByName);
    await legacyRef.update(deletes);
    await writeAuditLog(token, "migratedLegacyKeys", {moved});
    await logAlert("legacy_keys_migrated", {uid, email}, {moved});

    return {moved};
  },
);

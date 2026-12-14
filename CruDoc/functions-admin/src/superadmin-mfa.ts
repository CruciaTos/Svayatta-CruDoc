import * as crypto from "node:crypto";
import * as admin from "firebase-admin";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {HttpsError, onCall} from "firebase-functions/v2/https";
import {logAlert, requireAllowlistedAdminCaller} from "./admin-guard";
import {getProjectId, getSecretManagerClient} from "./secret-manager";

export const MFA_KEY_SECRET_ID = "SUPERADMIN_MFA_KEY";
export const MFA_SESSION_TTL_SECONDS = 8 * 60 * 60;
export const MFA_MAX_FAILURES = 5;
export const MFA_LOCKOUT_SECONDS = 15 * 60;
export const TOTP_STEP_SECONDS = 30;
export const TOTP_DIGITS = 6;
export const TOTP_WINDOW = 1;
const TOTP_ISSUER = "CruDoc Super Admin";

const BASE32_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
const BASE32_LOOKUP: Record<string, number> = Object.fromEntries(
  BASE32_ALPHABET.split("").map((ch, idx) => [ch, idx]),
);

let cachedMfaKey: Buffer | null = null;

/** Encodes raw bytes as unpadded uppercase RFC 4648 Base32. */
export function base32Encode(buf: Buffer): string {
  let bits = 0;
  let value = 0;
  let out = "";
  for (const byte of buf) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += BASE32_ALPHABET[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) {
    out += BASE32_ALPHABET[(value << (5 - bits)) & 31];
  }
  return out;
}

/** Decodes an RFC 4648 Base32 string (ignoring spaces, hyphens, and `=` padding). */
export function base32Decode(input: string): Buffer {
  const clean = input.toUpperCase().replace(/[\s=-]+/g, "");
  if (!clean) {
    throw new Error("Base32 input is empty.");
  }
  let bits = 0;
  let value = 0;
  const bytes: number[] = [];
  for (const ch of clean) {
    const idx = BASE32_LOOKUP[ch];
    if (idx === undefined) {
      throw new Error(`Invalid Base32 character: ${ch}`);
    }
    value = (value << 5) | idx;
    bits += 5;
    if (bits >= 8) {
      bytes.push((value >>> (bits - 8)) & 0xff);
      bits -= 8;
    }
  }
  return Buffer.from(bytes);
}

/** Computes an RFC 4226 HOTP code using `node:crypto` HMAC. */
export function generateHotp(
  secret: Buffer,
  counter: number | bigint,
  digits = TOTP_DIGITS,
  algorithm: "sha1" | "sha256" | "sha512" = "sha1",
): string {
  const counterBuf = Buffer.alloc(8);
  counterBuf.writeBigUInt64BE(BigInt(counter));
  const hmac = crypto.createHmac(algorithm, secret).update(counterBuf).digest();
  const offset = hmac[hmac.length - 1] & 0x0f;
  const binCode =
    ((hmac[offset] & 0x7f) << 24) |
    ((hmac[offset + 1] & 0xff) << 16) |
    ((hmac[offset + 2] & 0xff) << 8) |
    (hmac[offset + 3] & 0xff);
  const mod = 10 ** digits;
  return String(binCode % mod).padStart(digits, "0");
}

/** Computes an RFC 6238 TOTP code for `timeSeconds`. */
export function generateTotp(
  secret: Buffer,
  timeSeconds: number,
  options: {
    stepSeconds?: number;
    digits?: number;
    algorithm?: "sha1" | "sha256" | "sha512";
  } = {},
): string {
  const stepSeconds = options.stepSeconds ?? TOTP_STEP_SECONDS;
  const digits = options.digits ?? TOTP_DIGITS;
  const algorithm = options.algorithm ?? "sha1";
  const counter = Math.floor(timeSeconds / stepSeconds);
  return generateHotp(secret, counter, digits, algorithm);
}

export interface TotpVerifyResult {
  valid: boolean;
  counter: number | null;
  reason?: "invalid_format" | "mismatch" | "replay";
}

/**
 * Verifies a TOTP code within `±window` steps using constant-time comparison
 * and rejects any matching counter `<= lastCounter` to prevent replays.
 */
export function verifyTotpCode(
  secret: Buffer,
  rawCode: unknown,
  options: {
    timeSeconds?: number;
    lastCounter?: number | null;
    window?: number;
    stepSeconds?: number;
    digits?: number;
    algorithm?: "sha1" | "sha256" | "sha512";
  } = {},
): TotpVerifyResult {
  const digits = options.digits ?? TOTP_DIGITS;
  const stepSeconds = options.stepSeconds ?? TOTP_STEP_SECONDS;
  const window = options.window ?? TOTP_WINDOW;
  const algorithm = options.algorithm ?? "sha1";
  const timeSeconds = options.timeSeconds ?? Math.floor(Date.now() / 1000);

  if (typeof rawCode !== "string") {
    return {valid: false, counter: null, reason: "invalid_format"};
  }
  const code = rawCode.trim();
  if (!new RegExp(`^\\d{${digits}}$`).test(code)) {
    return {valid: false, counter: null, reason: "invalid_format"};
  }

  const baseCounter = Math.floor(timeSeconds / stepSeconds);
  const codeBuf = Buffer.from(code, "utf8");
  let matchedCounter: number | null = null;

  for (let delta = -window; delta <= window; delta++) {
    const candidateCounter = baseCounter + delta;
    if (candidateCounter < 0) continue;
    const expected = generateHotp(secret, candidateCounter, digits, algorithm);
    if (crypto.timingSafeEqual(Buffer.from(expected, "utf8"), codeBuf)) {
      matchedCounter = candidateCounter;
      break;
    }
  }

  if (matchedCounter === null) {
    return {valid: false, counter: null, reason: "mismatch"};
  }

  if (
    typeof options.lastCounter === "number" &&
    Number.isFinite(options.lastCounter) &&
    matchedCounter <= options.lastCounter
  ) {
    return {valid: false, counter: matchedCounter, reason: "replay"};
  }

  return {valid: true, counter: matchedCounter};
}

export interface MfaAttemptInput {
  secret: Buffer;
  code: unknown;
  timeSeconds: number;
  lastCounter: number | null;
  failures: number;
  lockedUntilMs: number | null;
}

export type MfaAttemptOutcome =
  | {
      ok: true;
      nextLastCounter: number;
      nextFailures: 0;
      nextLockedUntilMs: null;
    }
  | {
      ok: false;
      reason: "locked" | "invalid_format" | "mismatch" | "replay";
      nextFailures: number;
      nextLockedUntilMs: number | null;
      lockedOut: boolean;
    };

/**
 * Pure state-transition evaluator for TOTP verification, replay defense, and
 * 5-failure / 15-minute lockout counting.
 */
export function evaluateMfaAttempt(input: MfaAttemptInput): MfaAttemptOutcome {
  const nowMs = input.timeSeconds * 1000;
  if (input.lockedUntilMs !== null && input.lockedUntilMs > nowMs) {
    return {
      ok: false,
      reason: "locked",
      nextFailures: input.failures,
      nextLockedUntilMs: input.lockedUntilMs,
      lockedOut: true,
    };
  }

  const verification = verifyTotpCode(input.secret, input.code, {
    timeSeconds: input.timeSeconds,
    lastCounter: input.lastCounter,
  });

  if (verification.valid && verification.counter !== null) {
    return {
      ok: true,
      nextLastCounter: verification.counter,
      nextFailures: 0,
      nextLockedUntilMs: null,
    };
  }

  if (verification.reason === "invalid_format") {
    const activeFailures =
      input.lockedUntilMs !== null && input.lockedUntilMs <= nowMs
        ? 0
        : input.failures;
    return {
      ok: false,
      reason: "invalid_format",
      nextFailures: activeFailures,
      nextLockedUntilMs: null,
      lockedOut: false,
    };
  }

  // Reset expired lockout counter before counting the new failure.
  const prevFailures =
    input.lockedUntilMs !== null && input.lockedUntilMs <= nowMs
      ? 0
      : input.failures;
  const nextFailures = prevFailures + 1;
  const lockedOut = nextFailures >= MFA_MAX_FAILURES;
  const nextLockedUntilMs = lockedOut
    ? nowMs + MFA_LOCKOUT_SECONDS * 1000
    : null;

  return {
    ok: false,
    reason: verification.reason ?? "mismatch",
    nextFailures,
    nextLockedUntilMs,
    lockedOut,
  };
}

/** Encrypts a UTF-8 plaintext with AES-256-GCM using a 32-byte key. */
export function encryptSecret(
  plaintext: string,
  key: Buffer,
  aad?: string,
): string {
  if (key.length !== 32) {
    throw new Error("AES-256-GCM key must be 32 bytes.");
  }
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, iv);
  if (aad) {
    cipher.setAAD(Buffer.from(aad, "utf8"));
  }
  const ciphertext = Buffer.concat([
    cipher.update(plaintext, "utf8"),
    cipher.final(),
  ]);
  const tag = cipher.getAuthTag();
  return `v1:${iv.toString("base64")}:${tag.toString("base64")}:${ciphertext.toString("base64")}`;
}

/** Decrypts an `encryptSecret` payload with AES-256-GCM using a 32-byte key. */
export function decryptSecret(
  encoded: string,
  key: Buffer,
  aad?: string,
): string {
  if (key.length !== 32) {
    throw new Error("AES-256-GCM key must be 32 bytes.");
  }
  const parts = encoded.split(":");
  if (parts.length !== 4 || parts[0] !== "v1") {
    throw new Error("Invalid encrypted MFA secret format.");
  }
  const iv = Buffer.from(parts[1], "base64");
  const tag = Buffer.from(parts[2], "base64");
  const ciphertext = Buffer.from(parts[3], "base64");
  if (iv.length !== 12 || tag.length !== 16) {
    throw new Error("Invalid encrypted MFA secret parameters.");
  }
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, iv);
  if (aad) {
    decipher.setAAD(Buffer.from(aad, "utf8"));
  }
  decipher.setAuthTag(tag);
  return Buffer.concat([
    decipher.update(ciphertext),
    decipher.final(),
  ]).toString("utf8");
}

function normalizeMfaKeyBytes(data: Uint8Array | string): Buffer {
  const buf =
    typeof data === "string" ? Buffer.from(data, "utf8") : Buffer.from(data);
  if (buf.length === 32) return buf;
  const text = buf.toString("utf8").trim();
  if (/^[0-9a-fA-F]{64}$/.test(text)) {
    return Buffer.from(text, "hex");
  }
  const b64 = Buffer.from(text, "base64");
  if (b64.length === 32) return b64;
  throw new Error(`${MFA_KEY_SECRET_ID} must resolve to 32 bytes.`);
}

async function getOrCreateMfaKey(): Promise<Buffer> {
  if (cachedMfaKey) return cachedMfaKey;

  const client = getSecretManagerClient();
  const parent = `projects/${getProjectId()}`;
  const secretName = `${parent}/secrets/${MFA_KEY_SECRET_ID}`;
  const latestVersion = `${secretName}/versions/latest`;

  try {
    const [accessed] = await client.accessSecretVersion({name: latestVersion});
    if (accessed.payload?.data) {
      cachedMfaKey = normalizeMfaKeyBytes(accessed.payload.data);
      return cachedMfaKey;
    }
  } catch (err) {
    const code = (err as {code?: number})?.code;
    if (code !== 5) throw err;
  }

  try {
    await client.createSecret({
      parent,
      secretId: MFA_KEY_SECRET_ID,
      secret: {
        replication: {automatic: {}},
        labels: {app: "crudoc", kind: "superadmin-mfa-key"},
      },
    });
  } catch (err) {
    const code = (err as {code?: number})?.code;
    if (code !== 6) throw err;
  }

  // Re-check in case another invocation concurrently created the first version.
  try {
    const [accessed] = await client.accessSecretVersion({name: latestVersion});
    if (accessed.payload?.data) {
      cachedMfaKey = normalizeMfaKeyBytes(accessed.payload.data);
      return cachedMfaKey;
    }
  } catch (err) {
    const code = (err as {code?: number})?.code;
    if (code !== 5) throw err;
  }

  const rawKey = crypto.randomBytes(32);
  await client.addSecretVersion({
    parent: secretName,
    payload: {data: rawKey},
  });
  cachedMfaKey = rawKey;
  return rawKey;
}

function buildOtpAuthUri(email: string, secretBase32: string): string {
  const label = `${encodeURIComponent(TOTP_ISSUER)}:${encodeURIComponent(email)}`;
  const issuer = encodeURIComponent(TOTP_ISSUER);
  return `otpauth://totp/${label}?secret=${secretBase32}&issuer=${issuer}&algorithm=SHA1&digits=${TOTP_DIGITS}&period=${TOTP_STEP_SECONDS}`;
}

async function grantMfaSessionClaims(uid: string, nowSeconds: number) {
  const mfaAt = nowSeconds;
  const mfaExp = nowSeconds + MFA_SESSION_TTL_SECONDS;
  await admin.auth().setCustomUserClaims(uid, {
    role: "superAdmin",
    isTwoFAVerified: true,
    mfaAt,
    mfaExp,
  });
  return {mfaAt, mfaExp};
}

/**
 * Starts TOTP enrollment for an allowlisted Super Admin who is not yet
 * enrolled. Stores the AES-256-GCM encrypted pending secret and returns the
 * `otpauth://` URI once.
 */
export const startMfaEnrollment = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email} = await requireAllowlistedAdminCaller(request);
    const ref = admin.firestore().collection("superAdminMfa").doc(uid);
    const snap = await ref.get();
    if (snap.exists && snap.get("enrolledAt") != null) {
      throw new HttpsError(
        "failed-precondition",
        "MFA is already enrolled. Contact the project owner to reset MFA.",
      );
    }

    const mfaKey = await getOrCreateMfaKey();
    const secretBase32 = base32Encode(crypto.randomBytes(20));
    const secretEnc = encryptSecret(secretBase32, mfaKey, uid);

    await ref.set({
      secretEnc,
      enrolledAt: null,
      lastCounter: null,
      failures: 0,
      lockedUntil: null,
      updatedAt: FieldValue.serverTimestamp(),
    });

    return {otpauthUri: buildOtpAuthUri(email, secretBase32)};
  },
);

async function runMfaVerification(
  uid: string,
  email: string,
  rawCode: unknown,
  requireEnrolled: boolean,
): Promise<{mfaAt: number; mfaExp: number}> {
  const mfaKey = await getOrCreateMfaKey();
  const db = admin.firestore();
  const ref = db.collection("superAdminMfa").doc(uid);
  const nowSeconds = Math.floor(Date.now() / 1000);

  let lockedOutAlertTarget: Record<string, unknown> | null = null;
  let failureError: HttpsError | null = null;

  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists || typeof snap.get("secretEnc") !== "string") {
      throw new HttpsError(
        "failed-precondition",
        requireEnrolled ? "MFA is not enrolled." : "Start MFA enrollment first.",
      );
    }

    const isEnrolled = snap.get("enrolledAt") != null;
    if (requireEnrolled && !isEnrolled) {
      throw new HttpsError("failed-precondition", "MFA is not enrolled.");
    }
    if (!requireEnrolled && isEnrolled) {
      throw new HttpsError("failed-precondition", "MFA is already enrolled.");
    }

    const secretBase32 = decryptSecret(snap.get("secretEnc"), mfaKey, uid);
    const secretBuf = base32Decode(secretBase32);
    const lockedTs = snap.get("lockedUntil") as Timestamp | null | undefined;
    const lockedUntilMs =
      lockedTs && typeof lockedTs.toMillis === "function"
        ? lockedTs.toMillis()
        : null;

    const outcome = evaluateMfaAttempt({
      secret: secretBuf,
      code: rawCode,
      timeSeconds: nowSeconds,
      lastCounter:
        typeof snap.get("lastCounter") === "number"
          ? snap.get("lastCounter")
          : null,
      failures:
        typeof snap.get("failures") === "number" ? snap.get("failures") : 0,
      lockedUntilMs,
    });

    if (outcome.ok) {
      tx.update(ref, {
        ...(requireEnrolled ? {} : {enrolledAt: FieldValue.serverTimestamp()}),
        lastCounter: outcome.nextLastCounter,
        failures: 0,
        lockedUntil: null,
        lastVerifiedAt: FieldValue.serverTimestamp(),
      });
      return;
    }

    if (outcome.reason === "locked") {
      failureError = new HttpsError(
        "resource-exhausted",
        "Too many failed MFA attempts. Try again later.",
      );
      return;
    }

    if (outcome.reason === "invalid_format") {
      failureError = new HttpsError(
        "invalid-argument",
        "Verification code must be 6 digits.",
      );
      return;
    }

    tx.update(ref, {
      failures: outcome.nextFailures,
      lockedUntil:
        outcome.nextLockedUntilMs !== null
          ? Timestamp.fromMillis(outcome.nextLockedUntilMs)
          : null,
    });

    if (outcome.lockedOut && outcome.nextLockedUntilMs !== null) {
      lockedOutAlertTarget = {
        uid,
        failures: outcome.nextFailures,
        lockedUntil: new Date(outcome.nextLockedUntilMs).toISOString(),
      };
      failureError = new HttpsError(
        "resource-exhausted",
        "Too many failed MFA attempts. Locked for 15 minutes.",
      );
      return;
    }

    failureError =
      outcome.reason === "replay"
        ? new HttpsError(
            "failed-precondition",
            "This verification code has already been used. Wait for the next code.",
          )
        : new HttpsError("permission-denied", "Invalid verification code.");
  });

  if (lockedOutAlertTarget) {
    await logAlert("mfa_lockout", {uid, email}, lockedOutAlertTarget);
  }
  if (failureError) {
    throw failureError;
  }

  return grantMfaSessionClaims(uid, nowSeconds);
}

/**
 * Confirms pending TOTP enrollment with a valid 6-digit code, marks the admin
 * enrolled, and issues the initial 8-hour MFA session claims.
 */
export const confirmMfaEnrollment = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email} = await requireAllowlistedAdminCaller(request);
    const data = (request.data || {}) as Record<string, unknown>;
    const {mfaAt, mfaExp} = await runMfaVerification(uid, email, data.code, false);
    await logAlert("mfa_enrolled", {uid, email}, {uid});
    return {enrolled: true, mfaAt, mfaExp};
  },
);

/**
 * Verifies a TOTP code for an enrolled Super Admin, prevents counter replays,
 * enforces a 5-failure / 15-minute lockout, and sets 8-hour MFA session claims.
 */
export const verifyMfa = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email} = await requireAllowlistedAdminCaller(request);
    const data = (request.data || {}) as Record<string, unknown>;
    const {mfaAt, mfaExp} = await runMfaVerification(uid, email, data.code, true);
    return {verified: true, mfaAt, mfaExp};
  },
);

/**
 * Ends the caller's Super Admin MFA session by setting `isTwoFAVerified`
 * to false and revoking refresh tokens.
 */
export const endSuperAdminSession = onCall(
  {enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"},
  async (request) => {
    const {uid, email} = await requireAllowlistedAdminCaller(request);
    await admin.auth().setCustomUserClaims(uid, {
      role: "superAdmin",
      isTwoFAVerified: false,
    });
    await admin.auth().revokeRefreshTokens(uid);
    await logAlert("session_ended", {uid, email}, {uid});
    return {ended: true};
  },
);

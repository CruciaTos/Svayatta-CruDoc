import * as crypto from "crypto";
import {getPepper} from "../crypto/patientCipher";

/**
 * A patient's care page: its secret link, and the sealed copy of what was
 * sent to it.
 *
 * The link's secret is worked out from the pepper, the patient and a random
 * salt, so the same patient keeps the same link and the secret itself is never
 * stored; only its hash is, to look the page up by. Changing the salt kills
 * the old link.
 *
 * The page's contents are AES-256-GCM sealed, like the clinic's Gmail token
 * (reminders/vault.ts), with a key of their own and bound to the patient, so a
 * copy moved onto another patient's document does not open.
 */

const IV_BYTES = 12;
const TAG_BYTES = 16;

/** What a link's secret looks like: 128 bits, base64url. */
export const SECRET = /^[A-Za-z0-9_-]{22}$/;

export function newSalt(): string {
  return crypto.randomBytes(16).toString("hex");
}

export function linkSecret(clinicId: string, patientId: string, salt: string): string {
  return crypto
    .createHmac("sha256", `care-link::${getPepper()}`)
    .update(JSON.stringify([clinicId, patientId, salt]), "utf8")
    .digest()
    .subarray(0, 16)
    .toString("base64url");
}

export function secretHash(secret: string): string {
  return crypto.createHash("sha256").update(secret, "utf8").digest("hex");
}

function keyFor(clinicId: string): Buffer {
  return crypto.createHash("sha256")
    .update(`care-page::${clinicId}::${getPepper()}`, "utf8").digest();
}

export function seal(clinicId: string, patientId: string, value: unknown): string {
  const iv = crypto.randomBytes(IV_BYTES);
  const cipher = crypto.createCipheriv("aes-256-gcm", keyFor(clinicId), iv);
  cipher.setAAD(Buffer.from(patientId, "utf8"));
  return Buffer.concat([
    iv, cipher.update(JSON.stringify(value), "utf8"), cipher.final(), cipher.getAuthTag(),
  ]).toString("base64");
}

/** Null when it is damaged, or was sealed for someone else. */
export function unseal<T>(clinicId: string, patientId: string, sealed: unknown): T | null {
  if (typeof sealed !== "string") return null;
  const raw = Buffer.from(sealed, "base64");
  if (raw.length <= IV_BYTES + TAG_BYTES) return null;
  try {
    const d = crypto.createDecipheriv(
      "aes-256-gcm", keyFor(clinicId), raw.subarray(0, IV_BYTES), {authTagLength: TAG_BYTES});
    d.setAAD(Buffer.from(patientId, "utf8"));
    d.setAuthTag(raw.subarray(raw.length - TAG_BYTES));
    return JSON.parse(Buffer.concat([
      d.update(raw.subarray(IV_BYTES, raw.length - TAG_BYTES)), d.final(),
    ]).toString("utf8")) as T;
  } catch (_) {
    return null;
  }
}

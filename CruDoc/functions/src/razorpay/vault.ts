import * as crypto from "crypto";
import {getPepper} from "../crypto/patientCipher";

/**
 * Seals a clinic's Razorpay key secret and webhook secret before they are
 * stored. Same scheme as reminders/vault.ts (AES-256-GCM, server pepper,
 * clinic id as additional authenticated data) under a key of its own:
 * SHA-256 of "razorpay-secret::<clinicId>::<pepper>".
 *
 * Wire format: "rz:v1:<iv b64>.<ciphertext+tag b64>".
 */

const PREFIX = "rz:v1:";
const IV_BYTES = 12;
const TAG_BYTES = 16;

function keyFor(clinicId: string): Buffer {
  return crypto
    .createHash("sha256")
    .update(`razorpay-secret::${clinicId}::${getPepper()}`, "utf8")
    .digest();
}

export function sealSecret(clinicId: string, secret: string): string {
  const iv = crypto.randomBytes(IV_BYTES);
  const cipher = crypto.createCipheriv("aes-256-gcm", keyFor(clinicId), iv);
  cipher.setAAD(Buffer.from(clinicId, "utf8"));
  const body = Buffer.concat([
    cipher.update(Buffer.from(secret, "utf8")),
    cipher.final(),
    cipher.getAuthTag(),
  ]);
  return `${PREFIX}${iv.toString("base64")}.${body.toString("base64")}`;
}

/** Returns null when the value is malformed or was sealed for another clinic. */
export function openSecret(clinicId: string, sealed: unknown): string | null {
  if (typeof sealed !== "string" || !sealed.startsWith(PREFIX)) return null;
  const payload = sealed.slice(PREFIX.length);
  const dot = payload.indexOf(".");
  if (dot <= 0) return null;
  try {
    const iv = Buffer.from(payload.slice(0, dot), "base64");
    const body = Buffer.from(payload.slice(dot + 1), "base64");
    if (iv.length !== IV_BYTES || body.length < TAG_BYTES) return null;
    const decipher = crypto.createDecipheriv(
      "aes-256-gcm", keyFor(clinicId), iv,
    );
    decipher.setAAD(Buffer.from(clinicId, "utf8"));
    decipher.setAuthTag(body.subarray(body.length - TAG_BYTES));
    return Buffer.concat([
      decipher.update(body.subarray(0, body.length - TAG_BYTES)),
      decipher.final(),
    ]).toString("utf8");
  } catch (_) {
    return null;
  }
}

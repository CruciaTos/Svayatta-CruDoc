import * as crypto from "crypto";
import {getPepper} from "../crypto/patientCipher";

/**
 * Seals a session's PKCE code verifier while the patient is away consenting.
 * Same scheme as razorpay/vault.ts (AES-256-GCM, server pepper) under a key
 * of its own, with the session id as additional authenticated data:
 * SHA-256 of "digilocker-secret::<sessionId>::<pepper>".
 *
 * Wire format: "dl:v1:<iv b64>.<ciphertext+tag b64>".
 */

const PREFIX = "dl:v1:";
const IV_BYTES = 12;
const TAG_BYTES = 16;

function keyFor(sessionId: string): Buffer {
  return crypto
    .createHash("sha256")
    .update(`digilocker-secret::${sessionId}::${getPepper()}`, "utf8")
    .digest();
}

export function sealSecret(sessionId: string, secret: string): string {
  const iv = crypto.randomBytes(IV_BYTES);
  const cipher = crypto.createCipheriv("aes-256-gcm", keyFor(sessionId), iv);
  cipher.setAAD(Buffer.from(sessionId, "utf8"));
  const body = Buffer.concat([
    cipher.update(Buffer.from(secret, "utf8")),
    cipher.final(),
    cipher.getAuthTag(),
  ]);
  return `${PREFIX}${iv.toString("base64")}.${body.toString("base64")}`;
}

/** Returns null when the value is malformed or was sealed for another one. */
export function openSecret(sessionId: string, sealed: unknown): string | null {
  if (typeof sealed !== "string" || !sealed.startsWith(PREFIX)) return null;
  const payload = sealed.slice(PREFIX.length);
  const dot = payload.indexOf(".");
  if (dot <= 0) return null;
  try {
    const iv = Buffer.from(payload.slice(0, dot), "base64");
    const body = Buffer.from(payload.slice(dot + 1), "base64");
    if (iv.length !== IV_BYTES || body.length < TAG_BYTES) return null;
    const decipher = crypto.createDecipheriv(
      "aes-256-gcm", keyFor(sessionId), iv,
    );
    decipher.setAAD(Buffer.from(sessionId, "utf8"));
    decipher.setAuthTag(body.subarray(body.length - TAG_BYTES));
    return Buffer.concat([
      decipher.update(body.subarray(0, body.length - TAG_BYTES)),
      decipher.final(),
    ]).toString("utf8");
  } catch (_) {
    return null;
  }
}

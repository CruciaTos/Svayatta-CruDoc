import type { Firestore } from "firebase-admin/firestore";
import { GatewayError } from "./errors";

export const SECRET_NAMES = [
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
  "PLACES_API_KEY",
  "ABDM_CLIENT_ID",
  "ABDM_CLIENT_SECRET",
  "ABDM_CALLBACK_KEY",
  "VOICE_BOT_API_KEY",
  "VOICE_SERVICE_ADMIN_KEY",
  "YOUPI_API_KEY",
  "YOUPI_WEBHOOK_SECRET",
  "RAZORPAY_WEBHOOK_SECRET",
  "DIGILOCKER_CLIENT_ID",
  "DIGILOCKER_CLIENT_SECRET",
] as const;

export type SecretName = (typeof SECRET_NAMES)[number];

/** Reads a secret from process.env (Cloud Run mounts Secret Manager entries as env vars). */
export function getSecret(name: string): string {
  return (process.env[name] || "").trim();
}

/** Returns the secret value or throws `503 disabled` if unset. */
export function requireSecret(name: string): string {
  const value = getSecret(name);
  if (!value) {
    throw new GatewayError("disabled", `${name} is not configured.`, false);
  }
  return value;
}

/**
 * Parses `SECRET_VERSIONS_JSON` (if set) and writes `gatewayConfig/global.secretVersions`.
 * No-ops when `SECRET_VERSIONS_JSON` is absent or empty.
 */
export async function syncSecretVersions(db: Firestore): Promise<void> {
  const raw = getSecret("SECRET_VERSIONS_JSON");
  if (!raw) return;

  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    console.warn("[secrets] SECRET_VERSIONS_JSON is not valid JSON; skipping sync");
    return;
  }

  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    console.warn("[secrets] SECRET_VERSIONS_JSON must be a JSON object; skipping sync");
    return;
  }

  const secretVersions: Record<string, string> = {};
  for (const [k, v] of Object.entries(parsed as Record<string, unknown>)) {
    if (typeof v === "string" || typeof v === "number") {
      const clean = String(v).trim();
      if (k && clean) secretVersions[k] = clean;
    }
  }

  if (Object.keys(secretVersions).length === 0) return;

  await db.collection("gatewayConfig").doc("global").set(
    { secretVersions },
    { merge: true },
  );
}

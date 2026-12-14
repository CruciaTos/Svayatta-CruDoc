import { SecretManagerServiceClient } from "@google-cloud/secret-manager";
import { GoogleAuth } from "google-auth-library";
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
  "ABDM_CLIENT_ID",
  "ABDM_CLIENT_SECRET",
  "ABDM_CALLBACK_KEY",
  "VOICE_BOT_API_KEY",
  "VOICE_SERVICE_ADMIN_KEY",
  "YOUPI_API_KEY",
  "YOUPI_WEBHOOK_SECRET",
  "RAZORPAY_KEY_ID",
  "RAZORPAY_KEY_SECRET",
  "RAZORPAY_WEBHOOK_SECRET",
  "DIGILOCKER_CLIENT_ID",
  "DIGILOCKER_CLIENT_SECRET",
] as const;

export type SecretName = (typeof SECRET_NAMES)[number];

const SECRET_NAME_SET = new Set<string>(SECRET_NAMES);

export interface SecretVersionResponse {
  payload?: { data?: Uint8Array | string | null } | null;
}

export interface SecretManagerClientLike {
  accessSecretVersion(request: { name: string }): Promise<[SecretVersionResponse, ...unknown[]]>;
}

export interface LoadSecretsOptions {
  client?: SecretManagerClientLike;
  projectId?: string;
  googleAuth?: Pick<GoogleAuth, "getProjectId">;
}

let secretsClient: SecretManagerClientLike | null = null;
let googleAuthClient: Pick<GoogleAuth, "getProjectId"> | null = null;
let secretValues = new Map<string, string>();
let secretManagerActive = false;
let inFlightLoad: Promise<void> | null = null;
let queuedReloadOpts: LoadSecretsOptions | null = null;

function getSecretsClient(): SecretManagerClientLike {
  if (!secretsClient) {
    secretsClient = new SecretManagerServiceClient() as unknown as SecretManagerClientLike;
  }
  return secretsClient;
}

async function resolveProjectId(opts?: LoadSecretsOptions): Promise<string | null> {
  if (opts?.projectId?.trim()) return opts.projectId.trim();
  const fromEnv = (process.env.GOOGLE_CLOUD_PROJECT || "").trim();
  if (fromEnv) return fromEnv;
  try {
    const auth = opts?.googleAuth ?? (googleAuthClient ??= new GoogleAuth());
    const id = await auth.getProjectId();
    return id ? id.trim() : null;
  } catch {
    return null;
  }
}

function decodePayload(data: Uint8Array | string | null | undefined): string {
  if (!data) return "";
  if (typeof data === "string") return data.trim();
  return Buffer.from(data).toString("utf8").trim();
}

function isMissingOrDisabledSecretError(err: unknown): boolean {
  const code = (err as { code?: number | string })?.code;
  return code === 5 || code === 9 || code === "NOT_FOUND" || code === "FAILED_PRECONDITION";
}

async function runLoadSecrets(opts?: LoadSecretsOptions): Promise<void> {
  const project = await resolveProjectId(opts);
  if (!project) {
    console.warn("[secrets] Project ID unavailable; using env fallback.");
    return;
  }

  const client = opts?.client ?? getSecretsClient();
  const nextValues = new Map<string, string>();
  let anyReachableResponse = false;
  let missingCount = 0;
  let unreachableErrors = 0;

  await Promise.all(
    SECRET_NAMES.map(async (name) => {
      const resourceName = `projects/${project}/secrets/${name}/versions/latest`;
      try {
        const [version] = await client.accessSecretVersion({ name: resourceName });
        anyReachableResponse = true;
        const val = decodePayload(version?.payload?.data);
        if (val) {
          nextValues.set(name, val);
        }
      } catch (err) {
        if (isMissingOrDisabledSecretError(err)) {
          anyReachableResponse = true;
          missingCount += 1;
        } else {
          unreachableErrors += 1;
        }
      }
    }),
  );

  if (!anyReachableResponse && unreachableErrors > 0) {
    console.warn("[secrets] Secret Manager unreachable; using env fallback.");
    return;
  }

  if (unreachableErrors > 0) {
    console.warn(`[secrets] ${unreachableErrors} secret(s) failed to load from Secret Manager.`);
  }

  secretValues = nextValues;
  secretManagerActive = true;
  console.log(
    `[secrets] Loaded ${nextValues.size} secrets from Secret Manager (missing=${missingCount}).`,
  );
}

/**
 * Loads all §5 secrets (except PLACES_API_KEY) from Google Secret Manager.
 * Coalesces concurrent reloads so out-of-order responses never overwrite newer values.
 * Falls back to `process.env` when Secret Manager is unreachable (local runs).
 */
export async function loadSecrets(opts?: LoadSecretsOptions): Promise<void> {
  if (inFlightLoad) {
    queuedReloadOpts = opts ?? {};
    await inFlightLoad;
    return;
  }

  let currentOpts: LoadSecretsOptions | undefined = opts;
  while (true) {
    const run = runLoadSecrets(currentOpts);
    inFlightLoad = run;
    try {
      await run;
    } finally {
      inFlightLoad = null;
    }
    if (!queuedReloadOpts) break;
    currentOpts = queuedReloadOpts;
    queuedReloadOpts = null;
  }
}

/**
 * Reads a secret loaded from Secret Manager, falling back to `process.env`
 * only when Secret Manager is unreachable (or for non-Secret-Manager runtime env vars).
 */
export function getSecret(name: string): string {
  if (secretManagerActive && SECRET_NAME_SET.has(name)) {
    return secretValues.get(name) ?? "";
  }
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

/** Resets in-memory secret state for unit tests. */
export function resetSecretsForTest(): void {
  secretValues = new Map<string, string>();
  secretManagerActive = false;
  secretsClient = null;
  googleAuthClient = null;
  inFlightLoad = null;
  queuedReloadOpts = null;
}

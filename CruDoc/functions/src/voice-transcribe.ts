import {onCall, HttpsError, CallableRequest} from "firebase-functions/v2/https";
import {loadCaller} from "./clinic";
import {recordApiUsage} from "./api-usage";
import {vendorFetch} from "./gateway";
import {sarvamApiKeySecret} from "./scan-extract";

/**
 * `voiceTranscribe`: the phone's fallback for Sarvam speech-to-text when the
 * live relay (tool/voice_relay) can't be used. One utterance of 16 kHz mono
 * PCM16 (at most 30 s), wrapped as WAV and sent to Sarvam saaras with
 * the command keyterms, in whatever language was spoken, like `_sarvam()` in
 * tool/voice_server/server.py. Returns `{text}`.
 *
 * Nothing the doctor said is logged or stored; usage counters only (seconds
 * of audio are not kept, one call is one count).
 */
const SARVAM_URL = "https://api.sarvam.ai/speech-to-text";
const SARVAM_MODEL = "saaras:v4";
/** Auto-detect: doctors give commands in any Indian language, or a mix. */
const SARVAM_LANGUAGE = "unknown";
/** English words in English letters ("dashboard दिखाओ"): the app matches on them. */
const SARVAM_MODE = "codemix";
const SAMPLE_RATE = 16000;
/** 30 s of 16 kHz PCM16, a little over 1 MB: the most one call takes. */
export const MAX_PCM_BYTES = SAMPLE_RATE * 2 * 30;
/** Quieter than this (RMS of the clip, 0-1) is room noise, not speech. */
export const SILENCE_RMS = 0.004;
const TIMEOUT_MS = 15 * 1000;

/** Words Sarvam should spell our way (up to 50 of 64 characters each). */
export const COMMAND_TERMS = [
  "add patient", "appointment", "reschedule", "start consultation",
  "call next patient", "mark done", "date of birth", "allergic to",
  "inventory", "record payment", "expense", "invoice", "tablets",
  "capsules", "expiry", "batch number",
];

/** Patient names first, never so many that the command words drop off. */
export function keyterms(hints: string): string[] {
  const names = hints.split(",").map((n) => n.trim().slice(0, 64)).filter((n) => n);
  const room = 50 - COMMAND_TERMS.length;
  return [...new Set([...[...new Set(names)].slice(0, room), ...COMMAND_TERMS])].slice(0, 50);
}

/** A 16 kHz mono PCM16 WAV file around [pcm]. */
export function wav(pcm: Buffer): Buffer {
  const head = Buffer.alloc(44);
  head.write("RIFF", 0);
  head.writeUInt32LE(36 + pcm.length, 4);
  head.write("WAVEfmt ", 8);
  head.writeUInt32LE(16, 16);
  head.writeUInt16LE(1, 20); // PCM
  head.writeUInt16LE(1, 22); // mono
  head.writeUInt32LE(SAMPLE_RATE, 24);
  head.writeUInt32LE(SAMPLE_RATE * 2, 28);
  head.writeUInt16LE(2, 32);
  head.writeUInt16LE(16, 34);
  head.write("data", 36);
  head.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([head, pcm]);
}

export function rms(pcm: Buffer): number {
  const n = Math.floor(pcm.length / 2);
  if (n === 0) return 0;
  let sum = 0;
  for (let i = 0; i < n; i++) {
    const x = pcm.readInt16LE(i * 2) / 32768;
    sum += x * x;
  }
  return Math.sqrt(sum / n);
}

function apiKey(): string {
  try {
    const val = sarvamApiKeySecret.value();
    if (val && val.trim().length > 0) return val.trim();
  } catch (_) {
    // Falls back to process.env in local/emulator environments.
  }
  return (process.env.SARVAM_API_KEY || "").trim();
}

export interface VoiceTranscribeDeps {
  fetch: (url: string, init?: RequestInit) => Promise<Response>;
  apiKey: () => string;
}

const liveDeps: VoiceTranscribeDeps = {
  fetch: (url, init) => vendorFetch(url, init),
  apiKey,
};

export async function handleVoiceTranscribe(
  request: CallableRequest | {auth?: {uid?: string}; data?: unknown},
  deps: VoiceTranscribeDeps = liveDeps,
): Promise<{text: string}> {
  if (!request.auth?.uid) {
    throw new HttpsError("unauthenticated", "Authentication required.");
  }
  const data = (request.data ?? {}) as {clinicId?: unknown; audioBase64?: unknown; hints?: unknown; style?: unknown};
  const clinicId = typeof data.clinicId === "string" ? data.clinicId : "";
  if (clinicId.includes("/")) throw new HttpsError("invalid-argument", "clinicId is invalid.");
  await loadCaller(request, clinicId);

  if (typeof data.audioBase64 !== "string" || data.audioBase64.length === 0) {
    throw new HttpsError("invalid-argument", "audioBase64 is required.");
  }
  if (data.audioBase64.length > Math.ceil(MAX_PCM_BYTES / 3) * 4 + 8) {
    throw new HttpsError("invalid-argument", "That recording is too long.");
  }
  const pcm = Buffer.from(data.audioBase64, "base64");
  if (pcm.length === 0 || pcm.length > MAX_PCM_BYTES) {
    throw new HttpsError("invalid-argument", "That recording is too long.");
  }
  const hints = typeof data.hints === "string" ? data.hints.slice(0, 4000) : "";
  // Silence is not worth a paid call.
  if (rms(pcm) < SILENCE_RMS) return {text: ""};

  const form = new FormData();
  form.append("model", SARVAM_MODEL);
  form.append("language_code", SARVAM_LANGUAGE);
  // The doctor asked for English (Settings > AI assistance).
  form.append("mode", data.style === "translate" ? "translate" : SARVAM_MODE);
  form.append("keyterms", JSON.stringify(keyterms(hints)));
  form.append("file", new Blob([new Uint8Array(wav(pcm))], {type: "audio/wav"}), "audio.wav");

  const key = deps.apiKey();
  if (!key) {
    console.error("[voiceTranscribe] SARVAM_API_KEY not configured");
    throw new HttpsError("failed-precondition", "Voice isn't set up yet.");
  }

  let res: Response;
  try {
    res = await deps.fetch(SARVAM_URL, {
      method: "POST",
      headers: {"api-subscription-key": key},
      body: form,
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch (_) {
    await recordApiUsage(clinicId, "sarvam", "voice_command", {error: true});
    throw new HttpsError("unavailable", "Voice is unavailable right now.");
  }
  if (!res.ok) {
    // Statuses only: the body never holds the transcript but isn't needed.
    console.warn(`[voiceTranscribe] Sarvam refused: HTTP ${res.status}`);
    await recordApiUsage(clinicId, "sarvam", "voice_command", {error: true});
    throw new HttpsError(res.status === 429 ? "resource-exhausted" : "unavailable", "Voice is unavailable right now.");
  }
  const body = await res.json().catch(() => null) as {transcript?: unknown} | null;
  await recordApiUsage(clinicId, "sarvam", "voice_command");
  return {text: typeof body?.transcript === "string" ? body.transcript.trim() : ""};
}

export const voiceTranscribe = onCall(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [sarvamApiKeySecret],
    timeoutSeconds: 30,
    memory: "256MiB",
    concurrency: 20,
  },
  (request) => handleVoiceTranscribe(request),
);

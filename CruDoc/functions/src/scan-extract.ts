import {onCall, HttpsError, CallableRequest, FunctionsErrorCode} from "firebase-functions/v2/https";
import {defineSecret} from "firebase-functions/params";
import * as admin from "firebase-admin";
import {FieldValue} from "firebase-admin/firestore";
import {createHash, randomUUID} from "crypto";
import {loadCaller, requirePerm} from "./clinic";
import {requirePlanModule} from "./clinic-app-guard";
import {istDay, recordApiUsage} from "./api-usage";

/**
 * `scanExtract`: an opt-in, paid second reading of ONE scanned page with
 * Sarvam Document AI "Extract" (₹1 a page in basic mode). The key stays here.
 *
 * Nothing about the page is logged or stored: not the picture, not the text,
 * not a name. Logs carry HTTP statuses only.
 */
export const sarvamApiKeySecret = defineSecret("SARVAM_API_KEY");

const SARVAM_BASE_URL = "https://api.sarvam.ai/doc-ai/v1";

/** Pages one clinic may send per day (India's date). */
export const DAILY_PAGE_CAP = 100;
export const MAX_IMAGE_BYTES = 5 * 1024 * 1024;
const MAX_BASE64_LENGTH = Math.ceil(MAX_IMAGE_BYTES / 3) * 4;

/**
 * Admin-only counters, `scan_extract_usage/{clinicId}_{yyyy-MM-dd}`. The rules
 * have no match for it, so clients can neither read nor reset it.
 */
const USAGE_COLLECTION = "scan_extract_usage";

export const POLL_INTERVAL_MS = 2000;
/** Submit and polling together. The app gives up on the call at 70 s. */
export const DEADLINE_MS = 55 * 1000;
const REQUEST_TIMEOUT_MS = 10 * 1000;
const SUBMIT_TIMEOUT_MS = 30 * 1000;

const COPY_RULE = "Copy exactly as written; empty if not on the page; never guess.";

const text = (what: string) => ({type: "string", description: `${what} ${COPY_RULE}`});

/** The one field that is rewritten rather than copied. */
const NOTE_RULE =
  "Write a complete clinical note of everything on this page in clear, complete English sentences, one " +
  "bullet per line starting with '• '. Cover every complaint, finding, diagnosis, treatment, medicine, " +
  "result and advice written; leave none out. Example: 'toothache, cavity tooth 16' becomes " +
  "'• Patient has toothache, with a cavity in tooth 16.' State only what the page states: add no " +
  "diagnosis, cause, medicine, dose, number or advice; keep negations and question marks of doubt; " +
  "copy tooth numbers, drug names and doses exactly; use 'Patient', not he or she; " +
  "do not include name, phone or address.";

/** The app's limit for these notes (kSarvamNoteLimit). */
const MAX_NOTE_LENGTH = 2000;

export const EXTRACT_SCHEMA = {
  type: "object",
  properties: {
    patient_name: text("The patient's name, NOT the doctor's, the referrer's or the clinic's."),
    age: text("The patient's age."),
    gender: text("The patient's gender."),
    phone: text("The patient's phone number only, never the clinic's or the doctor's."),
    patient_id: text("The patient's ID or registration number."),
    document_type: text("What the document calls itself, such as prescription or lab report."),
    document_date: text("The date of the document."),
    clinical_lines: {
      type: "array",
      description: `Every line of diagnosis, complaints, medicines, results and advice, verbatim. ${COPY_RULE}`,
      items: text("One clinical line, verbatim."),
    },
    page_text: text(
      "The full transcript of the page, line by line, including handwriting. " +
      "Write Hindi and Marathi in Devanagari as written.",
    ),
    note: {type: "string", description: NOTE_RULE},
  },
};

export interface ScanExtractResult {
  patient_name: string;
  age: string;
  gender: string;
  phone: string;
  patient_id: string;
  document_type: string;
  document_date: string;
  clinical_lines: string[];
  page_text: string;
  note: string;
}

/** The outside world, so the tests can stand in for it. */
export interface ScanExtractDeps {
  fetch: (url: string, init?: RequestInit) => Promise<Response>;
  apiKey: () => string;
  sleep: (ms: number) => Promise<void>;
  now: () => number;
}

function sarvamApiKey(): string {
  try {
    const val = sarvamApiKeySecret.value();
    if (val && val.trim().length > 0) return val.trim();
  } catch (_) {
    // Falls back to process.env in local/emulator environments
  }
  return (process.env.SARVAM_API_KEY || "").trim();
}

const liveDeps: ScanExtractDeps = {
  fetch: (url, init) => fetch(url, init),
  apiKey: sarvamApiKey,
  sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
  now: () => Date.now(),
};

const MSG = {
  notConfigured: "Sarvam reading isn't set up yet.",
  noCredits: "Sarvam reading is out of credits.",
  busy: "Sarvam is busy right now. Try again in a minute.",
  dailyCap: `Today's limit of ${DAILY_PAGE_CAP} Sarvam pages is used up. Try again tomorrow.`,
  timeout: "Sarvam took too long to read this page. Try again.",
  badImage: "Sarvam couldn't read this picture. Scan the page again.",
  tooLarge: "This page is too large to send to Sarvam.",
  down: "Sarvam is unavailable right now. Try again shortly.",
  failed: "Sarvam couldn't read this page. Try again.",
};

function fail(code: FunctionsErrorCode, message: string): HttpsError {
  return new HttpsError(code, message);
}

/**
 * Sarvam's refusal as ours. A Sarvam outage is "internal", not "unavailable":
 * to the app "unavailable" means the phone couldn't reach CruDoc.
 */
function errorForStatus(status: number): HttpsError {
  switch (status) {
  case 400: return fail("invalid-argument", MSG.badImage);
  case 401:
  case 403: return fail("failed-precondition", MSG.notConfigured);
  case 402: return fail("resource-exhausted", MSG.noCredits);
  case 413: return fail("invalid-argument", MSG.tooLarge);
  case 429: return fail("resource-exhausted", MSG.busy);
  case 503: return fail("internal", MSG.down);
  default: return fail("internal", MSG.failed);
  }
}

/** The decoded page; throws unless [input] is base64 of a JPEG within the size limit. */
export function decodeJpeg(input: unknown): Buffer {
  if (typeof input !== "string" || input.length === 0) {
    throw fail("invalid-argument", "imageBase64 is required.");
  }
  if (input.length > MAX_BASE64_LENGTH) throw fail("invalid-argument", MSG.tooLarge);
  if (input.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(input)) {
    throw fail("invalid-argument", MSG.badImage);
  }
  const bytes = Buffer.from(input, "base64");
  if (bytes.length > MAX_IMAGE_BYTES) throw fail("invalid-argument", MSG.tooLarge);
  if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) {
    throw fail("invalid-argument", MSG.badImage);
  }
  return bytes;
}

/**
 * Paid AI: the plan check ai.ts makes, on the clinic being charged. That one
 * also passes a profile with no module list, which any new sign-up can have, so
 * here the list (only the server writes it) has to be there too.
 */
async function requirePaidPlan(clinicId: string): Promise<void> {
  await requirePlanModule(clinicId, "ai_assistant", "AI Scribe");
  const profile = (await admin.firestore().collection("users").doc(clinicId).get()).data();
  if (!Array.isArray(profile?.enabledModules)) {
    throw fail("permission-denied", "AI Scribe isn't in your plan. Add it in Subscription & Billing.");
  }
}

function usageRef(clinicId: string, day: string) {
  return admin.firestore().collection(USAGE_COLLECTION).doc(`${clinicId}_${day}`);
}

/** Takes one of today's pages, or refuses when none are left. */
async function reservePage(clinicId: string, day: string): Promise<void> {
  const ref = usageRef(clinicId, day);
  await admin.firestore().runTransaction(async (tx) => {
    const count = Number((await tx.get(ref)).data()?.count ?? 0);
    if (count >= DAILY_PAGE_CAP) throw fail("resource-exhausted", MSG.dailyCap);
    tx.set(ref, {clinicId, date: day, count: count + 1, updatedAt: FieldValue.serverTimestamp()});
  });
}

/** Gives back a page that was never accepted, or whose job died. Never hides the error that led here. */
async function releasePage(clinicId: string, day: string): Promise<void> {
  const ref = usageRef(clinicId, day);
  try {
    await admin.firestore().runTransaction(async (tx) => {
      const count = Number((await tx.get(ref)).data()?.count ?? 0);
      if (count <= 0) return;
      tx.set(ref, {count: count - 1, updatedAt: FieldValue.serverTimestamp()}, {merge: true});
    });
  } catch (_) {
    console.warn("[scanExtract] a page count was not given back");
  }
}

/** One HTTP exchange with a time limit; a request that never answers becomes our error. */
async function send(
  deps: ScanExtractDeps,
  url: string,
  init: RequestInit,
  timeoutMs: number,
): Promise<Response> {
  try {
    return await deps.fetch(url, {...init, signal: AbortSignal.timeout(Math.max(1, timeoutMs))});
  } catch (err) {
    const name = (err as {name?: string})?.name ?? "";
    if (name === "TimeoutError" || name === "AbortError") throw fail("deadline-exceeded", MSG.timeout);
    throw fail("internal", MSG.down);
  }
}

async function jsonBody(res: Response): Promise<Record<string, unknown>> {
  try {
    const body: unknown = await res.json();
    if (body && typeof body === "object") return body as Record<string, unknown>;
  } catch (_) {
    // Falls through: the body itself is never logged.
  }
  throw fail("internal", MSG.failed);
}

/** Sends the page; returns the job id. 503 is tried once more, under the same key. */
async function submit(
  deps: ScanExtractDeps,
  key: string,
  idempotencyKey: string,
  image: Buffer,
  deadline: number,
): Promise<string> {
  for (let attempt = 1; ; attempt++) {
    const form = new FormData();
    form.append("file", new Blob([new Uint8Array(image)], {type: "image/jpeg"}), "page.jpg");
    form.append("schema", JSON.stringify(EXTRACT_SCHEMA));
    form.append("output_format", "json");
    form.append("mode", "basic");

    const res = await send(deps, `${SARVAM_BASE_URL}/job/extract`, {
      method: "POST",
      headers: {"api-subscription-key": key, "Idempotency-Key": idempotencyKey},
      body: form,
    }, Math.min(SUBMIT_TIMEOUT_MS, deadline - deps.now()));

    if (res.ok) {
      const jobId = (await jsonBody(res)).job_id;
      if (typeof jobId !== "string" || !jobId) throw fail("internal", MSG.failed);
      return jobId;
    }
    if (res.status === 503 && attempt === 1 && deps.now() + POLL_INTERVAL_MS < deadline) {
      await deps.sleep(POLL_INTERVAL_MS);
      continue;
    }
    console.warn(`[scanExtract] submit refused: HTTP ${res.status}`);
    throw errorForStatus(res.status);
  }
}

/** Whether a failed status check or result fetch is worth asking again. */
function passing(status: number): boolean {
  return status === 429 || status >= 500;
}

/**
 * Polls until the job ends or the deadline passes. Null when there are results
 * to fetch; the error to report when the job died with none.
 */
async function waitForJob(
  deps: ScanExtractDeps,
  key: string,
  jobUrl: string,
  deadline: number,
): Promise<HttpsError | null> {
  while (deps.now() + POLL_INTERVAL_MS < deadline) {
    await deps.sleep(POLL_INTERVAL_MS);
    let res: Response;
    try {
      res = await send(deps, `${jobUrl}/status`, {headers: {"api-subscription-key": key}},
        Math.min(REQUEST_TIMEOUT_MS, deadline - deps.now()));
    } catch (_) {
      continue; // The job is running; one lost check costs nothing.
    }
    if (!res.ok) {
      if (passing(res.status)) continue;
      console.warn(`[scanExtract] status refused: HTTP ${res.status}`);
      throw errorForStatus(res.status);
    }
    const status = String((await jsonBody(res)).status ?? "");
    if (status === "completed" || status === "partially_completed") return null;
    if (status === "rejected") return fail("invalid-argument", MSG.badImage);
    if (status === "failed") return fail("internal", MSG.failed);
  }
  throw fail("deadline-exceeded", MSG.timeout);
}

async function fetchResult(deps: ScanExtractDeps, key: string, jobUrl: string): Promise<unknown> {
  for (let attempt = 1; ; attempt++) {
    // Short enough that two tries still answer before the app stops waiting.
    const res = await send(deps, `${jobUrl}/results`, {headers: {"api-subscription-key": key}},
      REQUEST_TIMEOUT_MS / 2);
    if (res.ok) return (await jsonBody(res)).result;
    if (passing(res.status) && attempt === 1) {
      await deps.sleep(POLL_INTERVAL_MS);
      continue;
    }
    console.warn(`[scanExtract] results refused: HTTP ${res.status}`);
    throw errorForStatus(res.status);
  }
}

function bounded(value: unknown, max: number): string {
  if (typeof value !== "string" && typeof value !== "number") return "";
  return String(value).trim().slice(0, max).trim();
}

/**
 * Whole lines only, up to [max]: a sentence cut short can say the opposite
 * ("no known allergy to..."), so a line that doesn't fit is left out.
 */
function boundedLines(value: unknown, max: number): string {
  if (typeof value !== "string") return "";
  let out = "";
  for (const line of value.split("\n").map((l) => l.trim()).filter((l) => l !== "")) {
    const next = out ? `${out}\n${line}` : line;
    if (next.length > max) break;
    out = next;
  }
  return out;
}

/** Only the fields we asked for, trimmed and length-bounded. */
export function cleanResult(raw: unknown): ScanExtractResult {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw fail("internal", MSG.failed);
  const r = raw as Record<string, unknown>;
  const lines = Array.isArray(r.clinical_lines) ? r.clinical_lines : [];
  return {
    patient_name: bounded(r.patient_name, 200),
    age: bounded(r.age, 40),
    gender: bounded(r.gender, 40),
    phone: bounded(r.phone, 40),
    patient_id: bounded(r.patient_id, 80),
    document_type: bounded(r.document_type, 120),
    document_date: bounded(r.document_date, 60),
    clinical_lines: lines.map((l) => bounded(l, 500)).filter((l) => l !== "").slice(0, 150),
    page_text: bounded(r.page_text, 20000),
    note: boundedLines(r.note, MAX_NOTE_LENGTH),
  };
}

export async function handleScanExtract(
  request: CallableRequest | {auth?: {uid?: string}; data?: unknown},
  deps: ScanExtractDeps = liveDeps,
): Promise<ScanExtractResult> {
  if (!request.auth?.uid) {
    throw fail("unauthenticated", "Authentication required to read a scanned page.");
  }
  const data = (request.data ?? {}) as {clinicId?: unknown; imageBase64?: unknown};
  const clinicId = typeof data.clinicId === "string" ? data.clinicId : "";
  if (clinicId.includes("/")) throw fail("invalid-argument", "clinicId is invalid.");
  const caller = await loadCaller(request, clinicId);
  requirePerm(caller, "clinical.edit");
  await requirePaidPlan(clinicId);

  const image = decodeJpeg(data.imageBase64);
  const key = deps.apiKey();
  if (!key) {
    console.error("[scanExtract] SARVAM_API_KEY not configured");
    throw fail("failed-precondition", MSG.notConfigured);
  }

  const day = istDay(new Date(deps.now()));
  await reservePage(clinicId, day);

  // The same page from the same clinic is the same job to Sarvam, so a retry
  // is not billed twice.
  const idempotencyKey = createHash("sha256").update(clinicId).update(image).digest("hex");
  const deadline = deps.now() + DEADLINE_MS;

  // Whether Sarvam holds a job of ours that is running or finished. Only that
  // counts against the day's pages.
  let accepted = false;
  const run = async (jobKey: string) => {
    const jobId = await submit(deps, key, jobKey, image, deadline);
    const jobUrl = `${SARVAM_BASE_URL}/job/${encodeURIComponent(jobId)}`;
    accepted = true;
    const dead = await waitForJob(deps, key, jobUrl, deadline);
    if (dead) accepted = false;
    return {jobUrl, dead};
  };

  try {
    let job = await run(idempotencyKey);
    // The first key may only have handed back a job that died earlier, so try
    // once under a key never used, if there is still time to see it through.
    if (job.dead && deadline - deps.now() > 2 * POLL_INTERVAL_MS) {
      job = await run(randomUUID());
    }
    if (job.dead) throw job.dead;
    const result = cleanResult(await fetchResult(deps, key, job.jobUrl));
    await recordApiUsage(clinicId, "sarvam", "scan_extract");
    return result;
  } catch (err) {
    if (!accepted) await releasePage(clinicId, day);
    await recordApiUsage(clinicId, "sarvam", "scan_extract", {error: true});
    if (err instanceof HttpsError) throw err;
    console.error(`[scanExtract] unexpected ${(err as Error)?.name ?? "error"}`);
    throw fail("internal", MSG.failed);
  }
}

export const scanExtract = onCall(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [sarvamApiKeySecret],
    timeoutSeconds: 90,
    // Each call holds a page of up to 5 MB, a few times over.
    memory: "512MiB",
    concurrency: 20,
  },
  (request) => handleScanExtract(request),
);

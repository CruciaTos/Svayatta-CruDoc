import {onCall, HttpsError, CallableRequest, FunctionsErrorCode} from "firebase-functions/v2/https";
import {defineSecret} from "firebase-functions/params";
import {createHash, randomUUID} from "crypto";
import {loadCaller, requirePerm} from "./clinic";
import {recordApiUsage} from "./api-usage";
import {callGateway, GatewayError, gatewayEnabled} from "./gateway";
import {CreditCharge, digestImages, refundScanCredit, reserveScanCredit} from "./scan-credits";
import {NudgeDeps, nudgeLowCredits} from "./scan-credits-nudge";

/**
 * `scanExtract`: an opt-in, paid reading of ONE scanned page with Sarvam
 * Document AI "Extract" (₹1 a page in basic mode). The key stays here.
 * A page costs the clinic one prepaid credit (scan-credits.ts), however many
 * Sarvam jobs it takes; the credit balance is the only limit on pages a day.
 * The credit is taken before Sarvam is called and given back if the reading
 * fails.
 * `kind: "page"` (the default) is the second reading of a scanned record;
 * `kind: "session_note"` reads a doctor's session note into vitals, symptoms,
 * findings and medicines plus an explanation, in English: Extract (two jobs,
 * three for a note not in English) and Sarvam Translate.
 *
 * Nothing about the page is logged or stored: not the picture, not the text,
 * not a name. Logs carry HTTP statuses only.
 */
export const sarvamApiKeySecret = defineSecret("SARVAM_API_KEY");
// The shared CruDoc WhatsApp number's token, for the low-credit notice only.
const whatsappTokenSecret = defineSecret("WHATSAPP_ACCESS_TOKEN");

const SARVAM_BASE_URL = "https://api.sarvam.ai/doc-ai/v1";

export const MAX_IMAGE_BYTES = 5 * 1024 * 1024;
const MAX_BASE64_LENGTH = Math.ceil(MAX_IMAGE_BYTES / 3) * 4;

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

// ─── Session notes (kind "session_note") ────────────────────────────────────
//
// A doctor's short session note (vitals, symptoms, findings, medicines) read
// into a structured record plus a plain-English explanation. Sarvam's Extract
// fills a structured schema OR writes prose, never both in one job (tried:
// prose fields come back null beside structured ones), so a page is two jobs,
// run side by side: the facts, and the write-up.

const DATES_RULE = "Dates are day/month/year, as in India.";

const list = (what: string) => ({type: "array", description: what, items: {type: "string"}});

const vital = (what: string) => ({type: "string", description: `${what} ${COPY_RULE}`});

export const SESSION_NOTE_SCHEMA = {
  type: "object",
  properties: {
    visit_date: text(`The date written on the note. ${DATES_RULE}`),
    vitals: {
      type: "object",
      description: `Vital signs written on the page, each with its unit as written. ${COPY_RULE}`,
      properties: {
        blood_pressure: vital("Blood pressure (BP), e.g. 138/88."),
        heart_rate: vital("Heart rate or pulse (HR, PR, P), e.g. 96/min."),
        temperature: vital("Temperature (T, Temp) with its unit."),
        spo2: vital("Oxygen saturation (SpO2), e.g. 97%."),
        respiratory_rate: vital("Respiratory rate (RR), e.g. 18/min."),
        weight: vital("Weight (Wt) with its unit."),
        height: vital("Height (Ht) with its unit."),
        blood_sugar: vital("Blood sugar (RBS, FBS, PPBS, sugar) with its type and unit."),
      },
    },
    other_vitals: list(
      "Measurements other than blood pressure, heart rate, temperature, SpO2, respiratory rate, " +
      "weight, height and blood sugar, as 'Name: value'. Empty if none.",
    ),
    complaints: list(
      "Each symptom or complaint in plain words, shorthand expanded (c/o fever x 3d -> Fever for 3 days). " +
      "Keep negatives (no vomiting -> No vomiting). Add nothing not written.",
    ),
    examination: list("Each examination finding (O/E) in plain words, shorthand expanded. Add nothing not written."),
    diagnosis: list(
      "The doctor's diagnosis or impression as written, keeping marks of doubt such as '?'. " +
      "Empty if none is written; never suggest one.",
    ),
    medicines: list(
      "Each medicine with its dose and timing exactly as written (Tab PCM 650 1-0-1 x 3d). " +
      "Never add or change a medicine or dose.",
    ),
    tests: list("Each test or investigation advised (CBC, X-ray)."),
    advice: list("Each piece of advice other than tests and medicines."),
    follow_up: text("When to come back."),
    page_text: text("The full transcript of the page, line by line, including handwriting."),
  },
};

/** Sarvam writes prose only beside a note field (tried), so the write-up asks for both. */
export const SESSION_WRITEUP_SCHEMA = {
  type: "object",
  properties: {
    note: {type: "string", description: `${NOTE_RULE} ${DATES_RULE}`},
    summary: {
      type: "string",
      description:
        "Write a plain-English paragraph of 3 to 6 sentences explaining this note: expand the " +
        "abbreviations (c/o = complains of, O/E = on examination, Rx = prescription, 1-0-1 = morning " +
        "and night, TDS = three times a day) and say whether each vital sign is within, above or below " +
        `the usual adult range. Add no diagnosis or advice of your own. ${DATES_RULE}`,
    },
  },
};

export interface SessionVital {
  name: string;
  value: string;
}

export interface SessionNoteScanResult {
  kind: "session_note";
  visit_date: string;
  vitals: SessionVital[];
  complaints: string[];
  examination: string[];
  diagnosis: string[];
  medicines: string[];
  tests: string[];
  advice: string[];
  follow_up: string;
  page_text: string;
  /** The write-up as bullets; empty when the write-up job failed. */
  note: string;
  /** Plain-English explanation; empty when none could be written. */
  explanation: string;
  /** Languages Sarvam Translate found and turned into English ("mr-IN"). */
  translated_from: string[];
  /** Some lines couldn't be translated and are shown as written. */
  translation_incomplete: boolean;
}

const VITALS: Array<[string, string]> = [
  ["blood_pressure", "Blood pressure"],
  ["heart_rate", "Heart rate"],
  ["temperature", "Temperature"],
  ["spo2", "SpO2"],
  ["respiratory_rate", "Respiratory rate"],
  ["weight", "Weight"],
  ["height", "Height"],
  ["blood_sugar", "Blood sugar"],
];

const MAX_LIST_ITEMS = 40;

function capitalised(line: string): string {
  return line ? line[0].toUpperCase() + line.slice(1) : line;
}

function boundedList(value: unknown, max = 300): string[] {
  if (!Array.isArray(value)) return [];
  return value.map((l) => capitalised(bounded(l, max))).filter((l) => l !== "").slice(0, MAX_LIST_ITEMS);
}

/** "138/88 mmHg" and "BP - 138/88" carry the same reading. */
function reading(value: string): string {
  return value.replace(/[^0-9./]/g, "");
}

/** Only what we asked for, trimmed and bounded; vitals as ordered name/value pairs. */
export function cleanSessionNote(facts: unknown, writeUp: unknown): SessionNoteScanResult {
  if (!facts || typeof facts !== "object" || Array.isArray(facts)) throw fail("internal", MSG.failed);
  const f = facts as Record<string, unknown>;
  const v = (f.vitals && typeof f.vitals === "object" && !Array.isArray(f.vitals) ?
    f.vitals : {}) as Record<string, unknown>;
  const vitals: SessionVital[] = [];
  for (const [key, name] of VITALS) {
    const value = bounded(v[key], 60);
    if (value) vitals.push({name, value});
  }
  const seen = new Set(vitals.map((x) => reading(x.value)).filter((r) => r !== ""));
  for (const line of boundedList(f.other_vitals, 120)) {
    const at = line.search(/[:\-=]/);
    const name = at > 0 ? line.slice(0, at).trim() : "";
    const value = at > 0 ? line.slice(at + 1).trim() : line;
    const r = reading(value);
    // Sarvam sometimes repeats a vital already named above.
    if (r !== "" && seen.has(r)) continue;
    if (r !== "") seen.add(r);
    vitals.push({name: capitalised(name) || "Other", value});
  }
  const w = (writeUp && typeof writeUp === "object" && !Array.isArray(writeUp) ?
    writeUp : {}) as Record<string, unknown>;
  return {
    kind: "session_note",
    visit_date: bounded(f.visit_date, 60),
    vitals: vitals.slice(0, 20),
    complaints: boundedList(f.complaints),
    examination: boundedList(f.examination),
    diagnosis: boundedList(f.diagnosis),
    medicines: boundedList(f.medicines),
    tests: boundedList(f.tests),
    advice: boundedList(f.advice),
    follow_up: capitalised(bounded(f.follow_up, 200)),
    page_text: bounded(f.page_text, 20000),
    note: boundedLines(w.note, MAX_NOTE_LENGTH),
    explanation: bounded(w.summary, MAX_NOTE_LENGTH),
    translated_from: [],
    translation_incomplete: false,
  };
}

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
  /** The low-credit WhatsApp notice's sender; the live one when absent. */
  nudge?: NudgeDeps;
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

function errorForGateway(err: unknown): HttpsError {
  if (err instanceof GatewayError) {
    switch (err.error) {
    case "too_large": return fail("invalid-argument", MSG.tooLarge);
    case "bad_request": return fail("invalid-argument", MSG.badImage);
    case "rate_limited": return fail("resource-exhausted", MSG.busy);
    case "timeout": return fail("deadline-exceeded", MSG.timeout);
    case "disabled": return fail("failed-precondition", MSG.notConfigured);
    default: return errorForStatus(err.status);
    }
  }
  const name = (err as {name?: string})?.name ?? "";
  if (name === "TimeoutError" || name === "AbortError") return fail("deadline-exceeded", MSG.timeout);
  return fail("internal", MSG.down);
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

/** What Extract reads: the page photo, or a text document we wrote. */
interface Upload {
  bytes: Buffer;
  type: string;
  name: string;
}

const pagePhoto = (image: Buffer): Upload => ({bytes: image, type: "image/jpeg", name: "page.jpg"});

/** Sends the page; returns the job id. 503 is tried once more, under the same key. */
async function submit(
  deps: ScanExtractDeps,
  key: string,
  idempotencyKey: string,
  file: Upload,
  schema: object,
  deadline: number,
): Promise<string> {
  for (let attempt = 1; ; attempt++) {
    const form = new FormData();
    form.append("file", new Blob([new Uint8Array(file.bytes)], {type: file.type}), file.name);
    form.append("schema", JSON.stringify(schema));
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

// ─── Translate (Sarvam Translate, text) ─────────────────────────────────────

const SARVAM_TRANSLATE_URL = "https://api.sarvam.ai/translate";
/** mayura:v1 takes up to 1000 characters a request. */
const TRANSLATE_CHUNK = 900;
const TRANSLATE_TIMEOUT_MS = 15 * 1000;
const TRANSLATE_PARALLEL = 6;
/** The whole session-note reading; the app stops waiting at 70 s. */
export const SESSION_BUDGET_MS = 62 * 1000;
/** Time a text write-up needs; with less left, the explanation is skipped. */
const WRITEUP_MIN_MS = 15 * 1000;

/** Indian scripts (and Urdu), which Sarvam Translate turns into English. */
const INDIC_SCRIPTS = [
  "Arabic", "Devanagari", "Bengali", "Gurmukhi", "Gujarati", "Oriya",
  "Tamil", "Telugu", "Kannada", "Malayalam", "Ol_Chiki", "Meetei_Mayek",
];
export const INDIC = new RegExp(`[${INDIC_SCRIPTS.map((s) => `\\p{Script=${s}}`).join("")}]`, "u");

/** Sentences together, each piece short enough for one request. */
function chunks(text: string): string[] {
  const out: string[] = [];
  let current = "";
  for (const part of text.split(/(?<=[.!?।])\s+|\n+/)) {
    if (!part.trim()) continue;
    const next = current ? `${current} ${part}` : part;
    if (next.length <= TRANSLATE_CHUNK) {
      current = next;
      continue;
    }
    if (current) out.push(current);
    current = part.slice(0, TRANSLATE_CHUNK);
  }
  if (current) out.push(current);
  return out;
}

/** One text into English; null when Sarvam couldn't. 429 and 5xx are tried once more. */
async function translateOne(
  deps: ScanExtractDeps,
  key: string,
  clinicId: string,
  text: string,
  finishBy: number,
): Promise<{text: string; language: string} | null> {
  for (let attempt = 1; attempt <= 2; attempt++) {
    const left = finishBy - deps.now();
    if (left < 1000) return null;
    if (gatewayEnabled()) {
      let body: Record<string, unknown> | null = null;
      try {
        body = await callGateway<Record<string, unknown>>("/v1/sarvam/translate", {
          input: text,
          source_language_code: "auto",
          target_language_code: "en-IN",
          model: "mayura:v1",
          mode: "formal",
          numerals_format: "international",
        }, {
          signal: AbortSignal.timeout(Math.max(1, Math.min(TRANSLATE_TIMEOUT_MS, left))),
          headers: clinicId ? {"X-Clinic-Id": clinicId} : undefined,
        });
      } catch (err) {
        if (err instanceof GatewayError && (err.retryable || passing(err.status)) && attempt === 1) {
          await deps.sleep(POLL_INTERVAL_MS);
          continue;
        }
        return null;
      }
      const out = bounded(body?.translated_text, 4000);
      return out ? {text: out, language: bounded(body?.source_language_code, 20)} : null;
    }

    let res: Response;
    try {
      res = await send(deps, SARVAM_TRANSLATE_URL, {
        method: "POST",
        headers: {"api-subscription-key": key, "Content-Type": "application/json"},
        body: JSON.stringify({
          input: text,
          source_language_code: "auto",
          target_language_code: "en-IN",
          model: "mayura:v1",
          mode: "formal",
          numerals_format: "international",
        }),
      }, Math.min(TRANSLATE_TIMEOUT_MS, left));
    } catch (_) {
      return null;
    }
    if (res.ok) {
      const body = await res.json().catch(() => null) as Record<string, unknown> | null;
      const out = bounded(body?.translated_text, 4000);
      return out ? {text: out, language: bounded(body?.source_language_code, 20)} : null;
    }
    console.warn(`[scanExtract] translate refused: HTTP ${res.status}`);
    if (!passing(res.status) || attempt === 2) return null;
    await deps.sleep(POLL_INTERVAL_MS);
  }
  return null;
}

/**
 * Every field of [note] still in an Indian script, in English. A line Sarvam
 * couldn't translate stays as written and marks the note incomplete.
 */
async function translateNote(
  deps: ScanExtractDeps,
  key: string,
  clinicId: string,
  note: SessionNoteScanResult,
  finishBy: number,
): Promise<SessionNoteScanResult> {
  type Job = {text: string; put: (english: string) => void};
  const jobs: Job[] = [];
  const line = (get: () => string, put: (v: string) => void) => {
    const text = get();
    if (!INDIC.test(text)) return;
    const parts = chunks(text);
    const done: string[] = new Array(parts.length).fill("");
    parts.forEach((p, i) => jobs.push({text: p, put: (en) => {
      done[i] = en;
      if (done.every((d) => d !== "")) put(done.join(" "));
    }}));
  };
  for (const list of ["complaints", "examination", "diagnosis", "medicines", "tests", "advice"] as const) {
    note[list].forEach((_, i) => line(() => note[list][i], (v) => {
      note[list][i] = capitalised(v);
    }));
  }
  note.vitals.forEach((v) => {
    line(() => v.name, (en) => {
      v.name = capitalised(en);
    });
    line(() => v.value, (en) => {
      v.value = en;
    });
  });
  line(() => note.follow_up, (v) => {
    note.follow_up = capitalised(v);
  });
  line(() => note.explanation, (v) => {
    note.explanation = v;
  });
  note.note.split("\n").forEach((l, i, all) => line(() => l, (v) => {
    all[i] = v;
    note.note = all.join("\n");
  }));
  if (jobs.length === 0) return note;

  const languages = new Set<string>();
  let failed = 0;
  let next = 0;
  const worker = async () => {
    while (next < jobs.length) {
      const job = jobs[next++];
      const out = await translateOne(deps, key, clinicId, job.text, finishBy);
      if (!out) {
        failed++;
        continue;
      }
      if (out.language && out.language !== "en-IN") languages.add(out.language);
      job.put(out.text);
    }
  };
  await Promise.all(Array.from({length: Math.min(TRANSLATE_PARALLEL, jobs.length)}, worker));
  await recordApiUsage(clinicId, "sarvam", "session_note_translate",
    {count: jobs.length, ...(failed ? {error: true} : {})});
  note.translated_from = [...languages].sort();
  note.translation_incomplete = failed > 0;
  // An explanation not fully in English is not shown; one is written again.
  if (INDIC.test(note.explanation)) note.explanation = "";
  if (INDIC.test(note.note)) note.note = "";
  return note;
}

/** The English facts as a plain document, for Extract to write the note from. */
export function sessionNoteText(n: SessionNoteScanResult): string {
  const out = [`Session note${n.visit_date ? `, ${n.visit_date}` : ""}`, ""];
  const add = (title: string, items: string[]) => {
    if (items.length) out.push(`${title}: ${items.map((i) => i.replace(/[.\s]+$/, "")).join(". ")}.`);
  };
  add("Complaints", n.complaints);
  add("Vitals", n.vitals.map((v) => `${v.name} ${v.value}`));
  add("Examination", n.examination);
  add("Doctor's impression", n.diagnosis);
  add("Medicines", n.medicines);
  add("Tests advised", n.tests);
  add("Advice", n.advice);
  if (n.follow_up) add("Follow-up", [n.follow_up]);
  return out.join("\n");
}

export async function handleScanExtract(
  request: CallableRequest | {auth?: {uid?: string}; data?: unknown},
  deps: ScanExtractDeps = liveDeps,
): Promise<ScanExtractResult | SessionNoteScanResult> {
  if (!request.auth?.uid) {
    throw fail("unauthenticated", "Authentication required to read a scanned page.");
  }
  const data = (request.data ?? {}) as {
    clinicId?: unknown; imageBase64?: unknown; kind?: unknown; requestId?: unknown;
  };
  const clinicId = typeof data.clinicId === "string" ? data.clinicId : "";
  if (clinicId.includes("/")) throw fail("invalid-argument", "clinicId is invalid.");
  if (data.kind !== undefined && data.kind !== "page" && data.kind !== "session_note") {
    throw fail("invalid-argument", "kind is invalid.");
  }
  const caller = await loadCaller(request, clinicId);
  requirePerm(caller, "clinical.edit");

  const image = decodeJpeg(data.imageBase64);
  const key = gatewayEnabled() ? "" : deps.apiKey();
  if (!gatewayEnabled() && !key) {
    console.error("[scanExtract] SARVAM_API_KEY not configured");
    throw fail("failed-precondition", MSG.notConfigured);
  }

  // Optional: the app's id for this scan, kept when it retries, so a retry
  // of a page already paid for isn't charged twice (at most 3 free repeats).
  // The charge is bound to the image: its digest, computed here from the
  // decoded bytes, is part of the key, so another image under the same id is
  // a new charge. The kind is part of the digest.
  const requestId = typeof data.requestId === "string" && /^[A-Za-z0-9_-]{1,64}$/.test(data.requestId) ?
    data.requestId : undefined;
  if (data.requestId !== undefined && !requestId) throw fail("invalid-argument", "requestId is invalid.");

  // One credit for the page, whether it takes one Sarvam job or three. Taken
  // before Sarvam is called (no credit, no call) and given back if the page
  // couldn't be read.
  const feature = data.kind === "session_note" ? "session_note_scan" : "scan_extract";
  const charge: CreditCharge = await reserveScanCredit(
    clinicId, feature, requestId, requestId ? digestImages([image], feature) : undefined);
  let result: ScanExtractResult | SessionNoteScanResult;
  try {
    result = data.kind !== "session_note" ?
      await extractJob(deps, key, clinicId, pagePhoto(image), EXTRACT_SCHEMA, "", "scan_extract", cleanResult) :
      await readSessionNote(deps, key, clinicId, image);
  } catch (err) {
    await refundScanCredit(clinicId, charge, feature);
    throw err;
  }
  // The page is read: tell the clinic when the credits it used ran low.
  // Outside the try above so a notice can never refund a delivered read; it
  // never throws.
  if (charge.charged) await nudgeLowCredits(clinicId, deps.nudge);
  return result;
}

/**
 * A session note: Extract, then Translate.
 *
 * 1. Extract, side by side: the facts from the photo, and the write-up
 *    (explanation) from the photo.
 * 2. Translate: whatever is still in an Indian language (Sarvam's Extract
 *    leaves some lines as written) becomes English, the language detected
 *    by Sarvam Translate.
 * 3. Extract writes no explanation for a page not in English (tried: Marathi
 *    photos and text documents both come back empty), so then it writes the
 *    note again from the English facts as a text document, and that note is
 *    the explanation.
 */
async function readSessionNote(
  deps: ScanExtractDeps,
  key: string,
  clinicId: string,
  image: Buffer,
): Promise<SessionNoteScanResult> {
  const finishBy = deps.now() + SESSION_BUDGET_MS;
  const [facts, writeUp] = await Promise.allSettled([
    extractJob(deps, key, clinicId, pagePhoto(image), SESSION_NOTE_SCHEMA, "session_note", "session_note_scan",
      (r) => r, finishBy),
    extractJob(deps, key, clinicId, pagePhoto(image), SESSION_WRITEUP_SCHEMA, "session_writeup", "session_note_scan",
      (r) => r, finishBy),
  ]);
  // The facts are the reading; the explanation is shown only when it came.
  if (facts.status === "rejected") throw facts.reason;
  const note = await translateNote(
    deps, key, clinicId, cleanSessionNote(facts.value, writeUp.status === "fulfilled" ? writeUp.value : null),
    finishBy,
  );
  if (note.explanation || deps.now() + WRITEUP_MIN_MS > finishBy) return note;
  try {
    const text = Buffer.from(sessionNoteText(note), "utf8");
    const again = await extractJob(deps, key, clinicId, {bytes: text, type: "text/plain", name: "note.txt"},
      SESSION_WRITEUP_SCHEMA, "session_writeup_text", "session_note_scan", (r) => r, finishBy);
    const w = (again && typeof again === "object" ? again : {}) as Record<string, unknown>;
    const summary = bounded(w.summary, MAX_NOTE_LENGTH);
    const lines = boundedLines(w.note, MAX_NOTE_LENGTH);
    // Only English is shown as the explanation.
    const explanation = summary || lines.split(/\n|•/).map((l) => l.trim()).filter((l) => l !== "").join(" ");
    if (!INDIC.test(explanation)) {
      note.explanation = explanation;
      if (!note.note && !INDIC.test(lines)) note.note = lines;
    }
  } catch (_) {
    // The structured reading stands without an explanation.
  }
  return note;
}

/**
 * One Extract job seen through: the page sent with [schema], waited for, and
 * the result fetched and [clean]ed. The caller holds the page's credit.
 */
async function extractJob<T>(
  deps: ScanExtractDeps,
  key: string,
  clinicId: string,
  file: Upload,
  schema: object,
  tag: string,
  feature: string,
  clean: (raw: unknown) => T,
  finishBy?: number,
): Promise<T> {
  // The same page from the same clinic is the same job to Sarvam, so a retry
  // is not billed twice. [tag] keeps different schemas on one page apart
  // (empty for the original page reading, whose key is unchanged).
  const idempotencyKey = createHash("sha256").update(clinicId).update(tag).update(file.bytes).digest("hex");
  const deadline = Math.min(deps.now() + DEADLINE_MS, finishBy ?? Infinity);

  if (gatewayEnabled()) {
    const runGateway = async (jobKey: string): Promise<unknown> => {
      const form = new FormData();
      form.append("file", new Blob([new Uint8Array(file.bytes)], {type: file.type}), file.name);
      form.append("schema", JSON.stringify(schema));
      form.append("output_format", "json");
      form.append("mode", "basic");
      form.append("idempotency_key", jobKey);
      const reply = await callGateway<Record<string, unknown>>("/v1/sarvam/doc-ocr", null, {
        multipart: form,
        signal: AbortSignal.timeout(Math.max(1, deadline - deps.now())),
        headers: {
          "Idempotency-Key": jobKey,
          ...(clinicId ? {"X-Clinic-Id": clinicId} : {}),
        },
      });
      return reply && typeof reply === "object" && "result" in reply && reply.result !== undefined ?
        reply.result :
        reply;
    };

    try {
      let raw: unknown;
      try {
        raw = await runGateway(idempotencyKey);
      } catch (err) {
        if (err instanceof GatewayError && err.retryable && deadline - deps.now() > 2 * POLL_INTERVAL_MS) {
          raw = await runGateway(randomUUID());
        } else {
          throw err;
        }
      }
      const result = clean(raw);
      await recordApiUsage(clinicId, "sarvam", feature);
      return result;
    } catch (err) {
      await recordApiUsage(clinicId, "sarvam", feature, {error: true});
      if (err instanceof HttpsError) throw err;
      throw errorForGateway(err);
    }
  }

  const run = async (jobKey: string) => {
    const jobId = await submit(deps, key, jobKey, file, schema, deadline);
    const jobUrl = `${SARVAM_BASE_URL}/job/${encodeURIComponent(jobId)}`;
    const dead = await waitForJob(deps, key, jobUrl, deadline);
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
    const result = clean(await fetchResult(deps, key, job.jobUrl));
    await recordApiUsage(clinicId, "sarvam", feature);
    return result;
  } catch (err) {
    await recordApiUsage(clinicId, "sarvam", feature, {error: true});
    if (err instanceof HttpsError) throw err;
    console.error(`[scanExtract] unexpected ${(err as Error)?.name ?? "error"}`);
    throw fail("internal", MSG.failed);
  }
}

export const scanExtract = onCall(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [sarvamApiKeySecret, whatsappTokenSecret],
    timeoutSeconds: 90,
    // Each call holds a page of up to 5 MB, a few times over.
    memory: "512MiB",
    concurrency: 20,
  },
  (request) => handleScanExtract(request),
);

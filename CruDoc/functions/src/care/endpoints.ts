import {CallableRequest, HttpsError, onCall, onRequest} from "firebase-functions/v2/https";
import {DocumentData, DocumentReference, Timestamp} from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import {rejectSuperAdmin} from "../clinic-app-guard";
import {loadCaller, requirePerm} from "../clinic";
import {notify} from "../notify/guard";
import {localDateOf} from "../voice/schedule";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {getDb} from "../whatsapp/db";
import {switches} from "./switch";
import {linkSecret, newSalt, seal, SECRET, secretHash, unseal} from "./vault";

/**
 * The patient's care page: the exercises and treatments a physio chose to
 * send, on a web page only that patient has the link to.
 *
 * `care_pages/{patientId}` holds one page per patient (server only, see
 * firestore.rules). Every session sent is added to it, so the patient keeps
 * one link. It holds a copy of what was sent and nothing else from the record:
 * no findings, no surname, no phone number.
 *
 * What the patient sends back is kept beside it, sealed the same way: which
 * exercises they did on a day, how much it hurt, and which were too hard or
 * too easy. No free text. Anyone with the link can send it, so it is only ever
 * "reported by patient". The app reads it through careReports and keeps it in
 * the patient's record.
 */

const REGION = "asia-south1";
/**
 * Where the page lives (care_web, on Vercel). Once care.svayatta.in points at
 * the same Vercel project, put it here; links already sent keep working.
 */
export const CARE_PAGE_URL = "https://crudoc-care.vercel.app";
const CARE_ORIGINS = [CARE_PAGE_URL, "https://care.svayatta.in"];

/** A page nobody has sent anything to for this long closes. */
const KEEP_DAYS = 180;
const MAX_SESSIONS = 60;
const MAX_ITEMS = 40;
/** Days of answers kept here. The app has its own copy. */
const MAX_REPORT_DAYS = 60;
/** How often one link may send in an hour. */
const MAX_SENDS_PER_HOUR = 60;
/** The pain at which the page says to stop, when the physio set none. */
const STOP_AT = 7;

interface Exercise {
  exerciseId: string; name: string; sets: number; reps: number; hold: number; perDay: number;
}
type Treatment = Record<string, unknown>;
interface Session {date: string; exercises: Exercise[]; treatments: Treatment[]}
/** Health questions for the patient to answer; `at` tells one sending from the next. */
interface Ask {at: number; items: {id: string; label: string}[]}
interface Page {
  first: string; clinic: string; by: string; stopAt?: number; sessions: Record<string, Session>; health?: Ask;
}
/** What the patient answered. Anything they did not tick is false. */
interface HealthAnswers {answers: Record<string, boolean>; medicines: string; allergies: string}
/** One day, as the patient reported it. */
interface Report {done: string[]; pain: number | null; feel: Record<string, "hard" | "easy">}
type Reports = Record<string, Report>;

/** Text shown on the page: no markup, no line breaks. */
function plain(v: unknown, max: number): string {
  if (typeof v !== "string") return "";
  return v.replace(/&/g, " and ").replace(/'/g, "’").replace(/[<>"`\p{Cc}]/gu, " ")
    .replace(/\s+/g, " ").trim().slice(0, max);
}

const slug = (v: unknown): string =>
  typeof v === "string" && /^[A-Za-z0-9_.-]{1,80}$/.test(v) ? v : "";

const whole = (v: unknown, lo: number, hi: number): number =>
  Math.min(hi, Math.max(lo, Math.round(Number(v)) || lo));

function point(v: unknown): number[] | null {
  return Array.isArray(v) && v.length === 3 && v.every((n) => Number.isFinite(n)) ?
    v.map(Number) : null;
}

function exercises(v: unknown): Exercise[] {
  if (!Array.isArray(v)) return [];
  return v.slice(0, MAX_ITEMS).map((e) => ({
    exerciseId: slug(e?.exerciseId),
    name: plain(e?.name, 80),
    sets: whole(e?.sets, 1, 20),
    reps: whole(e?.reps, 1, 200),
    hold: whole(e?.hold, 0, 600),
    perDay: whole(e?.perDay, 1, 12),
  })).filter((e) => e.exerciseId && e.name);
}

function treatments(v: unknown): Treatment[] {
  if (!Array.isArray(v)) return [];
  return v.slice(0, MAX_ITEMS).map((t) => {
    const at = point(t?.at);
    const n = point(t?.n);
    return {
      id: slug(t?.id),
      name: plain(t?.name, 80),
      side: t?.side === "L" ? "L" : "R",
      area: slug(t?.area),
      place: plain(t?.place, 80),
      ...(at && n ? {at, n, part: slug(t?.part)} : {}),
    };
  }).filter((t) => t.id && t.name && (t.area || t.at));
}

function healthItems(v: unknown): Ask["items"] {
  if (!Array.isArray(v)) return [];
  return v.slice(0, MAX_ITEMS).map((h) => ({id: slug(h?.id), label: plain(h?.label, 80)}))
    .filter((h) => h.id && h.label);
}

export interface ShareResult {url: string | null}

/**
 * Adds one session, or health questions to answer, to the patient's page and
 * answers with the page's link, or with `stop: true` closes the page. Separate from onCall so tests can drive it.
 */
export async function shareCareSessionImpl(
  request: Pick<CallableRequest, "auth" | "data">,
  now: Date = new Date(),
): Promise<ShareResult> {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  rejectSuperAdmin(request as CallableRequest);

  const db = getDb();
  const me = (await db.collection("users").doc(uid).get()).data() ?? {};
  rejectSuperAdmin(request as CallableRequest, me);

  const data = (request.data || {}) as Record<string, unknown>;
  const patientId = slug(data.patientId);
  if (!patientId) throw new HttpsError("invalid-argument", "patientId is required.");
  const patient = (await db.collection("patients").doc(patientId).get()).data();
  if (!patient || patient.isDeleted === true ||
      typeof patient.doctorId !== "string" || !patient.doctorId) {
    // The app may have made this patient a moment ago, without a connection.
    throw new HttpsError("not-found", "This patient has not synced yet.");
  }
  const clinicId = patient.doctorId;
  requirePerm(await loadCaller(request, clinicId), "clinical.edit");

  const ref = db.collection("care_pages").doc(patientId);
  if (data.stop === true) {
    await ref.delete();
    return {url: null};
  }

  const key = slug(data.sessionKey);
  const date = typeof data.date === "string" && /^\d{4}-\d{2}-\d{2}$/.test(data.date) ? data.date : "";
  const session: Session = {
    date,
    exercises: exercises(data.exercises),
    treatments: treatments(data.treatments),
  };
  const ask = healthItems(data.health);
  if (!ask.length) {
    if (!key || !date) throw new HttpsError("invalid-argument", "sessionKey and date are required.");
    if (!session.exercises.length && !session.treatments.length) {
      throw new HttpsError("invalid-argument", "Choose something to send.");
    }
  }

  const salt = await db.runTransaction(async (tx) => {
    const old = (await tx.get(ref)).data();
    // A page of another clinic, or one that has closed, is never carried on.
    const live = old && old.doctorId === clinicId && old.expiresAt.toMillis() > now.getTime();
    const page = live ? unseal<Page>(clinicId, patientId, old.sealed) : null;
    const keep = page && live ? String(old.salt) : newSalt();
    const sessions = ask.length ? {...page?.sessions} : {...page?.sessions, [key]: session};
    const health = ask.length ? {at: now.getTime(), items: ask} : page?.health;
    const stopAt = data.stopAt === undefined ? page?.stopAt ?? STOP_AT : whole(data.stopAt, 1, 10);
    const newest = Object.entries(sessions)
      .sort((a, b) => b[1].date.localeCompare(a[1].date)).slice(0, MAX_SESSIONS);
    tx.set(ref, {
      doctorId: clinicId,
      salt: keep,
      secretHash: secretHash(linkSecret(clinicId, patientId, keep)),
      sealed: seal(clinicId, patientId, {
        first: plain(data.firstName, 40),
        clinic: plain(data.clinicName, 80),
        by: plain(data.doctorName, 80),
        stopAt,
        sessions: Object.fromEntries(newest),
        ...(health ? {health} : {}),
      } as Page),
      // Sending again must not lose what the patient sent back.
      ...(live && old.reports ? {reports: old.reports, reportedAt: old.reportedAt} : {}),
      ...(live && old.health ? {health: old.health, healthAt: old.healthAt} : {}),
      sentBy: uid,
      updatedAt: Timestamp.fromDate(now),
      expiresAt: Timestamp.fromMillis(now.getTime() + KEEP_DAYS * 86400000),
    });
    return keep;
  });
  // After the #, so it never reaches a web server's log or a link preview.
  return {url: `${CARE_PAGE_URL}/#${linkSecret(clinicId, patientId, salt)}`};
}

export const shareCareSession = onCall(
  {region: REGION, secrets: [patientKekPepperSecret]},
  (request) => shareCareSessionImpl(request),
);

interface Open {ref: DocumentReference; patientId: string; saved: DocumentData; page: Page}

/** The live page behind [secret], or null when there is none. */
async function openPage(secret: unknown, now: Date): Promise<Open | null> {
  if (typeof secret !== "string" || !SECRET.test(secret)) return null;
  const db = getDb();
  const found = await db.collection("care_pages")
    .where("secretHash", "==", secretHash(secret)).limit(1).get();
  const doc = found.docs[0];
  if (!doc) return null;
  const saved = doc.data();
  if (saved.expiresAt.toMillis() <= now.getTime()) {
    await doc.ref.delete();
    return null;
  }
  const patient = (await db.collection("patients").doc(doc.id).get()).data();
  if (!patient || patient.isDeleted === true || patient.doctorId !== saved.doctorId) return null;
  const page = unseal<Page>(saved.doctorId, doc.id, saved.sealed);
  return page ? {ref: doc.ref, patientId: doc.id, saved, page} : null;
}

/** Bound to its own use, so a page's seal never opens as answers. */
const reportsOf = (clinicId: string, patientId: string, sealed: unknown): Reports =>
  unseal<Reports>(clinicId, `${patientId}#reports`, sealed) ?? {};

const healthOf = (clinicId: string, patientId: string, sealed: unknown): HealthAnswers | null =>
  unseal<HealthAnswers>(clinicId, `${patientId}#health`, sealed);

/** The clinic's date, and the days either side a phone's clock may say. */
function daysNear(now: Date): string[] {
  return [-1, 0, 1].map((d) => localDateOf(new Date(now.getTime() + d * 86400000)));
}

/** What the page behind [secret] shows, or null when there is none. */
export async function readCarePage(secret: unknown, now: Date = new Date()): Promise<unknown | null> {
  const open = await openPage(secret, now);
  if (!open) return null;
  const {page, saved, patientId} = open;
  const reports = reportsOf(saved.doctorId, patientId, saved.reports);
  const asks = await switches.homeReports();
  return {
    first: page.first,
    clinic: page.clinic,
    by: page.by,
    stopAt: page.stopAt ?? STOP_AT,
    // The page shows Done and the pain question only when this says so.
    asks,
    // The answers never go back to the page: a link can be passed on.
    ...(asks && page.health ? {health: {
      items: page.health.items,
      sent: Boolean(saved.healthAt && saved.healthAt.toMillis() >= page.health.at),
    }} : {}),
    sessions: Object.values(page.sessions).sort((a, b) => b.date.localeCompare(a.date)),
    // Only the days that can still change, so the page can show what is ticked.
    reports: Object.fromEntries(daysNear(now).filter((d) => reports[d]).map((d) => [d, reports[d]])),
  };
}

/** One more change through this link, or an error when there were too many this hour. */
function counted(saved: DocumentData | undefined, now: Date): {hour: number; n: number} {
  if (!saved) throw new HttpsError("not-found", "closed");
  const hour = Math.floor(now.getTime() / 3600000);
  const sends = saved.sends?.hour === hour ? Number(saved.sends.n) : 0;
  if (sends >= MAX_SENDS_PER_HOUR) throw new HttpsError("resource-exhausted", "slow down");
  return {hour, n: sends + 1};
}

/** Keeps the patient's health answers, replacing any earlier ones. */
async function saveHealth(open: Open, body: Record<string, unknown>, now: Date): Promise<ReportResult> {
  const {page, patientId, ref} = open;
  const clinicId: string = open.saved.doctorId;
  if (!page.health) throw new HttpsError("invalid-argument", "health");
  const raw = body.health as Record<string, unknown>;
  if (!raw || typeof raw !== "object" || !Array.isArray(raw.has)) throw new HttpsError("invalid-argument", "health");
  const has = new Set(raw.has);
  const answers: HealthAnswers = {
    answers: Object.fromEntries(page.health.items.map((h) => [h.id, has.has(h.id)])),
    medicines: plain(raw.medicines, 500),
    allergies: plain(raw.allergies, 500),
  };
  await getDb().runTransaction(async (tx) => {
    const sends = counted((await tx.get(ref)).data(), now);
    tx.set(ref, {
      health: seal(clinicId, `${patientId}#health`, answers),
      healthAt: Timestamp.fromDate(now),
      sends,
    }, {merge: true});
  });
  return {ok: true, call: false};
}

export interface ReportResult {ok: boolean; call: boolean}

/**
 * Keeps one day of the patient's answers, replacing what that day held. Null
 * when the link opens nothing; an error for anything the page would not send.
 */
export async function saveCareReport(
  body: Record<string, unknown> | undefined, now: Date = new Date(),
): Promise<ReportResult | null> {
  const open = await openPage(body?.link, now);
  if (!open) return null;
  // Switched off while the page was open.
  if (!await switches.homeReports()) throw new HttpsError("failed-precondition", "off");
  if (body?.health !== undefined) return saveHealth(open, body, now);
  const {page, patientId, ref} = open;
  const clinicId: string = open.saved.doctorId;
  const day = String(body?.day ?? "");
  if (!daysNear(now).includes(day)) throw new HttpsError("invalid-argument", "day");

  const known = new Set(Object.values(page.sessions).flatMap((x) => x.exercises.map((e) => e.exerciseId)));
  const raw = Array.isArray(body?.done) ? body?.done as unknown[] : [];
  const done = [...new Set(raw.filter((id): id is string => typeof id === "string" && known.has(id)))];
  const pain = body?.pain ?? null;
  if (pain !== null && !(Number.isInteger(pain) && (pain as number) >= 0 && (pain as number) <= 10)) {
    throw new HttpsError("invalid-argument", "pain");
  }
  const said = body?.feel && typeof body.feel === "object" ? body.feel as Record<string, unknown> : {};
  const feel: Report["feel"] = {};
  for (const id of known) {
    const f = Object.prototype.hasOwnProperty.call(said, id) ? said[id] : null;
    if (f === "hard" || f === "easy") feel[id] = f;
  }
  const report: Report = {done, pain: pain as number | null, feel};

  await getDb().runTransaction(async (tx) => {
    const fresh = (await tx.get(ref)).data();
    const sends = counted(fresh, now);
    const reports = {...reportsOf(clinicId, patientId, fresh?.reports), [day]: report};
    const newest = Object.entries(reports).sort((a, b) => b[0].localeCompare(a[0])).slice(0, MAX_REPORT_DAYS);
    tx.set(ref, {
      reports: seal(clinicId, `${patientId}#reports`, Object.fromEntries(newest)),
      reportedAt: Timestamp.fromDate(now),
      sends,
    }, {merge: true});
  });

  const call = report.pain !== null && report.pain >= (page.stopAt ?? STOP_AT);
  if (call) {
    // Once a day for one patient, to whoever sent the exercises. No name: it
    // shows on a locked phone.
    await notify({
      uid: typeof open.saved.sentBy === "string" ? open.saved.sentBy : clinicId,
      key: `care_pain_${patientId}_${day}`,
      type: "care_pain",
      title: "A patient reported high pain",
      body: `Pain ${report.pain} of 10 after home exercises. Open CruDoc to see who.`,
      data: {patientId},
      queueIfHeld: true,
    }, now);
  }
  return {ok: true, call};
}

export interface PatientReports {
  patientId: string; stopAt: number; days: Reports; health?: HealthAnswers & {at: number};
}

/**
 * What patients of a clinic sent back, for the app to keep in their records.
 * With `patientId`, that patient only; with `since` (ms), only pages that
 * changed after it.
 */
export async function careReportsImpl(
  request: Pick<CallableRequest, "auth" | "data">, now: Date = new Date(),
): Promise<{now: number; patients: PatientReports[]}> {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  rejectSuperAdmin(request as CallableRequest);
  const db = getDb();
  const me = (await db.collection("users").doc(uid).get()).data() ?? {};
  rejectSuperAdmin(request as CallableRequest, me);

  const data = (request.data || {}) as Record<string, unknown>;
  const clinicId = slug(data.clinicId);
  const only = slug(data.patientId);
  const since = Number(data.since) || 0;
  const caller = await loadCaller(request, clinicId);
  requirePerm(caller, "clinical.view");
  // The same people who may open the patient (firestore.rules): only a doctor
  // is held to their own patients, and only where the clinic asks for it.
  const clinicRef = db.collection("clinics").doc(clinicId);
  const scoped = !caller.isOwner &&
    (await clinicRef.get()).data()?.clinicalAccessScope === "assigned" &&
    (await clinicRef.collection("members").doc(uid).get()).data()?.kind === "doctor";

  const docs = only ?
    [await db.collection("care_pages").doc(only).get()] :
    (await db.collection("care_pages").where("doctorId", "==", clinicId).get()).docs;
  const patients: PatientReports[] = [];
  for (const doc of docs) {
    const saved = doc.data();
    if (!saved || saved.doctorId !== clinicId || !(saved.reports || saved.health)) continue;
    if (Math.max(saved.reportedAt?.toMillis() ?? 0, saved.healthAt?.toMillis() ?? 0) <= since) continue;
    const patient = (await db.collection("patients").doc(doc.id).get()).data();
    if (!patient || patient.isDeleted === true || patient.doctorId !== clinicId) continue;
    const mine = patient.assignedDoctorUids;
    if (scoped && Array.isArray(mine) && mine.length && !mine.includes(uid)) continue;
    const health = healthOf(clinicId, doc.id, saved.health);
    patients.push({
      patientId: doc.id,
      stopAt: unseal<Page>(clinicId, doc.id, saved.sealed)?.stopAt ?? STOP_AT,
      days: reportsOf(clinicId, doc.id, saved.reports),
      ...(health ? {health: {...health, at: saved.healthAt.toMillis()}} : {}),
    });
  }
  return {now: now.getTime(), patients};
}

export const careReports = onCall(
  {region: REGION, secrets: [patientKekPepperSecret]},
  (request) => careReportsImpl(request),
);

/** The page asks for its contents here. Whoever holds the link may read it. */
export const carePage = onRequest(
  {region: REGION, secrets: [patientKekPepperSecret], cors: CARE_ORIGINS, maxInstances: 5},
  async (req, res) => {
    res.set("Cache-Control", "no-store");
    if (req.method !== "POST") {
      res.status(405).json({error: "method"});
      return;
    }
    try {
      const page = await readCarePage(req.body?.link);
      if (page) res.json(page);
      else res.status(404).json({error: "closed"});
    } catch (err) {
      logger.error("carePage failed", {message: String((err as Error)?.message ?? err)});
      res.status(500).json({error: "failed"});
    }
  },
);

/** The page sends what the patient ticked here. */
export const careReport = onRequest(
  {region: REGION, secrets: [patientKekPepperSecret], cors: CARE_ORIGINS, maxInstances: 5},
  async (req, res) => {
    res.set("Cache-Control", "no-store");
    if (req.method !== "POST") {
      res.status(405).json({error: "method"});
      return;
    }
    try {
      const saved = await saveCareReport(req.body);
      if (saved) res.json(saved);
      else res.status(404).json({error: "closed"});
    } catch (err) {
      const code = err instanceof HttpsError ? err.code : "";
      if (code === "invalid-argument") res.status(400).json({error: "bad"});
      else if (code === "failed-precondition") res.status(403).json({error: "off"});
      else if (code === "resource-exhausted") res.status(429).json({error: "slow"});
      else if (code === "not-found") res.status(404).json({error: "closed"});
      else {
        logger.error("careReport failed", {message: String((err as Error)?.message ?? err)});
        res.status(500).json({error: "failed"});
      }
    }
  },
);

import {CallableRequest, HttpsError, onCall, onRequest} from "firebase-functions/v2/https";
import {Timestamp} from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";
import {rejectSuperAdmin} from "../clinic-app-guard";
import {loadCaller, requirePerm} from "../clinic";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {getDb} from "../whatsapp/db";
import {linkSecret, newSalt, seal, SECRET, secretHash, unseal} from "./vault";

/**
 * The patient's care page: the exercises and treatments a physio chose to
 * send, on a web page only that patient has the link to.
 *
 * `care_pages/{patientId}` holds one page per patient (server only, see
 * firestore.rules). Every session sent is added to it, so the patient keeps
 * one link. It holds a copy of what was sent and nothing else from the record:
 * no findings, no surname, no phone number.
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

interface Exercise {
  exerciseId: string; name: string; sets: number; reps: number; hold: number; perDay: number;
}
type Treatment = Record<string, unknown>;
interface Session {date: string; exercises: Exercise[]; treatments: Treatment[]}
interface Page {first: string; clinic: string; by: string; sessions: Record<string, Session>}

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

export interface ShareResult {url: string | null}

/**
 * Adds one session to the patient's page and answers with the page's link, or
 * with `stop: true` closes the page. Separate from onCall so tests can drive it.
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
  if (!key || !date) throw new HttpsError("invalid-argument", "sessionKey and date are required.");
  if (!session.exercises.length && !session.treatments.length) {
    throw new HttpsError("invalid-argument", "Choose something to send.");
  }

  const salt = await db.runTransaction(async (tx) => {
    const old = (await tx.get(ref)).data();
    // A page of another clinic, or one that has closed, is never carried on.
    const live = old && old.doctorId === clinicId && old.expiresAt.toMillis() > now.getTime();
    const page = live ? unseal<Page>(clinicId, patientId, old.sealed) : null;
    const keep = page && live ? String(old.salt) : newSalt();
    const sessions = {...page?.sessions, [key]: session};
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
        sessions: Object.fromEntries(newest),
      } as Page),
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

/** What the page behind [secret] shows, or null when there is none. */
export async function readCarePage(secret: unknown, now: Date = new Date()): Promise<unknown | null> {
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
  if (!page) return null;
  return {
    first: page.first,
    clinic: page.clinic,
    by: page.by,
    sessions: Object.values(page.sessions).sort((a, b) => b.date.localeCompare(a.date)),
  };
}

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

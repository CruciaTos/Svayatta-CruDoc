import * as crypto from "crypto";
import {onRequest} from "firebase-functions/v2/https";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {getDb} from "../whatsapp/db";
import {exchangeCode, Profile, readUser, revokeTokens, toProfile}
  from "./client";
import {loadConfig, requests, sessionRef, settle} from "./store";
import {openSecret} from "./vault";

/**
 * The redirect_uri: DigiLocker sends the patient's browser here. The state
 * works once. Tokens live only for this request. The page shown is fixed
 * text, with nothing from the request in it.
 */

const STATE = /^([A-Za-z0-9]{1,64})-[0-9a-f]{64}$/;

const PAGES = {
  done: [200, "Done. You can return this phone to the desk."],
  denied: [200, "Nothing was shared. Please return this phone to the desk."],
  expired: [400, "This link has expired. Ask the desk for a new one."],
  invalid: [400, "This link can't be used. Ask the desk for a new one."],
  failed: [502, "Something went wrong. Please ask the desk to try again."],
} as const;

type Outcome = keyof typeof PAGES;

interface Session {
  clinicId: string;
  sealedVerifier: string;
  expiresAt: FirebaseFirestore.Timestamp;
}

function page(message: string): string {
  return "<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"utf-8\">" +
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" +
    "<title>CruDoc</title></head><body style=\"font-family:sans-serif;" +
    "text-align:center;padding:48px 24px;font-size:20px\">" +
    `<p>${message}</p></body></html>`;
}

/** Looks the session up by state and uses it up; null if there is none. */
async function claim(
  sessionId: string,
  state: string,
): Promise<Session | null> {
  const ref = sessionRef(sessionId);
  const given = crypto.createHash("sha256").update(state).digest();
  return getDb().runTransaction(async (tx) => {
    const data = (await tx.get(ref)).data();
    const stored = Buffer.from(String(data?.stateHash ?? ""), "hex");
    if (stored.length !== given.length ||
        !crypto.timingSafeEqual(stored, given)) {
      return null;
    }
    tx.delete(ref);
    return data as Session;
  });
}

/** Trades the code for the patient's details, then ends our access. */
async function fetchProfile(
  sessionId: string,
  session: Session,
  code: unknown,
): Promise<Profile | null> {
  const config = await loadConfig();
  const verifier = openSecret(sessionId, session.sealedVerifier);
  if (!config || !verifier || typeof code !== "string" ||
      !code || code.length > 2048) {
    return null;
  }
  const tokens = await exchangeCode(config, code, verifier);
  try {
    return toProfile(await readUser(tokens));
  } finally {
    await revokeTokens(config, tokens);
  }
}

async function handle(query: Record<string, unknown>): Promise<Outcome> {
  const state = typeof query.state === "string" ? query.state : "";
  const sessionId = STATE.exec(state)?.[1];
  if (!sessionId) return "invalid";
  const session = await claim(sessionId, state);
  if (!session) return "invalid";
  const {clinicId} = session;

  if (session.expiresAt.toMillis() <= Date.now()) {
    await settle(clinicId, sessionId, "expired");
    return "expired";
  }
  // The desk gave up: fetch nothing.
  const waiting = (await requests(clinicId).doc(sessionId).get()).data();
  if (waiting?.status !== "waiting") return "invalid";

  if (query.error !== undefined) {
    const denied = query.error === "access_denied";
    await settle(clinicId, sessionId, denied ? "denied" : "failed");
    return denied ? "denied" : "failed";
  }

  let profile: Profile | null = null;
  try {
    profile = await fetchProfile(sessionId, session, query.code);
  } catch (err) {
    console.error(`[DigiLocker] ${(err as Error).message}`);
  }
  if (!profile) {
    await settle(clinicId, sessionId, "failed");
    return "failed";
  }
  return await settle(clinicId, sessionId, "received", {profile}) ?
    "done" : "invalid";
}

export const digilockerCallback = onRequest(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [patientKekPepperSecret],
  },
  async (req, res) => {
    if (req.method !== "GET") {
      res.status(405).send("Method not allowed");
      return;
    }
    let outcome: Outcome;
    try {
      outcome = await handle(req.query as Record<string, unknown>);
    } catch (err) {
      console.error("[DigiLocker] callback failed", err);
      outcome = "failed";
    }
    const [status, message] = PAGES[outcome];
    res.set({
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "Content-Security-Policy":
        "default-src 'none'; style-src 'unsafe-inline'",
    });
    res.status(status).send(page(message));
  },
);

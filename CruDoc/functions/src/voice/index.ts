import {onRequest} from "firebase-functions/v2/https";
import {defineInt} from "firebase-functions/params";
import {voiceBotApiKeySecret} from "../appointments";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {isFromGateway} from "../gateway";
import {callEnded, sarvamWebhookSecret, webhookTokenMatches} from "./callEnded";
import {apiKeyMatches, CallContext, loadContext, VoiceError} from "./context";
import {
  book, callback, cancel, myAppointments, requireOpen, reschedule, session, slots,
} from "./routes";

/**
 * The booking API for the AI receptionist (Sarvam Voice Agents tools).
 *
 *   POST /voiceApi/<route>   header X-Api-Key, JSON body
 *
 * One function rather than one per route: each Cloud Function is its own
 * server that sleeps when idle, and waking one mid-call is a second or more
 * of silence on the phone. One function means one server to keep warm.
 *
 * Business refusals ("that slot is taken") come back as HTTP 200 with
 * `{ok: false, code, say}` so the agent reads `say` to the caller. Only a
 * crash is a 5xx, which the agent's "if it fails" text covers.
 *
 * docs/ai_receptionist_final_plan.md §4.4 has the contract.
 */

type Route = (ctx: CallContext) => Promise<Record<string, unknown>>;

const ROUTES: Record<string, Route> = {
  session,
  slots,
  book,
  my_appointments: myAppointments,
  cancel,
  reschedule,
  callback,
};

/**
 * Routes that change the diary. A crash in one may come after its write
 * landed, so the caller is never told it didn't happen; and each is safe to
 * repeat (the same booking, move or cancellation is never made twice).
 */
const WRITES = new Set(["book", "reschedule", "cancel"]);

const SAY_READ_FAILED =
  "Sorry, I can't reach the clinic diary right now. May I take a message for the clinic?";
const SAY_WRITE_UNCONFIRMED =
  "Sorry, I couldn't confirm that just now. Please check with the clinic " +
  "during clinic hours before you come in.";

/** "/my-appointments/" -> "my_appointments" */
export function routeName(path: string): string {
  const last = path.replace(/^\/+|\/+$/g, "").split("/").pop() ?? "";
  return last.replace(/-/g, "_").toLowerCase();
}

/**
 * Servers kept up even with no calls. 0 while testing (nothing is paid
 * when idle, but the first call after a quiet spell waits for a cold
 * start); 1 for real clinics. Set VOICE_MIN_INSTANCES=1 in
 * functions/.env.<project> and deploy with --force, which Firebase wants
 * because it raises the monthly bill.
 */
const voiceMinInstances = defineInt("VOICE_MIN_INSTANCES", {default: 0});

export const voiceApi = onRequest(
  {
    region: "asia-south1",
    // Sarvam calls this from outside Google Cloud, so the Cloud Run service
    // must allow unauthenticated calls; the API key and the webhook token are
    // the gate. That is set once on the service (Cloud Run → voiceapi →
    // Security → Allow public access), not here: `invoker: "public"` made
    // every deploy try to set it again, and the deploying account may not
    // hold the IAM role to, which failed the deploy.
    maxInstances: 20,
    // One server always up for real clinics: waking a cold one is seconds
    // of silence on the phone, longer than Sarvam's 8 s tool wait allows
    // after a quiet spell. See voiceMinInstances.
    minInstances: voiceMinInstances,
    timeoutSeconds: 30,
    memory: "512MiB",
    secrets: [voiceBotApiKeySecret, patientKekPepperSecret, sarvamWebhookSecret],
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({ok: false, code: "method_not_allowed"});
      return;
    }
    const name = routeName(req.path || "");
    const body = (req.body && typeof req.body === "object" ? req.body : {}) as Record<string, unknown>;
    const fromGateway = await isFromGateway(req);

    if (name === "call_ended") {
      if (!fromGateway && !webhookTokenMatches(req.query.token)) {
        res.status(401).json({ok: false, code: "unauthorized"});
        return;
      }
      try {
        res.status(200).json(await callEnded(body));
      } catch (err) {
        console.error("voiceApi call-ended failed:", (err as Error).message);
        // A 5xx makes Sarvam's delivery record "failed", so it can be retried.
        res.status(500).json({ok: false, code: "server_error"});
      }
      return;
    }

    // The key normally comes as the X-Api-Key header. Sarvam's tool editor
    // sent that header empty, or sent a secret's id instead of its value, so
    // the body may carry it as `api_key` instead. The editor can also add the
    // header twice (Auth plus Headers), which Node joins as "key, key"; each
    // copy is checked.
    const bodyKey = typeof body.api_key === "string" ? body.api_key : "";
    delete body.api_key;
    if (!fromGateway) {
      const provided = String(req.get("x-api-key") || bodyKey || "");
      if (!provided.split(",").some((part) => apiKeyMatches(part.trim()))) {
        // The shape of what arrived, never the value: enough to tell a missing,
        // doubled or truncated key from a wrong one.
        console.warn(
          `voiceApi ${name} unauthorized: x-api-key ${provided ? `length ${provided.length}` : "missing"}` +
          `${provided.includes(",") ? ", sent more than once" : ""}` +
          `${provided !== provided.trim() ? ", has surrounding whitespace" : ""}` +
          `; headers: ${Object.keys(req.headers).filter((h) => /key|auth/i.test(h)).join(" ") || "none"}`,
        );
        res.status(401).json({ok: false, code: "unauthorized"});
        return;
      }
    }

    const route = ROUTES[name];
    if (!route) {
      res.status(404).json({ok: false, code: "unknown_route"});
      return;
    }

    const started = Date.now();
    try {
      const ctx = await loadContext(body);
      if (name !== "session") await requireOpen(ctx);
      const reply = await route(ctx);
      res.status(200).json({ok: true, ...reply});
      console.log(`voiceApi ${name} ok in ${Date.now() - started} ms (line ${ctx.line.id})`);
    } catch (err) {
      if (err instanceof VoiceError) {
        res.status(200).json({ok: false, code: err.code, say: err.say, ...err.extra});
        console.log(`voiceApi ${name} refused ${err.code} in ${Date.now() - started} ms`);
        return;
      }
      console.error(`voiceApi ${name} failed:`, err);
      res.status(500).json({
        ok: false,
        code: "server_error",
        say: WRITES.has(name) ? SAY_WRITE_UNCONFIRMED : SAY_READ_FAILED,
      });
    }
  },
);

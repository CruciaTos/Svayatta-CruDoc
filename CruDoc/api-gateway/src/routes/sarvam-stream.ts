/**
 * wss /v1/sarvam/stt-stream: one utterance, relayed to Sarvam's realtime
 * speech-to-text, with the same protocol as the PC voice server's port 8766
 * (tool/voice_server/server.py), so the app's stream client works as is:
 *
 *   app → {"hints": "...", "mode": "dictation"|"", "context": "...",
 *          "style": "translit"|"translate"|""}   (first)
 *   app → binary 16 kHz mono PCM16 chunks
 *   app → {"event": "end"} when the utterance ends (closing instead cancels)
 *   ←    {"type": "partial", "text": "..."}
 *   ←    {"type": "final", "text": "...", "ms": 123}, then close
 *   ←    {"type": "error", "message": "..."}, then close
 *
 * Sign-in comes from the upgrade request's headers (Authorization,
 * X-Firebase-AppCheck, X-Clinic-Id). A browser can't set those on a
 * WebSocket, so the first message may carry them instead as "auth",
 * "appCheck" and "clinicId". Never in the URL: URLs end up in logs.
 */
import {FastifyInstance, FastifyRequest} from "fastify";
import WebSocket from "ws";

import {CallContext, GatewayDeps, admit, auditCall, header} from "../app";
import {GatewayError, notConfigured} from "../errors";
import {OperationPolicy, policyFor} from "../policy";
import {keyterms, prompt, speech} from "../sarvam-terms";

const KEY = "sarvam.stt-stream";
const OPEN_TIMEOUT_MS = 8_000;
const FIRST_MESSAGE_TIMEOUT_MS = 10_000;

function toBuffer(data: WebSocket.RawData): Buffer {
  if (Buffer.isBuffer(data)) return data;
  if (Array.isArray(data)) return Buffer.concat(data);
  return Buffer.from(data as ArrayBuffer);
}

function str(value: unknown): string {
  return typeof value === "string" ? value : "";
}

export function registerSarvamStream(app: FastifyInstance, deps: GatewayDeps): void {
  const policy = policyFor(KEY);
  app.get("/v1/sarvam/stt-stream", {websocket: true}, (client, req) => {
    relay(client, req, deps, policy);
  });
}

function relay(client: WebSocket, req: FastifyRequest, deps: GatewayDeps, policy: OperationPolicy): void {
  const now = deps.now ?? Date.now;
  let ctx: CallContext | null = null;
  let finished = false;
  let settings: Record<string, unknown> | null = null;
  let upstream: WebSocket | null = null;
  let ready = false;
  let ended: number | null = null;
  let bytesIn = 0;
  const pending: (Buffer | string)[] = [];
  const timers: NodeJS.Timeout[] = [];

  const sendClient = (msg: Record<string, unknown>) => {
    if (client.readyState !== WebSocket.OPEN) return;
    const text = JSON.stringify(msg);
    client.send(text);
    if (ctx) ctx.bytesOut += Buffer.byteLength(text);
  };

  const finish = (status: number, outcome: string, message?: string) => {
    if (finished) return;
    finished = true;
    timers.forEach(clearTimeout);
    if (message) sendClient({type: "error", message});
    if (client.readyState === WebSocket.OPEN) {
      client.close(status < 400 ? 1000 : status < 500 ? 1008 : 1011);
    }
    if (upstream && upstream.readyState === WebSocket.OPEN) {
      try {
        upstream.close();
      } catch {
        // already closing
      }
    } else if (upstream && upstream.readyState === WebSocket.CONNECTING) {
      upstream.terminate();
    }
    if (ctx) {
      ctx.outcome = outcome;
      req.gw = ctx;
      auditCall(deps, req, status, bytesIn);
    }
  };

  const fail = (e: unknown) => {
    const err = e instanceof GatewayError ? e : new GatewayError(500, "internal", "The gateway hit an error.", true);
    finish(err.status, err.code, err.message);
  };

  /** Audio and the "end" event, in the order the app sent them. */
  const forward = (msg: Buffer | string) => {
    if (!upstream || upstream.readyState !== WebSocket.OPEN) return;
    if (typeof msg !== "string") {
      upstream.send(JSON.stringify({event: "audio_input", audio: msg.toString("base64")}));
      return;
    }
    let event: unknown;
    try {
      event = (JSON.parse(msg) as {event?: unknown}).event;
    } catch {
      return;
    }
    if (event === "end") {
      ended = now();
      upstream.send(JSON.stringify({event: "speech_end"}));
    }
  };

  const start = async (cfg: Record<string, unknown>) => {
    try {
      const auth = header(req, "authorization") ?? (str(cfg.auth) ? `Bearer ${str(cfg.auth)}` : undefined);
      try {
        await admit(deps, req, KEY, {
          authorization: auth,
          appCheck: header(req, "x-firebase-appcheck") ?? (str(cfg.appCheck) || undefined),
          clinicId: header(req, "x-clinic-id") ?? (str(cfg.clinicId) || undefined),
        });
      } finally {
        // The audit record is written when the utterance ends, not when the
        // upgrade request finishes.
        ctx = req.gw;
        req.gw = null;
      }
      if (finished) return; // the app hung up while we checked
      if (!deps.sarvam.apiKey) throw notConfigured("Sarvam");

      timers.push(setTimeout(
        () => finish(504, "timeout", "The utterance went on too long."),
        policy.timeoutMs,
      ));

      const hints = str(cfg.hints);
      const mode = cfg.mode === "dictation" ? "dictation" : "";
      const {language, output} = speech(deps.sarvam, mode, str(cfg.style));
      const query = new URLSearchParams({
        model: deps.sarvam.model,
        language_code: language === "unknown" ? "auto" : language,
        // The app decides when an utterance starts and ends.
        endpointing: "manual",
        stream_type: mode === "dictation" ? "balanced" : "fast",
        prompt: prompt(hints, mode, str(cfg.context)),
        keyterms: JSON.stringify(keyterms(hints, mode)),
      });
      // English words in English letters ("dashboard दिखाओ"). Sarvam does this
      // for the final words only; partials come in the speaker's script.
      if (output) query.set("mode", output);
      const up = deps.sarvam.connect(`${deps.sarvam.wsUrl}?${query}`, {
        "api-subscription-key": deps.sarvam.apiKey,
      });
      upstream = up;
      let begun = false;
      timers.push(setTimeout(() => {
        if (!begun) finish(504, "timeout", "Sarvam took too long to start.");
      }, OPEN_TIMEOUT_MS));

      up.on("error", () => finish(502, "vendor_error", "Sarvam could not be reached."));
      up.on("close", () => finish(502, "vendor_error", "Sarvam closed the stream before the final."));
      up.on("message", (data) => {
        if (finished) return;
        let e: {event?: string; text?: string; is_fatal?: boolean};
        try {
          e = JSON.parse(toBuffer(data).toString("utf8"));
        } catch {
          return;
        }
        if (!begun) {
          if (e.event !== "session.begin") {
            finish(502, "vendor_error", "Sarvam did not start the session.");
            return;
          }
          begun = true;
          up.send(JSON.stringify({event: "speech_start"}));
          ready = true;
          // Audio that arrived while connecting, in order.
          for (const m of pending.splice(0)) forward(m);
          return;
        }
        if (e.event === "transcript.partial") {
          sendClient({type: "partial", text: e.text ?? ""});
        } else if (e.event === "transcript.final") {
          sendClient({type: "final", text: e.text ?? "", ms: ended ? now() - ended : 0});
          try {
            up.send(JSON.stringify({event: "end"}));
          } catch {
            // closing anyway
          }
          finish(101, "ok");
        } else if (e.event === "error" && e.is_fatal) {
          // Sarvam's message is not passed on: keep error text free of speech.
          finish(502, "vendor_error", "Sarvam reported an error.");
        }
      });
    } catch (e) {
      fail(e);
    }
  };

  timers.push(setTimeout(() => {
    if (!settings) finish(400, "bad_request", "Send the settings message first.");
  }, FIRST_MESSAGE_TIMEOUT_MS));

  client.on("message", (data, isBinary) => {
    if (finished) return;
    const buf = toBuffer(data);
    if (!settings) {
      if (isBinary) {
        finish(400, "bad_request", "Send the settings message before any audio.");
        return;
      }
      try {
        const parsed = JSON.parse(buf.toString("utf8"));
        settings = parsed && typeof parsed === "object" ? parsed : {};
      } catch {
        finish(400, "bad_request", "The settings message isn't JSON.");
        return;
      }
      void start(settings as Record<string, unknown>);
      return;
    }
    if (isBinary) {
      bytesIn += buf.length;
      if (bytesIn > policy.maxBytes) {
        finish(413, "too_large", "The utterance is too long.");
        return;
      }
    }
    const msg = isBinary ? buf : buf.toString("utf8");
    if (ready) forward(msg);
    else pending.push(msg);
  });

  // The app hung up without "end": the utterance was dropped.
  client.on("close", () => finish(499, "cancelled"));
}

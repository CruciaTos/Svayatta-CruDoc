import { createHash } from "node:crypto";
import http from "node:http";
import { performance } from "node:perf_hooks";
import admin from "firebase-admin";
import WebSocket, { RawData, WebSocketServer } from "ws";

import { createFormHandler } from "./form";

const PORT = Number(process.env.PORT || 8080);
const SARVAM_WS = "wss://api.sarvam.ai/speech-to-text-realtime/ws";
const SARVAM_MODEL = (process.env.SARVAM_STT_MODEL || "saaras:v4").trim();
/** Dictation: a consultation being written down. */
const SARVAM_LANGUAGE = (process.env.SARVAM_LANGUAGE || "en-IN").trim();
/** Spoken commands: "unknown" hears any language, or a mix. */
const SARVAM_COMMAND_LANGUAGE = (process.env.SARVAM_COMMAND_LANGUAGE || "unknown").trim();
/** Reads a spoken sentence into a form's fields. */
const SARVAM_FORM_MODEL = (process.env.SARVAM_FORM_MODEL || "sarvam-105b-conversations").trim();
const SAMPLE_RATE = 16000;
const BYTES_PER_SECOND = SAMPLE_RATE * 2;
const AUTH_TIMEOUT_MS = 5000;
const SESSION_CAP_MS = 60_000;
const SARVAM_CONNECT_TIMEOUT_MS = 8000;
const MAX_PAYLOAD_BYTES = 1024 * 1024;
const CLOSE_UNAUTHORIZED = 4401;

const COMMAND_TERMS = [
  "add patient",
  "appointment",
  "reschedule",
  "start consultation",
  "call next patient",
  "mark done",
  "date of birth",
  "allergic to",
  "inventory",
  "record payment",
  "expense",
  "invoice",
  "tablets",
  "capsules",
  "expiry",
  "batch number",
];

const DICTATION_TERMS = [
  "pain score",
  "range of motion",
  "physiotherapy",
  "diagnosis",
  "follow-up",
  "remedy",
  "potency",
  "exercises",
];

interface StreamConfig {
  hints: string;
  mode: string;
  context: string;
  style: string;
}

interface PendingFrame {
  data: Buffer;
  isBinary: boolean;
}

type SessionState = "auth" | "config" | "connecting" | "streaming" | "closed";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

/** Builds up to 50 Sarvam keyterms with patient names prioritized first. */
function buildKeyterms(hints: string, mode: string): string[] {
  const terms = mode === "dictation" ? DICTATION_TERMS : COMMAND_TERMS;
  const rawNames = hints
    .split(",")
    .map((n) => n.trim().slice(0, 64))
    .filter((n) => n.length > 0);
  const uniqueNames = Array.from(new Set(rawNames)).slice(0, 50 - terms.length);
  return Array.from(new Set([...uniqueNames, ...terms])).slice(0, 50);
}

/** Builds the Sarvam steering prompt matching tool/voice_server/server.py. */
function buildPrompt(hints: string, mode: string, context: string): string {
  const names = hints ? ` Patients: ${hints}.` : "";
  if (mode === "dictation") {
    const tail = context ? ` ${context.slice(-300)}` : "";
    return (
      "A doctor's consultation with a patient: complaints, pain score, " +
      "duration, history, examination, range of motion, diagnosis, " +
      "advice, exercises, remedy, potency, follow-up." +
      names +
      tail
    );
  }
  return (
    "Doctor's voice commands in a clinic app: add patient, book an " +
    "appointment, reschedule, move, open, go to schedule, confirm, " +
    "cancel, start session, start consultation, call next patient, " +
    "mark done, paid, record payment, record expense, new invoice, " +
    "add item to inventory, tablets, capsules, expiry, batch. Date of " +
    "birth, mobile, email, allergic to." +
    names
  );
}

function toBuffer(data: RawData): Buffer {
  if (Buffer.isBuffer(data)) return data;
  if (Array.isArray(data)) return Buffer.concat(data);
  return Buffer.from(data);
}

function hashUid(uid: string): string {
  return createHash("sha256").update(uid).digest("hex").slice(0, 12);
}

function parseJsonObject(buf: Buffer): Record<string, unknown> | null {
  try {
    const parsed: unknown = JSON.parse(buf.toString("utf8"));
    return parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)
      ? (parsed as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

/** Handles one WebSocket voice utterance session from auth to Sarvam relay. */
function handleConnection(client: WebSocket): void {
  let state: SessionState = "auth";
  let authInFlight = false;
  let uidHash = "unauthenticated";
  let pcmBytes = 0;
  let endedAt: number | null = null;
  let closeReason = "closed";
  let logged = false;
  let up: WebSocket | null = null;
  const pending: PendingFrame[] = [];

  const logSessionOnce = (): void => {
    if (logged) return;
    logged = true;
    const seconds = (pcmBytes / BYTES_PER_SECOND).toFixed(2);
    console.log(`[voice-relay] uid=${uidHash} audio_s=${seconds} status=${closeReason}`);
  };

  const sendClient = (payload: Record<string, unknown>): void => {
    if (client.readyState === WebSocket.OPEN) {
      client.send(JSON.stringify(payload));
    }
  };

  const shutdown = (reason: string, code = 1000, errorMessage?: string): void => {
    if (state === "closed") return;
    state = "closed";
    closeReason = reason;
    clearTimeout(authTimer);
    clearTimeout(sessionTimer);
    if (errorMessage) {
      sendClient({ type: "error", message: errorMessage.slice(0, 200) });
    }
    if (up && (up.readyState === WebSocket.OPEN || up.readyState === WebSocket.CONNECTING)) {
      up.close();
    }
    if (client.readyState === WebSocket.OPEN || client.readyState === WebSocket.CONNECTING) {
      client.close(code, reason.slice(0, 120));
    }
    logSessionOnce();
  };

  const authTimer = setTimeout(() => {
    if (state === "auth") {
      shutdown("auth_timeout", CLOSE_UNAUTHORIZED);
    }
  }, AUTH_TIMEOUT_MS);

  const sessionTimer = setTimeout(() => {
    shutdown("session_cap", 1000, "session limit reached");
  }, SESSION_CAP_MS);

  const forwardToSarvam = (frame: PendingFrame): void => {
    if (!up || up.readyState !== WebSocket.OPEN || state !== "streaming") return;
    if (frame.isBinary) {
      pcmBytes += frame.data.length;
      up.send(JSON.stringify({ event: "audio_input", audio: frame.data.toString("base64") }));
      return;
    }
    const msg = parseJsonObject(frame.data);
    if (msg?.event === "end") {
      endedAt = performance.now();
      up.send(JSON.stringify({ event: "speech_end" }));
    }
  };

  const connectSarvam = (cfg: StreamConfig): void => {
    const sarvamKey = (process.env.SARVAM_API_KEY || "").trim();
    if (!sarvamKey) {
      shutdown("missing_api_key", 1011, "SARVAM_API_KEY not configured");
      return;
    }

    const dictation = cfg.mode === "dictation";
    // The doctor's choice of how it is written, in whatever language was
    // spoken: "translit" (English letters) or "translate" (English).
    const v4 = SARVAM_MODEL.startsWith("saaras:v4");
    const styled = v4 && (cfg.style === "translit" || cfg.style === "translate");
    const language = styled ? "unknown" : dictation ? SARVAM_LANGUAGE : SARVAM_COMMAND_LANGUAGE;
    const params = new URLSearchParams({
      model: SARVAM_MODEL,
      language_code: language === "unknown" ? "auto" : language,
      endpointing: "manual",
      stream_type: cfg.mode === "dictation" ? "balanced" : "fast",
      prompt: buildPrompt(cfg.hints, cfg.mode, cfg.context),
      keyterms: JSON.stringify(buildKeyterms(cfg.hints, cfg.mode)),
    });
    // English words in English letters ("dashboard दिखाओ"), final words only.
    if (styled) params.set("mode", cfg.style);
    else if (!dictation && v4) params.set("mode", "codemix");

    const upstream = new WebSocket(`${SARVAM_WS}?${params.toString()}`, {
      headers: { "api-subscription-key": sarvamKey },
      handshakeTimeout: SARVAM_CONNECT_TIMEOUT_MS,
    });
    up = upstream;
    let began = false;
    let finished = false;

    upstream.on("message", (raw: RawData, isBinary: boolean) => {
      if (state === "closed" || isBinary) return;
      const evt = parseJsonObject(toBuffer(raw));
      if (!evt) return;

      if (!began) {
        if (evt.event !== "session.begin") {
          shutdown("unexpected_begin", 1011, "unexpected first event");
          return;
        }
        began = true;
        upstream.send(JSON.stringify({ event: "speech_start" }));
        state = "streaming";
        while (pending.length > 0 && state === "streaming") {
          const next = pending.shift();
          if (next) forwardToSarvam(next);
        }
        return;
      }

      switch (evt.event) {
        case "transcript.partial":
          sendClient({ type: "partial", text: typeof evt.text === "string" ? evt.text : "" });
          break;
        case "transcript.final": {
          finished = true;
          const ms = endedAt !== null ? Math.round(performance.now() - endedAt) : 0;
          sendClient({
            type: "final",
            text: typeof evt.text === "string" ? evt.text : "",
            ms,
          });
          if (upstream.readyState === WebSocket.OPEN) {
            upstream.send(JSON.stringify({ event: "end" }));
          }
          shutdown("completed", 1000);
          break;
        }
        case "error":
          if (evt.is_fatal) {
            const msg = typeof evt.message === "string" ? evt.message : "stream error";
            shutdown("sarvam_fatal", 1011, msg);
          }
          break;
      }
    });

    upstream.on("close", () => {
      if (!finished && state !== "closed") {
        shutdown("sarvam_closed", 1011, "Sarvam closed the stream before the final");
      }
    });

    upstream.on("error", (err: Error) => {
      if (state !== "closed") {
        shutdown("sarvam_error", 1011, err.message || "Sarvam connection failed");
      }
    });
  };

  const processFrame = (frame: PendingFrame): void => {
    if (state === "closed") return;
    if (state === "config") {
      if (frame.isBinary) {
        shutdown("invalid_config", 1002, "expected config JSON");
        return;
      }
      const cfg = parseJsonObject(frame.data);
      if (!cfg) {
        shutdown("invalid_config", 1002, "invalid config JSON");
        return;
      }
      state = "connecting";
      connectSarvam({
        hints: typeof cfg.hints === "string" ? cfg.hints : "",
        mode: typeof cfg.mode === "string" ? cfg.mode : "",
        context: typeof cfg.context === "string" ? cfg.context : "",
        style: typeof cfg.style === "string" ? cfg.style : "",
      });
      return;
    }
    if (state === "connecting") {
      pending.push(frame);
      return;
    }
    if (state === "streaming") {
      forwardToSarvam(frame);
    }
  };

  const handleAuthFrame = async (frame: PendingFrame): Promise<void> => {
    if (frame.isBinary) {
      shutdown("auth_invalid", CLOSE_UNAUTHORIZED);
      return;
    }
    const payload = parseJsonObject(frame.data);
    const token = typeof payload?.token === "string" ? payload.token.trim() : "";
    if (payload?.type !== "auth" || !token) {
      shutdown("auth_invalid", CLOSE_UNAUTHORIZED);
      return;
    }
    try {
      const decoded = await admin.auth().verifyIdToken(token);
      if (state !== "auth") return;
      clearTimeout(authTimer);
      uidHash = hashUid(decoded.uid);
      state = "config";
      while (pending.length > 0 && (state === "config" || state === "connecting" || state === "streaming")) {
        const next = pending.shift();
        if (next) processFrame(next);
      }
    } catch {
      shutdown("auth_failed", CLOSE_UNAUTHORIZED);
    }
  };

  client.on("message", (raw: RawData, isBinary: boolean) => {
    if (state === "closed") return;
    const frame: PendingFrame = { data: toBuffer(raw), isBinary };
    if (state === "auth") {
      if (authInFlight) {
        pending.push(frame);
        return;
      }
      authInFlight = true;
      void handleAuthFrame(frame);
      return;
    }
    processFrame(frame);
  });

  client.on("close", () => {
    if (state !== "closed") {
      shutdown("client_closed", 1000);
    }
  });

  client.on("error", () => {
    if (state !== "closed") {
      shutdown("client_error", 1011);
    }
  });
}

const handleForm = createFormHandler({
  verify: async (token) => (await admin.auth().verifyIdToken(token)).uid,
  apiKey: () => (process.env.SARVAM_API_KEY || "").trim(),
  model: SARVAM_FORM_MODEL,
  fetch,
  log: (uid, status, ms) => console.log(`[voice-relay] form uid=${hashUid(uid)} status=${status} ms=${ms}`),
});

const server = http.createServer((req, res) => {
  if (req.method === "POST" && req.url === "/form") {
    void handleForm(req, res);
    return;
  }
  if (req.method === "GET" && (req.url === "/" || req.url === "/health")) {
    const body = JSON.stringify({ ok: true });
    res.writeHead(200, {
      "Content-Type": "application/json",
      "Content-Length": Buffer.byteLength(body),
    });
    res.end(body);
    return;
  }
  res.writeHead(404);
  res.end();
});

const wss = new WebSocketServer({
  server,
  maxPayload: MAX_PAYLOAD_BYTES,
});

wss.on("connection", handleConnection);

server.listen(PORT, () => {
  if (!(process.env.SARVAM_API_KEY || "").trim()) {
    console.warn("[voice-relay] warning: SARVAM_API_KEY is not set");
  }
  console.log(`[voice-relay] listening on :${PORT}`);
});

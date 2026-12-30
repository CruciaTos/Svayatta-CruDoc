/**
 * The Svayatta API gateway. Every request to an outside vendor goes
 * app/backend → here → vendor. This file wires the guard (kill switch,
 * caller check, rate limit), the audit log and the error shape around the
 * vendor routes; the routes live in ./routes.
 */
import Fastify, {FastifyInstance, FastifyReply, FastifyRequest} from "fastify";
import websocket from "@fastify/websocket";
import type WebSocket from "ws";

import {AuditSink} from "./audit";
import {Authenticator, Caller} from "./auth";
import {GatewayError, disabled, tooLarge} from "./errors";
import {RateLimiter} from "./limits";
import {OperationPolicy, policyFor} from "./policy";
import {Switches} from "./switches";
import {VendorEnv} from "./connectors";
import {registerGemini} from "./routes/gemini";
import {HookConfig, HookDedupe, registerHooks} from "./routes/hooks";
import {registerRelay} from "./routes/relay";
import {registerSarvam} from "./routes/sarvam";
import {registerSarvamForm} from "./routes/sarvam-form";
import {registerSarvamStream} from "./routes/sarvam-stream";

export interface SarvamConfig {
  apiKey: string;
  model: string;
  /** Dictation: a consultation being written down. */
  language: string;
  /** Spoken commands: "unknown" hears any language, or a mix. */
  commandLanguage: string;
  restUrl: string;
  wsUrl: string;
  /** Chat model that reads spoken words into forms. */
  chatUrl: string;
  formModel: string;
  /** Opens the upstream realtime socket; replaced in tests. */
  connect(url: string, headers: Record<string, string>): WebSocket;
}

export interface GeminiConfig {
  apiKey: string;
  baseUrl: string;
  models: string[];
}

export interface GatewayDeps {
  auth: Authenticator;
  switches: Switches;
  limiter: RateLimiter;
  audit: AuditSink;
  sarvam: SarvamConfig;
  gemini: GeminiConfig;
  /** Keys and lookups for the relay connectors (WhatsApp, Google, ABDM, …). */
  vendors: VendorEnv;
  hooks: HookConfig;
  hookDedupe: HookDedupe;
  fetch: typeof fetch;
  /** Browser origins allowed to call (Flutter web, Super Admin). */
  corsOrigins: string[];
  now?: () => number;
  logger?: boolean;
}

/** What the guard learned about one request, for the audit record. */
export interface CallContext {
  policy: OperationPolicy;
  start: number;
  caller: Caller | null;
  bytesOut: number;
  outcome: string;
  model?: string;
  /** Set when the body's identifiers were masked on the way out; "partial" when pictures or audio went unmasked. */
  masked?: boolean | "partial";
}

declare module "fastify" {
  interface FastifyRequest {
    gw: CallContext | null;
  }
}

const ALLOWED_HEADERS = [
  "authorization", "content-type", "x-firebase-appcheck", "x-clinic-id",
  "x-hints", "x-mode", "x-context", "x-relay-method", "x-relay-params",
  "x-vendor-authorization", "x-goog-fieldmask",
].join(", ");

export function header(req: FastifyRequest, name: string): string | undefined {
  const v = req.headers[name];
  return Array.isArray(v) ? v[0] : v;
}

/**
 * Lets a request through to a vendor operation, or throws: the switch must
 * be on, the caller signed in and allowed, and under the rate limit.
 */
export async function admit(
  deps: GatewayDeps,
  req: FastifyRequest,
  key: string,
  creds?: {authorization?: string; appCheck?: string; clinicId?: string},
): Promise<Caller> {
  const policy = policyFor(key);
  const now = deps.now ?? Date.now;
  req.gw = {policy, start: now(), caller: null, bytesOut: 0, outcome: "ok"};
  if (!deps.switches.isOn(policy.vendor, policy.op)) throw disabled(policy.vendor, policy.op);
  const caller = await deps.auth.authenticate(
    creds ?? {
      authorization: header(req, "authorization"),
      appCheck: header(req, "x-firebase-appcheck"),
      clinicId: header(req, "x-clinic-id"),
    },
    policy,
  );
  req.gw.caller = caller;
  deps.limiter.take(key, caller.uid, caller.clinicId, policy.rate);
  return caller;
}

export function auditCall(deps: GatewayDeps, req: FastifyRequest, status: number, bytesIn: number): void {
  const gw = req.gw;
  if (!gw) return;
  req.gw = null; // one record per call
  const now = deps.now ?? Date.now;
  deps.audit.write({
    at: new Date(gw.start),
    vendor: gw.policy.vendor,
    op: gw.policy.op,
    callerKind: gw.caller?.kind ?? "unknown",
    uid: gw.caller?.uid ?? null,
    clinicId: gw.caller?.clinicId ?? null,
    status,
    outcome: gw.outcome,
    latencyMs: now() - gw.start,
    bytesIn,
    bytesOut: gw.bytesOut,
    appCheck: gw.caller?.appCheck ?? null,
    ...(gw.model ? {model: gw.model} : {}),
    ...(gw.masked ? {masked: gw.masked} : {}),
  });
}

export function sendError(reply: FastifyReply, req: FastifyRequest, err: GatewayError): FastifyReply {
  if (req.gw) req.gw.outcome = err.code;
  // Tells a relay caller this answer is the gateway's, not the vendor's.
  reply.header("x-gateway-error", "1");
  return reply.code(err.status).type("application/json").send(err.toBody());
}

export async function buildApp(deps: GatewayDeps): Promise<FastifyInstance> {
  const app = Fastify({
    logger: deps.logger ?? false,
    // The default; routes raise it to their own policy's limit.
    bodyLimit: 1_000_000,
    trustProxy: true,
  });
  app.decorateRequest("gw", null);

  // Audio arrives as raw PCM.
  app.addContentTypeParser(
    ["application/octet-stream", "audio/pcm", "audio/l16"],
    {parseAs: "buffer"},
    (_req, body, done) => done(null, body),
  );

  // CORS for browser callers, limited to our own origins.
  app.addHook("onRequest", async (req, reply) => {
    const origin = header(req, "origin");
    if (origin && deps.corsOrigins.includes(origin)) {
      reply.header("Access-Control-Allow-Origin", origin);
      reply.header("Vary", "Origin");
      if (req.method === "OPTIONS") {
        reply.header("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
        reply.header("Access-Control-Expose-Headers", "x-gateway-error, x-gateway-relay");
        reply.header("Access-Control-Allow-Headers", ALLOWED_HEADERS);
        reply.header("Access-Control-Max-Age", "3600");
        return reply.code(204).send();
      }
    } else if (req.method === "OPTIONS") {
      return reply.code(403).send({error: "forbidden", message: "Origin not allowed.", retryable: false});
    }
    return undefined;
  });

  app.addHook("onResponse", async (req, reply) => {
    if (!req.gw) return;
    const bytesIn = Number(header(req, "content-length") ?? 0) || 0;
    auditCall(deps, req, reply.statusCode, bytesIn);
  });

  app.setErrorHandler((err: unknown, req, reply) => {
    if (err instanceof GatewayError) return sendError(reply, req, err);
    const e = err as {code?: string; statusCode?: number};
    if (e.code === "FST_ERR_CTP_BODY_TOO_LARGE") {
      return sendError(reply, req, tooLarge(req.gw?.policy.maxBytes ?? 1_000_000));
    }
    if (e.statusCode && e.statusCode >= 400 && e.statusCode < 500) {
      return sendError(reply, req, new GatewayError(e.statusCode, "bad_request", "The request could not be read."));
    }
    req.log.error(err);
    return sendError(reply, req, new GatewayError(500, "internal", "The gateway hit an error.", true));
  });

  app.setNotFoundHandler((_req, reply) =>
    reply.code(404).send({error: "not_found", message: "No such gateway route.", retryable: false}),
  );

  app.get("/healthz", async () => ({ok: true}));

  await app.register(websocket, {options: {maxPayload: 256 * 1024}});
  registerSarvam(app, deps);
  registerSarvamStream(app, deps);
  registerSarvamForm(app, deps);
  registerGemini(app, deps);
  registerRelay(app, deps);
  registerHooks(app, deps);
  return app;
}

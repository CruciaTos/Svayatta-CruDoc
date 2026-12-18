/**
 * Inbound webhooks: vendors post to the gateway, which checks the sender,
 * drops replays, and passes the request on, byte for byte with its signature
 * headers, to the function that handles it today (which checks again).
 *
 *   GET  /hooks/whatsapp                         Meta's subscription handshake
 *   POST /hooks/whatsapp                         X-Hub-Signature-256 (app secret)
 *   POST /hooks/sarvam/call-ended?token=…        the shared webhook token
 *   POST /hooks/youpi                            X-Gateway-Signature (HMAC)
 *   POST /hooks/abdm/{key}/api/v3/hip/patient/share   the callback key + ABDM's bearer
 *   POST /hooks/razorpay?clinic={id}             X-Razorpay-Signature (HMAC-SHA256, hex)
 *
 * A replay (the same vendor and body again) is answered 200 without being
 * passed on, once the first copy was handled.
 */
import crypto from "node:crypto";
import {FastifyInstance, FastifyReply, FastifyRequest} from "fastify";

import {GatewayDeps, header, sendError} from "../app";
import {GatewayError, disabled, forbidden, notConfigured, unauthenticated, vendorError} from "../errors";
import {policyFor} from "../policy";

export interface HookConfig {
  /** Where today's handlers live, e.g. https://asia-south1-<project>.cloudfunctions.net */
  functionsBase: string;
  whatsappAppSecret: string;
  whatsappVerifyToken: string;
  sarvamWebhookSecret: string;
  youpiWebhookSecret: string;
  abdmCallbackKey: string;
  /**
   * Razorpay signs each clinic's webhook with that clinic's own secret, which
   * is sealed in Firestore and opened only by the functions. If one shared
   * secret is set here (an account-level webhook), the gateway verifies the
   * signature itself; if it is empty, the gateway checks only that a
   * well-formed signature is present and the functions verify it against the
   * clinic's secret.
   */
  razorpayWebhookSecret: string;
}

export interface HookDedupe {
  seen(id: string): Promise<boolean>;
  /** Called once the handler accepted it. */
  mark(id: string): Promise<void>;
}

export class MemoryHookDedupe implements HookDedupe {
  private ids = new Set<string>();
  async seen(id: string): Promise<boolean> {
    return this.ids.has(id);
  }
  async mark(id: string): Promise<void> {
    this.ids.add(id);
  }
}

function same(a: string, b: string): boolean {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && crypto.timingSafeEqual(x, y);
}

function hmacOk(secret: string, raw: Buffer, given: string | undefined): boolean {
  if (!given || !given.startsWith("sha256=")) return false;
  const expected = "sha256=" + crypto.createHmac("sha256", secret).update(raw).digest("hex");
  return same(given, expected);
}

export function registerHooks(app: FastifyInstance, deps: GatewayDeps): void {
  const cfg = deps.hooks;
  const now = deps.now ?? Date.now;

  /** Checks the switch, opens the audit record, and returns the raw body. */
  const begin = (req: FastifyRequest, vendor: string): Buffer => {
    const policy = policyFor(`${vendor}.hook`);
    req.gw = {policy, start: now(), caller: null, bytesOut: 0, outcome: "ok"};
    if (!deps.switches.isOn(vendor, "hook")) throw disabled(vendor, "hook");
    return Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
  };

  const forward = async (
    req: FastifyRequest,
    reply: FastifyReply,
    vendor: string,
    raw: Buffer,
    target: string,
    pass: string[],
    /** Mixed into the replay id, so one clinic's webhook never hides another's. */
    scopeId = "",
  ) => {
    if (!cfg.functionsBase) throw notConfigured("Webhook forwarding");
    const id = crypto.createHash("sha256").update(vendor).update("\0").update(scopeId).update("\0")
      .update(raw).digest("hex");
    if (await deps.hookDedupe.seen(id)) {
      if (req.gw) req.gw.outcome = "duplicate";
      return reply.code(200).send({status: "duplicate"});
    }
    const headers: Record<string, string> = {"x-forwarded-by": "svayatta-api-gateway"};
    for (const h of ["content-type", ...pass]) {
      const v = header(req, h);
      if (v) headers[h] = v;
    }
    let res: Response;
    try {
      res = await deps.fetch(`${cfg.functionsBase}${target}`, {
        method: "POST",
        headers,
        body: new Uint8Array(raw),
        signal: AbortSignal.timeout(policyFor(`${vendor}.hook`).timeoutMs),
      });
    } catch {
      throw vendorError("The webhook handler", 0);
    }
    const answer = Buffer.from(await res.arrayBuffer());
    if (res.ok) await deps.hookDedupe.mark(id);
    else if (req.gw) req.gw.outcome = `handler_${res.status}`;
    if (req.gw) req.gw.bytesOut = answer.length;
    const type = res.headers.get("content-type");
    if (type) reply.type(type);
    return reply.code(res.status).send(answer);
  };

  app.register(async (scope) => {
    scope.removeAllContentTypeParsers();
    scope.addContentTypeParser("*", {parseAs: "buffer", bodyLimit: 5_000_000},
      (_req, body, done) => done(null, body));
    scope.setErrorHandler((err, req, reply) => {
      if (err instanceof GatewayError) return sendError(reply, req, err);
      req.log.error(err);
      return sendError(reply, req, new GatewayError(500, "internal", "The gateway hit an error.", true));
    });

    // Meta's handshake when the webhook URL is saved in the dashboard.
    scope.get("/hooks/whatsapp", async (req, reply) => {
      begin(req, "whatsapp");
      const q = req.query as Record<string, string | undefined>;
      if (!cfg.whatsappVerifyToken) throw notConfigured("WhatsApp verify token");
      if (q["hub.mode"] !== "subscribe" || !same(q["hub.verify_token"] ?? "", cfg.whatsappVerifyToken)) {
        throw forbidden("Verify token mismatch.");
      }
      return reply.type("text/plain").send(q["hub.challenge"] ?? "");
    });

    scope.post("/hooks/whatsapp", async (req, reply) => {
      const raw = begin(req, "whatsapp");
      if (!cfg.whatsappAppSecret) throw notConfigured("WhatsApp app secret");
      if (!hmacOk(cfg.whatsappAppSecret, raw, header(req, "x-hub-signature-256"))) {
        throw unauthenticated("Bad signature.");
      }
      return forward(req, reply, "whatsapp", raw, "/whatsappWebhook", ["x-hub-signature-256"]);
    });

    scope.post("/hooks/sarvam/call-ended", async (req, reply) => {
      const raw = begin(req, "sarvam");
      const token = (req.query as Record<string, string | undefined>).token ?? "";
      if (!cfg.sarvamWebhookSecret) throw notConfigured("Sarvam webhook secret");
      if (!same(token, cfg.sarvamWebhookSecret)) throw unauthenticated("Bad webhook token.");
      return forward(req, reply, "sarvam", raw, `/voiceApi/call-ended?token=${encodeURIComponent(token)}`, []);
    });

    scope.post("/hooks/youpi", async (req, reply) => {
      const raw = begin(req, "youpi");
      if (!cfg.youpiWebhookSecret) throw notConfigured("YouPI webhook secret");
      if (!hmacOk(cfg.youpiWebhookSecret, raw, header(req, "x-gateway-signature"))) {
        throw unauthenticated("Bad signature.");
      }
      return forward(req, reply, "youpi", raw, "/youpiWebhook", ["x-gateway-signature"]);
    });

    // Razorpay: one URL per clinic, ?clinic=<the clinic's id>, as the functions expect.
    scope.post("/hooks/razorpay", async (req, reply) => {
      const raw = begin(req, "razorpay");
      const clinic = (req.query as Record<string, string | undefined>).clinic ?? "";
      if (!/^[A-Za-z0-9_-]{1,128}$/.test(clinic)) throw unauthenticated("Bad webhook address.");
      const given = header(req, "x-razorpay-signature");
      if (!given || !/^[0-9a-f]{64}$/i.test(given)) throw unauthenticated("Bad signature.");
      if (cfg.razorpayWebhookSecret) {
        const expected = crypto.createHmac("sha256", cfg.razorpayWebhookSecret).update(raw).digest("hex");
        if (!same(given.toLowerCase(), expected)) throw unauthenticated("Bad signature.");
      }
      return forward(req, reply, "razorpay", raw, `/razorpayWebhook?clinic=${encodeURIComponent(clinic)}`,
        ["x-razorpay-signature", "x-razorpay-event-id"], clinic);
    });

    scope.post("/hooks/abdm/:key/api/v3/hip/patient/share", async (req, reply) => {
      const raw = begin(req, "abdm");
      const key = (req.params as {key: string}).key;
      if (!cfg.abdmCallbackKey) throw notConfigured("ABDM callback key");
      // Same answers as the handler: an unknown path is a 404, not a hint.
      if (!same(key, cfg.abdmCallbackKey)) throw new GatewayError(404, "not_found", "No such gateway route.");
      if (!/^Bearer\s+\S+/i.test(header(req, "authorization") ?? "")) throw unauthenticated("ABDM token missing.");
      return forward(req, reply, "abdm", raw, `/abdmCallback/${encodeURIComponent(key)}/api/v3/hip/patient/share`,
        ["authorization", "x-hip-id", "request-id", "timestamp", "x-cm-id"]);
    });
  });
}

/** Firestore-backed replay memory: gateway_hook_seen/{id}, expiring after two days. */
export class FirestoreHookDedupe implements HookDedupe {
  constructor(private db: {
    collection(name: string): {doc(id: string): {
      get(): Promise<{exists: boolean}>;
      set(data: Record<string, unknown>): Promise<unknown>;
    }};
  }) {}

  async seen(id: string): Promise<boolean> {
    return (await this.db.collection("gateway_hook_seen").doc(id).get()).exists;
  }

  async mark(id: string): Promise<void> {
    const at = new Date();
    await this.db.collection("gateway_hook_seen").doc(id)
      .set({at, expireAt: new Date(at.getTime() + 2 * 86_400_000)});
  }
}

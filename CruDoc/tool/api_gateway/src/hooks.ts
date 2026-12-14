import { createHash, createHmac, timingSafeEqual } from "node:crypto";
import { performance } from "node:perf_hooks";
import type { FastifyInstance, FastifyRequest } from "fastify";
import { GoogleAuth, type IdTokenClient } from "google-auth-library";
import type { Vendor } from "./config";
import type { GatewayDeps } from "./context";
import { GatewayError, isGatewayError } from "./errors";
import { requireSecret } from "./secrets";

const HOOK_VENDORS = new Set([
  "whatsapp",
  "sarvam",
  "youpi",
  "abdm",
  "voicebot",
  "razorpay",
] as const);

type HookVendor = "whatsapp" | "sarvam" | "youpi" | "abdm" | "voicebot" | "razorpay";

const MAX_TIMESTAMP_AGE_MS = 5 * 60 * 1000;
const REPLAY_WINDOW_MS = 10 * 60 * 1000;

export class ReplayCache {
  private readonly seen = new Map<string, number>();

  constructor(private readonly nowFn: () => number = () => Date.now()) {}

  checkAndMark(keys: string[]): boolean {
    const now = this.nowFn();
    this.prune(now);

    for (const k of keys) {
      const exp = this.seen.get(k);
      if (exp !== undefined && exp > now) {
        return false; // Replay detected
      }
    }

    const expiresAt = now + REPLAY_WINDOW_MS;
    for (const k of keys) {
      this.seen.set(k, expiresAt);
    }
    return true;
  }

  private prune(now: number): void {
    if (this.seen.size < 1000) return;
    for (const [k, exp] of this.seen.entries()) {
      if (exp <= now) this.seen.delete(k);
    }
  }
}

function safeEqualText(a: string, b: string): boolean {
  const bufA = Buffer.from(a, "utf8");
  const bufB = Buffer.from(b, "utf8");
  if (bufA.length !== bufB.length) return false;
  return timingSafeEqual(bufA, bufB);
}

function verifyHmacHex(
  rawBody: Buffer,
  headerValue: string | undefined,
  secret: string,
  requireSha256Prefix: boolean,
): boolean {
  if (!headerValue) return false;
  let givenHex = headerValue.trim().toLowerCase();
  if (givenHex.startsWith("sha256=")) {
    givenHex = givenHex.slice(7);
  } else if (requireSha256Prefix) {
    return false;
  }
  if (!/^[0-9a-f]{64}$/.test(givenHex)) return false;
  const expectedHex = createHmac("sha256", secret).update(rawBody).digest("hex");
  return safeEqualText(givenHex, expectedHex);
}

function headerStr(req: FastifyRequest, names: string[]): string | undefined {
  for (const name of names) {
    const v = req.headers[name];
    if (typeof v === "string" && v.trim()) return v.trim();
  }
  return undefined;
}

function parseTimestampMs(raw: unknown): number | null {
  if (typeof raw === "number" && Number.isFinite(raw)) {
    return raw < 1e12 ? raw * 1000 : raw;
  }
  if (typeof raw === "string" && raw.trim()) {
    const s = raw.trim();
    if (/^\d{10,13}$/.test(s)) {
      const n = Number(s);
      return s.length === 10 ? n * 1000 : n;
    }
    const parsed = Date.parse(s);
    if (!Number.isNaN(parsed)) return parsed;
  }
  return null;
}

function extractWebhookTimestamp(req: FastifyRequest, rawBody: Buffer): number | null {
  const hdr = headerStr(req, [
    "x-webhook-timestamp",
    "x-timestamp",
    "x-signature-timestamp",
    "timestamp",
  ]);
  if (hdr) return parseTimestampMs(hdr);

  try {
    const parsed = JSON.parse(rawBody.toString("utf8")) as Record<string, unknown>;
    if (parsed && typeof parsed === "object" && parsed.timestamp !== undefined) {
      return parseTimestampMs(parsed.timestamp);
    }
  } catch {
    // Non-JSON body or no timestamp field.
  }
  return null;
}

function verifyWebhookSignature(
  vendor: HookVendor,
  req: FastifyRequest,
  rawBody: Buffer,
): void {
  switch (vendor) {
    case "whatsapp": {
      const secret = requireSecret("WHATSAPP_APP_SECRET");
      const sig = headerStr(req, ["x-hub-signature-256"]);
      if (!verifyHmacHex(rawBody, sig, secret, true)) {
        throw new GatewayError("unauthenticated", "Invalid WhatsApp webhook signature.", false);
      }
      return;
    }
    case "sarvam": {
      const secret = requireSecret("SARVAM_WEBHOOK_SECRET");
      const sig = headerStr(req, [
        "x-sarvam-signature",
        "x-webhook-signature",
        "x-signature",
        "x-gateway-signature",
      ]);
      if (sig) {
        if (!verifyHmacHex(rawBody, sig, secret, false)) {
          throw new GatewayError("unauthenticated", "Invalid Sarvam webhook signature.", false);
        }
        return;
      }
      const query = req.query as Record<string, unknown>;
      const qToken = typeof query?.token === "string" ? query.token : "";
      if (!qToken || !safeEqualText(qToken, secret)) {
        throw new GatewayError("unauthenticated", "Invalid Sarvam webhook signature.", false);
      }
      return;
    }
    case "youpi": {
      const secret = requireSecret("YOUPI_WEBHOOK_SECRET");
      const sig = headerStr(req, [
        "x-gateway-signature",
        "x-youpi-signature",
        "x-webhook-signature",
      ]);
      if (!verifyHmacHex(rawBody, sig, secret, false)) {
        throw new GatewayError("unauthenticated", "Invalid YouPI webhook signature.", false);
      }
      return;
    }
    case "voicebot": {
      const secret = requireSecret("VOICE_BOT_API_KEY");
      const sig = headerStr(req, [
        "x-voicebot-signature",
        "x-webhook-signature",
        "x-signature",
      ]);
      if (!verifyHmacHex(rawBody, sig, secret, false)) {
        throw new GatewayError("unauthenticated", "Invalid voicebot webhook signature.", false);
      }
      return;
    }
    case "razorpay": {
      const secret = requireSecret("RAZORPAY_WEBHOOK_SECRET");
      const sig = headerStr(req, ["x-razorpay-signature"]);
      if (!verifyHmacHex(rawBody, sig, secret, false)) {
        throw new GatewayError("unauthenticated", "Invalid Razorpay webhook signature.", false);
      }
      return;
    }
    case "abdm": {
      const key = requireSecret("ABDM_CALLBACK_KEY");
      const hdrKey = headerStr(req, ["x-abdm-callback-key"]);
      const auth = headerStr(req, ["authorization"]);
      const bearer = auth && /^Bearer\s+(\S+)$/i.exec(auth)?.[1];
      const query = req.query as Record<string, unknown>;
      const qKey = typeof query?.key === "string" ? query.key : "";
      const sig = headerStr(req, ["x-abdm-signature", "x-webhook-signature"]);

      const keyOk =
        (hdrKey && safeEqualText(hdrKey, key)) ||
        (bearer && safeEqualText(bearer, key)) ||
        (qKey && safeEqualText(qKey, key)) ||
        (sig && verifyHmacHex(rawBody, sig, key, false));

      if (!keyOk) {
        throw new GatewayError("unauthenticated", "Invalid ABDM callback key.", false);
      }
      return;
    }
  }
}

let defaultGoogleAuth: GoogleAuth | null = null;
const idTokenClients = new Map<string, Promise<IdTokenClient>>();

async function mintDefaultIdToken(targetUrl: string): Promise<string> {
  let pending = idTokenClients.get(targetUrl);
  if (!pending) {
    defaultGoogleAuth ??= new GoogleAuth();
    pending = defaultGoogleAuth.getIdTokenClient(targetUrl).catch((err) => {
      idTokenClients.delete(targetUrl);
      throw err;
    });
    idTokenClients.set(targetUrl, pending);
  }
  const client = await pending;
  const authHeaders = new Headers(await client.getRequestHeaders(targetUrl));
  const authValue = authHeaders.get("authorization") || "";
  return authValue.startsWith("Bearer ") ? authValue.slice(7).trim() : authValue.trim();
}

function getHookTargetUrl(vendor: HookVendor): URL {
  const envName = `HOOK_TARGET_${vendor.toUpperCase()}`;
  const raw = (process.env[envName] || "").trim();
  if (!raw) {
    throw new GatewayError("disabled", `${envName} is not configured.`, false);
  }
  try {
    return new URL(raw);
  } catch {
    throw new GatewayError("disabled", `${envName} is not a valid URL.`, false);
  }
}

export function registerWebhookRoutes(
  app: FastifyInstance,
  deps: GatewayDeps,
  opts?: { replayCache?: ReplayCache; nowFn?: () => number },
): void {
  const nowFn = opts?.nowFn ?? (() => Date.now());
  const replay = opts?.replayCache ?? new ReplayCache(nowFn);

  app.register(async (scope) => {
    // Preserve raw bytes exactly as received so HMAC checks match wire bytes.
    scope.removeAllContentTypeParsers();
    scope.addContentTypeParser("*", { parseAs: "buffer" }, (_req, body, done) => {
      done(null, body);
    });

    scope.get("/hooks/:vendor", async (req, reply) => {
      const started = performance.now();
      const vendorRaw = ((req.params as { vendor?: string }).vendor || "").toLowerCase();
      let status = 500;
      let bytesOut = 0;

      try {
        if (!HOOK_VENDORS.has(vendorRaw as HookVendor)) {
          throw new GatewayError("bad_request", "Unknown webhook vendor.", false);
        }
        const vendor = vendorRaw as HookVendor;
        deps.config.assertEnabled(vendor as Vendor, "webhook");

        if (vendor !== "whatsapp") {
          throw new GatewayError("bad_request", "GET handshake is only supported for whatsapp.", false);
        }

        const expected = requireSecret("WHATSAPP_WEBHOOK_VERIFY_TOKEN");
        const query = req.query as Record<string, unknown>;
        const mode = query["hub.mode"];
        const token = typeof query["hub.verify_token"] === "string" ? query["hub.verify_token"] : "";
        const challenge = typeof query["hub.challenge"] === "string" ? query["hub.challenge"] : "";

        if (mode !== "subscribe" || !token || !safeEqualText(token, expected)) {
          throw new GatewayError("unauthenticated", "Invalid webhook verify token.", false);
        }

        status = 200;
        bytesOut = Buffer.byteLength(challenge);
        return reply.code(200).header("Content-Type", "text/plain; charset=utf-8").send(challenge);
      } catch (err) {
        const gwErr = isGatewayError(err)
          ? err
          : new GatewayError("vendor_error", "Webhook handshake failed.", false);
        status = gwErr.statusCode;
        const bodyStr = JSON.stringify(gwErr.toJSON());
        bytesOut = Buffer.byteLength(bodyStr);
        return reply
          .code(status)
          .header("Content-Type", "application/json; charset=utf-8")
          .send(bodyStr);
      } finally {
        deps.usage.record({
          callerKind: "webhook",
          uid: `hook:${vendorRaw}`,
          vendor: HOOK_VENDORS.has(vendorRaw as HookVendor) ? (vendorRaw as Vendor) : "gateway",
          op: "webhookHandshake",
          status,
          latencyMs: performance.now() - started,
          bytesIn: 0,
          bytesOut,
        });
      }
    });

    scope.post("/hooks/:vendor", async (req, reply) => {
      const started = performance.now();
      const vendorRaw = ((req.params as { vendor?: string }).vendor || "").toLowerCase();
      const rawBody = Buffer.isBuffer(req.body)
        ? req.body
        : Buffer.from(typeof req.body === "string" ? req.body : "");
      const bytesIn = rawBody.length;
      let status = 500;
      let bytesOut = 0;

      try {
        if (!HOOK_VENDORS.has(vendorRaw as HookVendor)) {
          throw new GatewayError("bad_request", "Unknown webhook vendor.", false);
        }
        const vendor = vendorRaw as HookVendor;
        const cfg = deps.config.assertEnabled(vendor as Vendor, "webhook");

        if (bytesIn > cfg.maxBodyBytes) {
          throw new GatewayError("too_large", "Webhook body exceeds limit.", false);
        }

        verifyWebhookSignature(vendor, req, rawBody);

        // Replay check 1: timestamp older than 5 min (or > 5 min ahead).
        const tsMs = extractWebhookTimestamp(req, rawBody);
        if (tsMs !== null && Math.abs(nowFn() - tsMs) > MAX_TIMESTAMP_AGE_MS) {
          throw new GatewayError("unauthenticated", "Webhook timestamp expired (replay rejected).", false);
        }

        // Replay check 2: nonce or body-hash seen in the last 10 min.
        const bodyHash = createHash("sha256").update(rawBody).digest("hex");
        const nonce = headerStr(req, [
          "x-gateway-delivery-id",
          "x-razorpay-event-id",
          "x-webhook-id",
          "x-nonce",
          "request-id",
        ]);
        const keys = [`${vendor}:body:${bodyHash}`];
        if (nonce) keys.push(`${vendor}:nonce:${nonce}`);
        if (!replay.checkAndMark(keys)) {
          throw new GatewayError("unauthenticated", "Duplicate webhook delivery (replay rejected).", false);
        }

        const targetUrl = getHookTargetUrl(vendor);
        const audienceUrl = targetUrl.toString();
        const idToken = deps.mintIdToken
          ? await deps.mintIdToken(audienceUrl)
          : await mintDefaultIdToken(audienceUrl);
        if (!idToken) {
          throw new GatewayError("vendor_error", "Failed to mint forwarding ID token.", true);
        }

        const forwardHeaders: Record<string, string> = {};
        for (const [k, v] of Object.entries(req.headers)) {
          const lower = k.toLowerCase();
          if (
            lower === "host" ||
            lower === "content-length" ||
            lower === "connection" ||
            lower === "authorization"
          ) {
            continue;
          }
          if (typeof v === "string") forwardHeaders[lower] = v;
          else if (Array.isArray(v) && v.length > 0) forwardHeaders[lower] = v.join(", ");
        }
        forwardHeaders.authorization = `Bearer ${idToken}`;

        const targetPath = `${targetUrl.pathname}${targetUrl.search}`;
        const res = await deps.http.request({
          origin: targetUrl.origin,
          path: targetPath,
          method: "POST",
          headers: forwardHeaders,
          body: rawBody,
          timeoutMs: cfg.timeoutMs,
          idempotent: false,
        });

        status = res.status;
        bytesOut = res.body.length;
        const ct = res.headers["content-type"] || "application/json; charset=utf-8";
        return reply.code(status).header("Content-Type", ct).send(res.body);
      } catch (err) {
        const gwErr = isGatewayError(err)
          ? err
          : new GatewayError("vendor_error", "Webhook forward failed.", true);
        status = gwErr.statusCode;
        const bodyStr = JSON.stringify(gwErr.toJSON());
        bytesOut = Buffer.byteLength(bodyStr);
        return reply
          .code(status)
          .header("Content-Type", "application/json; charset=utf-8")
          .send(bodyStr);
      } finally {
        deps.usage.record({
          callerKind: "webhook",
          uid: `hook:${vendorRaw}`,
          vendor: HOOK_VENDORS.has(vendorRaw as HookVendor) ? (vendorRaw as Vendor) : "gateway",
          op: "webhook",
          status,
          latencyMs: performance.now() - started,
          bytesIn,
          bytesOut,
        });
      }
    });
  });
}

import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { describe, it, beforeEach, afterEach } from "node:test";
import { buildApp } from "../app";
import { Authenticator, type AuthVerifierDeps } from "../auth";
import { ConfigStore } from "../config";
import { buildMultipartBody, type GatewayDeps } from "../context";
import { ReplayCache } from "../hooks";
import type { HttpClient, HttpResponseData, HttpStreamResponse } from "../http";
import { IdempotencyStore } from "../idempotency";
import { RateLimiter } from "../limits";
import { MaskVault, StreamUnmasker } from "../mask";
import {
  SECRET_NAMES,
  getSecret,
  loadSecrets,
  resetSecretsForTest,
  type SecretManagerClientLike,
} from "../secrets";
import { UsageRecorder } from "../usage";

function makeFakeJwt(iss: string): string {
  const header = Buffer.from(JSON.stringify({ alg: "none", typ: "JWT" })).toString("base64url");
  const payload = Buffer.from(JSON.stringify({ iss })).toString("base64url");
  return `${header}.${payload}.sig`;
}

const USER_TOKEN = makeFakeJwt("https://securetoken.google.com/test-proj");
const BACKEND_TOKEN = makeFakeJwt("https://accounts.google.com");

class FakeHttpClient implements HttpClient {
  public requests: Array<{ origin: string; path: string; method: string; body?: string | Buffer; headers?: Record<string, string> }> = [];
  public nextResponse: (opts: { origin: string; path: string; method: string; body?: string | Buffer }) => HttpResponseData = () => ({
    status: 200,
    headers: { "content-type": "application/json" },
    body: Buffer.from("{}"),
  });
  public nextStream: (opts: { origin: string; path: string; method: string; body?: string | Buffer }) => HttpStreamResponse = () => ({
    status: 200,
    headers: { "content-type": "text/event-stream" },
    body: (async function* () {})(),
  });

  async request(opts: {
    origin: string;
    path: string;
    method: "GET" | "POST" | "PUT" | "DELETE" | "PATCH";
    headers?: Record<string, string>;
    body?: string | Buffer;
    timeoutMs: number;
    idempotent?: boolean;
  }): Promise<HttpResponseData> {
    this.requests.push({
      origin: opts.origin,
      path: opts.path,
      method: opts.method,
      body: opts.body,
      headers: opts.headers,
    });
    return this.nextResponse(opts);
  }

  async stream(opts: {
    origin: string;
    path: string;
    method: "POST" | "GET";
    headers?: Record<string, string>;
    body?: string | Buffer;
    timeoutMs: number;
  }): Promise<HttpStreamResponse> {
    this.requests.push({
      origin: opts.origin,
      path: opts.path,
      method: opts.method,
      body: opts.body,
      headers: opts.headers,
    });
    return this.nextStream(opts);
  }

  async close(): Promise<void> {}
}

function assertErrorShape(body: unknown, expectedCode: string): void {
  assert.ok(body && typeof body === "object" && !Array.isArray(body), "Error must be an object");
  const obj = body as Record<string, unknown>;
  assert.equal(obj.error, expectedCode);
  assert.equal(typeof obj.message, "string");
  assert.ok((obj.message as string).length > 0);
  assert.equal(typeof obj.retryable, "boolean");
}

function createHarness(opts?: {
  nowFn?: () => number;
  isMember?: boolean;
  db?: GatewayDeps["db"];
}) {
  const nowFn = opts?.nowFn ?? (() => Date.now());
  const db = opts?.db ?? null;
  const config = new ConfigStore(db);
  const limits = new RateLimiter(nowFn);
  const usage = new UsageRecorder(null);
  const idem = new IdempotencyStore(null, nowFn);
  const http = new FakeHttpClient();
  const replayCache = new ReplayCache(nowFn);
  const mintedAudiences: string[] = [];

  const authDeps: AuthVerifierDeps = {
    async verifyFirebaseIdToken(token: string) {
      if (token !== USER_TOKEN) throw new Error("bad user token");
      return { uid: "user_1" };
    },
    async verifyAppCheckToken(token: string) {
      if (token !== "valid-appcheck") throw new Error("bad appcheck");
    },
    async verifyGoogleIdToken(token: string) {
      if (token !== BACKEND_TOKEN) throw new Error("bad sa token");
      return { email: "functions@test-proj.iam.gserviceaccount.com", email_verified: true };
    },
    async isClinicMember() {
      return opts?.isMember ?? true;
    },
  };

  const auth = new Authenticator(authDeps, config, {
    audience: "https://api.svayatta.in",
    backendServiceAccounts: "functions@test-proj.iam.gserviceaccount.com",
  });

  const deps: GatewayDeps = {
    auth,
    config,
    limits,
    usage,
    idem,
    http,
    db,
    verifyFirebaseToken: authDeps.verifyFirebaseIdToken,
    mintIdToken: async (targetUrl: string) => {
      mintedAudiences.push(targetUrl);
      return "forwarded-sa-token";
    },
  };

  const app = buildApp({ deps, replayCache, nowFn, attachWs: false });
  return { app, config, limits, http, idem, mintedAudiences };
}

const ENV_BACKUP: Record<string, string | undefined> = {};
const TEST_ENV: Record<string, string> = {
  GEMINI_API_KEY: "test-gemini-key",
  SARVAM_API_KEY: "test-sarvam-key",
  WHATSAPP_ACCESS_TOKEN: "test-wa-token",
  WHATSAPP_APP_SECRET: "test-wa-app-secret",
  WHATSAPP_WEBHOOK_VERIFY_TOKEN: "test-wa-verify-token",
  RAZORPAY_WEBHOOK_SECRET: "test-rzp-webhook-secret",
  ABDM_CLIENT_ID: "test-abdm-id",
  ABDM_CLIENT_SECRET: "test-abdm-secret",
  YOUPI_BASE_URL: "https://youpi.example.com",
  YOUPI_API_KEY: "test-youpi-key",
  DIGILOCKER_CLIENT_ID: "test-dl-id",
  DIGILOCKER_CLIENT_SECRET: "test-dl-secret",
  GMAIL_OAUTH_CLIENT_ID: "test-gmail-id",
  GMAIL_OAUTH_CLIENT_SECRET: "test-gmail-secret",
  VOICE_SERVICE_URL: "https://voice.example.com",
  VOICE_SERVICE_ADMIN_KEY: "test-voice-admin",
  HOOK_TARGET_WHATSAPP: "https://asia-south1-proj.cloudfunctions.net/whatsappWebhook",
  HOOK_TARGET_RAZORPAY: "https://asia-south1-proj.cloudfunctions.net/razorpayWebhook",
};

describe("Svayatta API Gateway", () => {
  beforeEach(() => {
    resetSecretsForTest();
    for (const [k, v] of Object.entries(TEST_ENV)) {
      ENV_BACKUP[k] = process.env[k];
      process.env[k] = v;
    }
  });

  afterEach(() => {
    resetSecretsForTest();
    for (const k of Object.keys(TEST_ENV)) {
      if (ENV_BACKUP[k] === undefined) delete process.env[k];
      else process.env[k] = ENV_BACKUP[k];
    }
  });

  it("healthz returns { ok: true } without auth", async () => {
    const { app } = createHarness();
    const res = await app.inject({ method: "GET", url: "/healthz" });
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.json(), { ok: true });
    await app.close();
  });

  it("masks and unmasks PII + names round-trip on Gemini generate", async () => {
    const { app, http } = createHarness();
    http.nextResponse = (req) => {
      const sent = JSON.parse(String(req.body)) as {
        contents: Array<{ parts: Array<{ text: string }> }>;
      };
      const promptText = sent.contents[0].parts[0].text;
      // Ensure raw PII and names never reach vendor.
      assert.equal(promptText.includes("Ravi Kumar"), false);
      assert.equal(promptText.includes("9876543210"), false);
      assert.equal(promptText.includes("ravi@example.com"), false);
      assert.equal(promptText.includes("1234 5678 9012"), false);
      assert.equal(promptText.includes("12-3456-7890-1234"), false);
      assert.equal(promptText.includes("ABCDE1234F"), false);
      assert.equal(promptText.includes("ravi.k@abdm"), false);
      // Also check mask property was stripped.
      assert.equal("mask" in sent, false);

      return {
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(
          JSON.stringify({
            candidates: [
              {
                content: {
                  role: "model",
                  parts: [{ text: `Summary for ${promptText}` }],
                },
              },
            ],
          }),
        ),
      };
    };

    const original =
      "Patient Ravi Kumar (also Ravi), phone +91 9876543210, email ravi@example.com, " +
      "Aadhaar 1234 5678 9012, ABHA 12-3456-7890-1234, ABHA addr ravi.k@abdm, PAN ABCDE1234F.";

    const res = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: original }] }],
        mask: { names: ["Ravi Kumar"] },
      },
    });

    assert.equal(res.statusCode, 200);
    const reply = res.json() as {
      candidates: Array<{ content: { parts: Array<{ text: string }> } }>;
    };
    assert.equal(reply.candidates[0].content.parts[0].text, `Summary for ${original}`);
    await app.close();
  });

  it("unmasks markers split across stream chunks in StreamUnmasker and /v1/gemini/stream", async () => {
    const vault = new MaskVault(["Ravi Kumar"]);
    const masked = vault.mask("Hello Ravi Kumar, call 9876543210.");
    assert.match(masked, /⟦P1⟧/);
    assert.match(masked, /⟦PHONE1⟧/);

    const unmasker = new StreamUnmasker(vault);
    const out1 = unmasker.push("Hello ⟦P");
    const out2 = unmasker.push("1⟧, call ⟦PHON");
    const out3 = unmasker.push("E1⟧!");
    const out4 = unmasker.flush();
    assert.equal(out1 + out2 + out3 + out4, "Hello Ravi Kumar, call 9876543210!");

    // End-to-end SSE test over /v1/gemini/stream
    const { app, http } = createHarness();
    http.nextStream = () => ({
      status: 200,
      headers: { "content-type": "text/event-stream" },
      body: (async function* () {
        yield Buffer.from(
          `data: ${JSON.stringify({ candidates: [{ content: { parts: [{ text: "Dear ⟦P" }] } }] })}\n\n`,
        );
        yield Buffer.from(
          `data: ${JSON.stringify({ candidates: [{ content: { parts: [{ text: "1⟧, ref ⟦PHONE" }] } }] })}\n\n`,
        );
        yield Buffer.from(
          `data: ${JSON.stringify({ candidates: [{ content: { parts: [{ text: "1⟧ confirmed." }] } }] })}\n\n`,
        );
      })(),
    });

    const res = await app.inject({
      method: "POST",
      url: "/v1/gemini/stream",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "Book Ravi Kumar 9876543210" }] }],
        mask: { names: ["Ravi Kumar"] },
      },
    });

    assert.equal(res.statusCode, 200);
    assert.match(res.headers["content-type"] as string, /text\/event-stream/);
    const texts = res.body
      .split("\n")
      .filter((l) => l.startsWith("data:"))
      .map((l) => {
        const j = JSON.parse(l.slice(5).trim()) as {
          candidates: Array<{ content: { parts: Array<{ text: string }> } }>;
        };
        return j.candidates[0].content.parts[0].text;
      })
      .join("");
    assert.equal(texts, "Dear Ravi Kumar, ref 9876543210 confirmed.");
    await app.close();
  });

  it("ignores mask.off for user callers and honours it for backend callers", async () => {
    const { app, http } = createHarness();
    let lastSent = "";
    http.nextResponse = (req) => {
      lastSent = String(req.body);
      return {
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(JSON.stringify({ candidates: [{ content: { parts: [{ text: "ok" }] } }] })),
      };
    };

    await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "Call 9876543210" }] }],
        mask: { off: true },
      },
    });
    assert.equal(lastSent.includes("9876543210"), false);

    await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "Call 9876543210" }] }],
        mask: { off: true },
      },
    });
    assert.equal(lastSent.includes("9876543210"), true);
    await app.close();
  });

  it("rejects caller URL/host injection on all proxy routes", async () => {
    const { app } = createHarness();

    const r1 = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "https://evil.example.com/steal",
        contents: [{ role: "user", parts: [{ text: "hi" }] }],
      },
    });
    assert.equal(r1.statusCode, 400);
    assertErrorShape(r1.json(), "bad_request");

    const r2 = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        url: "https://evil.example.com",
        contents: [{ role: "user", parts: [{ text: "hi" }] }],
      },
    });
    assert.equal(r2.statusCode, 400);
    assertErrorShape(r2.json(), "bad_request");

    const r3 = await app.inject({
      method: "POST",
      url: "/v1/whatsapp/graph",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        method: "GET",
        path: "https://evil.example.com/v23.0/123/message_templates",
      },
    });
    assert.equal(r3.statusCode, 400);
    assertErrorShape(r3.json(), "bad_request");

    const r4 = await app.inject({
      method: "POST",
      url: "/v1/whatsapp/graph",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        method: "GET",
        path: "/v23.0/123/../secret",
      },
    });
    assert.equal(r4.statusCode, 400);
    assertErrorShape(r4.json(), "bad_request");

    await app.close();
  });

  it("kill switch and missing secret return 503 disabled", async () => {
    const { app, config } = createHarness();

    config.setVendorForTest("gemini", { enabled: false });
    const r1 = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "hi" }] }],
      },
    });
    assert.equal(r1.statusCode, 503);
    assertErrorShape(r1.json(), "disabled");

    config.setVendorForTest("gemini", { enabled: true, disabledOps: ["generate"] });
    const r2 = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "hi" }] }],
      },
    });
    assert.equal(r2.statusCode, 503);
    assertErrorShape(r2.json(), "disabled");

    config.setVendorForTest("gemini", { enabled: true, disabledOps: [] });
    delete process.env.GEMINI_API_KEY;
    const r3 = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "hi" }] }],
      },
    });
    assert.equal(r3.statusCode, 503);
    assertErrorShape(r3.json(), "disabled");

    await app.close();
  });

  it("rate limit returns 429 rate_limited", async () => {
    let now = 1_700_000_000_000;
    const { app, config, http } = createHarness({ nowFn: () => now });
    config.setVendorForTest("gemini", {
      rateLimits: { perUserPerMin: 2, perClinicPerMin: 100, globalPerMin: 100 },
    });
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ candidates: [] })),
    });

    const call = () =>
      app.inject({
        method: "POST",
        url: "/v1/gemini/generate",
        headers: { authorization: `Bearer ${USER_TOKEN}` },
        payload: {
          model: "gemini-3.5-flash",
          contents: [{ role: "user", parts: [{ text: "hi" }] }],
        },
      });

    assert.equal((await call()).statusCode, 200);
    assert.equal((await call()).statusCode, 200);
    const third = await call();
    assert.equal(third.statusCode, 429);
    assertErrorShape(third.json(), "rate_limited");
    assert.equal((third.json() as { retryable: boolean }).retryable, true);

    await app.close();
  });

  it("enforces auth, App Check, caller kind, and clinic membership with standard error shape", async () => {
    const { app, config } = createHarness({ isMember: false });

    const noAuth = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      payload: {},
    });
    assert.equal(noAuth.statusCode, 401);
    assertErrorShape(noAuth.json(), "unauthenticated");

    const userOnBackendRoute = await app.inject({
      method: "POST",
      url: "/v1/whatsapp/send",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {},
    });
    assert.equal(userOnBackendRoute.statusCode, 403);
    assertErrorShape(userOnBackendRoute.json(), "forbidden");

    const nonMember = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: {
        authorization: `Bearer ${USER_TOKEN}`,
        "x-clinic-id": "clinic_other",
      },
      payload: {},
    });
    assert.equal(nonMember.statusCode, 403);
    assertErrorShape(nonMember.json(), "forbidden");

    config.setGlobalForTest({ enforceAppCheck: true });
    const missingAppCheck = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {},
    });
    assert.equal(missingAppCheck.statusCode, 401);
    assertErrorShape(missingAppCheck.json(), "unauthenticated");

    await app.close();
  });

  it("webhook rejects bad signature with 401 and rejects replays", async () => {
    const now = 1_700_000_000_000;
    const { app, http, mintedAudiences } = createHarness({ nowFn: () => now });
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ received: true })),
    });

    const payload = JSON.stringify({ object: "whatsapp_business_account", entry: [] });

    // Bad signature -> 401
    const badSig = await app.inject({
      method: "POST",
      url: "/hooks/whatsapp",
      headers: {
        "content-type": "application/json",
        "x-hub-signature-256": "sha256=" + "0".repeat(64),
      },
      payload,
    });
    assert.equal(badSig.statusCode, 401);
    assertErrorShape(badSig.json(), "unauthenticated");

    // Stale timestamp (> 5 min old) -> 401 replay rejected
    const goodSig =
      "sha256=" +
      createHmac("sha256", TEST_ENV.WHATSAPP_APP_SECRET).update(payload).digest("hex");
    const staleRes = await app.inject({
      method: "POST",
      url: "/hooks/whatsapp",
      headers: {
        "content-type": "application/json",
        "x-hub-signature-256": goodSig,
        "x-webhook-timestamp": String(Math.floor((now - 6 * 60 * 1000) / 1000)),
      },
      payload,
    });
    assert.equal(staleRes.statusCode, 401);
    assertErrorShape(staleRes.json(), "unauthenticated");

    // Fresh delivery -> 200 forwarded with SA ID token
    const freshTs = String(Math.floor(now / 1000));
    const okRes = await app.inject({
      method: "POST",
      url: "/hooks/whatsapp",
      headers: {
        "content-type": "application/json",
        "x-hub-signature-256": goodSig,
        "x-webhook-timestamp": freshTs,
        "x-webhook-id": "evt_123",
      },
      payload,
    });
    assert.equal(okRes.statusCode, 200);
    assert.equal(http.requests.length, 1);
    assert.equal(http.requests[0].headers?.authorization, "Bearer forwarded-sa-token");
    assert.deepEqual(mintedAudiences, [TEST_ENV.HOOK_TARGET_WHATSAPP]);

    // Same delivery replayed within 10 min -> 401 rejected, not forwarded
    const replayRes = await app.inject({
      method: "POST",
      url: "/hooks/whatsapp",
      headers: {
        "content-type": "application/json",
        "x-hub-signature-256": goodSig,
        "x-webhook-timestamp": freshTs,
        "x-webhook-id": "evt_123",
      },
      payload,
    });
    assert.equal(replayRes.statusCode, 401);
    assertErrorShape(replayRes.json(), "unauthenticated");
    assert.equal(http.requests.length, 1);

    // Razorpay bad signature -> 401
    const rzpBad = await app.inject({
      method: "POST",
      url: "/hooks/razorpay",
      headers: {
        "content-type": "application/json",
        "x-razorpay-signature": "f".repeat(64),
      },
      payload: JSON.stringify({ event: "qr_code.credited" }),
    });
    assert.equal(rzpBad.statusCode, 401);
    assertErrorShape(rzpBad.json(), "unauthenticated");

    // WhatsApp GET handshake
    const hsOk = await app.inject({
      method: "GET",
      url: `/hooks/whatsapp?hub.mode=subscribe&hub.verify_token=${TEST_ENV.WHATSAPP_WEBHOOK_VERIFY_TOKEN}&hub.challenge=chal_99`,
    });
    assert.equal(hsOk.statusCode, 200);
    assert.equal(hsOk.body, "chal_99");

    await app.close();
  });

  it("caches idempotent WhatsApp send replies for 24h without double-sending", async () => {
    const { app, http } = createHarness();
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ messages: [{ id: "wamid.1" }] })),
    });

    const sendReq = () =>
      app.inject({
        method: "POST",
        url: "/v1/whatsapp/send",
        headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
        payload: {
          phoneNumberId: "1234567890",
          payload: { messaging_product: "whatsapp", to: "919876543210", type: "text" },
          idempotencyKey: "idem-key-1",
        },
      });

    const r1 = await sendReq();
    const r2 = await sendReq();
    assert.equal(r1.statusCode, 200);
    assert.equal(r2.statusCode, 200);
    assert.deepEqual(r1.json(), { messages: [{ id: "wamid.1" }] });
    assert.deepEqual(r2.json(), { messages: [{ id: "wamid.1" }] });
    assert.equal(http.requests.length, 1);

    await app.close();
  });

  it("razorpay op map uses per-clinic keyId/keySecret, returns {ok,status,body}, and enforces allowlist on request", async () => {
    const { app, http } = createHarness();
    const creds = { keyId: "rzp_test_clinic123", keySecret: "clinic_secret_xyz" };
    const expectedAuth = `Basic ${Buffer.from(`${creds.keyId}:${creds.keySecret}`).toString("base64")}`;

    http.nextResponse = (opts) => {
      if (opts.path === "/v1/payments/pay_bad") {
        return {
          status: 401,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ error: { code: "BAD_REQUEST_ERROR", description: "bad key" } })),
        };
      }
      return {
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(JSON.stringify({ id: "qr_123", image_url: "https://rzp.io/i/qr_123" })),
      };
    };

    const cases: Array<{ operation: string; method: "GET" | "POST"; path: string; payload?: Record<string, unknown> }> = [
      { operation: "listPayments", method: "GET", path: "/v1/payments?count=1" },
      { operation: "createQrCode", method: "POST", path: "/v1/payments/qr_codes", payload: { type: "upi_qr", payment_amount: 50000 } },
      { operation: "createPaymentLink", method: "POST", path: "/v1/payment_links/", payload: { amount: 50000, currency: "INR", reference_id: "req_1" } },
      { operation: "fetchQrPayments", method: "GET", path: "/v1/payments/qr_codes/qr_123/payments" },
      { operation: "fetchPaymentLink", method: "GET", path: "/v1/payment_links/plink_123" },
      { operation: "fetchPayment", method: "GET", path: "/v1/payments/pay_123" },
      { operation: "closeQrCode", method: "POST", path: "/v1/payments/qr_codes/qr_123/close" },
      { operation: "cancelPaymentLink", method: "POST", path: "/v1/payment_links/plink_123/cancel" },
      { operation: "request", method: "POST", path: "/v1/orders", payload: { amount: 50000, currency: "INR" } },
    ];

    for (const c of cases) {
      const res = await app.inject({
        method: "POST",
        url: "/v1/razorpay/call",
        headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
        payload: {
          operation: c.operation,
          body: { method: c.method, path: c.path, ...(c.payload ? { payload: c.payload } : {}), ...creds },
        },
      });
      assert.equal(res.statusCode, 200);
      const json = res.json() as { ok: boolean; status: number; body: Record<string, unknown> };
      assert.equal(json.ok, true);
      assert.equal(json.status, 200);
      assert.equal(json.body.id, "qr_123");
      const last = http.requests[http.requests.length - 1];
      assert.equal(last.origin, "https://api.razorpay.com");
      assert.equal(last.method, c.method);
      assert.equal(last.path, c.path);
      assert.equal(last.headers?.Authorization, expectedAuth);
    }

    // Upstream 401 still returns { ok: false, status: 401, body } to caller
    const errRes = await app.inject({
      method: "POST",
      url: "/v1/razorpay/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "fetchPayment",
        body: { method: "GET", path: "/v1/payments/pay_bad", ...creds },
      },
    });
    assert.equal(errRes.statusCode, 200);
    assert.deepEqual(errRes.json(), {
      ok: false,
      status: 401,
      body: { error: { code: "BAD_REQUEST_ERROR", description: "bad key" } },
    });

    // Disallowed path or host in fallback "request" -> 400 bad_request
    const badReq = await app.inject({
      method: "POST",
      url: "/v1/razorpay/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "request",
        body: { method: "GET", path: "/v1/customers/cust_1", ...creds },
      },
    });
    assert.equal(badReq.statusCode, 400);
    assertErrorShape(badReq.json(), "bad_request");

    await app.close();
  });

  it("abdm op map accepts caller operations getGatewayToken, getPublicKey, requestAbha, requestAbhaBinary, requestGateway", async () => {
    const { app, http } = createHarness();
    http.nextResponse = (opts) => {
      if (opts.path.endsWith("/gateway/v3/sessions")) {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ accessToken: "abdm_tok_1", expiresIn: 900 })),
        };
      }
      if (opts.path.endsWith("/profile/public/certificate")) {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ publicKey: "PEM_KEY", encryptionAlgorithm: "RSA/ECB/OAEP" })),
        };
      }
      if (opts.path.endsWith("/profile/account/abha-card")) {
        return {
          status: 200,
          headers: { "content-type": "image/png" },
          body: Buffer.from("PNG_BYTES"),
        };
      }
      return {
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(JSON.stringify({ txnId: "txn_1" })),
      };
    };

    const r1 = await app.inject({
      method: "POST",
      url: "/v1/abdm/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: { operation: "getGatewayToken", body: { env: "sandbox" } },
    });
    assert.equal(r1.statusCode, 200);
    assert.equal((r1.json() as { accessToken: string }).accessToken, "abdm_tok_1");
    assert.equal(http.requests[0].origin, "https://dev.abdm.gov.in");
    assert.equal(http.requests[0].path, "/api/hiecm/gateway/v3/sessions");

    const r2 = await app.inject({
      method: "POST",
      url: "/v1/abdm/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: { operation: "getPublicKey", body: { env: "sandbox" } },
    });
    assert.equal(r2.statusCode, 200);
    assert.equal((r2.json() as { publicKey: string }).publicKey, "PEM_KEY");
    const pubReq = http.requests[http.requests.length - 1];
    assert.equal(pubReq.origin, "https://abhasbx.abdm.gov.in");
    assert.equal(pubReq.path, "/abha/api/v3/profile/public/certificate");

    const r3 = await app.inject({
      method: "POST",
      url: "/v1/abdm/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "requestAbha",
        body: {
          env: "sandbox",
          method: "GET",
          path: "/enrollment/enrol/suggestion",
          headers: { TRANSACTION_ID: "txn_abc" },
          xToken: "user_xtok",
        },
      },
    });
    assert.equal(r3.statusCode, 200);
    const abhaReq = http.requests[http.requests.length - 1];
    assert.equal(abhaReq.path, "/abha/api/v3/enrollment/enrol/suggestion");
    assert.equal(abhaReq.headers?.TRANSACTION_ID, "txn_abc");
    assert.equal(abhaReq.headers?.["X-token"], "Bearer user_xtok");

    const r4 = await app.inject({
      method: "POST",
      url: "/v1/abdm/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "requestAbhaBinary",
        body: { env: "sandbox", path: "/profile/account/abha-card", xToken: "user_xtok" },
      },
    });
    assert.equal(r4.statusCode, 200);
    assert.deepEqual(r4.json(), {
      contentType: "image/png",
      base64: Buffer.from("PNG_BYTES").toString("base64"),
    });

    const r5 = await app.inject({
      method: "POST",
      url: "/v1/abdm/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "requestGateway",
        body: {
          env: "production",
          method: "POST",
          path: "/patient-share/v3/on-share",
          body: { response: { requestId: "req_1" } },
        },
      },
    });
    assert.equal(r5.statusCode, 200);
    const gwReq = http.requests[http.requests.length - 1];
    assert.equal(gwReq.origin, "https://apis.abdm.gov.in");
    assert.equal(gwReq.path, "/api/hiecm/patient-share/v3/on-share");

    const badPath = await app.inject({
      method: "POST",
      url: "/v1/abdm/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "requestAbha",
        body: { env: "sandbox", method: "GET", path: "https://evil.example.com/profile" },
      },
    });
    assert.equal(badPath.statusCode, 400);
    assertErrorShape(badPath.json(), "bad_request");

    await app.close();
  });

  it("youpi op map accepts createPayment, cancelCheckout, getPayment caller shapes", async () => {
    const { app, http } = createHarness();
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ paymentId: "pay_y1", orderId: "ord_1", amountPaise: 99900 })),
    });

    const r1 = await app.inject({
      method: "POST",
      url: "/v1/youpi/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "createPayment",
        body: {
          idempotencyKey: "ord_1",
          merchantId: "merch_1",
          payload: { orderId: "ord_1", amount: 999, currency: "INR" },
        },
      },
    });
    assert.equal(r1.statusCode, 200);
    assert.equal(http.requests[0].origin, "https://youpi.example.com");
    assert.equal(http.requests[0].path, "/api/v1/payments");
    assert.equal(http.requests[0].headers?.["Idempotency-Key"], "ord_1");
    assert.equal(http.requests[0].headers?.["X-Merchant-Id"], "merch_1");
    assert.deepEqual(JSON.parse(String(http.requests[0].body)), {
      orderId: "ord_1",
      amount: 999,
      currency: "INR",
    });

    const r2 = await app.inject({
      method: "POST",
      url: "/v1/youpi/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "cancelCheckout",
        body: { paymentId: "pay_y1", merchantId: "merch_1" },
      },
    });
    assert.equal(r2.statusCode, 200);
    assert.equal(http.requests[1].method, "POST");
    assert.equal(http.requests[1].path, "/api/v1/checkout/pay_y1/cancel");

    const r3 = await app.inject({
      method: "POST",
      url: "/v1/youpi/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "getPayment",
        body: { paymentId: "pay_y1", merchantId: "merch_1" },
      },
    });
    assert.equal(r3.statusCode, 200);
    assert.equal(http.requests[2].method, "GET");
    assert.equal(http.requests[2].path, "/api/v1/payments/pay_y1");

    await app.close();
  });

  it("digilocker op map accepts exchangeCode, readUser, revokeTokens caller shapes", async () => {
    const { app, http } = createHarness();
    http.nextResponse = (opts) => {
      if (opts.path.endsWith("/token")) {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ access_token: "dl_at", refresh_token: "dl_rt" })),
        };
      }
      if (opts.path.endsWith("/user")) {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ name: "Asha", dob: "01011990", gender: "F" })),
        };
      }
      return { status: 200, headers: { "content-type": "application/json" }, body: Buffer.from("") };
    };

    const r1 = await app.inject({
      method: "POST",
      url: "/v1/digilocker/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "exchangeCode",
        body: {
          code: "auth_code_1",
          grant_type: "authorization_code",
          redirect_uri: "https://svayatta.in/dl/cb",
          code_verifier: "verifier_123",
        },
      },
    });
    assert.equal(r1.statusCode, 200);
    assert.equal((r1.json() as { access_token: string }).access_token, "dl_at");
    assert.equal(http.requests[0].origin, "https://digilocker.meripehchaan.gov.in");
    assert.equal(http.requests[0].path, "/public/oauth2/1/token");

    const r2 = await app.inject({
      method: "POST",
      url: "/v1/digilocker/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "readUser",
        body: { access_token: "dl_at" },
      },
    });
    assert.equal(r2.statusCode, 200);
    assert.equal((r2.json() as { name: string }).name, "Asha");
    assert.equal(http.requests[1].path, "/public/oauth2/1/user");
    assert.equal(http.requests[1].headers?.Authorization, "Bearer dl_at");

    const r3 = await app.inject({
      method: "POST",
      url: "/v1/digilocker/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "revokeTokens",
        body: { token: "dl_at", token_type_hint: "access_token" },
      },
    });
    assert.equal(r3.statusCode, 200);
    assert.equal(http.requests[2].path, "/public/oauth2/1/revoke");

    await app.close();
  });

  it("whatsapp graph accepts connect.ts oauth/access_token, phone lookup, and subscribed_apps", async () => {
    const { app, http } = createHarness();
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ access_token: "meta_tok", success: true })),
    });

    const r1 = await app.inject({
      method: "POST",
      url: "/v1/whatsapp/graph",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        method: "POST",
        path: "/v23.0/oauth/access_token",
        body: { client_id: "4802097520076129", code: "fb_code_1" },
      },
    });
    assert.equal(r1.statusCode, 200);
    assert.equal(http.requests[0].path, "/v23.0/oauth/access_token");
    assert.equal(http.requests[0].headers?.Authorization, undefined);
    assert.equal(JSON.parse(String(http.requests[0].body)).client_secret, TEST_ENV.WHATSAPP_APP_SECRET);

    const r2 = await app.inject({
      method: "POST",
      url: "/v1/whatsapp/graph",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        method: "GET",
        path: "/v23.0/1234567890?fields=display_phone_number,verified_name,quality_rating,status,is_on_biz_app,platform_type",
      },
    });
    assert.equal(r2.statusCode, 200);
    assert.equal(http.requests[1].method, "GET");

    const r3 = await app.inject({
      method: "POST",
      url: "/v1/whatsapp/graph",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        method: "POST",
        path: "/v23.0/9876543210/subscribed_apps",
      },
    });
    assert.equal(r3.statusCode, 200);
    assert.equal(http.requests[2].path, "/v23.0/9876543210/subscribed_apps");

    await app.close();
  });

  it("sarvam stt, doc-ocr, and translate accept caller shapes and return expected replies", async () => {
    const { app, http } = createHarness();
    http.nextResponse = (opts) => {
      if (opts.path === "/speech-to-text") {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ transcript: "book appointment" })),
        };
      }
      if (opts.path === "/doc-ai/v1/job/extract") {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ job_id: "job_1" })),
        };
      }
      if (opts.path === "/doc-ai/v1/job/job_1/status") {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ status: "completed" })),
        };
      }
      if (opts.path === "/doc-ai/v1/job/job_1/results") {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ result: { patient_name: "Test" } })),
        };
      }
      return {
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(JSON.stringify({ translated_text: "Fever for 3 days", source_language_code: "mr-IN" })),
      };
    };

    const sttMp = buildMultipartBody({
      fields: {
        model: "saaras:v4",
        language_code: "en-IN",
        keyterms: JSON.stringify(["add patient"]),
      },
      file: {
        fieldName: "file",
        filename: "audio.wav",
        contentType: "audio/wav",
        data: Buffer.from("RIFFDATA"),
      },
    });
    const sttRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/stt",
      headers: {
        authorization: `Bearer ${BACKEND_TOKEN}`,
        "content-type": sttMp.contentType,
      },
      payload: sttMp.body,
    });
    assert.equal(sttRes.statusCode, 200);
    assert.deepEqual(sttRes.json(), { transcript: "book appointment" });
    assert.equal(http.requests[0].path, "/speech-to-text");

    const trRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/translate",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        input: "ताप ३ दिवसांपासून",
        source_language_code: "auto",
        target_language_code: "en-IN",
        model: "mayura:v1",
        mode: "formal",
        numerals_format: "international",
      },
    });
    assert.equal(trRes.statusCode, 200);
    assert.equal((trRes.json() as { translated_text: string }).translated_text, "Fever for 3 days");

    const ocrMp = buildMultipartBody({
      fields: {
        schema: JSON.stringify({ type: "object" }),
        output_format: "json",
        mode: "basic",
        idempotency_key: "ocr_key_1",
      },
      file: {
        fieldName: "file",
        filename: "page.jpg",
        contentType: "image/jpeg",
        data: Buffer.from([0xff, 0xd8, 0xff, 0xe0]),
      },
    });
    const ocrRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/doc-ocr",
      headers: {
        authorization: `Bearer ${BACKEND_TOKEN}`,
        "content-type": ocrMp.contentType,
        "idempotency-key": "ocr_key_1",
      },
      payload: ocrMp.body,
    });
    assert.equal(ocrRes.statusCode, 200);
    assert.deepEqual(ocrRes.json(), { result: { patient_name: "Test" } });

    await app.close();
  });

  it("gmail/send and google/oauth-token accept caller shapes and voicebot op map builds expected URLs", async () => {
    const { app, http } = createHarness();
    http.nextResponse = (opts) => {
      if (opts.origin === "https://oauth2.googleapis.com") {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ access_token: "ya29.test", expires_in: 3600 })),
        };
      }
      if (opts.origin === "https://gmail.googleapis.com") {
        return {
          status: 200,
          headers: { "content-type": "application/json" },
          body: Buffer.from(JSON.stringify({ id: "msg_1" })),
        };
      }
      return {
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(JSON.stringify({ ok: true })),
      };
    };

    const gOauth = await app.inject({
      method: "POST",
      url: "/v1/google/oauth-token",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        grant_type: "refresh_token",
        refresh_token: "1//refresh",
        client: "gmail",
      },
    });
    assert.equal(gOauth.statusCode, 200);
    assert.equal((gOauth.json() as { access_token: string }).access_token, "ya29.test");

    const gSend = await app.inject({
      method: "POST",
      url: "/v1/gmail/send",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        refreshTokenRef: "",
        raw: "SGVsbG8=",
        idempotencyKey: "mail_1",
        accessToken: "ya29.caller",
      },
    });
    assert.equal(gSend.statusCode, 200);
    assert.deepEqual(gSend.json(), { id: "msg_1" });
    const gmailReq = http.requests[http.requests.length - 1];
    assert.equal(gmailReq.origin, "https://gmail.googleapis.com");
    assert.equal(gmailReq.path, "/gmail/v1/users/me/messages/send");
    assert.equal(gmailReq.headers?.Authorization, "Bearer ya29.caller");

    const vbRes = await app.inject({
      method: "POST",
      url: "/v1/voicebot/call",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: {
        operation: "listCalls",
        body: { clinicId: "c1", days: 7, limit: 20 },
      },
    });
    assert.equal(vbRes.statusCode, 200);
    const vbReq = http.requests[http.requests.length - 1];
    assert.equal(vbReq.origin, "https://voice.example.com");
    assert.equal(vbReq.path, "/api/admin/calls?clinic_external_id=c1&days=7&limit=20");

    await app.close();
  });

  it("loads secrets from Secret Manager, reloads on secretsUpdatedAt change, and falls back to env only when unreachable", async () => {
    assert.equal((SECRET_NAMES as readonly string[]).includes("PLACES_API_KEY"), false);

    // 1) Unreachable Secret Manager falls back to process.env
    const unreachableClient: SecretManagerClientLike = {
      async accessSecretVersion() {
        throw Object.assign(new Error("14 UNAVAILABLE: metadata unreachable"), { code: 14 });
      },
    };
    await loadSecrets({
      client: unreachableClient,
      projectId: "proj-test",
    });
    assert.equal(getSecret("GEMINI_API_KEY"), TEST_ENV.GEMINI_API_KEY);

    // 2) Reachable Secret Manager loads secrets, treats missing/disabled as empty (not env fallback)
    let versionTag = "v1";
    let sarvamDisabled = false;
    const accessedNames: string[] = [];
    const mockClient: SecretManagerClientLike = {
      async accessSecretVersion({ name }) {
        accessedNames.push(name);
        if (name.endsWith("/secrets/SARVAM_API_KEY/versions/latest") && sarvamDisabled) {
          throw Object.assign(new Error("9 FAILED_PRECONDITION: no enabled version"), { code: 9 });
        }
        if (name.endsWith("/secrets/GEMINI_API_KEY/versions/latest")) {
          return [{ payload: { data: Buffer.from(`gem-${versionTag}`, "utf8") } }];
        }
        if (name.endsWith("/secrets/SARVAM_API_KEY/versions/latest")) {
          return [{ payload: { data: Buffer.from(`sarvam-${versionTag}`, "utf8") } }];
        }
        throw Object.assign(new Error("5 NOT_FOUND"), { code: 5 });
      },
    };

    let snapshotCb:
      | ((snap: { docs: Array<{ id: string; exists?: boolean; data(): Record<string, unknown> }> }) => void)
      | undefined;
    const emitSnapshot = (
      docs: Array<{ id: string; exists?: boolean; data(): Record<string, unknown> }>,
    ): void => {
      if (!snapshotCb) throw new Error("onSnapshot callback not registered");
      snapshotCb({ docs });
    };
    const mockDb = {
      collection(col: string) {
        assert.equal(col, "gatewayConfig");
        return {
          onSnapshot(
            onNext: (snap: { docs: Array<{ id: string; exists?: boolean; data(): Record<string, unknown> }> }) => void,
          ) {
            snapshotCb = onNext;
            return () => {};
          },
          async get() {
            return { docs: [] };
          },
        };
      },
    } as unknown as GatewayDeps["db"];

    const { app, config, http } = createHarness({ db: mockDb });
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ candidates: [{ content: { parts: [{ text: "ok" }] } }] })),
    });

    await loadSecrets({
      client: mockClient,
      googleAuth: {
        async getProjectId() {
          return "proj-from-meta";
        },
      },
    });

    assert.ok(accessedNames.includes("projects/proj-from-meta/secrets/GEMINI_API_KEY/versions/latest"));
    assert.equal(getSecret("GEMINI_API_KEY"), "gem-v1");
    // Missing secret in SM does not fall back to process.env.YOUPI_API_KEY
    assert.equal(getSecret("YOUPI_API_KEY"), "");

    let reloadCount = 0;
    const reloadPromiseChain: Promise<void>[] = [];
    config.onSecretsUpdated(() => {
      reloadCount += 1;
      const p = loadSecrets({ client: mockClient, projectId: "proj-from-meta" });
      reloadPromiseChain.push(p);
      return p;
    });
    config.start();
    assert.ok(snapshotCb, "onSnapshot should be registered");

    // Initial snapshot sets baseline without double-reloading
    emitSnapshot([
      {
        id: "global",
        data: () => ({ enforceAppCheck: false, maskingEnabled: true, secretsUpdatedAt: { seconds: 100, nanoseconds: 0 } }),
      },
    ]);
    assert.equal(reloadCount, 0);

    // Updating another field with identical secretsUpdatedAt does NOT reload
    emitSnapshot([
      {
        id: "global",
        data: () => ({ enforceAppCheck: true, maskingEnabled: true, secretsUpdatedAt: { seconds: 100, nanoseconds: 0 } }),
      },
    ]);
    assert.equal(reloadCount, 0);

    // Changing secretsUpdatedAt triggers reload
    versionTag = "v2";
    sarvamDisabled = true;
    emitSnapshot([
      {
        id: "global",
        data: () => ({ enforceAppCheck: false, maskingEnabled: true, secretsUpdatedAt: { seconds: 200, nanoseconds: 0 } }),
      },
    ]);
    assert.equal(reloadCount, 1);
    await Promise.all(reloadPromiseChain);

    assert.equal(getSecret("GEMINI_API_KEY"), "gem-v2");
    assert.equal(getSecret("SARVAM_API_KEY"), "");

    // Verify route uses reloaded GEMINI_API_KEY and disabled SARVAM_API_KEY returns 503
    const gemRes = await app.inject({
      method: "POST",
      url: "/v1/gemini/generate",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        model: "gemini-3.5-flash",
        contents: [{ role: "user", parts: [{ text: "hello" }] }],
      },
    });
    assert.equal(gemRes.statusCode, 200);
    assert.equal(http.requests[0].headers?.["x-goog-api-key"], "gem-v2");

    const sarvamRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/tts",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: { text: "hello" },
    });
    assert.equal(sarvamRes.statusCode, 503);
    assertErrorShape(sarvamRes.json(), "disabled");

    await app.close();
  });

  it("places/maps reads googleMapsApiKey from Firestore system_config/client_keys and caches it 5 minutes", async () => {
    let now = 1_700_000_000_000;
    let firestoreReads = 0;
    let currentKey = "maps-key-1";

    const mockDb = {
      collection(col: string) {
        if (col === "system_config") {
          return {
            doc(docId: string) {
              assert.equal(docId, "client_keys");
              return {
                async get() {
                  firestoreReads += 1;
                  return {
                    exists: Boolean(currentKey),
                    data: () => (currentKey ? { googleMapsApiKey: currentKey } : {}),
                  };
                },
              };
            },
          };
        }
        return {
          onSnapshot() {
            return () => {};
          },
          async get() {
            return { docs: [] };
          },
        };
      },
    } as unknown as GatewayDeps["db"];

    // Set PLACES_API_KEY in env to prove it is ignored completely
    process.env.PLACES_API_KEY = "stale-env-places-key";
    try {
      const { app, http } = createHarness({ nowFn: () => now, db: mockDb });
      http.nextResponse = () => ({
        status: 200,
        headers: { "content-type": "application/json" },
        body: Buffer.from(JSON.stringify({ suggestions: [] })),
      });

      const r1 = await app.inject({
        method: "POST",
        url: "/v1/places/autocomplete",
        headers: { authorization: `Bearer ${USER_TOKEN}` },
        payload: { input: "Pune" },
      });
      assert.equal(r1.statusCode, 200);
      assert.equal(firestoreReads, 1);
      assert.equal(http.requests[0].headers?.["X-Goog-Api-Key"], "maps-key-1");

      // Within 5 minutes: served from cache
      now += 4 * 60 * 1000;
      currentKey = "maps-key-2";
      const r2 = await app.inject({
        method: "POST",
        url: "/v1/places/details",
        headers: { authorization: `Bearer ${USER_TOKEN}` },
        payload: { placeId: "ChIJARFGVuR6wjsR" },
      });
      assert.equal(r2.statusCode, 200);
      assert.equal(firestoreReads, 1);
      assert.equal(http.requests[1].headers?.["X-Goog-Api-Key"], "maps-key-1");

      // After 5 minutes: refreshes from Firestore
      now += 2 * 60 * 1000;
      const r3 = await app.inject({
        method: "POST",
        url: "/v1/maps/geocode",
        headers: { authorization: `Bearer ${USER_TOKEN}` },
        payload: { address: "Pune, India" },
      });
      assert.equal(r3.statusCode, 200);
      assert.equal(firestoreReads, 2);
      assert.ok(http.requests[2].path.includes("key=maps-key-2"));

      await app.close();

      // Missing key (db: null) returns 503 disabled
      const noDbHarness = createHarness({ nowFn: () => now, db: null });
      const rMissing = await noDbHarness.app.inject({
        method: "POST",
        url: "/v1/places/autocomplete",
        headers: { authorization: `Bearer ${USER_TOKEN}` },
        payload: { input: "Pune" },
      });
      assert.equal(rMissing.statusCode, 503);
      assertErrorShape(rMissing.json(), "disabled");
      await noDbHarness.app.close();
    } finally {
      delete process.env.PLACES_API_KEY;
    }
  });

  it("sarvam tts builds the expected vendor request, allows user and backend, enforces 2500 char cap, and is never masked", async () => {
    const { app, http } = createHarness();
    http.nextResponse = () => ({
      status: 200,
      headers: { "content-type": "application/json" },
      body: Buffer.from(JSON.stringify({ request_id: "tts_1", audios: ["UklGRg=="] })),
    });

    const piiText = "Namaste Ravi Kumar, please call 9876543210 or email ravi@example.com.";
    const userRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/tts",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: {
        text: piiText,
        target_language_code: "hi-IN",
        speaker: "priya",
        model: "bulbul:v3",
        mask: { names: ["Ravi Kumar"] },
      },
    });
    assert.equal(userRes.statusCode, 200);
    assert.deepEqual(userRes.json(), { request_id: "tts_1", audios: ["UklGRg=="] });

    assert.equal(http.requests.length, 1);
    const reqSent = http.requests[0];
    assert.equal(reqSent.origin, "https://api.sarvam.ai");
    assert.equal(reqSent.path, "/text-to-speech");
    assert.equal(reqSent.method, "POST");
    assert.equal(reqSent.headers?.["api-subscription-key"], TEST_ENV.SARVAM_API_KEY);
    assert.equal(reqSent.headers?.["Content-Type"], "application/json");
    assert.deepEqual(JSON.parse(String(reqSent.body)), {
      text: piiText,
      target_language_code: "hi-IN",
      speaker: "priya",
      model: "bulbul:v3",
    });

    // Backend caller with defaults
    const backendRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/tts",
      headers: { authorization: `Bearer ${BACKEND_TOKEN}` },
      payload: { text: "a".repeat(2500) },
    });
    assert.equal(backendRes.statusCode, 200);
    assert.deepEqual(JSON.parse(String(http.requests[1].body)), {
      text: "a".repeat(2500),
      target_language_code: "en-IN",
      speaker: "priya",
      model: "bulbul:v3",
    });

    // Text over 2500 chars -> 413 too_large
    const tooLongRes = await app.inject({
      method: "POST",
      url: "/v1/sarvam/tts",
      headers: { authorization: `Bearer ${USER_TOKEN}` },
      payload: { text: "a".repeat(2501) },
    });
    assert.equal(tooLongRes.statusCode, 413);
    assertErrorShape(tooLongRes.json(), "too_large");

    await app.close();
  });
});

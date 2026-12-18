import {test} from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";

import {BACKEND, FetchCall, MEMBER, OWNER, makeApp, sleep} from "./helpers";

const KEYS = "Basic " + Buffer.from("rzp_test_abc:clinic-key-secret").toString("base64");

const ok = (body: unknown = {id: "plink_1"}, status = 200) =>
  async () => new Response(JSON.stringify(body), {status, headers: {"content-type": "application/json"}});

function relay(token: string, name: string, opts: {
  method?: string; params?: Record<string, unknown>; body?: string; auth?: string | null;
  headers?: Record<string, string>;
} = {}) {
  return {
    method: "POST" as const,
    url: `/v1/relay/${name}`,
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": "application/json",
      ...(opts.auth === null ? {} : {"x-vendor-authorization": opts.auth ?? KEYS}),
      ...(opts.method ? {"x-relay-method": opts.method} : {}),
      ...(opts.params ? {"x-relay-params": JSON.stringify(opts.params)} : {}),
      ...(opts.headers ?? {}),
    },
    payload: opts.body ?? "",
  };
}

const hdr = (c: FetchCall, name: string) => (c.init.headers as Record<string, string>)[name];
const sent = (c: FetchCall) => Buffer.from(c.init.body as Uint8Array).toString();

test("razorpay: only our backends, and the clinic's own keys are required", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  for (const name of ["razorpay.read", "razorpay.write", "razorpay.payment-action"]) {
    const res = await app.inject(relay(OWNER, name, {method: name === "razorpay.read" ? "GET" : "POST",
      params: {path: "/v1/orders"}}));
    assert.equal(res.statusCode, 403, `${name}: app users can't call it`);
  }
  assert.equal((await app.inject({method: "POST", url: "/v1/relay/razorpay.read",
    headers: {"x-relay-method": "GET"}})).statusCode, 401);
  const res = await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payments"}, auth: null}));
  assert.equal(res.statusCode, 400, "no keys, no call");
  const bad = await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payments"},
    auth: "Bearer not-basic"}));
  assert.equal(bad.statusCode, 400, "wrong scheme");
  assert.equal(calls.length, 0);
});

test("razorpay read: fixed address, the clinic's keys as Basic auth, list filters checked", async () => {
  const {app, calls} = await makeApp({fetch: ok({items: []})});
  let res = await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payments", count: 1}}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://api.razorpay.com/v1/payments?count=1");
  assert.equal(hdr(calls[0], "authorization"), KEYS);
  assert.equal(calls[0].init.body, undefined);

  await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payments/qr_codes/qr_9/payments"}}));
  assert.equal(calls[1].url, "https://api.razorpay.com/v1/payments/qr_codes/qr_9/payments");
  await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payment_links/plink_1"}}));
  assert.equal(calls[2].url, "https://api.razorpay.com/v1/payment_links/plink_1");

  for (const path of ["/v1/payments/../accounts", "/v2/payments", "/v1/accounts", "/v1/payments/pay_1/capture",
    "https://evil.example/v1/payments", "//evil.example/v1/payments", "/v1/payments/pay_1?x=1"]) {
    res = await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path}}));
    assert.equal(res.statusCode, 400, path);
  }
  res = await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payments", count: "1;drop"}}));
  assert.equal(res.statusCode, 400);
  res = await app.inject(relay(BACKEND, "razorpay.read", {method: "POST", params: {path: "/v1/payments"}}));
  assert.equal(res.statusCode, 400, "reads are GET only");
  assert.equal(calls.length, 3);
});

test("razorpay write: QR, link, close and cancel pass; money movement and unknown paths don't", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  const body = JSON.stringify({type: "upi_qr", usage: "single_use", fixed_amount: true, payment_amount: 50000,
    notes: {clinicId: "c1", requestId: "r1"}});
  let res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/payments/qr_codes"}, body}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://api.razorpay.com/v1/payments/qr_codes");
  assert.equal(hdr(calls[0], "authorization"), KEYS);
  assert.equal(sent(calls[0]), body, "body passed on as is");

  await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/payment_links/"}, body: "{\"amount\":100}"}));
  assert.equal(calls[1].url, "https://api.razorpay.com/v1/payment_links/");
  await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/payments/qr_codes/qr_1/close"}}));
  await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/payment_links/plink_1/cancel"}}));
  assert.equal(calls.length, 4);
  assert.equal(calls[3].init.body, undefined);

  for (const path of ["/v1/payments/pay_1/refund", "/v1/payments/pay_1/capture", "/v1/refunds", "/v1/accounts",
    "/v1/payment_links/plink_1/cancel/../x"]) {
    res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path}, body: "{}"}));
    assert.equal(res.statusCode, 400, path);
  }
  assert.equal(calls.length, 4);
});

test("razorpay write: callers can't name addresses in the body", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  for (const bad of [{callback_url: "https://evil.example"}, {notify: {webhook_url: "https://evil.example"}},
    {redirect_uri: "x"}]) {
    const res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/orders"}, body: JSON.stringify(bad)}));
    assert.equal(res.statusCode, 400, JSON.stringify(bad));
  }
  let res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/orders"}, body: "[1]"}));
  assert.equal(res.statusCode, 400);
  res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/orders"}, body: "not json"}));
  assert.equal(res.statusCode, 400);
  // Free-form notes are the clinic's own labels, not addresses the vendor will call.
  res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/orders"},
    body: JSON.stringify({amount: 1, notes: {callback_url_label: "x"}})}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 1);
});

test("razorpay payment-action: refunds and captures are their own tighter operation", async () => {
  const {app, calls, switches} = await makeApp({fetch: ok({id: "rfnd_1"})});
  let res = await app.inject(relay(BACKEND, "razorpay.payment-action", {params: {path: "/v1/payments/pay_1/refund"},
    body: "{\"amount\":100}"}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://api.razorpay.com/v1/payments/pay_1/refund");
  res = await app.inject(relay(BACKEND, "razorpay.payment-action", {params: {path: "/v1/orders"}, body: "{}"}));
  assert.equal(res.statusCode, 400);

  // Switching the money calls off leaves reads and payment requests alone.
  switches.set({vendors: {razorpay: {ops: {"payment-action": false}}}});
  res = await app.inject(relay(BACKEND, "razorpay.payment-action", {params: {path: "/v1/payments/pay_1/refund"}, body: "{}"}));
  assert.equal(res.statusCode, 503);
  res = await app.inject(relay(BACKEND, "razorpay.read", {method: "GET", params: {path: "/v1/payments"}}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 2);
});

test("razorpay: the kill switch stops every operation before any vendor call", async () => {
  const {app, calls, switches, audit} = await makeApp({fetch: ok()});
  switches.set({vendors: {razorpay: {enabled: false}}});
  for (const [name, method] of [["razorpay.read", "GET"], ["razorpay.write", "POST"], ["razorpay.payment-action", "POST"]]) {
    const res = await app.inject(relay(BACKEND, name, {method, params: {path: "/v1/payments"}}));
    assert.equal(res.statusCode, 503, name);
  }
  assert.equal(calls.length, 0);
  assert.deepEqual(audit.records.map((r) => `${r.vendor}.${r.op}:${r.outcome}`),
    ["razorpay.read:disabled", "razorpay.write:disabled", "razorpay.payment-action:disabled"]);
});

test("razorpay: the clinic's secret never reaches the audit record or the answer", async () => {
  const {app, audit} = await makeApp({fetch: ok({error: {code: "BAD_REQUEST_ERROR", description: "no"}}, 400)});
  const res = await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/orders"}, body: "{}",
    headers: {"x-clinic-id": "clinicA"}}));
  assert.equal(res.statusCode, 400, "Razorpay's own error comes back as it is");
  assert.equal(res.json().error.code, "BAD_REQUEST_ERROR");
  const blob = JSON.stringify(audit.records) + res.body + JSON.stringify(res.headers);
  assert.ok(!blob.includes("clinic-key-secret") && !blob.includes(KEYS.slice(6)));
  assert.equal(audit.records[0].clinicId, "clinicA");
  assert.equal(audit.records[0].outcome, "vendor_400");
});

// ── Idempotency (whatsapp.messages, gmail.send, razorpay create calls) ──────

test("idempotency: a retry with the same key never sends twice", async () => {
  let n = 0;
  const {app, calls, audit} = await makeApp({fetch: async () =>
    new Response(JSON.stringify({id: `plink_${++n}`}), {status: 200, headers: {"content-type": "application/json"}})});
  const req = () => relay(BACKEND, "razorpay.write", {params: {path: "/v1/payment_links/"},
    body: "{\"amount\":100}", headers: {"idempotency-key": "req-123", "x-clinic-id": "clinicA"}});
  const first = await app.inject(req());
  const second = await app.inject(req());
  assert.equal(first.json().id, "plink_1");
  assert.equal(second.json().id, "plink_1", "the first answer again");
  assert.equal(second.headers["idempotent-replayed"], "true");
  assert.equal(first.headers["idempotent-replayed"], undefined);
  assert.equal(calls.length, 1);
  assert.deepEqual(audit.records.map((r) => r.outcome), ["ok", "replayed"]);

  // Another key, or no key, is a new send.
  await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/payment_links/"},
    body: "{\"amount\":100}", headers: {"idempotency-key": "req-124"}}));
  await app.inject(relay(BACKEND, "razorpay.write", {params: {path: "/v1/payment_links/"}, body: "{\"amount\":100}"}));
  assert.equal(calls.length, 3);
});

test("idempotency: the same key for a different request is refused; keys are per clinic", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  const send = (body: string, clinic = "clinicA", key = "key-1") => app.inject(relay(BACKEND, "razorpay.write",
    {params: {path: "/v1/orders"}, body, headers: {"idempotency-key": key, "x-clinic-id": clinic}}));
  assert.equal((await send("{\"amount\":1}")).statusCode, 200);
  const clash = await send("{\"amount\":2}");
  assert.equal(clash.statusCode, 422);
  assert.equal(clash.json().error, "idempotency_key_reused");
  assert.equal((await send("{\"amount\":1}", "clinicB")).statusCode, 200, "another clinic's key is its own");
  assert.equal(calls.length, 2);

  const bad = await send("{}", "clinicA", "has spaces!");
  assert.equal(bad.statusCode, 400);
});

test("idempotency: a failed send is not remembered, so the retry really retries", async () => {
  let n = 0;
  const {app, calls} = await makeApp({fetch: async () =>
    ++n === 1 ? new Response("{\"error\":\"busy\"}", {status: 503}) : new Response("{\"ok\":true}", {status: 200})});
  const req = () => relay(BACKEND, "whatsapp.messages", {body: "{\"to\":\"919800000000\"}",
    headers: {"idempotency-key": "wa-1"}, auth: null});
  assert.equal((await app.inject(req())).statusCode, 503);
  assert.equal((await app.inject(req())).statusCode, 200);
  assert.equal((await app.inject(req())).headers["idempotent-replayed"], "true");
  assert.equal(calls.length, 2);
});

test("idempotency: two copies at once share one send", async () => {
  let n = 0;
  const {app, calls} = await makeApp({fetch: async () => {
    n++;
    await sleep(40);
    return new Response(JSON.stringify({n}), {status: 200, headers: {"content-type": "application/json"}});
  }});
  const req = () => relay(BACKEND, "gmail.send", {body: "{\"raw\":\"x\"}", auth: "Bearer ya29.user",
    headers: {"idempotency-key": "mail-1"}});
  const [a, b] = await Promise.all([app.inject(req()), app.inject(req())]);
  assert.equal(a.json().n, 1);
  assert.equal(b.json().n, 1);
  assert.equal(calls.length, 1);
});

test("idempotency: only the send connectors take the header; other calls ignore it", async () => {
  const {app, calls} = await makeApp({fetch: ok({suggestions: []})});
  for (let i = 0; i < 2; i++) {
    await app.inject(relay(MEMBER, "places.autocomplete", {body: "{}", auth: null, headers: {"idempotency-key": "k-1"}}));
  }
  assert.equal(calls.length, 2);
});

// ── Webhook: POST /hooks/razorpay?clinic=<id> ────────────────────────────

const rzpSign = (secret: string, body: string) =>
  crypto.createHmac("sha256", secret).update(body).digest("hex");

const handler = async () => new Response(JSON.stringify({status: "ok"}), {status: 200,
  headers: {"content-type": "application/json"}});

test("razorpay webhook, no shared secret: a well-formed signature is passed on to the clinic's handler, which verifies it", async () => {
  const {app, calls} = await makeApp({fetch: handler});
  const body = '{"event":"payment_link.paid","payload":{"payment_link":{"entity":{"id":"plink_1"}}}}';
  const sig = rzpSign("the-clinics-own-secret", body);
  const headers = {"content-type": "application/json", "x-razorpay-signature": sig, "x-razorpay-event-id": "evt_1"};

  let res = await app.inject({method: "POST", url: "/hooks/razorpay?clinic=clinicA", payload: body, headers});
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://functions.test/razorpayWebhook?clinic=clinicA");
  const out = calls[0].init.headers as Record<string, string>;
  assert.equal(out["x-razorpay-signature"], sig);
  assert.equal(out["x-razorpay-event-id"], "evt_1");
  assert.equal(sent(calls[0]), body, "byte for byte");

  // Razorpay's retry of the same event is answered without being passed on again.
  res = await app.inject({method: "POST", url: "/hooks/razorpay?clinic=clinicA", payload: body, headers});
  assert.deepEqual(res.json(), {status: "duplicate"});
  // The same body for another clinic is a different webhook.
  res = await app.inject({method: "POST", url: "/hooks/razorpay?clinic=clinicB", payload: body, headers});
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 2);
});

test("razorpay webhook: no signature, a malformed one, or a bad clinic id never reaches the handler", async () => {
  const {app, calls} = await makeApp({fetch: handler});
  const post = (url: string, headers: Record<string, string>) =>
    app.inject({method: "POST", url, payload: "{}", headers: {"content-type": "application/json", ...headers}});
  assert.equal((await post("/hooks/razorpay?clinic=clinicA", {})).statusCode, 401);
  assert.equal((await post("/hooks/razorpay?clinic=clinicA", {"x-razorpay-signature": "abc"})).statusCode, 401);
  assert.equal((await post("/hooks/razorpay", {"x-razorpay-signature": "a".repeat(64)})).statusCode, 401);
  assert.equal((await post("/hooks/razorpay?clinic=a.b", {"x-razorpay-signature": "a".repeat(64)})).statusCode, 401);
  assert.equal(calls.length, 0);
});

test("razorpay webhook, shared secret set: the gateway verifies the signature itself", async () => {
  const {app, calls, deps} = await makeApp({fetch: handler});
  deps.hooks.razorpayWebhookSecret = "rzp-shared-secret";
  const body = '{"event":"qr_code.credited"}';
  const post = (sig: string) => app.inject({method: "POST", url: "/hooks/razorpay?clinic=clinicA", payload: body,
    headers: {"content-type": "application/json", "x-razorpay-signature": sig}});

  let res = await post(rzpSign("someone-elses-secret", body));
  assert.equal(res.statusCode, 401);
  res = await post(rzpSign("rzp-shared-secret", body + " "));
  assert.equal(res.statusCode, 401, "signature of a different body");
  assert.equal(calls.length, 0);
  res = await post(rzpSign("rzp-shared-secret", body));
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 1);
});

test("razorpay webhooks can be switched off, and the audit record names the vendor", async () => {
  const {app, calls, switches, audit} = await makeApp({fetch: handler});
  switches.set({vendors: {razorpay: {ops: {hook: false}}}});
  const res = await app.inject({method: "POST", url: "/hooks/razorpay?clinic=clinicA", payload: "{}",
    headers: {"content-type": "application/json", "x-razorpay-signature": "a".repeat(64)}});
  assert.equal(res.statusCode, 503);
  assert.equal(calls.length, 0);
  assert.deepEqual(audit.records.map((r) => `${r.vendor}.${r.op}:${r.outcome}`), ["razorpay.hook:disabled"]);
});

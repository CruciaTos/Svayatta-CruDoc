import {test} from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";

import {makeApp} from "./helpers";

const sign = (secret: string, body: string) =>
  "sha256=" + crypto.createHmac("sha256", secret).update(body).digest("hex");

const handler = async () => new Response(JSON.stringify({status: "ok"}), {status: 200,
  headers: {"content-type": "application/json"}});

test("whatsapp handshake: answered by the gateway with the verify token", async () => {
  const {app} = await makeApp();
  let res = await app.inject({method: "GET",
    url: "/hooks/whatsapp?hub.mode=subscribe&hub.verify_token=verify-me&hub.challenge=12345"});
  assert.equal(res.statusCode, 200);
  assert.equal(res.body, "12345");
  res = await app.inject({method: "GET",
    url: "/hooks/whatsapp?hub.mode=subscribe&hub.verify_token=nope&hub.challenge=12345"});
  assert.equal(res.statusCode, 403);
});

test("whatsapp: signed by Meta → passed on byte for byte with its signature; replays dropped", async () => {
  const {app, calls, audit} = await makeApp({fetch: handler});
  const body = '{"object":"whatsapp_business_account","entry":[{"id":"1"}]}';
  const sig = sign("meta-app-secret", body);

  let res = await app.inject({method: "POST", url: "/hooks/whatsapp", payload: body,
    headers: {"content-type": "application/json", "x-hub-signature-256": sig}});
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://functions.test/whatsappWebhook");
  const sent = calls[0].init.headers as Record<string, string>;
  assert.equal(sent["x-hub-signature-256"], sig);
  assert.equal(Buffer.from(calls[0].init.body as Uint8Array).toString(), body);

  res = await app.inject({method: "POST", url: "/hooks/whatsapp", payload: body,
    headers: {"content-type": "application/json", "x-hub-signature-256": sig}});
  assert.equal(res.statusCode, 200);
  assert.deepEqual(res.json(), {status: "duplicate"});
  assert.equal(calls.length, 1, "the replay never reached the handler");

  res = await app.inject({method: "POST", url: "/hooks/whatsapp", payload: body,
    headers: {"content-type": "application/json", "x-hub-signature-256": sign("wrong", body)}});
  assert.equal(res.statusCode, 401);
  assert.equal(calls.length, 1);
  assert.deepEqual(audit.records.map((r) => `${r.vendor}.${r.op}:${r.outcome}`),
    ["whatsapp.hook:ok", "whatsapp.hook:duplicate", "whatsapp.hook:unauthenticated"]);
});

test("a handler failure isn't remembered, so the vendor's retry still goes through", async () => {
  let fail = true;
  const {app, calls} = await makeApp({fetch: async () =>
    new Response("busy", {status: fail ? 500 : 200})});
  const body = '{"paymentId":"p1"}';
  const headers = {"content-type": "application/json", "x-gateway-signature": sign("youpi-hook-secret", body)};
  let res = await app.inject({method: "POST", url: "/hooks/youpi", payload: body, headers});
  assert.equal(res.statusCode, 500);
  fail = false;
  res = await app.inject({method: "POST", url: "/hooks/youpi", payload: body, headers});
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 2);
  assert.equal(calls[1].url, "https://functions.test/youpiWebhook");
});

test("sarvam call-ended: the webhook token is checked and passed on", async () => {
  const {app, calls} = await makeApp({fetch: handler});
  let res = await app.inject({method: "POST", url: "/hooks/sarvam/call-ended?token=wrong", payload: "{}",
    headers: {"content-type": "application/json"}});
  assert.equal(res.statusCode, 401);
  res = await app.inject({method: "POST", url: "/hooks/sarvam/call-ended?token=sarvam-hook-secret",
    payload: '{"interaction_id":"i1"}', headers: {"content-type": "application/json"}});
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://functions.test/voiceApi/call-ended?token=sarvam-hook-secret");
});

test("abdm: only the secret callback path, with ABDM's bearer and headers passed on", async () => {
  const {app, calls} = await makeApp({fetch: handler});
  let res = await app.inject({method: "POST", url: "/hooks/abdm/guess/api/v3/hip/patient/share", payload: "{}",
    headers: {"content-type": "application/json", authorization: "Bearer abdm"}});
  assert.equal(res.statusCode, 404);
  res = await app.inject({method: "POST", url: "/hooks/abdm/abdm-key/api/v3/hip/patient/share", payload: "{}",
    headers: {"content-type": "application/json"}});
  assert.equal(res.statusCode, 401);
  res = await app.inject({method: "POST", url: "/hooks/abdm/abdm-key/api/v3/hip/patient/share",
    payload: '{"metaData":{"hipId":"HIP1"}}',
    headers: {"content-type": "application/json", authorization: "Bearer abdm", "x-hip-id": "HIP1"}});
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://functions.test/abdmCallback/abdm-key/api/v3/hip/patient/share");
  const sent = calls[0].init.headers as Record<string, string>;
  assert.equal(sent.authorization, "Bearer abdm");
  assert.equal(sent["x-hip-id"], "HIP1");
});

test("webhooks can be switched off per vendor", async () => {
  const {app, calls, switches} = await makeApp({fetch: handler});
  switches.set({vendors: {youpi: {ops: {hook: false}}}});
  const body = "{}";
  const res = await app.inject({method: "POST", url: "/hooks/youpi", payload: body,
    headers: {"content-type": "application/json", "x-gateway-signature": sign("youpi-hook-secret", body)}});
  assert.equal(res.statusCode, 503);
  assert.equal(calls.length, 0);
});

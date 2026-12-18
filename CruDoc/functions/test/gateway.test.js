/* eslint-disable */
// vendorFetch: direct while GATEWAY_URL is unset; through the gateway's
// connectors once it's set, with our own vendor keys stripped.
const assert = require("assert");
const {vendorFetch, routeFor, resetGatewayToken, idempotencyHeader, setVoiceServiceUrl} = require("../lib/gateway");

let passed = 0;
async function test(name, fn) {
  try {
    await fn();
    passed++;
    console.log(`  ok  ${name}`);
  } catch (e) {
    console.error(`  FAIL ${name}\n`, e);
    process.exitCode = 1;
  }
}

function recorder() {
  const calls = [];
  const f = async (url, init = {}) => {
    calls.push({url: String(url), init});
    return new Response("{}", {status: 200});
  };
  return {calls, f};
}
const hdrs = (init) => {
  const out = {};
  new Headers(init.headers || {}).forEach((v, k) => (out[k] = v));
  return out;
};

(async () => {
  await test("no GATEWAY_URL: the vendor is called directly, unchanged", async () => {
    delete process.env.GATEWAY_URL;
    const {calls, f} = recorder();
    await vendorFetch("https://graph.facebook.com/v23.0/123456/messages",
      {method: "POST", headers: {Authorization: "Bearer shared"}, body: "{}"}, f);
    assert.equal(calls[0].url, "https://graph.facebook.com/v23.0/123456/messages");
    assert.equal(hdrs(calls[0].init).authorization, "Bearer shared");
  });

  process.env.GATEWAY_URL = "https://api.svayatta.test";
  process.env.GATEWAY_ID_TOKEN = "sa-id-token";
  resetGatewayToken();

  await test("whatsapp send → whatsapp.messages, by phone number id; our token never leaves", async () => {
    const {calls, f} = recorder();
    await vendorFetch("https://graph.facebook.com/v23.0/2222222222/messages",
      {method: "POST", headers: {"Authorization": "Bearer wa-secret", "Content-Type": "application/json"}, body: "{\"to\":\"91\"}"}, f);
    assert.equal(calls[0].url, "https://api.svayatta.test/v1/relay/whatsapp.messages");
    const h = hdrs(calls[0].init);
    assert.equal(h.authorization, "Bearer sa-id-token");
    assert.deepEqual(JSON.parse(h["x-relay-params"]), {phoneNumberId: "2222222222"});
    assert.equal(h["x-relay-method"], "POST");
    assert.ok(!JSON.stringify(h).includes("wa-secret"));
    assert.equal(calls[0].init.body, "{\"to\":\"91\"}");
  });

  await test("whatsapp connect: our app secret is removed; the clinic's new token goes as X-Vendor-Authorization", async () => {
    const {calls, f} = recorder();
    await vendorFetch("https://graph.facebook.com/v23.0/oauth/access_token", {method: "POST",
      headers: {"Content-Type": "application/json"}, body: JSON.stringify({client_id: "1", client_secret: "ours", code: "c"})}, f);
    assert.deepEqual(JSON.parse(calls[0].init.body), {client_id: "1", code: "c"});
    await vendorFetch("https://graph.facebook.com/v23.0/123456789?fields=status",
      {method: "GET", headers: {Authorization: "Bearer clinic-token"}}, f);
    const h = hdrs(calls[1].init);
    assert.equal(h["x-vendor-authorization"], "Bearer clinic-token");
    assert.deepEqual(JSON.parse(h["x-relay-params"]), {path: "/123456789", fields: "status"});
    assert.equal(calls[1].init.body, undefined);
  });

  await test("gmail: token refresh loses our client secret; send keeps the user's token", async () => {
    const {calls, f} = recorder();
    await vendorFetch("https://oauth2.googleapis.com/token", {method: "POST",
      headers: {"Content-Type": "application/x-www-form-urlencoded"},
      body: "grant_type=refresh_token&refresh_token=r&client_id=id&client_secret=ours"}, f);
    assert.equal(calls[0].url, "https://api.svayatta.test/v1/relay/google.oauth-token");
    assert.equal(calls[0].init.body, "grant_type=refresh_token&refresh_token=r");
    assert.deepEqual(JSON.parse(hdrs(calls[0].init)["x-relay-params"]), {client: "server"});
    await vendorFetch("https://gmail.googleapis.com/gmail/v1/users/me/messages/send",
      {method: "POST", headers: {Authorization: "Bearer ya29.user"}, body: "{}"}, f);
    assert.equal(hdrs(calls[1].init)["x-vendor-authorization"], "Bearer ya29.user");
  });

  await test("gemini: Google's REST body unchanged on the native route; the ?key= never leaves", async () => {
    const {calls, f} = recorder();
    await vendorFetch("https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent?key=SECRET",
      {method: "POST", headers: {"Content-Type": "application/json"}, body: "{\"contents\":[]}"}, f);
    assert.equal(calls[0].url, "https://api.svayatta.test/v1/gemini/native/v1beta/models/gemini-3.5-flash:generateContent");
    assert.ok(!calls[0].url.includes("SECRET"));
    assert.equal(calls[0].init.body, "{\"contents\":[]}");
  });

  await test("sarvam, abdm, youpi: mapped to their connectors, keys stripped", async () => {
    process.env.YOUPI_BASE_URL = "https://pay.svayatta.test/";
    const {calls, f} = recorder();
    await vendorFetch("https://api.sarvam.ai/doc-ai/v1/job/abc123/status",
      {headers: {"api-subscription-key": "sk"}}, f);
    assert.deepEqual(JSON.parse(hdrs(calls[0].init)["x-relay-params"]), {path: "/job/abc123/status"});
    assert.equal(hdrs(calls[0].init)["api-subscription-key"], undefined);

    await vendorFetch("https://abhasbx.abdm.gov.in/abha/api/v3/profile/public/certificate", {method: "GET"}, f);
    assert.deepEqual(JSON.parse(hdrs(calls[1].init)["x-relay-params"]), {path: "/profile/public/certificate", auth: false});
    await vendorFetch("https://dev.abdm.gov.in/api/hiecm/patient-share/v3/on-share", {method: "POST",
      headers: {"Authorization": "Bearer ", "X-CM-ID": "sbx", "REQUEST-ID": "r1"}, body: "{}"}, f);
    const h = hdrs(calls[2].init);
    assert.equal(calls[2].url, "https://api.svayatta.test/v1/relay/abdm.gateway");
    assert.equal(h["x-cm-id"], undefined);
    assert.equal(h["request-id"], "r1");

    await vendorFetch("https://pay.svayatta.test/api/v1/payments/p1", {method: "GET"}, f);
    assert.equal(calls[3].url, "https://api.svayatta.test/v1/relay/youpi.api");
    assert.deepEqual(JSON.parse(hdrs(calls[3].init)["x-relay-params"]), {path: "/api/v1/payments/p1"});
  });

  await test("an address with no connector still goes direct (and is logged)", async () => {
    const {calls, f} = recorder();
    await vendorFetch("https://example.org/x", {method: "GET"}, f);
    assert.equal(calls[0].url, "https://example.org/x");
    assert.equal(routeFor("https://example.org/x", false), null);
  });

  await test("razorpay: GET to read, create to write, capture and refund to payment-action; the clinic's Basic key is forwarded", async () => {
    const {calls, f} = recorder();
    const basic = "Basic " + Buffer.from("rzp_live_x:secret123").toString("base64");
    await vendorFetch("https://api.razorpay.com/v1/payments?count=1", {method: "GET", headers: {Authorization: basic}}, f);
    assert.equal(calls[0].url, "https://api.svayatta.test/v1/relay/razorpay.read");
    let h = hdrs(calls[0].init);
    assert.equal(h["x-vendor-authorization"], basic);
    assert.equal(h.authorization, "Bearer sa-id-token");
    assert.equal(h["x-relay-method"], "GET");
    assert.deepEqual(JSON.parse(h["x-relay-params"]), {path: "/v1/payments", count: "1"});
    assert.equal(calls[0].init.body, undefined);

    await vendorFetch("https://api.razorpay.com/v1/payments/qr_codes/qr_1/payments", {method: "GET", headers: {Authorization: basic}}, f);
    assert.deepEqual(JSON.parse(hdrs(calls[1].init)["x-relay-params"]), {path: "/v1/payments/qr_codes/qr_1/payments"});

    await vendorFetch("https://api.razorpay.com/v1/payment_links/", {method: "POST",
      headers: {"Authorization": basic, "Content-Type": "application/json", "Idempotency-Key": "req1-link"}, body: "{\"amount\":100}"}, f);
    assert.equal(calls[2].url, "https://api.svayatta.test/v1/relay/razorpay.write");
    h = hdrs(calls[2].init);
    assert.equal(h["idempotency-key"], "req1-link");
    assert.equal(h["x-vendor-authorization"], basic);
    assert.deepEqual(JSON.parse(h["x-relay-params"]), {path: "/v1/payment_links/"});
    assert.equal(calls[2].init.body, "{\"amount\":100}");

    await vendorFetch("https://api.razorpay.com/v1/payments/qr_codes/qr_1/close", {method: "POST", headers: {Authorization: basic}}, f);
    assert.equal(calls[3].url, "https://api.svayatta.test/v1/relay/razorpay.write");

    await vendorFetch("https://api.razorpay.com/v1/payments/pay_1/refund", {method: "POST", headers: {Authorization: basic}, body: "{}"}, f);
    assert.equal(calls[4].url, "https://api.svayatta.test/v1/relay/razorpay.payment-action");
    await vendorFetch("https://api.razorpay.com/v1/payments/pay_1/capture", {method: "POST", headers: {Authorization: basic}, body: "{}"}, f);
    assert.equal(calls[5].url, "https://api.svayatta.test/v1/relay/razorpay.payment-action");
    assert.equal(routeFor("https://api.razorpay.com/v1/orders", true, "DELETE"), null);
  });

  await test("digilocker: token loses our client secret and id, revoke and user are routed, the patient's token goes as X-Vendor-Authorization", async () => {
    const {calls, f} = recorder();
    const base = "https://digilocker.meripehchaan.gov.in/public/oauth2/1";
    await vendorFetch(base + "/token", {method: "POST", headers: {"Content-Type": "application/x-www-form-urlencoded"},
      body: "code=c&grant_type=authorization_code&client_id=ours&client_secret=shh&redirect_uri=https%3A%2F%2Fx&code_verifier=v"}, f);
    assert.equal(calls[0].url, "https://api.svayatta.test/v1/relay/digilocker.token");
    const form = new URLSearchParams(calls[0].init.body);
    assert.equal(form.get("client_secret"), null);
    assert.equal(form.get("client_id"), null);
    assert.equal(form.get("code"), "c");

    await vendorFetch(base + "/revoke", {method: "POST",
      headers: {"Authorization": "Basic b3VyczpzaGg=", "Content-Type": "application/x-www-form-urlencoded"}, body: "token=t&token_type_hint=access_token"}, f);
    assert.equal(calls[1].url, "https://api.svayatta.test/v1/relay/digilocker.revoke");
    assert.ok(!JSON.stringify(hdrs(calls[1].init)).includes("b3VyczpzaGg="));
    assert.equal(hdrs(calls[1].init)["x-vendor-authorization"], undefined);

    await vendorFetch(base + "/user", {method: "GET", headers: {Authorization: "Bearer patient-token"}}, f);
    assert.equal(calls[2].url, "https://api.svayatta.test/v1/relay/digilocker.user");
    assert.equal(hdrs(calls[2].init)["x-vendor-authorization"], "Bearer patient-token");
    assert.equal(calls[2].init.body, undefined);
  });

  await test("voice service: admin calls map to voicebot.admin actions; our x-api-key never leaves", async () => {
    setVoiceServiceUrl("https://voice.svayatta.test/");
    const {calls, f} = recorder();
    const v = "https://voice.svayatta.test";
    const params = (i) => JSON.parse(hdrs(calls[i].init)["x-relay-params"]);
    await vendorFetch(v + "/api/admin/status?deep=true", {headers: {"x-api-key": "k"}}, f);
    assert.equal(calls[0].url, "https://api.svayatta.test/v1/relay/voicebot.admin");
    assert.deepEqual(params(0), {action: "status", deep: true});
    assert.equal(hdrs(calls[0].init)["x-api-key"], undefined);
    await vendorFetch(v + "/api/admin/config", {method: "GET"}, f);
    assert.deepEqual(params(1), {action: "config"});
    await vendorFetch(v + "/api/admin/calls?clinic_external_id=c1&days=7&limit=50", {method: "GET"}, f);
    assert.deepEqual(params(2), {action: "listCalls", clinic_external_id: "c1", days: "7", limit: "50"});
    await vendorFetch(v + "/api/admin/appointments?days=30&limit=100", {method: "GET"}, f);
    assert.deepEqual(params(3), {action: "listAppointments", days: "30", limit: "100"});
    await vendorFetch(v + "/api/admin/receptionist-lines?clinic_external_id=c1", {method: "GET"}, f);
    assert.deepEqual(params(4), {action: "listLines", clinic_external_id: "c1"});
    await vendorFetch(v + "/api/admin/receptionist-lines/%2B9122", {method: "PUT", body: "{}"}, f);
    assert.deepEqual(params(5), {action: "upsertLine", twilioNumber: "+9122"});
    assert.equal(hdrs(calls[5].init)["x-relay-method"], "PUT");
    assert.equal(calls[5].init.body, "{}");
    await vendorFetch(v + "/api/admin/receptionist-lines/%2B9122", {method: "DELETE"}, f);
    assert.deepEqual(params(6), {action: "deactivateLine", twilioNumber: "+9122"});
    await vendorFetch(v + "/api/admin/clinics/c1/entitlement", {method: "PUT", body: "{\"enabled\":true}"}, f);
    assert.deepEqual(params(7), {action: "setEntitlement", clinicId: "c1"});
    setVoiceServiceUrl("");
  });

  await test("idempotencyHeader: set through the gateway only, with unsafe characters replaced", async () => {
    assert.deepEqual(idempotencyHeader("outbox_abc"), {"Idempotency-Key": "outbox_abc"});
    assert.deepEqual(idempotencyHeader("a b/c"), {"Idempotency-Key": "a_b_c"});
    assert.equal(idempotencyHeader("x".repeat(300))["Idempotency-Key"].length, 128);
    assert.deepEqual(idempotencyHeader(undefined), {});
    const {calls, f} = recorder();
    await vendorFetch("https://graph.facebook.com/v23.0/2222222222/messages",
      {method: "POST", headers: {"Authorization": "Bearer t", ...idempotencyHeader("outbox_1")}, body: "{}"}, f);
    assert.equal(hdrs(calls[0].init)["idempotency-key"], "outbox_1");
    await vendorFetch("https://gmail.googleapis.com/gmail/v1/users/me/messages/send",
      {method: "POST", headers: {"Authorization": "Bearer u", ...idempotencyHeader("mail_1")}, body: "{}"}, f);
    assert.equal(hdrs(calls[1].init)["idempotency-key"], "mail_1");
  });

  await test("GATEWAY_URL unset: razorpay, digilocker and voice calls stay direct and unchanged", async () => {
    const saved = process.env.GATEWAY_URL;
    delete process.env.GATEWAY_URL;
    setVoiceServiceUrl("https://voice.svayatta.test");
    const {calls, f} = recorder();
    const basic = "Basic abc";
    await vendorFetch("https://api.razorpay.com/v1/payments/qr_codes", {method: "POST",
      headers: {...{Authorization: basic}, ...idempotencyHeader("k")}, body: "{}"}, f);
    assert.equal(calls[0].url, "https://api.razorpay.com/v1/payments/qr_codes");
    assert.equal(hdrs(calls[0].init).authorization, basic);
    assert.equal(hdrs(calls[0].init)["idempotency-key"], undefined);
    await vendorFetch("https://digilocker.meripehchaan.gov.in/public/oauth2/1/user", {headers: {Authorization: "Bearer p"}}, f);
    assert.equal(calls[1].url, "https://digilocker.meripehchaan.gov.in/public/oauth2/1/user");
    assert.equal(hdrs(calls[1].init).authorization, "Bearer p");
    await vendorFetch("https://voice.svayatta.test/api/admin/config", {headers: {"x-api-key": "k"}}, f);
    assert.equal(calls[2].url, "https://voice.svayatta.test/api/admin/config");
    assert.equal(hdrs(calls[2].init)["x-api-key"], "k");
    setVoiceServiceUrl("");
    process.env.GATEWAY_URL = saved;
  });

  console.log(`${passed}/12 gateway routing tests passed`);
})();

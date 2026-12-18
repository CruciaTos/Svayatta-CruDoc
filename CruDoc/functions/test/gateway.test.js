/* eslint-disable */
// vendorFetch: direct while GATEWAY_URL is unset; through the gateway's
// connectors once it's set, with our own vendor keys stripped.
const assert = require("assert");
const {vendorFetch, routeFor, resetGatewayToken} = require("../lib/gateway");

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

  console.log(`${passed}/7 gateway routing tests passed`);
})();

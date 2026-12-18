/* eslint-disable */
// functions-admin vendorFetch: the voice service's admin calls reach the
// gateway's voicebot.admin connector; with GATEWAY_URL unset nothing changes.
const assert = require("assert");
const {vendorFetch, routeFor, resetGatewayToken, setVoiceServiceUrl} = require("../lib/gateway");

const hdrs = (init) => {
  const out = {};
  new Headers(init.headers || {}).forEach((v, k) => (out[k] = v));
  return out;
};
function recorder() {
  const calls = [];
  return {calls, f: async (url, init = {}) => {
    calls.push({url: String(url), init});
    return new Response("{}", {status: 200});
  }};
}

(async () => {
  const v = "https://voice.svayatta.test";
  setVoiceServiceUrl(v + "/");

  // Unset: plain fetch, key kept.
  delete process.env.GATEWAY_URL;
  let r = recorder();
  await vendorFetch(v + "/api/admin/config", {headers: {"x-api-key": "k"}}, r.f);
  assert.equal(r.calls[0].url, v + "/api/admin/config");
  assert.equal(hdrs(r.calls[0].init)["x-api-key"], "k");

  process.env.GATEWAY_URL = "https://api.svayatta.test";
  process.env.GATEWAY_ID_TOKEN = "sa-id-token";
  resetGatewayToken();

  const cases = [
    ["GET", "/api/admin/status", {action: "status"}],
    ["GET", "/api/admin/status?deep=true", {action: "status", deep: true}],
    ["GET", "/api/admin/config", {action: "config"}],
    ["GET", "/api/admin/calls?clinic_external_id=c1&twilio_number=%2B91&days=7&limit=50",
      {action: "listCalls", clinic_external_id: "c1", twilio_number: "+91", days: "7", limit: "50"}],
    ["GET", "/api/admin/appointments?days=30&limit=100", {action: "listAppointments", days: "30", limit: "100"}],
    ["GET", "/api/admin/receptionist-lines", {action: "listLines"}],
    ["GET", "/api/admin/receptionist-lines?clinic_external_id=c1", {action: "listLines", clinic_external_id: "c1"}],
    ["PUT", "/api/admin/receptionist-lines/%2B9122", {action: "upsertLine", twilioNumber: "+9122"}],
    ["DELETE", "/api/admin/receptionist-lines/%2B9122", {action: "deactivateLine", twilioNumber: "+9122"}],
    ["PUT", "/api/admin/clinics/c1/entitlement", {action: "setEntitlement", clinicId: "c1"}],
  ];
  for (const [method, path, params] of cases) {
    r = recorder();
    const body = method === "PUT" ? "{\"a\":1}" : undefined;
    await vendorFetch(v + path, {method, headers: {"x-api-key": "k", "content-type": "application/json"}, body}, r.f);
    const c = r.calls[0];
    assert.equal(c.url, "https://api.svayatta.test/v1/relay/voicebot.admin", path);
    const h = hdrs(c.init);
    assert.deepEqual(JSON.parse(h["x-relay-params"]), params, path);
    assert.equal(h["x-relay-method"], method);
    assert.equal(h["x-api-key"], undefined);
    assert.equal(h.authorization, "Bearer sa-id-token");
    assert.equal(c.init.body, body);
  }
  // Wrong method or unknown path: no connector for it.
  assert.equal(routeFor(v + "/api/admin/config", false, "PUT"), null);
  assert.equal(routeFor(v + "/api/admin/other", false, "GET"), null);
  assert.equal(routeFor(v + "/other", false, "GET"), null);

  console.log("functions-admin gateway routing tests passed");
})().catch((e) => {
  console.error(e);
  process.exit(1);
});

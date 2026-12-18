import {test} from "node:test";
import assert from "node:assert/strict";

import {BACKEND, FetchCall, OWNER, makeApp} from "./helpers";

const ok = (body: unknown = {ok: true}, status = 200) =>
  async () => new Response(JSON.stringify(body), {status, headers: {"content-type": "application/json"}});

function relay(token: string, method: string, params: Record<string, unknown>, body = "") {
  return {
    method: "POST" as const,
    url: "/v1/relay/voicebot.admin",
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": "application/json",
      "x-relay-method": method,
      "x-relay-params": JSON.stringify(params),
    },
    payload: body,
  };
}

const hdr = (c: FetchCall, name: string) => (c.init.headers as Record<string, string>)[name];

test("voicebot: reads go to the voice service's fixed address with the gateway's admin key", async () => {
  const {app, calls} = await makeApp({fetch: ok({lines: []})});
  const res = await app.inject(relay(BACKEND, "GET", {action: "status", deep: true}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://voice.test/api/admin/status?deep=true");
  assert.equal(hdr(calls[0], "x-api-key"), "voice-admin-key");

  await app.inject(relay(BACKEND, "GET", {action: "config"}));
  assert.equal(calls[1].url, "https://voice.test/api/admin/config");
  await app.inject(relay(BACKEND, "GET", {action: "listCalls", clinic_external_id: "clinicA", days: 7, limit: 50}));
  assert.equal(calls[2].url, "https://voice.test/api/admin/calls?clinic_external_id=clinicA&days=7&limit=50");
  await app.inject(relay(BACKEND, "GET", {action: "listAppointments", days: 30}));
  assert.equal(calls[3].url, "https://voice.test/api/admin/appointments?days=30");
  await app.inject(relay(BACKEND, "GET", {action: "listLines", clinic_external_id: "clinicA"}));
  assert.equal(calls[4].url, "https://voice.test/api/admin/receptionist-lines?clinic_external_id=clinicA");
});

test("voicebot: line and entitlement changes are PUT/DELETE with the right path and a JSON object", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  const line = JSON.stringify({clinic_external_id: "clinicA", language: "en-IN"});
  let res = await app.inject(relay(BACKEND, "PUT", {action: "upsertLine", twilioNumber: "+918064261740"}, line));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://voice.test/api/admin/receptionist-lines/%2B918064261740");
  assert.equal(calls[0].init.method, "PUT");
  assert.equal(Buffer.from(calls[0].init.body as Uint8Array).toString(), line);

  res = await app.inject(relay(BACKEND, "DELETE", {action: "deactivateLine", twilioNumber: "+918064261740"}, "{\"x\":1}"));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[1].init.method, "DELETE");
  assert.equal(calls[1].init.body, undefined, "no body goes with a DELETE");

  await app.inject(relay(BACKEND, "PUT", {action: "setEntitlement", clinicId: "clinicA"}, "{\"enabled\":true}"));
  assert.equal(calls[2].url, "https://voice.test/api/admin/clinics/clinicA/entitlement");
});

test("voicebot: unknown actions, the wrong method, bad ids and addresses in the body are refused", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  const cases: [string, Record<string, unknown>, string][] = [
    ["GET", {action: "shutdown"}, ""],
    ["GET", {}, ""],
    ["PUT", {action: "status"}, "{}"],
    ["GET", {action: "upsertLine", twilioNumber: "+91"}, ""],
    ["PUT", {action: "upsertLine", twilioNumber: "../../admin/x"}, "{}"],
    ["PUT", {action: "upsertLine", twilioNumber: "+91"}, "{\"webhook_url\":\"https://evil.example\"}"],
    ["PUT", {action: "setEntitlement", clinicId: "a/b"}, "{}"],
    ["PUT", {action: "setEntitlement", clinicId: "c1"}, "nope"],
    ["GET", {action: "listCalls", days: "7;x"}, ""],
  ];
  for (const [method, params, body] of cases) {
    const res = await app.inject(relay(BACKEND, method, params, body));
    assert.equal(res.statusCode, 400, `${method} ${JSON.stringify(params)}`);
  }
  assert.equal(calls.length, 0);
});

test("voicebot: only our backends; the kill switch and an unset or insecure address stop the call", async () => {
  const {app, calls, switches, deps} = await makeApp({fetch: ok()});
  assert.equal((await app.inject(relay(OWNER, "GET", {action: "status"}))).statusCode, 403);

  deps.vendors.voicebot.baseUrl = "http://voice.example";
  let res = await app.inject(relay(BACKEND, "GET", {action: "status"}));
  assert.equal(res.statusCode, 503, "plain http to a remote host");
  deps.vendors.voicebot.baseUrl = "";
  res = await app.inject(relay(BACKEND, "GET", {action: "status"}));
  assert.equal(res.json().error, "not_configured");
  deps.vendors.voicebot.baseUrl = "http://localhost:8000";
  assert.equal((await app.inject(relay(BACKEND, "GET", {action: "config"}))).statusCode, 200);
  deps.vendors.voicebot.baseUrl = "https://voice.test";
  deps.vendors.voicebot.adminKey = "";
  assert.equal((await app.inject(relay(BACKEND, "GET", {action: "config"}))).statusCode, 503);
  deps.vendors.voicebot.adminKey = "voice-admin-key";

  switches.set({vendors: {voicebot: {enabled: false}}});
  res = await app.inject(relay(BACKEND, "GET", {action: "config"}));
  assert.equal(res.statusCode, 503);
  assert.equal(res.json().error, "disabled");
  assert.equal(calls.length, 1, "only the localhost call went out");
});

test("voicebot: the admin key never shows in an answer or the audit record", async () => {
  const {app, audit} = await makeApp({fetch: ok({detail: "no such line"}, 404)});
  const res = await app.inject(relay(BACKEND, "DELETE", {action: "deactivateLine", twilioNumber: "+91999"}));
  assert.equal(res.statusCode, 404, "the voice service's own status comes back");
  assert.ok(!(res.body + JSON.stringify(res.headers) + JSON.stringify(audit.records)).includes("voice-admin-key"));
  assert.equal(audit.records[0].outcome, "vendor_404");
});

test("voicebot: a line may carry its booking system's base_url, and nothing else that looks like an address", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  const withBase = JSON.stringify({clinic: {config: {appointment_provider_config: {base_url: "https://book.example/api"}}}});
  let res = await app.inject(relay(BACKEND, "PUT", {action: "upsertLine", twilioNumber: "+918064261740"}, withBase));
  assert.equal(res.statusCode, 200);
  assert.equal(calls.length, 1);

  const other = JSON.stringify({clinic: {config: {webhook_url: "https://evil.example"}}});
  res = await app.inject(relay(BACKEND, "PUT", {action: "upsertLine", twilioNumber: "+918064261740"}, other));
  assert.equal(res.statusCode, 400);
  const elsewhere = JSON.stringify({clinic: {config: {other_config: {base_url: "https://evil.example"}}}});
  res = await app.inject(relay(BACKEND, "PUT", {action: "upsertLine", twilioNumber: "+918064261740"}, elsewhere));
  assert.equal(res.statusCode, 400);
  assert.equal(calls.length, 1);
});

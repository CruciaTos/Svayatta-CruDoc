import {test} from "node:test";
import assert from "node:assert/strict";

import {Authenticator} from "../src/auth";
import {GatewayError} from "../src/errors";
import {POLICIES} from "../src/policy";
import {Switches} from "../src/switches";
import {OWNER, fakeAuthDeps, makeApp} from "./helpers";

type Docs = [string, Record<string, unknown> | undefined][];

test("Super Admin's vendor document: enabled false turns every operation of that vendor off", () => {
  const s = new Switches();
  assert.equal(s.isOn("razorpay", "read"), true);
  s.setAdminConfig([["razorpay", {enabled: false}], ["gemini", {enabled: true}]]);
  for (const op of ["read", "write", "payment-action", "hook"]) assert.equal(s.isOn("razorpay", op), false, op);
  assert.equal(s.isOn("gemini", "generate"), true);
  assert.equal(s.isOn("sarvam", "stt"), true);
});

test("Super Admin's disabledOps switch single operations off, junk entries are ignored", () => {
  const s = new Switches();
  s.setAdminConfig([["whatsapp", {disabledOps: [" messages ", "hook", 7, "", null]}]]);
  assert.equal(s.isOn("whatsapp", "messages"), false);
  assert.equal(s.isOn("whatsapp", "hook"), false);
  assert.equal(s.isOn("whatsapp", "graph"), true);
  s.setAdminConfig([["whatsapp", {disabledOps: "messages"}], ["sarvam", {enabled: "no"}]]);
  assert.equal(s.isOn("whatsapp", "messages"), true, "a malformed field changes nothing");
  assert.equal(s.isOn("sarvam", "stt"), true);
});

test("an operation is off if EITHER document says off; neither switches the other back on", () => {
  const s = new Switches();
  s.set({vendors: {sarvam: {ops: {"stt-stream": false}}, youpi: {enabled: false}}});
  s.setAdminConfig([["sarvam", {enabled: true, disabledOps: ["stt"]}]]);
  assert.equal(s.isOn("sarvam", "stt"), false, "Super Admin's");
  assert.equal(s.isOn("sarvam", "stt-stream"), false, "gateway_config/switches'");
  assert.equal(s.isOn("sarvam", "docai"), true);
  assert.equal(s.isOn("youpi", "api"), false, "youpi has no Super Admin document");
  s.setAdminConfig([]);
  assert.equal(s.isOn("sarvam", "stt"), true, "a deleted document stops applying");
  assert.equal(s.isOn("sarvam", "stt-stream"), false, "the other source stays in force");
  s.set(undefined);
  assert.equal(s.isOn("sarvam", "stt-stream"), true);
});

test("gatewayConfig/global: masking and App Check, with the legacy document still counted", () => {
  const s = new Switches();
  assert.equal(s.maskingOn(), true);
  assert.equal(s.appCheckEnforced(), false);
  s.setAdminConfig([["global", {maskingEnabled: false, enforceAppCheck: true}]] as Docs);
  assert.equal(s.maskingOn(), false);
  assert.equal(s.appCheckEnforced(), true);
  s.setAdminConfig([["global", {maskingEnabled: true, enforceAppCheck: false}]] as Docs);
  assert.equal(s.maskingOn(), true);
  assert.equal(s.appCheckEnforced(), false);
  s.set({maskingEnabled: false});
  assert.equal(s.maskingOn(), false, "gateway_config/switches can still turn masking off");
  s.set({});
  s.setAdminConfig([]);
  assert.equal(s.maskingOn(), true);
});

test("a Super Admin kill switch reaches a real request", async () => {
  const {app, calls, switches} = await makeApp();
  const ask = () => app.inject({
    method: "POST", url: "/v1/sarvam/stt",
    headers: {authorization: `Bearer ${OWNER}`, "content-type": "application/octet-stream"},
    payload: Buffer.alloc(3200, 1),
  });
  assert.equal((await ask()).statusCode, 200);
  switches.setAdminConfig([["sarvam", {disabledOps: ["stt"]}]]);
  const res = await ask();
  assert.equal(res.statusCode, 503);
  assert.equal(res.json().error, "disabled");
  assert.equal(calls.length, 1, "nothing went to the vendor");
  switches.setAdminConfig([["sarvam", {enabled: true}]]);
  assert.equal((await ask()).statusCode, 200);
});

test("every Super Admin vendor name is a vendor the gateway knows, except those listed", () => {
  const adminVendors = ["gemini", "sarvam", "whatsapp", "gmail", "google", "places", "abdm", "voicebot", "razorpay",
    "digilocker", "github"];
  const known = new Set(Object.values(POLICIES).map((p) => p.vendor));
  for (const v of adminVendors) assert.ok(known.has(v), v);
  assert.deepEqual([...known].filter((v) => !adminVendors.includes(v)), ["youpi"]);
});

test("enforceAppCheck from Super Admin tightens the mode, never loosens it", async () => {
  const s = new Switches();
  const stt = POLICIES["sarvam.stt"];
  const mk = (mode: "off" | "monitor" | "enforce") =>
    new Authenticator(fakeAuthDeps({appCheckMode: mode, forceAppCheck: () => s.appCheckEnforced()}).authDeps);
  const creds = {authorization: `Bearer ${OWNER}`};
  const code = async (p: Promise<unknown>) => {
    try {
      await p;
      return "ok";
    } catch (e) {
      return (e as GatewayError).code;
    }
  };

  assert.equal(await code(mk("monitor").authenticate(creds, stt)), "ok");
  s.setAdminConfig([["global", {enforceAppCheck: true}]] as Docs);
  assert.equal(await code(mk("monitor").authenticate(creds, stt)), "forbidden");
  assert.equal(await code(mk("off").authenticate(creds, stt)), "forbidden");
  assert.equal((await mk("monitor").authenticate({...creds, appCheck: "good-appcheck"}, stt)).appCheck, "valid");
  s.setAdminConfig([["global", {enforceAppCheck: false}]] as Docs);
  assert.equal(await code(mk("monitor").authenticate(creds, stt)), "ok");
  assert.equal(await code(mk("enforce").authenticate(creds, stt)), "forbidden", "the deploy setting still wins");
});

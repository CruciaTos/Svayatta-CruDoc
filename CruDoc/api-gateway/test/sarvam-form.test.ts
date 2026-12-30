import assert from "node:assert/strict";
import {test} from "node:test";

import {POLICIES} from "../src/policy";
import {EXMEMBER, MEMBER, OWNER, makeApp} from "./helpers";

const url = "/v1/sarvam/form";
const auth = (t: string) => ({authorization: `Bearer ${t}`});
const payload = {system: "rules", prompt: "add gloves for Ramesh", maxTokens: 99_999, model: "other"};
const answer = async () => new Response(JSON.stringify({
  choices: [{message: {content: "{\"name\":\"Gloves\"}"}}],
  usage: {prompt_tokens: 7, completion_tokens: 3},
}));

test("form: the sentence goes to Sarvam's chat model, and the audit holds no words", async () => {
  const {app, calls, audit} = await makeApp({fetch: answer});
  const res = await app.inject({method: "POST", url, headers: auth(MEMBER), payload});
  assert.equal(res.statusCode, 200);
  assert.deepEqual(res.json(), {text: "{\"name\":\"Gloves\"}", inputTokens: 7, outputTokens: 3});

  assert.equal(calls[0].url, "https://sarvam.test/chat");
  assert.equal((calls[0].init.headers as Record<string, string>)["api-subscription-key"], "sarvam-test-key");
  const sent = JSON.parse(String(calls[0].init.body));
  // The caller chooses neither the model nor an unlimited reply.
  assert.deepEqual([sent.model, sent.max_tokens], ["form-test-model", 2048]);
  assert.equal(sent.messages[1].content, "add gloves for Ramesh");

  const r = audit.records[0];
  assert.deepEqual([r.vendor, r.op, r.status, r.outcome, r.clinicId, r.model],
    ["sarvam", "form", 200, "ok", "clinicA", "form-test-model"]);
  assert.doesNotMatch(JSON.stringify(r), /gloves|Ramesh/i);
});

test("form: strangers, bad bodies and big bodies are refused without calling Sarvam", async () => {
  const {app, calls} = await makeApp({fetch: answer});
  const post = async (headers: Record<string, string>, body: object) =>
    (await app.inject({method: "POST", url, headers, payload: body})).statusCode;
  assert.equal(await post({}, payload), 401);
  assert.equal(await post(auth(EXMEMBER), payload), 403);
  assert.equal(await post(auth(OWNER), {system: "x"}), 400);
  assert.equal(await post(auth(OWNER), {system: "x", prompt: "y".repeat(POLICIES["sarvam.form"].maxBytes)}), 413);
  assert.equal(calls.length, 0);
});

test("form: Super Admin can switch it off on its own, or with the rest of Sarvam", async () => {
  const {app, switches, calls} = await makeApp({fetch: answer});
  const status = async () => (await app.inject({method: "POST", url, headers: auth(OWNER), payload})).statusCode;
  switches.setAdminConfig([["sarvam", {disabledOps: ["form"]}]]);
  assert.equal(await status(), 503);
  switches.setAdminConfig([["sarvam", {enabled: false}]]);
  assert.equal(await status(), 503);
  assert.equal(calls.length, 0);
  switches.setAdminConfig([]);
  assert.equal(await status(), 200);
});

test("form: a Sarvam failure never brings its text back, and calls are limited per user", async () => {
  const bad = await makeApp({fetch: async () => new Response("secret words", {status: 429})});
  const res = await bad.app.inject({method: "POST", url, headers: auth(OWNER), payload});
  assert.deepEqual([res.statusCode, res.json().error], [502, "vendor_error"]);
  assert.ok(!res.body.includes("secret"));

  const {app} = await makeApp({fetch: answer});
  let last = 0;
  for (let i = 0; i <= POLICIES["sarvam.form"].rate.user; i++) {
    last = (await app.inject({method: "POST", url, headers: auth(OWNER), payload})).statusCode;
  }
  assert.equal(last, 429);
});

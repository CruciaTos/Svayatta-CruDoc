import {test} from "node:test";
import assert from "node:assert/strict";

import {POLICIES} from "../src/policy";
import {BACKEND, MEMBER, OWNER, makeApp, tone} from "./helpers";

const pcmHeaders = (t: string) => ({
  authorization: `Bearer ${t}`,
  "content-type": "application/octet-stream",
});

test("speech-to-text: the clip goes to Sarvam with the key in a header, and the transcript comes back", async () => {
  const {app, calls, audit} = await makeApp();
  const res = await app.inject({
    method: "POST",
    url: "/v1/sarvam/stt",
    headers: {...pcmHeaders(MEMBER), "x-hints": encodeURIComponent("Ramesh Kumar, Sita"), "x-mode": "dictation"},
    payload: tone(1),
  });
  assert.equal(res.statusCode, 200);
  assert.equal(res.json().text, "hello there");

  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, "https://sarvam.test/speech-to-text");
  const headers = calls[0].init.headers as Record<string, string>;
  assert.equal(headers["api-subscription-key"], "sarvam-test-key");
  const form = calls[0].init.body as FormData;
  assert.equal(form.get("model"), "saaras:v4");
  const terms = JSON.parse(String(form.get("keyterms")));
  assert.deepEqual(terms.slice(0, 2), ["Ramesh Kumar", "Sita"]);
  assert.ok(terms.includes("pain score"), "dictation words for X-Mode: dictation");
  assert.deepEqual([form.get("language_code"), form.get("mode")], ["en-IN", null], "dictation as before");

  assert.equal(audit.records.length, 1);
  const r = audit.records[0];
  assert.deepEqual(
    [r.vendor, r.op, r.status, r.outcome, r.uid, r.clinicId, r.callerKind],
    ["sarvam", "stt", 200, "ok", "uMember", "clinicA", "user"],
  );
  assert.equal(r.bytesIn, 32_000);
  // Bodies are never in the audit record.
  assert.ok(!JSON.stringify(r).includes("hello"));
});

test("speech-to-text: a command is heard in any language, English words in English letters", async () => {
  const {app, calls} = await makeApp();
  const res = await app.inject({method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(MEMBER), payload: tone(1)});
  assert.equal(res.statusCode, 200);
  const form = calls[0].init.body as FormData;
  assert.deepEqual([form.get("language_code"), form.get("mode")], ["unknown", "codemix"]);
});

test("speech-to-text: the doctor's choice of writing, from any language", async () => {
  for (const style of ["translit", "translate"]) {
    const {app, calls} = await makeApp();
    const res = await app.inject({
      method: "POST", url: "/v1/sarvam/stt", payload: tone(1),
      headers: {...pcmHeaders(MEMBER), "x-mode": "dictation", "x-style": style},
    });
    assert.equal(res.statusCode, 200);
    const form = calls[0].init.body as FormData;
    assert.deepEqual([form.get("language_code"), form.get("mode")], ["unknown", style]);
  }
  // Anything else is ignored: dictation as before.
  const {app, calls} = await makeApp();
  await app.inject({
    method: "POST", url: "/v1/sarvam/stt", payload: tone(1),
    headers: {...pcmHeaders(MEMBER), "x-mode": "dictation", "x-style": "poem"},
  });
  assert.equal((calls[0].init.body as FormData).get("mode"), null);
});

test("speech-to-text: silence is answered without calling Sarvam", async () => {
  const {app, calls} = await makeApp();
  const res = await app.inject({
    method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(OWNER), payload: Buffer.alloc(32_000),
  });
  assert.deepEqual(res.json(), {text: "", ms: 0});
  assert.equal(calls.length, 0);
});

test("speech-to-text: unauthenticated, switched off and oversized requests are refused and audited", async () => {
  const {app, switches, audit, calls} = await makeApp();

  let res = await app.inject({method: "POST", url: "/v1/sarvam/stt", payload: tone(1),
    headers: {"content-type": "application/octet-stream"}});
  assert.equal(res.statusCode, 401);
  assert.deepEqual(Object.keys(res.json()).sort(), ["error", "message", "retryable"]);

  res = await app.inject({method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(OWNER),
    payload: Buffer.alloc(POLICIES["sarvam.stt"].maxBytes + 2)});
  assert.equal(res.statusCode, 413);
  assert.equal(res.json().error, "too_large");

  switches.set({vendors: {sarvam: {ops: {stt: false}}}});
  res = await app.inject({method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(OWNER), payload: tone(1)});
  assert.equal(res.statusCode, 503);
  assert.deepEqual(res.json(), {
    error: "disabled", message: "sarvam stt is switched off in Super Admin.", retryable: true,
  });

  switches.set({vendors: {sarvam: {enabled: true}}});
  res = await app.inject({method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(OWNER), payload: tone(1)});
  assert.equal(res.statusCode, 200);

  assert.equal(calls.length, 1);
  assert.deepEqual(audit.records.map((r) => [r.status, r.outcome]), [
    [401, "unauthenticated"], [413, "too_large"], [503, "disabled"], [200, "ok"],
  ]);
});

test("speech-to-text: a Sarvam failure is a retryable vendor_error and its body never comes back", async () => {
  const {app} = await makeApp({
    fetch: async () => new Response("secret transcript in an error", {status: 500}),
  });
  const res = await app.inject({method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(OWNER), payload: tone(1)});
  assert.equal(res.statusCode, 502);
  assert.deepEqual(res.json(), {error: "vendor_error", message: "Sarvam answered 500.", retryable: true});
  assert.ok(!res.body.includes("secret"));
});

test("rate limit: per user, per minute", async () => {
  const {app} = await makeApp();
  const limit = POLICIES["sarvam.stt"].rate.user;
  let last = 0;
  for (let i = 0; i <= limit; i++) {
    const res = await app.inject({method: "POST", url: "/v1/sarvam/stt", headers: pcmHeaders(OWNER),
      payload: Buffer.alloc(64)});
    last = res.statusCode;
  }
  assert.equal(last, 429);
});

test("gemini: only allowed models and fields are forwarded, with the key in a header", async () => {
  const {app, calls, audit} = await makeApp({
    fetch: async () => new Response(JSON.stringify({candidates: [{content: {parts: [{text: "hi"}]}}]}), {status: 200}),
  });
  let res = await app.inject({
    method: "POST", url: "/v1/gemini/generate",
    headers: {authorization: `Bearer ${BACKEND}`, "x-clinic-id": "clinicA"},
    payload: {
      model: "models/gemini-3.5-flash",
      contents: [{role: "user", parts: [{text: "hello"}]}],
      generationConfig: {temperature: 0},
      url: "https://evil.example/steal",
    },
  });
  assert.equal(res.statusCode, 200);
  assert.equal(res.json().candidates[0].content.parts[0].text, "hi");
  assert.equal(calls[0].url, "https://gemini.test/v1beta/models/gemini-3.5-flash:generateContent");
  assert.ok(!calls[0].url.includes("key="), "the key never goes in the URL");
  assert.equal((calls[0].init.headers as Record<string, string>)["x-goog-api-key"], "gemini-test-key");
  assert.deepEqual(Object.keys(JSON.parse(String(calls[0].init.body))).sort(), ["contents", "generationConfig"]);
  assert.equal(audit.records[0].model, "gemini-3.5-flash");
  assert.equal(audit.records[0].callerKind, "service");

  res = await app.inject({
    method: "POST", url: "/v1/gemini/generate", headers: {authorization: `Bearer ${OWNER}`},
    payload: {model: "gemini-ultra-9", contents: [{parts: [{text: "x"}]}]},
  });
  assert.equal(res.statusCode, 400);
  assert.equal(calls.length, 1);
});

test("gemini: an error passes on only Gemini's status name", async () => {
  const {app} = await makeApp({
    fetch: async () => new Response(JSON.stringify({error: {status: "INVALID_ARGUMENT", message: "patient Ramesh..."}}),
      {status: 400}),
  });
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/generate", headers: {authorization: `Bearer ${OWNER}`},
    payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "x"}]}]},
  });
  assert.equal(res.statusCode, 502);
  assert.equal(res.json().message, "Gemini answered 400 (INVALID_ARGUMENT).");
  assert.equal(res.json().retryable, false);
  assert.ok(!res.body.includes("Ramesh"));
});

test("gemini stream: server-sent events pass straight through", async () => {
  const events = ['data: {"n":1}\n\n', 'data: {"n":2}\n\n'];
  const {app, calls, audit} = await makeApp({
    fetch: async () => new Response(new ReadableStream({
      start(c) {
        for (const e of events) c.enqueue(new TextEncoder().encode(e));
        c.close();
      },
    }), {status: 200, headers: {"content-type": "text/event-stream"}}),
  });
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/stream", headers: {authorization: `Bearer ${OWNER}`},
    payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "x"}]}]},
  });
  assert.equal(res.statusCode, 200);
  assert.equal(res.headers["content-type"], "text/event-stream");
  assert.equal(res.body, events.join(""));
  assert.ok(calls[0].url.endsWith(":streamGenerateContent?alt=sse"));
  assert.equal(audit.records.length, 1);
  assert.equal(audit.records[0].bytesOut, Buffer.byteLength(events.join("")));
});

test("not an open proxy: unknown routes are 404, and CORS only for our origins", async () => {
  const {app} = await makeApp();
  let res = await app.inject({method: "POST", url: "/v1/anything/else", headers: {authorization: `Bearer ${OWNER}`}});
  assert.equal(res.statusCode, 404);

  res = await app.inject({method: "OPTIONS", url: "/v1/sarvam/stt",
    headers: {origin: "https://superadmin.svayatta.in", "access-control-request-method": "POST"}});
  assert.equal(res.statusCode, 204);
  assert.equal(res.headers["access-control-allow-origin"], "https://superadmin.svayatta.in");

  res = await app.inject({method: "OPTIONS", url: "/v1/sarvam/stt",
    headers: {origin: "https://evil.example", "access-control-request-method": "POST"}});
  assert.equal(res.statusCode, 403);

  res = await app.inject({method: "GET", url: "/healthz"});
  assert.deepEqual(res.json(), {ok: true});
});

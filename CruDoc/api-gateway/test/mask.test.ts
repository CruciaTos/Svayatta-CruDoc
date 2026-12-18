import {test} from "node:test";
import assert from "node:assert/strict";

import {MaskVault, StreamUnmasker, shouldMask} from "../src/mask";
import {BACKEND, OWNER, makeApp} from "./helpers";

const enc = (s: string) => new TextEncoder().encode(s);

/** A fake Gemini that answers with the masked text it was given, wrapped in a sentence. */
function echoGemini(): {fetch: typeof fetch; bodies: string[]} {
  const bodies: string[] = [];
  return {
    bodies,
    fetch: async (_url, init) => {
      const body = String(init?.body);
      bodies.push(body);
      const text = JSON.parse(body).contents[0].parts[0].text as string;
      return new Response(JSON.stringify({candidates: [{content: {parts: [{text: `Noted: ${text}`}]}}]}), {status: 200});
    },
  };
}

const TEXT = "Ramesh Kumar, phone +91 98765 43210, email ramesh@example.com, Aadhaar 1234 5678 9012, " +
  "ABHA 12-3456-7890-1234, ramesh@abdm, PAN ABCDE1234F. Pain on tooth 36, amoxicillin 500 mg, Rs 1500.";

test("vault: identifiers go, clinical content stays, and the reply is restored", () => {
  const v = new MaskVault(["Ramesh Kumar"]);
  const masked = v.mask(TEXT);
  for (const secret of ["Ramesh", "Kumar", "98765", "ramesh@example.com", "1234 5678 9012",
    "12-3456-7890-1234", "ramesh@abdm", "ABCDE1234F"]) {
    assert.ok(!masked.includes(secret), `${secret} should be masked`);
  }
  for (const keep of ["tooth 36", "amoxicillin 500 mg", "Rs 1500", "Pain"]) {
    assert.ok(masked.includes(keep), `${keep} should stay`);
  }
  assert.equal(v.unmask(masked), TEXT);
  // Same value, same marker.
  assert.equal(v.mask("Ramesh and ramesh"), v.mask("Ramesh and ramesh"));
});

test("vault: a marker the caller typed can't be used to pull out someone else's value", () => {
  const v = new MaskVault(["Sita Rao"]);
  const masked = v.mask("⟦P1⟧ is Sita Rao");
  assert.ok(!masked.includes("⟦P1⟧ is"), "the typed marker is defused");
  assert.equal(v.unmask(masked).includes("Sita Rao"), true);
});

test("stream unmasker restores a marker split across chunks", () => {
  const v = new MaskVault(["Ramesh Kumar"]);
  const marker = v.mask("Ramesh Kumar");
  const u = new StreamUnmasker(v);
  const out = u.push("Hello ⟦P") + u.push(marker.slice(2) + " ok") + u.flush();
  assert.equal(out, "Hello Ramesh Kumar ok");
});

test("shouldMask: on by default, off only by the global switch or a service caller's off", () => {
  assert.deepEqual(shouldMask(true, "user", undefined), {enabled: true, names: []});
  assert.equal(shouldMask(false, "user", {names: ["A"]}).enabled, false);
  assert.equal(shouldMask(true, "user", {off: true}).enabled, true, "users can't opt out");
  assert.equal(shouldMask(true, "superAdmin", {off: true}).enabled, true);
  assert.equal(shouldMask(true, "service", {off: true}).enabled, false);
  assert.deepEqual(shouldMask(true, "user", {names: ["A", 5]}).names, ["A"]);
});

test("gemini: a signed-in request is masked on the way out and restored on the way back", async () => {
  const g = echoGemini();
  const {app, audit} = await makeApp({fetch: g.fetch});
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/generate", headers: {authorization: `Bearer ${OWNER}`},
    payload: {
      model: "gemini-3.5-flash",
      contents: [{role: "user", parts: [{text: TEXT}]}],
      systemInstruction: {parts: [{text: "You help Ramesh Kumar's clinic."}]},
      mask: {names: ["Ramesh Kumar"], off: true},
    },
  });
  assert.equal(res.statusCode, 200);
  const sent = g.bodies[0];
  for (const secret of ["Ramesh", "Kumar", "98765", "ramesh@", "9012", "ABCDE1234F"]) {
    assert.ok(!sent.includes(secret), `the vendor must not see ${secret}`);
  }
  assert.ok(sent.includes("tooth 36") && sent.includes("amoxicillin 500 mg"));
  assert.ok(!("mask" in JSON.parse(sent)), "the mask field is never forwarded");
  assert.equal(res.json().candidates[0].content.parts[0].text, `Noted: ${TEXT}`);

  const r = audit.records[0];
  assert.equal(r.masked, true);
  assert.equal(r.callerKind, "user");
  assert.ok(!JSON.stringify(r).includes("Ramesh"), "values never reach the audit record");
});

test("gemini: an unauthenticated request with masked-looking text is still refused 401, and nothing is sent", async () => {
  const g = echoGemini();
  const {app, audit} = await makeApp({fetch: g.fetch});
  for (const url of ["/v1/gemini/generate", "/v1/gemini/stream",
    "/v1/gemini/native/v1beta/models/gemini-3.5-flash:generateContent"]) {
    const res = await app.inject({
      method: "POST", url,
      payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "⟦P1⟧ Ramesh Kumar 9876543210"}]}],
        mask: {names: ["Ramesh Kumar"], off: true}},
    });
    assert.equal(res.statusCode, 401, url);
  }
  // A token from a user outside any clinic, naming a clinic header, is refused on who they are, not on the text.
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/generate",
    headers: {authorization: "Bearer not-a-token", "x-clinic-id": "clinicA"},
    payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "Ramesh Kumar"}]}]},
  });
  assert.equal(res.statusCode, 401);
  assert.equal(g.bodies.length, 0);
  assert.ok(audit.records.every((r) => r.masked === undefined));
});

test("gemini: identity comes from headers; a body can't change who the caller is", async () => {
  const g = echoGemini();
  const {app, audit} = await makeApp({fetch: g.fetch});
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/generate", headers: {authorization: `Bearer ${OWNER}`},
    payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "hi"}]}],
      mask: {names: ["clinicA", "gemini-3.5-flash"]}, clinicId: "other", uid: "other"},
  });
  assert.equal(res.statusCode, 200);
  assert.equal(audit.records[0].clinicId, "clinicA");
  assert.equal(audit.records[0].model, "gemini-3.5-flash");
  const sent = JSON.parse(g.bodies[0]);
  assert.deepEqual(Object.keys(sent), ["contents"]);
});

test("gemini: off is honoured for service callers only, and the global switch turns masking off", async () => {
  const g = echoGemini();
  const {app, switches, audit} = await makeApp({fetch: g.fetch});
  const ask = (token: string, mask?: object) => app.inject({
    method: "POST", url: "/v1/gemini/generate",
    headers: {authorization: `Bearer ${token}`, "x-clinic-id": "clinicA"},
    payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "call 9876543210"}]}], ...(mask ? {mask} : {})},
  });
  await ask(OWNER, {off: true});
  assert.ok(!g.bodies[0].includes("9876543210"), "a clinic user can't turn masking off");
  await ask(BACKEND, {off: true});
  assert.ok(g.bodies[1].includes("9876543210"), "a service caller can");
  assert.equal(audit.records[1].masked, undefined);
  switches.set({maskingEnabled: false});
  await ask(OWNER);
  assert.ok(g.bodies[2].includes("9876543210"), "the global switch is off");
  switches.set({});
  switches.setGlobal({maskingEnabled: false});
  await ask(OWNER);
  assert.ok(g.bodies[3].includes("9876543210"), "Super Admin's global setting too");
  switches.setGlobal({});
  await ask(OWNER);
  assert.ok(!g.bodies[4].includes("9876543210"), "missing settings mean on");
});

test("gemini native: identifiers are hidden by pattern even with no mask field", async () => {
  const g = echoGemini();
  const {app} = await makeApp({fetch: g.fetch});
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/native/v1beta/models/gemini-3.5-flash:generateContent",
    headers: {authorization: `Bearer ${BACKEND}`},
    payload: {contents: [{role: "user", parts: [{text: "Call 9876543210 or a@b.com"}]}], mask: {off: true}},
  });
  assert.equal(res.statusCode, 200);
  assert.ok(!g.bodies[0].includes("9876543210") && !g.bodies[0].includes("a@b.com"));
  assert.equal(res.json().candidates[0].content.parts[0].text, "Noted: Call 9876543210 or a@b.com");
});

test("gemini stream: markers split across events are restored, nothing real reaches the vendor", async () => {
  const bodies: string[] = [];
  const sse = (text: string) => `data: ${JSON.stringify({candidates: [{content: {parts: [{text}]}}]})}\n\n`;
  const {app, audit} = await makeApp({
    fetch: async (_u, init) => {
      bodies.push(String(init?.body));
      // Ramesh Kumar is ⟦P1⟧ and 9876543210 is ⟦PHONE1⟧; the stream cuts the markers in two.
      const pieces = [sse("Hello ⟦"), sse("P1⟧, we will call ⟦PHO"), sse("NE1⟧ soon. ⟦P"), sse("1")];
      const joined = pieces.join("");
      const cut = joined.indexOf("PHO") + 1; // a split inside an event line, too
      return new Response(new ReadableStream({
        start(c) {
          c.enqueue(enc(joined.slice(0, cut)));
          c.enqueue(enc(joined.slice(cut)));
          c.close();
        },
      }), {status: 200, headers: {"content-type": "text/event-stream"}});
    },
  });
  const res = await app.inject({
    method: "POST", url: "/v1/gemini/stream", headers: {authorization: `Bearer ${OWNER}`},
    payload: {model: "gemini-3.5-flash", contents: [{parts: [{text: "Ramesh Kumar 9876543210"}]}],
      mask: {names: ["Ramesh Kumar"]}},
  });
  assert.equal(res.statusCode, 200);
  assert.ok(!bodies[0].includes("Ramesh") && !bodies[0].includes("9876543210"));
  const texts = res.body.split("\n").filter((l) => l.startsWith("data:"))
    .map((l) => JSON.parse(l.slice(5)).candidates[0].content.parts[0].text as string);
  const all = texts.join("");
  assert.ok(all.startsWith("Hello Ramesh Kumar, we will call 9876543210 soon."), all);
  assert.ok(!res.body.includes("⟦PHO"), "no half marker leaks");
  assert.equal(audit.records[0].masked, true);
  assert.equal(audit.records[0].bytesOut, Buffer.byteLength(res.body));
});

test("sarvam translate: identifiers never reach Sarvam and come back in the answer", async () => {
  const seen: string[] = [];
  const {app} = await makeApp({
    fetch: async (_url, init) => {
      const body = Buffer.from(init?.body as Uint8Array).toString("utf8");
      seen.push(body);
      const input = JSON.parse(body).input as string;
      return new Response(JSON.stringify({translated_text: `T: ${input}`}), {status: 200});
    },
  });
  const send = (token: string, mask?: unknown) => app.inject({
    method: "POST",
    url: "/v1/relay/sarvam.translate",
    headers: {authorization: `Bearer ${token}`, "content-type": "application/json"},
    payload: JSON.stringify({input: "Ramesh Kumar, +91 98765 43210, pain on tooth 36", mask}),
  });

  const res = await send(BACKEND, {names: ["Ramesh Kumar"]});
  assert.equal(res.statusCode, 200);
  assert.ok(!seen[0].includes("Ramesh") && !seen[0].includes("98765"), "Sarvam must not see identifiers");
  assert.ok(seen[0].includes("tooth 36"), "clinical text stays");
  assert.ok(!seen[0].includes('"mask"'), "the mask option isn't forwarded");
  assert.match(res.body, /Ramesh Kumar/);
  assert.match(res.body, /98765 43210/);

});

import {test} from "node:test";
import assert from "node:assert/strict";
import {AddressInfo} from "node:net";
import WebSocket, {WebSocketServer} from "ws";

import {OWNER, makeApp, sleep, tone} from "./helpers";

/** A stand-in for Sarvam's realtime socket. */
async function fakeSarvam(behaviour: "normal" | "fatal" = "normal") {
  const wss = new WebSocketServer({port: 0});
  const seen: {headers: Record<string, unknown>; url: string; events: string[]; audioBytes: number} = {
    headers: {}, url: "", events: [], audioBytes: 0,
  };
  wss.on("connection", (ws, req) => {
    seen.headers = req.headers;
    seen.url = req.url ?? "";
    ws.send(JSON.stringify({event: "session.begin"}));
    ws.on("message", (raw) => {
      const e = JSON.parse(raw.toString());
      seen.events.push(e.event);
      if (e.event === "audio_input") {
        seen.audioBytes += Buffer.from(e.audio, "base64").length;
        if (behaviour === "fatal") ws.send(JSON.stringify({event: "error", is_fatal: true, message: "bad"}));
        else ws.send(JSON.stringify({event: "transcript.partial", text: "book an"}));
      }
      if (e.event === "speech_end") ws.send(JSON.stringify({event: "transcript.final", text: "book an appointment"}));
    });
  });
  await new Promise((r) => wss.once("listening", r));
  const port = (wss.address() as AddressInfo).port;
  return {wss, seen, url: `ws://127.0.0.1:${port}/ws`};
}

async function startGateway(sarvamWsUrl: string) {
  const ctx = await makeApp({sarvamWsUrl});
  await ctx.app.listen({port: 0, host: "127.0.0.1"});
  const port = (ctx.app.server.address() as AddressInfo).port;
  return {...ctx, url: `ws://127.0.0.1:${port}/v1/sarvam/stt-stream`};
}

function collect(ws: WebSocket): {messages: Record<string, unknown>[]; closed: Promise<number>} {
  const messages: Record<string, unknown>[] = [];
  ws.on("message", (m) => messages.push(JSON.parse(m.toString())));
  const closed = new Promise<number>((r) => ws.on("close", (code) => r(code)));
  return {messages, closed};
}

test("stream: dictation is written the way the doctor chose", async () => {
  const sarvam = await fakeSarvam();
  const gw = await startGateway(sarvam.url);
  try {
    const ws = new WebSocket(gw.url, {headers: {authorization: `Bearer ${OWNER}`}});
    const out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({hints: "", mode: "dictation", style: "translit"}));
    ws.send(tone(1));
    await sleep(100);
    ws.send(JSON.stringify({event: "end"}));
    assert.equal(await out.closed, 1000);
    const q = new URLSearchParams(sarvam.seen.url.split("?")[1]);
    assert.deepEqual([q.get("language_code"), q.get("mode")], ["auto", "translit"]);
  } finally {
    await gw.app.close();
    sarvam.wss.close();
  }
});

test("stream: one utterance relayed to Sarvam with the PC voice server's protocol", async () => {
  const sarvam = await fakeSarvam();
  const gw = await startGateway(sarvam.url);
  try {
    const ws = new WebSocket(gw.url, {headers: {authorization: `Bearer ${OWNER}`}});
    const out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({hints: "Ramesh", mode: ""}));
    // Audio sent straight away, before Sarvam is even connected, must not be lost.
    const audio = tone(1);
    ws.send(audio.subarray(0, 16_000));
    ws.send(audio.subarray(16_000));
    await sleep(100);
    ws.send(JSON.stringify({event: "end"}));
    const code = await out.closed;

    assert.equal(code, 1000);
    const types = out.messages.map((m) => m.type);
    assert.equal(types[types.length - 1], "final");
    assert.ok(types.includes("partial"));
    assert.equal(out.messages[out.messages.length - 1].text, "book an appointment");

    assert.equal(sarvam.seen.headers["api-subscription-key"], "sarvam-test-key");
    const q = new URLSearchParams(sarvam.seen.url.split("?")[1]);
    assert.equal(q.get("endpointing"), "manual");
    assert.equal(q.get("stream_type"), "fast");
    // A command: any language, English words in English letters.
    assert.deepEqual([q.get("language_code"), q.get("mode")], ["auto", "codemix"]);
    assert.ok(JSON.parse(q.get("keyterms") ?? "[]").includes("Ramesh"));
    assert.equal(sarvam.seen.audioBytes, audio.length);
    assert.equal(sarvam.seen.events[0], "speech_start");
    assert.ok(sarvam.seen.events.includes("speech_end"));

    await sleep(50);
    assert.equal(gw.audit.records.length, 1);
    const r = gw.audit.records[0];
    assert.deepEqual([r.op, r.status, r.outcome, r.bytesIn], ["stt-stream", 101, "ok", audio.length]);
  } finally {
    await gw.app.close();
    sarvam.wss.close();
  }
});

test("stream: a browser can sign in through the first message instead of headers", async () => {
  const sarvam = await fakeSarvam();
  const gw = await startGateway(sarvam.url);
  try {
    const ws = new WebSocket(gw.url);
    const out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({auth: OWNER, mode: "dictation"}));
    ws.send(tone(1));
    ws.send(JSON.stringify({event: "end"}));
    await out.closed;
    assert.equal(out.messages[out.messages.length - 1].type, "final");
    const q = new URLSearchParams(sarvam.seen.url.split("?")[1]);
    assert.equal(q.get("stream_type"), "balanced");
    assert.ok(!sarvam.seen.url.includes(OWNER), "the token never reaches Sarvam");
  } finally {
    await gw.app.close();
    sarvam.wss.close();
  }
});

test("stream: refused without sign-in or when switched off; Sarvam never sees it", async () => {
  const sarvam = await fakeSarvam();
  const gw = await startGateway(sarvam.url);
  try {
    let ws = new WebSocket(gw.url);
    let out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({hints: ""}));
    let code = await out.closed;
    assert.equal(code, 1008);
    assert.equal(out.messages[0].type, "error");

    gw.switches.set({vendors: {sarvam: {enabled: false}}});
    ws = new WebSocket(gw.url, {headers: {authorization: `Bearer ${OWNER}`}});
    out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({}));
    code = await out.closed;
    assert.equal(code, 1011);
    assert.match(String(out.messages[0].message), /switched off/);

    assert.equal(sarvam.seen.url, "", "no upstream connection was made");
    await sleep(20);
    assert.deepEqual(gw.audit.records.map((r) => r.outcome), ["unauthenticated", "disabled"]);
  } finally {
    await gw.app.close();
    sarvam.wss.close();
  }
});

test("stream: hanging up without 'end' cancels; a fatal Sarvam error closes with an error", async () => {
  const sarvam = await fakeSarvam("fatal");
  const gw = await startGateway(sarvam.url);
  try {
    let ws = new WebSocket(gw.url, {headers: {authorization: `Bearer ${OWNER}`}});
    let out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({}));
    ws.send(tone(1));
    const code = await out.closed;
    assert.equal(code, 1011);
    assert.equal(out.messages[out.messages.length - 1].message, "Sarvam reported an error.");

    ws = new WebSocket(gw.url, {headers: {authorization: `Bearer ${OWNER}`}});
    out = collect(ws);
    await new Promise((r) => ws.once("open", r));
    ws.send(JSON.stringify({}));
    await sleep(50);
    ws.close();
    await out.closed;
    await sleep(50);
    assert.deepEqual(gw.audit.records.map((r) => r.outcome), ["vendor_error", "cancelled"]);
  } finally {
    await gw.app.close();
    sarvam.wss.close();
  }
});

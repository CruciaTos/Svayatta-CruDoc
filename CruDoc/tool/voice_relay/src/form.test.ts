import assert from "node:assert/strict";
import http from "node:http";
import type { AddressInfo } from "node:net";
import { test } from "node:test";

import { FormDeps, createFormHandler } from "./form";

type Sent = { url: string; init: RequestInit };

async function withServer(
  over: Partial<FormDeps>,
  run: (post: (body: unknown, token?: string) => Promise<Response>, sent: Sent[]) => Promise<void>,
): Promise<void> {
  const sent: Sent[] = [];
  const handler = createFormHandler({
    verify: async (t) => {
      if (!t.startsWith("good")) throw new Error("bad token");
      return t;
    },
    apiKey: () => "secret-key",
    model: "test-model",
    fetch: (async (url: string, init: RequestInit) => {
      sent.push({ url, init });
      return new Response(
        JSON.stringify({
          choices: [{ message: { content: '{"name":"Gloves"}' } }],
          usage: { prompt_tokens: 7, completion_tokens: 3 },
        }),
      );
    }) as typeof fetch,
    ...over,
  });
  const server = http.createServer((q, s) => void handler(q, s));
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}/form`;
  try {
    await run(
      (body, token = "good") =>
        fetch(url, {
          method: "POST",
          headers: token ? { authorization: `Bearer ${token}` } : {},
          body: typeof body === "string" ? body : JSON.stringify(body),
        }),
      sent,
    );
  } finally {
    server.closeAllConnections();
    server.close();
  }
}

const ok = { system: "rules", prompt: "add gloves", maxTokens: 99999, model: "other" };

test("sends the sentence on and returns the model's text", () =>
  withServer({}, async (post, sent) => {
    const res = await post(ok);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { text: '{"name":"Gloves"}', inputTokens: 7, outputTokens: 3 });
    const body = JSON.parse(String(sent[0].init.body));
    // The app chooses neither the model nor an unlimited reply.
    assert.equal(body.model, "test-model");
    assert.equal(body.max_tokens, 2048);
    assert.equal(body.messages[1].content, "add gloves");
  }));

test("refuses anyone not signed in, without calling Sarvam", () =>
  withServer({}, async (post, sent) => {
    assert.equal((await post(ok, "")).status, 401);
    assert.equal((await post(ok, "bad")).status, 401);
    assert.equal(sent.length, 0);
  }));

test("refuses bad and oversized bodies", () =>
  withServer({}, async (post, sent) => {
    assert.equal((await post("nope")).status, 400);
    assert.equal((await post({ system: "x" })).status, 400);
    assert.equal((await post({ system: "x", prompt: "y".repeat(60_000) })).status, 413);
    assert.equal(sent.length, 0);
  }));

test("limits each person separately, and only for a minute", () => {
  let t = 1_000;
  return withServer({ perMinute: 2, now: () => t }, async (post) => {
    assert.equal((await post(ok, "good1")).status, 200);
    assert.equal((await post(ok, "good1")).status, 200);
    assert.equal((await post(ok, "good1")).status, 429);
    assert.equal((await post(ok, "good2")).status, 200);
    t += 61_000;
    assert.equal((await post(ok, "good1")).status, 200);
  });
});

test("Sarvam's errors come back as a status, never its text or the key", async () => {
  for (const [from, to] of [[429, 429], [500, 502], [401, 502]]) {
    await withServer(
      { fetch: (async () => new Response("secret-key detail", { status: from })) as typeof fetch },
      async (post) => {
        const res = await post(ok);
        assert.equal(res.status, to);
        assert.doesNotMatch(await res.text(), /secret|detail/);
      },
    );
  }
  await withServer(
    { fetch: (async () => { throw new DOMException("slow", "TimeoutError"); }) as typeof fetch },
    async (post) => assert.equal((await post(ok)).status, 504),
  );
});

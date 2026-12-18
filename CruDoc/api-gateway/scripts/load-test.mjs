#!/usr/bin/env node
/**
 * Latency and error check for a deployed gateway, before callers move to it.
 *
 *   GATEWAY_URL=https://api-gateway-xxxx-el.a.run.app \
 *   GATEWAY_TOKEN=<a Firebase ID token of a test clinic> \
 *   node scripts/load-test.mjs [requests=200] [concurrency=20]
 *
 * GATEWAY_MODEL picks the model (one on the gateway's GEMINI_MODELS list).
 * Without GATEWAY_TOKEN it only hits /healthz (no vendor is called). With it,
 * it also sends a tiny Gemini request per call, which costs a little quota;
 * use a test clinic. Prints p50/p95/p99, and errors by status. The gateway's
 * own overhead is the healthz figure; the Gemini figure is mostly Google.
 */
const base = (process.env.GATEWAY_URL ?? "").replace(/\/+$/, "");
const token = process.env.GATEWAY_TOKEN ?? "";
const total = Number(process.argv[2] ?? 200);
const concurrency = Number(process.argv[3] ?? 20);
if (!base) {
  console.error("Set GATEWAY_URL.");
  process.exit(2);
}

async function run(name, once) {
  const times = [];
  const errors = new Map();
  let next = 0;
  const worker = async () => {
    while (next < total) {
      next++;
      const t = performance.now();
      try {
        const res = await once();
        await res.arrayBuffer();
        if (!res.ok) errors.set(res.status, (errors.get(res.status) ?? 0) + 1);
      } catch (e) {
        errors.set(e.name, (errors.get(e.name) ?? 0) + 1);
      }
      times.push(performance.now() - t);
    }
  };
  const started = performance.now();
  await Promise.all(Array.from({length: concurrency}, worker));
  const secs = (performance.now() - started) / 1000;
  times.sort((a, b) => a - b);
  const p = (q) => times[Math.min(times.length - 1, Math.floor(q * times.length))].toFixed(0);
  console.log(`${name}: ${times.length} requests in ${secs.toFixed(1)} s ` +
    `(${(times.length / secs).toFixed(1)}/s)  p50 ${p(0.5)} ms  p95 ${p(0.95)} ms  p99 ${p(0.99)} ms` +
    (errors.size ? `  errors ${JSON.stringify(Object.fromEntries(errors))}` : "  no errors"));
}

await run("healthz", () => fetch(`${base}/healthz`));
if (token) {
  await run("gemini.generate", () => fetch(`${base}/v1/gemini/generate`, {
    method: "POST",
    headers: {"Authorization": `Bearer ${token}`, "Content-Type": "application/json"},
    body: JSON.stringify({
      model: process.env.GATEWAY_MODEL ?? "gemini-3.5-flash-lite",
      contents: [{role: "user", parts: [{text: "Reply with the word ok."}]}],
    }),
  }));
}

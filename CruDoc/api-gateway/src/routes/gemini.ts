/**
 * Gemini through the gateway.
 *
 *   POST /v1/gemini/generate   {model, contents, systemInstruction?, generationConfig?,
 *                               safetySettings?, tools?, toolConfig?}
 *                              → Gemini's generateContent response, unchanged
 *   POST /v1/gemini/stream     same body → Gemini's server-sent events, passed
 *                              through as they arrive (no buffering)
 *
 * Only models on GEMINI_MODELS are allowed, and only the fields above are
 * forwarded. The key goes in a header, never the URL.
 */
import {FastifyInstance, FastifyReply, FastifyRequest} from "fastify";

import {GatewayDeps, admit, auditCall, header} from "../app";
import {GatewayError, badRequest, notConfigured, timedOut, vendorError} from "../errors";
import {policyFor} from "../policy";

const FORWARDED = [
  "contents", "systemInstruction", "generationConfig", "safetySettings", "tools", "toolConfig",
] as const;

interface Prepared {
  model: string;
  body: Record<string, unknown>;
}

function prepare(deps: GatewayDeps, req: FastifyRequest, modelFromPath?: string): Prepared {
  if (!deps.gemini.apiKey) throw notConfigured("Gemini");
  const input = req.body as Record<string, unknown> | undefined;
  if (!input || typeof input !== "object") throw badRequest("Send a JSON body.");
  const named = modelFromPath ?? (typeof input.model === "string" ? input.model : "");
  const model = named.replace(/^models\//, "");
  if (!deps.gemini.models.includes(model)) {
    throw badRequest(`Model "${model}" isn't allowed. Allowed: ${deps.gemini.models.join(", ")}.`);
  }
  if (!Array.isArray(input.contents) || input.contents.length === 0) {
    throw badRequest("contents is required.");
  }
  const body: Record<string, unknown> = {};
  for (const k of FORWARDED) if (input[k] !== undefined) body[k] = input[k];
  if (req.gw) req.gw.model = model;
  return {model, body};
}

/** Gemini's error status name (e.g. INVALID_ARGUMENT) is safe to pass on; its message isn't. */
async function geminiError(res: Response): Promise<GatewayError> {
  const err = vendorError("Gemini", res.status);
  try {
    const data = (await res.json()) as {error?: {status?: string}};
    const status = data.error?.status;
    if (typeof status === "string" && /^[A-Z_]{3,40}$/.test(status)) {
      return new GatewayError(err.status, err.code, `${err.message.replace(/\.$/, "")} (${status}).`, err.retryable);
    }
  } catch {
    // not JSON
  }
  return err;
}

async function callGemini(
  deps: GatewayDeps,
  url: string,
  body: Record<string, unknown>,
  timeoutMs: number,
  signal?: AbortSignal,
): Promise<Response> {
  const signals = [AbortSignal.timeout(timeoutMs), ...(signal ? [signal] : [])];
  try {
    return await deps.fetch(url, {
      method: "POST",
      headers: {"content-type": "application/json", "x-goog-api-key": deps.gemini.apiKey},
      body: JSON.stringify(body),
      signal: AbortSignal.any(signals),
    });
  } catch (e) {
    throw (e as Error).name === "TimeoutError" ? timedOut("Gemini") : vendorError("Gemini", 0);
  }
}

export function registerGemini(app: FastifyInstance, deps: GatewayDeps): void {
  const gen = policyFor("gemini.generate");
  const stream = policyFor("gemini.stream");

  app.post("/v1/gemini/generate", {
    bodyLimit: gen.maxBytes,
    onRequest: async (req) => {
      await admit(deps, req, "gemini.generate");
    },
  }, async (req, reply) => {
    const {model, body} = prepare(deps, req);
    const res = await callGemini(deps, `${deps.gemini.baseUrl}/${model}:generateContent`, body, gen.timeoutMs);
    if (!res.ok) throw await geminiError(res);
    const text = await res.text();
    if (req.gw) req.gw.bytesOut = Buffer.byteLength(text);
    return reply.type("application/json").send(text);
  });

  app.post("/v1/gemini/stream", {
    bodyLimit: stream.maxBytes,
    onRequest: async (req) => {
      await admit(deps, req, "gemini.stream");
    },
  }, async (req, reply) => streamGemini(deps, req, reply, stream.timeoutMs));

  /**
   * Google's own REST shape, for SDKs that take a base URL (the Python
   * google-genai SDK in the Curo server):
   *   POST /v1/gemini/native/v1beta/models/{model}:generateContent
   *   POST /v1/gemini/native/v1beta/models/{model}:streamGenerateContent?alt=sse
   * The SDK's own API-key header is ignored; the caller signs in as usual.
   */
  const nativeAction = (req: FastifyRequest): {model: string; stream: boolean} => {
    const m = /^([A-Za-z0-9._-]{1,80}):(generateContent|streamGenerateContent)$/
      .exec((req.params as {action?: string}).action ?? "");
    if (!m) throw new GatewayError(404, "not_found", "No such Gemini action.");
    return {model: m[1], stream: m[2] === "streamGenerateContent"};
  };
  app.post("/v1/gemini/native/:version/models/:action", {
    bodyLimit: gen.maxBytes,
    onRequest: async (req) => {
      const {stream: s} = nativeAction(req);
      await admit(deps, req, s ? "gemini.stream" : "gemini.generate");
    },
  }, async (req, reply) => {
    const {model, stream: s} = nativeAction(req);
    if (s) return streamGemini(deps, req, reply, stream.timeoutMs, model);
    const prepared = prepare(deps, req, model);
    const res = await callGemini(deps, `${deps.gemini.baseUrl}/${prepared.model}:generateContent`,
      prepared.body, gen.timeoutMs);
    if (!res.ok) throw await geminiError(res);
    const text = await res.text();
    if (req.gw) req.gw.bytesOut = Buffer.byteLength(text);
    return reply.type("application/json").send(text);
  });
}

async function streamGemini(
  deps: GatewayDeps,
  req: FastifyRequest,
  reply: FastifyReply,
  timeoutMs: number,
  modelFromPath?: string,
): Promise<void> {
  const {model, body} = prepare(deps, req, modelFromPath);
  const abort = new AbortController();
  req.raw.on("close", () => abort.abort());
  const res = await callGemini(
    deps,
    `${deps.gemini.baseUrl}/${model}:streamGenerateContent?alt=sse`,
    body,
    timeoutMs,
    abort.signal,
  );
  if (!res.ok || !res.body) throw await geminiError(res);

  // From here the response is ours to write: headers now, then each chunk
  // the moment Gemini sends it.
  reply.hijack();
  const origin = reply.getHeader("access-control-allow-origin");
  reply.raw.writeHead(200, {
    "content-type": "text/event-stream",
    "cache-control": "no-cache",
    "x-accel-buffering": "no",
    ...(origin ? {"access-control-allow-origin": String(origin), vary: "Origin"} : {}),
  });
  let bytes = 0;
  try {
    for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) {
      bytes += chunk.length;
      reply.raw.write(chunk);
    }
    if (req.gw) req.gw.outcome = "ok";
  } catch {
    if (req.gw) req.gw.outcome = abort.signal.aborted ? "cancelled" : "vendor_error";
  } finally {
    if (req.gw) req.gw.bytesOut = bytes;
    reply.raw.end();
    // A hijacked reply skips Fastify's own hooks, so audit it here.
    auditCall(deps, req, 200, Number(header(req, "content-length") ?? 0) || 0);
  }
}

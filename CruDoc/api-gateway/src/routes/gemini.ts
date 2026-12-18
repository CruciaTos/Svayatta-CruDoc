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
 *
 * Masking: personal identifiers (see ../mask.ts) in the text parts of
 * contents/systemInstruction are replaced before the call and restored in the
 * reply, streaming included. On by default; the body's optional
 * `mask: {names: string[], off?: boolean}` adds names to hide, and `off` is
 * honoured for service callers only. The native routes can't carry `mask`, so
 * they hide identifiers and names by pattern and cue alone. After masking, a
 * strict re-scan refuses the call (422 unmasked_personal_data) if anything
 * personal still shows. Pictures and audio can't be masked: for a user's
 * request that has them the audit says `masked: "partial"`. It runs after
 * admit(), so who the caller is never depends on the body.
 */
import {FastifyInstance, FastifyReply, FastifyRequest} from "fastify";

import {GatewayDeps, admit, auditCall, header} from "../app";
import {GatewayError, badRequest, notConfigured, timedOut, vendorError} from "../errors";
import {
  MaskVault, StreamUnmasker, assertNoResidual, findResidualInGeminiBody, hasUnmaskableMedia, maskGeminiBody,
  shouldMask, unmaskGeminiReply,
} from "../mask";
import {policyFor} from "../policy";

const FORWARDED = [
  "contents", "systemInstruction", "generationConfig", "safetySettings", "tools", "toolConfig",
] as const;

interface Prepared {
  model: string;
  body: Record<string, unknown>;
  vault: MaskVault | null;
}

/** `native` routes take Google's shape, which has no room for a `mask` field. */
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
  // `mask` is read first and never forwarded (FORWARDED doesn't list it).
  const maskOption = modelFromPath === undefined ? input.mask : undefined;
  const maskCfg = shouldMask(deps.switches.maskingOn(), req.gw?.caller?.kind, maskOption);
  const vault = maskCfg.enabled ? new MaskVault(maskCfg.names) : null;
  let body: Record<string, unknown> = {};
  for (const k of FORWARDED) if (input[k] !== undefined) body[k] = input[k];
  if (vault) {
    body = maskGeminiBody(body, vault);
    // Last gate: if anything personal still shows, refuse and send nothing.
    assertNoResidual(findResidualInGeminiBody(body));
    if (req.gw) {
      // Pictures and audio can't be masked, so a signed-in user's request with media is only partly masked.
      const partial = req.gw.caller?.kind === "user" && hasUnmaskableMedia(body);
      req.gw.masked = partial ? "partial" : vault.size > 0;
    }
  }
  if (req.gw) req.gw.model = model;
  return {model, body, vault};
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
    const {model, body, vault} = prepare(deps, req);
    const res = await callGemini(deps, `${deps.gemini.baseUrl}/${model}:generateContent`, body, gen.timeoutMs);
    if (!res.ok) throw await geminiError(res);
    const text = restore(await res.text(), vault);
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
    const text = restore(await res.text(), prepared.vault);
    if (req.gw) req.gw.bytesOut = Buffer.byteLength(text);
    return reply.type("application/json").send(text);
  });
}

/** Puts masked identifiers back in a generateContent reply. */
function restore(text: string, vault: MaskVault | null): string {
  if (!vault || vault.size === 0) return text;
  try {
    return JSON.stringify(unmaskGeminiReply(JSON.parse(text), vault));
  } catch {
    return vault.unmask(text);
  }
}

/**
 * Passes Gemini's server-sent events on, restoring identifiers in each
 * event's text. A marker split across two events is held until it completes.
 */
class SseUnmasker {
  private buf = "";
  private readonly decoder = new TextDecoder();
  private readonly parts = new Map<string, StreamUnmasker>();

  constructor(private readonly vault: MaskVault) {}

  push(chunk: Uint8Array): string {
    this.buf += this.decoder.decode(chunk, {stream: true});
    let out = "";
    let nl = this.buf.indexOf("\n");
    while (nl !== -1) {
      out += this.line(this.buf.slice(0, nl)) + "\n";
      this.buf = this.buf.slice(nl + 1);
      nl = this.buf.indexOf("\n");
    }
    return out;
  }

  /** The unsent rest, plus any text still held back waiting for a marker to close. */
  end(): string {
    this.buf += this.decoder.decode();
    let out = this.buf ? this.line(this.buf) + "\n" : "";
    this.buf = "";
    for (const u of this.parts.values()) {
      const tail = u.flush();
      if (tail) out += `data: ${JSON.stringify({candidates: [{content: {role: "model", parts: [{text: tail}]}}]})}\n\n`;
    }
    return out;
  }

  private line(raw: string): string {
    const line = raw.endsWith("\r") ? raw.slice(0, -1) : raw;
    if (!line.startsWith("data:")) return line;
    const json = line.slice(5).trim();
    if (!json || json === "[DONE]") return line;
    let event: {candidates?: {content?: {parts?: {text?: unknown}[]}}[]};
    try {
      event = JSON.parse(json);
    } catch {
      return this.vault.unmask(line);
    }
    event.candidates?.forEach((cand, ci) => {
      cand?.content?.parts?.forEach((part, pi) => {
        if (part && typeof part.text === "string") {
          const key = `${ci}:${pi}`;
          let u = this.parts.get(key);
          if (!u) this.parts.set(key, u = new StreamUnmasker(this.vault));
          part.text = u.push(part.text);
        }
      });
    });
    return `data: ${JSON.stringify(event)}`;
  }
}

async function streamGemini(
  deps: GatewayDeps,
  req: FastifyRequest,
  reply: FastifyReply,
  timeoutMs: number,
  modelFromPath?: string,
): Promise<void> {
  const {model, body, vault} = prepare(deps, req, modelFromPath);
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
  const sse = vault && vault.size > 0 ? new SseUnmasker(vault) : null;
  try {
    for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) {
      if (sse) {
        const text = sse.push(chunk);
        bytes += Buffer.byteLength(text);
        if (text) reply.raw.write(text);
      } else {
        bytes += chunk.length;
        reply.raw.write(chunk);
      }
    }
    if (sse) {
      const rest = sse.end();
      bytes += Buffer.byteLength(rest);
      if (rest) reply.raw.write(rest);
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

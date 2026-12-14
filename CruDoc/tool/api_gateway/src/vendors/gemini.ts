import type { FastifyInstance } from "fastify";
import { performance } from "node:perf_hooks";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  estimateBytesIn,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError, isGatewayError } from "../errors";
import {
  MaskVault,
  StreamUnmasker,
  maskGeminiBody,
  shouldMask,
  unmaskGeminiReply,
} from "../mask";
import { requireSecret } from "../secrets";

const GEMINI_ORIGIN = "https://generativelanguage.googleapis.com";
const MODEL_RE = /^[A-Za-z0-9._-]{1,64}$/;

const ALLOWED_GEMINI_FIELDS = [
  "contents",
  "systemInstruction",
  "system_instruction",
  "generationConfig",
  "tools",
  "toolConfig",
  "safetySettings",
  "cachedContent",
] as const;

function extractModel(body: Record<string, unknown>): string {
  const model = typeof body.model === "string" ? body.model.trim() : "";
  if (!MODEL_RE.test(model)) {
    throw new GatewayError("bad_request", "Invalid or missing Gemini model.", false);
  }
  return model;
}

function buildGeminiPayload(
  body: Record<string, unknown>,
  vault: MaskVault | null,
): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const key of ALLOWED_GEMINI_FIELDS) {
    if (body[key] !== undefined) out[key] = body[key];
  }
  if (!out.contents) {
    throw new GatewayError("bad_request", "contents is required.", false);
  }
  return vault ? maskGeminiBody(out, vault) : out;
}

export function registerGeminiRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/gemini/generate
  app.post("/v1/gemini/generate", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "gemini", op: "generate", allow: ["user", "backend"] },
      async ({ caller, cfg }) => {
        const apiKey = requireSecret("GEMINI_API_KEY");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);
        const model = extractModel(body);

        const maskCfg = shouldMask(deps.config.getGlobal().maskingEnabled, caller.kind, body.mask);
        const vault = maskCfg.enabled ? new MaskVault(maskCfg.names) : null;
        const upstreamBody = buildGeminiPayload(body, vault);

        const res = await deps.http.request({
          origin: GEMINI_ORIGIN,
          path: `/v1beta/models/${encodeURIComponent(model)}:generateContent`,
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": apiKey,
          },
          body: JSON.stringify(upstreamBody),
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        const json = vendorResponseOrThrow("gemini", res);
        return { body: vault ? unmaskGeminiReply(json, vault) : json };
      },
    );
  });

  // POST /v1/gemini/count-tokens
  app.post("/v1/gemini/count-tokens", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "gemini", op: "countTokens", allow: ["user", "backend"] },
      async ({ caller, cfg }) => {
        const apiKey = requireSecret("GEMINI_API_KEY");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);
        const model = extractModel(body);

        const maskCfg = shouldMask(deps.config.getGlobal().maskingEnabled, caller.kind, body.mask);
        const vault = maskCfg.enabled ? new MaskVault(maskCfg.names) : null;
        const upstreamBody = buildGeminiPayload(body, vault);

        const res = await deps.http.request({
          origin: GEMINI_ORIGIN,
          path: `/v1beta/models/${encodeURIComponent(model)}:countTokens`,
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": apiKey,
          },
          body: JSON.stringify(upstreamBody),
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        return { body: vendorResponseOrThrow("gemini", res) };
      },
    );
  });

  // POST /v1/gemini/stream (unbuffered SSE pass-through with partial-marker unmasking)
  app.post("/v1/gemini/stream", async (req, reply) => {
    const started = performance.now();
    let callerUid = "";
    let callerKind: "user" | "backend" | "anonymous" = "anonymous";
    let clinicId: string | undefined;
    let status = 500;
    const bytesIn = estimateBytesIn(req);
    let bytesOut = 0;

    try {
      await deps.config.refreshIfStale();
      const caller = await deps.auth.authenticate(req, ["user", "backend"]);
      callerUid = caller.uid;
      callerKind = caller.kind;
      clinicId = caller.clinicId;

      const cfg = deps.config.assertEnabled("gemini", "stream");
      if (bytesIn > cfg.maxBodyBytes) {
        throw new GatewayError("too_large", "Request body exceeds limit.", false);
      }
      deps.limits.consume("gemini", cfg.rateLimits, caller.kind, caller.uid, caller.clinicId);

      const apiKey = requireSecret("GEMINI_API_KEY");
      const body = asPlainObject(req.body);
      assertNoCallerUrlFields(body);
      const model = extractModel(body);

      const maskCfg = shouldMask(deps.config.getGlobal().maskingEnabled, caller.kind, body.mask);
      const vault = maskCfg.enabled ? new MaskVault(maskCfg.names) : null;
      const upstreamBody = buildGeminiPayload(body, vault);

      // Default stream timeout is 120 s per contract §6.
      const streamTimeoutMs = Math.max(cfg.timeoutMs, 120_000);
      const upstream = await deps.http.stream({
        origin: GEMINI_ORIGIN,
        path: `/v1beta/models/${encodeURIComponent(model)}:streamGenerateContent?alt=sse`,
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": apiKey,
        },
        body: JSON.stringify(upstreamBody),
        timeoutMs: streamTimeoutMs,
      });

      if (upstream.status >= 400) {
        // Drain upstream body without logging it.
        for await (const _chunk of upstream.body) {
          // discard
        }
        throw new GatewayError(
          "vendor_error",
          `Vendor gemini returned HTTP ${upstream.status}.`,
          upstream.status === 429 || upstream.status >= 500,
        );
      }

      status = 200;
      reply.hijack();
      reply.raw.writeHead(200, {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache",
        Connection: "keep-alive",
      });

      const unmaskers = new Map<string, StreamUnmasker>();
      const getUnmasker = (key: string): StreamUnmasker | null => {
        if (!vault) return null;
        let u = unmaskers.get(key);
        if (!u) {
          u = new StreamUnmasker(vault);
          unmaskers.set(key, u);
        }
        return u;
      };

      const writeSse = (str: string): void => {
        bytesOut += Buffer.byteLength(str);
        reply.raw.write(str);
      };

      const processSseLine = (rawLine: string): void => {
        const line = rawLine.endsWith("\r") ? rawLine.slice(0, -1) : rawLine;
        if (!vault || !line.startsWith("data:")) {
          writeSse(`${line}\n`);
          return;
        }
        const jsonPart = line.slice(5).trim();
        if (!jsonPart || jsonPart === "[DONE]") {
          writeSse(`${line}\n`);
          return;
        }
        let parsed: unknown;
        try {
          parsed = JSON.parse(jsonPart);
        } catch {
          writeSse(`${line}\n`);
          return;
        }
        if (parsed && typeof parsed === "object" && Array.isArray((parsed as Record<string, unknown>).candidates)) {
          const obj = parsed as Record<string, unknown>;
          const candidates = obj.candidates as Array<Record<string, unknown>>;
          for (let ci = 0; ci < candidates.length; ci++) {
            const c = candidates[ci];
            const content = c?.content as Record<string, unknown> | undefined;
            const parts = Array.isArray(content?.parts) ? (content.parts as Array<Record<string, unknown>>) : null;
            if (!parts) continue;
            for (let pi = 0; pi < parts.length; pi++) {
              const p = parts[pi];
              if (p && typeof p.text === "string") {
                const u = getUnmasker(`${ci}:${pi}`);
                if (u) {
                  p.text = u.push(p.text);
                }
              }
            }
          }
        }
        writeSse(`data: ${JSON.stringify(parsed)}\n`);
      };

      const decoder = new TextDecoder("utf-8", { fatal: false });
      let lineBuf = "";

      for await (const rawChunk of upstream.body) {
        const chunk = typeof rawChunk === "string" ? Buffer.from(rawChunk) : rawChunk;
        lineBuf += decoder.decode(chunk, { stream: true });
        let nl = lineBuf.indexOf("\n");
        while (nl !== -1) {
          processSseLine(lineBuf.slice(0, nl));
          lineBuf = lineBuf.slice(nl + 1);
          nl = lineBuf.indexOf("\n");
        }
      }

      lineBuf += decoder.decode();
      if (lineBuf.length > 0) {
        processSseLine(lineBuf);
      }

      // Flush any trailing held-back partial marker text.
      if (vault) {
        for (const u of unmaskers.values()) {
          const tail = u.flush();
          if (tail) {
            writeSse(
              `data: ${JSON.stringify({
                candidates: [{ content: { role: "model", parts: [{ text: tail }] } }],
              })}\n\n`,
            );
          }
        }
      }

      reply.raw.end();
    } catch (err) {
      if (reply.raw.headersSent) {
        reply.raw.end();
        return;
      }
      const gwErr = isGatewayError(err)
        ? err
        : new GatewayError("vendor_error", "Gemini stream error.", true);
      status = gwErr.statusCode;
      const bodyStr = JSON.stringify(gwErr.toJSON());
      bytesOut = Buffer.byteLength(bodyStr);
      void reply
        .code(status)
        .header("Content-Type", "application/json; charset=utf-8")
        .send(bodyStr);
    } finally {
      deps.usage.record({
        callerKind,
        uid: callerUid,
        clinicId,
        vendor: "gemini",
        op: "stream",
        status,
        latencyMs: performance.now() - started,
        bytesIn,
        bytesOut,
      });
    }
  });
}

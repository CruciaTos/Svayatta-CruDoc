import { randomUUID } from "node:crypto";
import type { FastifyInstance, FastifyRequest } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  buildMultipartBody,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";
import { MaskVault, shouldMask } from "../mask";
import { requireSecret } from "../secrets";

const SARVAM_ORIGIN = "https://api.sarvam.ai";
const STT_MAX_BYTES = 1024 * 1024; // 1 MB
const DOC_OCR_MAX_BYTES = 10 * 1024 * 1024; // 10 MB
const TTS_MAX_TEXT_CHARS = 2500;
const POLL_INTERVAL_MS = 2000;
const DOC_OCR_DEADLINE_MS = 55_000;

const ALLOWED_AUDIO_MIMES = new Set([
  "audio/wav",
  "audio/x-wav",
  "audio/wave",
  "audio/mpeg",
  "audio/mp3",
  "audio/ogg",
  "application/ogg",
  "audio/webm",
  "application/octet-stream",
]);

interface ParsedMultipart {
  file: {
    filename: string;
    mimetype: string;
    data: Buffer;
  };
  fields: Record<string, string>;
}

async function readMultipart(
  req: FastifyRequest,
  maxBytes: number,
): Promise<ParsedMultipart> {
  if (!req.isMultipart()) {
    throw new GatewayError("bad_request", "Expected multipart/form-data request.", false);
  }
  const parts = req.parts({ limits: { fileSize: maxBytes, files: 1, fields: 20 } });
  let file: ParsedMultipart["file"] | null = null;
  const fields: Record<string, string> = {};

  try {
    for await (const part of parts) {
      if (part.type === "file") {
        const chunks: Buffer[] = [];
        let total = 0;
        for await (const chunk of part.file) {
          total += chunk.length;
          if (total > maxBytes) {
            throw new GatewayError("too_large", `File exceeds ${maxBytes} bytes limit.`, false);
          }
          chunks.push(chunk);
        }
        if (part.file.truncated) {
          throw new GatewayError("too_large", `File exceeds ${maxBytes} bytes limit.`, false);
        }
        file = {
          filename: part.filename || "upload.bin",
          mimetype: (part.mimetype || "application/octet-stream").toLowerCase(),
          data: Buffer.concat(chunks),
        };
      } else {
        const key = part.fieldname;
        if (key === "url" || key === "host" || key === "baseUrl" || key === "endpoint") {
          throw new GatewayError("bad_request", `Field '${key}' is not allowed.`, false);
        }
        if (typeof part.value === "string") {
          fields[key] = part.value;
        }
      }
    }
  } catch (err) {
    if (err instanceof GatewayError) throw err;
    const code = (err as { code?: string })?.code;
    if (code === "FST_REQ_FILE_TOO_LARGE" || code === "FST_FILES_LIMIT") {
      throw new GatewayError("too_large", `File exceeds ${maxBytes} bytes limit.`, false);
    }
    throw new GatewayError("bad_request", "Invalid multipart payload.", false);
  }

  if (!file || file.data.length === 0) {
    throw new GatewayError("bad_request", "file part is required.", false);
  }
  return { file, fields };
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export function registerSarvamRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/sarvam/stt (multipart: file <= 1 MB, model?, language_code?, mode?, keyterms?)
  app.post("/v1/sarvam/stt", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "sarvam", op: "stt", allow: ["user", "backend"] },
      async ({ cfg }) => {
        const apiKey = requireSecret("SARVAM_API_KEY");
        const { file, fields } = await readMultipart(req, STT_MAX_BYTES);

        const extOk = /\.(wav|mp3|ogg|webm)$/i.test(file.filename);
        const mimeOk = ALLOWED_AUDIO_MIMES.has(file.mimetype.split(";")[0].trim());
        if (!extOk && !mimeOk) {
          throw new GatewayError("bad_request", "Unsupported audio format (expected wav/mp3/ogg).", false);
        }

        const outFields: Record<string, string> = {
          model: (fields.model || "saaras:v4").trim(),
          language_code: (fields.language_code || "en-IN").trim(),
        };
        if (fields.mode) outFields.mode = fields.mode.trim();
        if (fields.keyterms) outFields.keyterms = fields.keyterms;

        const mp = buildMultipartBody({
          fields: outFields,
          file: {
            fieldName: "file",
            filename: file.filename,
            contentType: file.mimetype,
            data: file.data,
          },
        });

        const res = await deps.http.request({
          origin: SARVAM_ORIGIN,
          path: "/speech-to-text",
          method: "POST",
          headers: {
            "api-subscription-key": apiKey,
            "Content-Type": mp.contentType,
          },
          body: mp.body,
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        return { body: vendorResponseOrThrow("sarvam", res) };
      },
    );
  });

  // POST /v1/sarvam/translate (masked)
  app.post("/v1/sarvam/translate", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "sarvam", op: "translate", allow: ["user", "backend"] },
      async ({ caller, cfg }) => {
        const apiKey = requireSecret("SARVAM_API_KEY");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        if (typeof body.input !== "string" || !body.input.trim()) {
          throw new GatewayError("bad_request", "input text is required.", false);
        }

        const maskCfg = shouldMask(deps.config.getGlobal().maskingEnabled, caller.kind, body.mask);
        const vault = maskCfg.enabled ? new MaskVault(maskCfg.names) : null;

        const upstreamBody: Record<string, unknown> = {
          input: vault ? vault.mask(body.input) : body.input,
          source_language_code:
            typeof body.source_language_code === "string"
              ? body.source_language_code
              : "auto",
          target_language_code:
            typeof body.target_language_code === "string"
              ? body.target_language_code
              : "en-IN",
        };
        for (const opt of [
          "model",
          "mode",
          "numerals_format",
          "speaker_gender",
          "enable_preprocessing",
        ]) {
          if (body[opt] !== undefined) upstreamBody[opt] = body[opt];
        }

        const res = await deps.http.request({
          origin: SARVAM_ORIGIN,
          path: "/translate",
          method: "POST",
          headers: {
            "api-subscription-key": apiKey,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(upstreamBody),
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        const parsed = vendorResponseOrThrow("sarvam", res) as Record<string, unknown>;
        if (vault && typeof parsed.translated_text === "string") {
          return {
            body: {
              ...parsed,
              translated_text: vault.unmask(parsed.translated_text),
            },
          };
        }
        return { body: parsed };
      },
    );
  });

  // POST /v1/sarvam/doc-ocr (multipart: file <= 10 MB + options)
  app.post("/v1/sarvam/doc-ocr", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "sarvam", op: "docOcr", allow: ["user", "backend"] },
      async ({ cfg }) => {
        const apiKey = requireSecret("SARVAM_API_KEY");
        const { file, fields } = await readMultipart(req, DOC_OCR_MAX_BYTES);

        const outFields: Record<string, string> = {
          output_format: (fields.output_format || "json").trim(),
          mode: (fields.mode || "basic").trim(),
        };
        if (fields.schema) outFields.schema = fields.schema;

        const mp = buildMultipartBody({
          fields: outFields,
          file: {
            fieldName: "file",
            filename: file.filename,
            contentType: file.mimetype,
            data: file.data,
          },
        });

        const headerIdem =
          typeof req.headers["idempotency-key"] === "string"
            ? req.headers["idempotency-key"].trim()
            : "";
        const idempotencyKey = (fields.idempotency_key || headerIdem || randomUUID()).trim();
        const submitRes = await deps.http.request({
          origin: SARVAM_ORIGIN,
          path: "/doc-ai/v1/job/extract",
          method: "POST",
          headers: {
            "api-subscription-key": apiKey,
            "Idempotency-Key": idempotencyKey,
            "Content-Type": mp.contentType,
          },
          body: mp.body,
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        const submitted = vendorResponseOrThrow("sarvam", submitRes) as Record<string, unknown>;
        const jobId = typeof submitted.job_id === "string" ? submitted.job_id : "";

        // Return directly if caller opted out of polling or Sarvam returned synchronous results.
        if (!jobId || fields.async === "true" || fields.poll === "false") {
          return { body: submitted };
        }

        const deadline = Date.now() + Math.max(cfg.timeoutMs, DOC_OCR_DEADLINE_MS);
        const jobBasePath = `/doc-ai/v1/job/${encodeURIComponent(jobId)}`;

        while (Date.now() + POLL_INTERVAL_MS < deadline) {
          await sleep(POLL_INTERVAL_MS);
          const statusRes = await deps.http.request({
            origin: SARVAM_ORIGIN,
            path: `${jobBasePath}/status`,
            method: "GET",
            headers: { "api-subscription-key": apiKey },
            timeoutMs: 10_000,
            idempotent: true,
          });
          if (statusRes.status >= 400) continue;
          const stBody = vendorResponseOrThrow("sarvam", statusRes) as Record<string, unknown>;
          const st = String(stBody.status ?? "");
          if (st === "completed" || st === "partially_completed") {
            const resultRes = await deps.http.request({
              origin: SARVAM_ORIGIN,
              path: `${jobBasePath}/results`,
              method: "GET",
              headers: { "api-subscription-key": apiKey },
              timeoutMs: 10_000,
              idempotent: true,
            });
            return { body: vendorResponseOrThrow("sarvam", resultRes) };
          }
          if (st === "rejected" || st === "failed") {
            throw new GatewayError("vendor_error", `Sarvam doc-ocr job ${st}.`, st === "failed");
          }
        }

        throw new GatewayError("timeout", "Sarvam doc-ocr timed out waiting for results.", true);
      },
    );
  });

  // POST /v1/sarvam/tts (user, backend; not masked, text <= 2500 chars)
  app.post("/v1/sarvam/tts", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "sarvam", op: "tts", allow: ["user", "backend"] },
      async ({ cfg }) => {
        const apiKey = requireSecret("SARVAM_API_KEY");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        if (typeof body.text !== "string" || !body.text.trim()) {
          throw new GatewayError("bad_request", "text is required.", false);
        }
        if (body.text.length > TTS_MAX_TEXT_CHARS) {
          throw new GatewayError(
            "too_large",
            `text exceeds ${TTS_MAX_TEXT_CHARS} characters limit.`,
            false,
          );
        }

        const upstreamBody: Record<string, unknown> = {
          text: body.text,
          target_language_code:
            typeof body.target_language_code === "string" && body.target_language_code.trim()
              ? body.target_language_code.trim()
              : "en-IN",
          speaker:
            typeof body.speaker === "string" && body.speaker.trim()
              ? body.speaker.trim()
              : "priya",
          model:
            typeof body.model === "string" && body.model.trim()
              ? body.model.trim()
              : "bulbul:v3",
        };
        for (const opt of [
          "pace",
          "pitch",
          "loudness",
          "speech_sample_rate",
          "enable_preprocessing",
          "output_audio_codec",
          "temperature",
        ]) {
          if (body[opt] !== undefined) upstreamBody[opt] = body[opt];
        }

        const res = await deps.http.request({
          origin: SARVAM_ORIGIN,
          path: "/text-to-speech",
          method: "POST",
          headers: {
            "api-subscription-key": apiKey,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(upstreamBody),
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        return { body: vendorResponseOrThrow("sarvam", res) };
      },
    );
  });
}

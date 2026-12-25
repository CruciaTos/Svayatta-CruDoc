/**
 * POST /v1/sarvam/stt: one clip to Sarvam speech-to-text.
 *
 * Same contract as the PC voice server's POST /transcribe, so the app only
 * changes its base URL and adds its sign-in headers:
 *   body     16 kHz mono PCM16 little-endian (Content-Type: application/octet-stream)
 *   X-Hints  URL-encoded patient names, comma separated
 *   X-Mode   "dictation" for a consultation
 *   → {"text": "...", "ms": 123}
 */
import {FastifyInstance} from "fastify";

import {GatewayDeps, admit, header} from "../app";
import {badRequest, notConfigured, timedOut, vendorError} from "../errors";
import {policyFor} from "../policy";
import {SILENCE_RMS, keyterms, rms, wav} from "../sarvam-terms";

const KEY = "sarvam.stt";

function decode(value: string | undefined): string {
  if (!value) return "";
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

export function registerSarvam(app: FastifyInstance, deps: GatewayDeps): void {
  const policy = policyFor(KEY);

  app.post("/v1/sarvam/stt", {
    bodyLimit: policy.maxBytes,
    // Checked before the audio is read, so a stranger can't upload a megabyte.
    onRequest: async (req) => {
      await admit(deps, req, KEY);
    },
  }, async (req, reply) => {
    const pcm = req.body;
    if (!Buffer.isBuffer(pcm)) throw badRequest("Send the audio as application/octet-stream (16 kHz mono PCM16).");
    if (!deps.sarvam.apiKey) throw notConfigured("Sarvam");

    const started = Date.now();
    if (pcm.length < 2 || rms(pcm) < SILENCE_RMS) {
      // Silence: nothing to transcribe, and nothing billed.
      return reply.send({text: "", ms: 0});
    }

    const hints = decode(header(req, "x-hints"));
    const mode = header(req, "x-mode") === "dictation" ? "dictation" : "";
    const form = new FormData();
    form.set("model", deps.sarvam.model);
    form.set("language_code", mode ? deps.sarvam.language : deps.sarvam.commandLanguage);
    // Commands in any language, with the English words in English letters:
    // "dashboard दिखाओ", never "डैशबोर्ड दिखाओ". The app matches on those.
    if (!mode && deps.sarvam.model.startsWith("saaras:v4")) form.set("mode", "codemix");
    const terms = keyterms(hints, mode);
    if (terms.length && deps.sarvam.model.startsWith("saaras:v4")) {
      form.set("keyterms", JSON.stringify(terms));
    }
    form.set("file", new Blob([new Uint8Array(wav(pcm))], {type: "audio/wav"}), "audio.wav");

    let res: Response;
    try {
      res = await deps.fetch(deps.sarvam.restUrl, {
        method: "POST",
        headers: {"api-subscription-key": deps.sarvam.apiKey},
        body: form,
        signal: AbortSignal.timeout(policy.timeoutMs),
      });
    } catch (e) {
      throw (e as Error).name === "TimeoutError" ? timedOut("Sarvam") : vendorError("Sarvam", 0);
    }
    if (!res.ok) {
      // Status only: Sarvam's error body is never passed on or logged.
      await res.body?.cancel();
      throw vendorError("Sarvam", res.status);
    }
    const data = (await res.json()) as {transcript?: string};
    const body = {text: (data.transcript ?? "").trim(), ms: Date.now() - started};
    if (req.gw) req.gw.bytesOut = Buffer.byteLength(JSON.stringify(body));
    return reply.send(body);
  });
}

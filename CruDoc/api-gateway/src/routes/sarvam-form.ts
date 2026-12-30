/**
 * POST /v1/sarvam/form: one spoken sentence, read into a form's fields by
 * Sarvam's chat model. Same contract as the phones' voice relay
 * (tool/voice_relay, POST /form):
 *   {"system": "...", "prompt": "...", "maxTokens": 1024}
 *   → {"text": "{...}", "inputTokens": 1, "outputTokens": 1}
 *
 * The model, temperature and reply format are fixed here, so it can't be used
 * as an open chat service. Not masked, like the rest of Sarvam: the words are
 * its own transcript, and the app takes out what the form doesn't need.
 */
import {FastifyInstance} from "fastify";

import {GatewayDeps, admit} from "../app";
import {GatewayError, badRequest, notConfigured, timedOut, vendorError} from "../errors";
import {policyFor} from "../policy";

const KEY = "sarvam.form";
const MAX_TOKENS = 2048;

interface ChatReply {
  choices?: {message?: {content?: unknown}}[];
  usage?: {prompt_tokens?: number; completion_tokens?: number};
}

export function registerSarvamForm(app: FastifyInstance, deps: GatewayDeps): void {
  const policy = policyFor(KEY);

  app.post("/v1/sarvam/form", {
    bodyLimit: policy.maxBytes,
    onRequest: async (req) => {
      await admit(deps, req, KEY);
    },
  }, async (req, reply) => {
    const {system, prompt, maxTokens} = (req.body ?? {}) as Record<string, unknown>;
    if (typeof system !== "string" || typeof prompt !== "string" || !prompt.trim()) {
      throw badRequest("system and prompt are required.");
    }
    if (!deps.sarvam.apiKey) throw notConfigured("Sarvam");
    if (req.gw) req.gw.model = deps.sarvam.formModel;

    let data: ChatReply;
    try {
      const res = await deps.fetch(deps.sarvam.chatUrl, {
        method: "POST",
        headers: {"content-type": "application/json", "api-subscription-key": deps.sarvam.apiKey},
        body: JSON.stringify({
          model: deps.sarvam.formModel,
          messages: [
            {role: "system", content: system},
            {role: "user", content: prompt},
          ],
          temperature: 0.1,
          max_tokens: typeof maxTokens === "number" && maxTokens >= 1 ?
            Math.min(Math.floor(maxTokens), MAX_TOKENS) : 1024,
          response_format: {type: "json_object"},
        }),
        signal: AbortSignal.timeout(policy.timeoutMs),
      });
      if (!res.ok) {
        // Status only: Sarvam's error body is never passed on or logged.
        await res.body?.cancel();
        throw vendorError("Sarvam", res.status);
      }
      data = (await res.json()) as ChatReply;
    } catch (e) {
      if (e instanceof GatewayError) throw e;
      throw (e as Error).name === "TimeoutError" ? timedOut("Sarvam") : vendorError("Sarvam", 0);
    }
    const text = data.choices?.[0]?.message?.content;
    const body = {
      text: typeof text === "string" ? text : "",
      inputTokens: data.usage?.prompt_tokens ?? 0,
      outputTokens: data.usage?.completion_tokens ?? 0,
    };
    if (req.gw) req.gw.bytesOut = Buffer.byteLength(JSON.stringify(body));
    return reply.send(body);
  });
}

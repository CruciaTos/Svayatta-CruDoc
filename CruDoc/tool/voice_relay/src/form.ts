/**
 * POST /form: one spoken sentence, read into a form's fields by Sarvam's chat
 * model.
 *
 *   Authorization: Bearer <Firebase ID token>
 *   {"system": "...", "prompt": "...", "maxTokens": 1024}
 *   → {"text": "{...}", "inputTokens": 1, "outputTokens": 1}
 *   → {"error": "..."} with 4xx/5xx
 *
 * The model, temperature and reply format are fixed here, and size and rate
 * are limited, so a signed-in account can't use it as an open chat service.
 * Neither the sentence nor the reply is ever logged.
 */
import type { IncomingMessage, ServerResponse } from "node:http";

const CHAT_URL = "https://api.sarvam.ai/v1/chat/completions";
const MAX_BODY_BYTES = 48 * 1024;
const MAX_TOKENS = 2048;
const TIMEOUT_MS = 8000;
const WINDOW_MS = 60_000;

export interface FormDeps {
  /** The caller's uid; throws when the token isn't valid. */
  verify: (token: string) => Promise<string>;
  apiKey: () => string;
  model: string;
  fetch: typeof fetch;
  /** Sentences one person may send a minute. */
  perMinute?: number;
  now?: () => number;
  log?: (uid: string, status: number, ms: number) => void;
}

class HttpError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
  }
}

async function readBody(req: IncomingMessage): Promise<Record<string, unknown>> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    const buf = chunk as Buffer;
    size += buf.length;
    if (size > MAX_BODY_BYTES) throw new HttpError(413, "too large");
    chunks.push(buf);
  }
  try {
    const parsed: unknown = JSON.parse(Buffer.concat(chunks).toString("utf8"));
    if (parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
  } catch {
    // falls through
  }
  throw new HttpError(400, "send a JSON object");
}

export function createFormHandler(
  deps: FormDeps,
): (req: IncomingMessage, res: ServerResponse) => Promise<void> {
  const now = deps.now ?? Date.now;
  const perMinute = deps.perMinute ?? 30;
  const calls = new Map<string, number[]>();

  const admit = (uid: string): void => {
    const since = now() - WINDOW_MS;
    for (const [who, times] of calls) {
      if (times[times.length - 1] <= since) calls.delete(who);
    }
    const recent = (calls.get(uid) ?? []).filter((t) => t > since);
    if (recent.length >= perMinute) throw new HttpError(429, "too many requests");
    recent.push(now());
    calls.set(uid, recent);
  };

  const ask = async (body: Record<string, unknown>): Promise<Record<string, unknown>> => {
    const { system, prompt, maxTokens } = body;
    if (typeof system !== "string" || typeof prompt !== "string" || !prompt.trim()) {
      throw new HttpError(400, "system and prompt are required");
    }
    const key = deps.apiKey();
    if (!key) throw new HttpError(500, "not configured");
    let reply: Response;
    let data: {
      choices?: { message?: { content?: unknown } }[];
      usage?: { prompt_tokens?: number; completion_tokens?: number };
    };
    try {
      reply = await deps.fetch(CHAT_URL, {
        method: "POST",
        headers: { "content-type": "application/json", "api-subscription-key": key },
        body: JSON.stringify({
          model: deps.model,
          messages: [
            { role: "system", content: system },
            { role: "user", content: prompt },
          ],
          temperature: 0.1,
          max_tokens:
            typeof maxTokens === "number" && maxTokens > 0
              ? Math.min(Math.floor(maxTokens), MAX_TOKENS)
              : 1024,
          response_format: { type: "json_object" },
        }),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      if (!reply.ok) {
        // Status only: Sarvam's error text is never passed on.
        await reply.body?.cancel();
        throw new HttpError(reply.status === 429 ? 429 : 502, `Sarvam answered ${reply.status}`);
      }
      data = await reply.json();
    } catch (e) {
      if (e instanceof HttpError) throw e;
      throw new HttpError((e as Error).name === "TimeoutError" ? 504 : 502, "Sarvam did not answer");
    }
    const text = data.choices?.[0]?.message?.content;
    return {
      text: typeof text === "string" ? text : "",
      inputTokens: data.usage?.prompt_tokens ?? 0,
      outputTokens: data.usage?.completion_tokens ?? 0,
    };
  };

  return async (req, res) => {
    const started = now();
    let uid = "";
    let status = 200;
    let out: Record<string, unknown>;
    try {
      // Checked before the body is read.
      const token = /^Bearer (.+)$/.exec(req.headers.authorization ?? "")?.[1];
      if (!token) throw new HttpError(401, "sign in first");
      try {
        uid = await deps.verify(token);
      } catch {
        throw new HttpError(401, "sign in first");
      }
      admit(uid);
      out = await ask(await readBody(req));
    } catch (e) {
      status = e instanceof HttpError ? e.status : 500;
      out = { error: e instanceof HttpError ? e.message : "internal error" };
    }
    const body = JSON.stringify(out);
    res.writeHead(status, {
      "Content-Type": "application/json; charset=utf-8",
      "Content-Length": Buffer.byteLength(body),
      // An unread body would be taken for the next request.
      ...(req.complete ? {} : { Connection: "close" }),
    });
    res.end(body);
    if (uid) deps.log?.(uid, status, now() - started);
  };
}

/**
 * POST /v1/relay/{connector}: an allowlisted vendor call, made with the
 * gateway's credential and answered with the vendor's own response.
 * See ../connectors.ts for the contract and the list.
 */
import crypto from "node:crypto";
import {FastifyInstance, FastifyRequest} from "fastify";

import {GatewayDeps, admit, header} from "../app";
import {CONNECTOR_BY_NAME, MAX_RESPONSE_BYTES} from "../connectors";
import {GatewayError, badRequest, timedOut, tooLarge, vendorError} from "../errors";
import {
  MaskVault, assertNoResidual, findResidualInTranslateBody, maskOptionOf, maskTranslateBody, shouldMask, unmaskTranslateReply,
} from "../mask";
import {IDEMPOTENCY_KEY, IdempotencyStore, StoredAnswer} from "../idempotency";

const MAX_REQUEST = 25_000_000;

function parseParams(raw: string | undefined): Record<string, unknown> {
  if (!raw) return {};
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw badRequest("X-Relay-Params isn't JSON.");
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw badRequest("X-Relay-Params must be a JSON object.");
  }
  for (const v of Object.values(parsed)) {
    if (v !== null && !["string", "number", "boolean"].includes(typeof v)) {
      throw badRequest("X-Relay-Params values must be strings, numbers or booleans.");
    }
  }
  return parsed as Record<string, unknown>;
}

function connectorOf(req: FastifyRequest) {
  const name = (req.params as {name?: string}).name ?? "";
  const c = CONNECTOR_BY_NAME.get(name);
  if (!c) throw new GatewayError(404, "not_found", `No relay connector "${name}".`);
  return c;
}

export function registerRelay(app: FastifyInstance, deps: GatewayDeps): void {
  // Per gateway instance; see ../idempotency.ts.
  const idem = new IdempotencyStore(deps.now ?? Date.now);

  // Bodies stay raw bytes here: they go to the vendor exactly as sent.
  app.register(async (scope) => {
    scope.removeAllContentTypeParsers();
    scope.addContentTypeParser("*", {parseAs: "buffer", bodyLimit: MAX_REQUEST},
      (_req, body, done) => done(null, body));

    scope.post("/v1/relay/:name", {
      bodyLimit: MAX_REQUEST,
      onRequest: async (req) => {
        const c = connectorOf(req);
        await admit(deps, req, c.name);
      },
    }, async (req, reply) => {
      const c = connectorOf(req);
      const method = (header(req, "x-relay-method") ?? "POST").toUpperCase();
      if (!c.methods.includes(method)) throw badRequest(`${c.name} doesn't take ${method}.`);
      const params = parseParams(header(req, "x-relay-params"));
      let body = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      // Translate text may carry patient identifiers: mask them on the way
      // out and restore them in the reply. Done after admit(), so who is
      // calling was already decided from the headers alone.
      let vault: MaskVault | null = null;
      if (c.name === "sarvam.translate") {
        const cfg = shouldMask(deps.switches.maskingOn(), req.gw?.caller?.kind, maskOptionOf(body));
        if (cfg.enabled) {
          const v = new MaskVault(cfg.names);
          const masked = maskTranslateBody(body, v);
          if (masked) {
            assertNoResidual(findResidualInTranslateBody(masked));
            body = masked;
            vault = v;
          }
        }
      }
      if (c.policy.maxBytes && body.length > c.policy.maxBytes) throw tooLarge(c.policy.maxBytes);
      const contentType = header(req, "content-type") ?? "";

      const vendorAuth = header(req, "x-vendor-authorization");
      if (c.vendorAuth === "required" && !vendorAuth) {
        throw badRequest(`${c.name} needs X-Vendor-Authorization (the user's own token).`);
      }
      if (vendorAuth && c.vendorAuthScheme &&
        !new RegExp(`^${c.vendorAuthScheme}\\s+\\S+$`, "i").test(vendorAuth)) {
        throw badRequest(`X-Vendor-Authorization must be a ${c.vendorAuthScheme} credential.`);
      }

      /** Builds the vendor call and makes it. */
      const send = async (): Promise<StoredAnswer> => {
        const built = await c.build({method, params, body, contentType}, deps.vendors);

        const headers: Record<string, string> = {};
        if (contentType && method !== "GET") headers["content-type"] = contentType;
        for (const h of c.forwardHeaders ?? []) {
          const v = header(req, h);
          if (v) headers[h] = v;
        }
        if (c.vendorAuth && vendorAuth) headers["authorization"] = vendorAuth;
        // The connector's own headers (our credentials) win over anything passed through.
        Object.assign(headers, built.headers ?? {});

        const outBody = method === "GET" ? undefined : (built.body ?? body);
        let res: Response;
        try {
          res = await deps.fetch(built.url, {
            method,
            headers,
            body: outBody && outBody.length ? new Uint8Array(outBody) : undefined,
            signal: AbortSignal.timeout(c.policy.timeoutMs),
          });
        } catch (e) {
          throw (e as Error).name === "TimeoutError" ? timedOut(c.policy.vendor) : vendorError(c.policy.vendor, 0);
        }

        const declared = Number(res.headers.get("content-length") ?? 0);
        if (declared > MAX_RESPONSE_BYTES) {
          await res.body?.cancel();
          throw vendorError(c.policy.vendor, 502);
        }
        const answer = Buffer.from(await res.arrayBuffer());
        if (req.gw && !res.ok) req.gw.outcome = `vendor_${res.status}`;
        return {
          status: res.status,
          type: res.headers.get("content-type"),
          body: vault && res.ok ? unmaskTranslateReply(answer, vault) : answer,
        };
      };

      // A send with an Idempotency-Key is made once; a retry gets the first answer.
      let result: StoredAnswer;
      let replayed = false;
      const key = header(req, "idempotency-key");
      if (key && c.idempotent && method !== "GET") {
        if (!IDEMPOTENCY_KEY.test(key)) throw badRequest("Idempotency-Key is not valid.");
        const caller = req.gw?.caller;
        const scopeKey = `${c.name}|${caller?.uid ?? ""}|${caller?.clinicId ?? ""}|${key}`;
        const fingerprint = crypto.createHash("sha256")
          .update(method).update("\0").update(JSON.stringify(params)).update("\0").update(vendorAuth ?? "").update("\0").update(body).digest("hex");
        ({answer: result, replayed} = await idem.run(scopeKey, fingerprint, send));
      } else {
        result = await send();
      }

      if (req.gw) {
        req.gw.bytesOut = result.body.length;
        if (replayed) req.gw.outcome = "replayed";
      }
      reply.code(result.status);
      reply.header("x-gateway-relay", "1");
      if (replayed) reply.header("idempotent-replayed", "true");
      if (result.type) reply.type(result.type);
      return reply.send(result.body);
    });
  });
}

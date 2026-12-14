import type { FastifyInstance } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  parseJsonBuffer,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";
import { requireSecret } from "../secrets";

const DIGILOCKER_ORIGIN = "https://digilocker.meripehchaan.gov.in";

export function registerDigilockerRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/digilocker/call (backend: exchangeCode, readUser, revokeTokens)
  app.post("/v1/digilocker/call", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      {
        vendor: "digilocker",
        op: (r) => {
          const b = r.body as Record<string, unknown> | undefined;
          return typeof b?.operation === "string" && b.operation.trim() ? b.operation.trim() : "call";
        },
        allow: ["backend"],
      },
      async ({ cfg }) => {
        const clientId = requireSecret("DIGILOCKER_CLIENT_ID");
        const clientSecret = requireSecret("DIGILOCKER_CLIENT_SECRET");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const operation = typeof body.operation === "string" ? body.operation.trim() : "";
        const opBody =
          body.body && typeof body.body === "object" && !Array.isArray(body.body)
            ? (body.body as Record<string, unknown>)
            : {};
        assertNoCallerUrlFields(opBody);

        if (operation === "exchangeCode") {
          const code = typeof opBody.code === "string" ? opBody.code.trim() : "";
          const redirectUri = typeof opBody.redirect_uri === "string" ? opBody.redirect_uri.trim() : "";
          const codeVerifier = typeof opBody.code_verifier === "string" ? opBody.code_verifier.trim() : "";
          const grantType =
            typeof opBody.grant_type === "string" && opBody.grant_type.trim()
              ? opBody.grant_type.trim()
              : "authorization_code";
          if (grantType !== "authorization_code") {
            throw new GatewayError("bad_request", "grant_type must be authorization_code.", false);
          }
          if (!code || !redirectUri || !codeVerifier) {
            throw new GatewayError("bad_request", "code, redirect_uri, and code_verifier are required.", false);
          }
          const res = await deps.http.request({
            origin: DIGILOCKER_ORIGIN,
            path: "/public/oauth2/1/token",
            method: "POST",
            headers: { "Content-Type": "application/x-www-form-urlencoded" },
            body: new URLSearchParams({
              code,
              grant_type: grantType,
              client_id: clientId,
              client_secret: clientSecret,
              redirect_uri: redirectUri,
              code_verifier: codeVerifier,
            }).toString(),
            timeoutMs: cfg.timeoutMs,
            idempotent: false,
          });
          return { body: vendorResponseOrThrow("digilocker", res) };
        }

        if (operation === "revokeTokens") {
          const token = typeof opBody.token === "string" ? opBody.token.trim() : "";
          const hint = typeof opBody.token_type_hint === "string" ? opBody.token_type_hint.trim() : "access_token";
          if (!token) {
            throw new GatewayError("bad_request", "token is required.", false);
          }
          const basic = Buffer.from(`${clientId}:${clientSecret}`).toString("base64");
          const res = await deps.http.request({
            origin: DIGILOCKER_ORIGIN,
            path: "/public/oauth2/1/revoke",
            method: "POST",
            headers: {
              Authorization: `Basic ${basic}`,
              "Content-Type": "application/x-www-form-urlencoded",
            },
            body: new URLSearchParams({ token, token_type_hint: hint }).toString(),
            timeoutMs: cfg.timeoutMs,
            idempotent: false,
          });
          if (res.status >= 400) {
            throw new GatewayError(
              "vendor_error",
              `Vendor digilocker returned HTTP ${res.status}.`,
              res.status === 429 || res.status >= 500,
            );
          }
          return { body: parseJsonBuffer(res.body) ?? { ok: true } };
        }

        if (operation === "readUser") {
          const accessToken =
            typeof opBody.access_token === "string" && opBody.access_token.trim()
              ? opBody.access_token.trim()
              : typeof opBody.accessToken === "string"
                ? opBody.accessToken.trim()
                : "";
          if (!accessToken) {
            throw new GatewayError("bad_request", "access_token is required.", false);
          }
          const res = await deps.http.request({
            origin: DIGILOCKER_ORIGIN,
            path: "/public/oauth2/1/user",
            method: "GET",
            headers: { Authorization: `Bearer ${accessToken}` },
            timeoutMs: cfg.timeoutMs,
            idempotent: true,
          });
          return { body: vendorResponseOrThrow("digilocker", res) };
        }

        throw new GatewayError("bad_request", "Unknown DigiLocker operation.", false);
      },
    );
  });
}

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

const OAUTH_ORIGIN = "https://oauth2.googleapis.com";
const LOOPBACK_REDIRECT_RE =
  /^http:\/\/(127\.0\.0\.1|localhost|\[::1\])(:\d{1,5})?(\/[^\s]*)?$/;

export function registerGoogleRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/google/oauth-token (user, backend)
  app.post("/v1/google/oauth-token", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "google", op: "oauthToken", allow: ["user", "backend"] },
      async ({ cfg }) => {
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const client = body.client;
        if (client !== "desktop" && client !== "gmail") {
          throw new GatewayError("bad_request", "client must be 'desktop' or 'gmail'.", false);
        }

        const clientId = requireSecret(
          client === "desktop" ? "GOOGLE_DESKTOP_CLIENT_ID" : "GMAIL_OAUTH_CLIENT_ID",
        );
        const clientSecret = requireSecret(
          client === "desktop"
            ? "GOOGLE_DESKTOP_CLIENT_SECRET"
            : "GMAIL_OAUTH_CLIENT_SECRET",
        );

        const grantType = body.grant_type;
        if (grantType !== "authorization_code" && grantType !== "refresh_token") {
          throw new GatewayError(
            "bad_request",
            "grant_type must be 'authorization_code' or 'refresh_token'.",
            false,
          );
        }

        const form: Record<string, string> = {
          client_id: clientId,
          client_secret: clientSecret,
          grant_type: grantType,
        };

        if (grantType === "authorization_code") {
          const code = typeof body.code === "string" ? body.code.trim() : "";
          if (!code) {
            throw new GatewayError("bad_request", "code is required.", false);
          }
          form.code = code;
          if (typeof body.redirect_uri === "string" && body.redirect_uri.trim()) {
            const redirectUri = body.redirect_uri.trim();
            if (!LOOPBACK_REDIRECT_RE.test(redirectUri)) {
              throw new GatewayError("bad_request", "redirect_uri must be a loopback URL.", false);
            }
            form.redirect_uri = redirectUri;
          }
          if (typeof body.code_verifier === "string" && body.code_verifier.trim()) {
            form.code_verifier = body.code_verifier.trim();
          }
        } else {
          const refreshToken =
            typeof body.refresh_token === "string" ? body.refresh_token.trim() : "";
          if (!refreshToken) {
            throw new GatewayError("bad_request", "refresh_token is required.", false);
          }
          form.refresh_token = refreshToken;
        }

        const res = await deps.http.request({
          origin: OAUTH_ORIGIN,
          path: "/token",
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams(form).toString(),
          timeoutMs: cfg.timeoutMs,
          idempotent: false,
        });

        if (res.status >= 400) {
          const errJson = parseJsonBuffer(res.body) as Record<string, unknown> | null;
          const oauthCode =
            errJson && typeof errJson.error === "string" && /^[a-z0-9_]{1,64}$/i.test(errJson.error)
              ? ` (${errJson.error})`
              : "";
          throw new GatewayError(
            "vendor_error",
            `Vendor google returned HTTP ${res.status}${oauthCode}.`,
            res.status === 429 || res.status >= 500,
          );
        }

        return { body: vendorResponseOrThrow("google", res) };
      },
    );
  });
}

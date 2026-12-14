import { createDecipheriv, createHash } from "node:crypto";
import type { FastifyInstance } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";
import { getSecret, requireSecret } from "../secrets";

const OAUTH_ORIGIN = "https://oauth2.googleapis.com";
const GMAIL_ORIGIN = "https://gmail.googleapis.com";

const GMAIL_DOC_REF_RE = /^clinics\/([A-Za-z0-9_-]{1,128})\/private\/gmail$/;
const BASE64URL_RE = /^[A-Za-z0-9_-]+={0,2}$/;

const VAULT_PREFIX = "gm:v1:";
const IV_BYTES = 12;
const TAG_BYTES = 16;

function unsealGmailToken(clinicId: string, sealed: unknown, pepper: string): string | null {
  if (typeof sealed !== "string" || !sealed.startsWith(VAULT_PREFIX) || !pepper) return null;
  const payload = sealed.slice(VAULT_PREFIX.length);
  const dot = payload.indexOf(".");
  if (dot <= 0) return null;
  try {
    const iv = Buffer.from(payload.slice(0, dot), "base64");
    const body = Buffer.from(payload.slice(dot + 1), "base64");
    if (iv.length !== IV_BYTES || body.length < TAG_BYTES) return null;
    const key = createHash("sha256")
      .update(`gmail-refresh::${clinicId}::${pepper}`, "utf8")
      .digest();
    const decipher = createDecipheriv("aes-256-gcm", key, iv);
    decipher.setAAD(Buffer.from(clinicId, "utf8"));
    decipher.setAuthTag(body.subarray(body.length - TAG_BYTES));
    return Buffer.concat([
      decipher.update(body.subarray(0, body.length - TAG_BYTES)),
      decipher.final(),
    ]).toString("utf8");
  } catch {
    return null;
  }
}

async function resolveRefreshToken(
  deps: GatewayDeps,
  refreshTokenRef: string,
): Promise<string> {
  const m = GMAIL_DOC_REF_RE.exec(refreshTokenRef);
  if (!m) {
    if (/^https?:\/\//i.test(refreshTokenRef) || refreshTokenRef.includes("/")) {
      throw new GatewayError("bad_request", "Invalid refreshTokenRef.", false);
    }
    return refreshTokenRef;
  }
  if (!deps.db) {
    throw new GatewayError("disabled", "Firestore is unavailable to resolve refreshTokenRef.", false);
  }
  const clinicId = m[1];
  const snap = await deps.db
    .collection("clinics")
    .doc(clinicId)
    .collection("private")
    .doc("gmail")
    .get();
  if (!snap.exists) {
    throw new GatewayError("bad_request", "Gmail credentials not found for clinic.", false);
  }
  const data = snap.data() || {};
  const pepper = getSecret("PATIENT_KEK_PEPPER");
  const unsealed = unsealGmailToken(clinicId, data.refreshTokenSealed, pepper);
  if (unsealed) return unsealed;
  if (typeof data.refreshToken === "string" && data.refreshToken.trim()) {
    return data.refreshToken.trim();
  }
  throw new GatewayError("disabled", "Unable to unseal clinic Gmail token.", false);
}

export function registerGmailRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/gmail/send (backend only, idempotent via idempotencyKey)
  app.post("/v1/gmail/send", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "gmail", op: "send", allow: ["backend"] },
      async ({ cfg }) => {
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const refreshTokenRef =
          typeof body.refreshTokenRef === "string" ? body.refreshTokenRef.trim() : "";
        const callerAccessToken =
          typeof body.accessToken === "string" ? body.accessToken.trim() : "";
        const raw = typeof body.raw === "string" ? body.raw.trim() : "";
        const idempotencyKey =
          typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim() : "";

        if (!callerAccessToken && !refreshTokenRef) {
          throw new GatewayError("bad_request", "accessToken or refreshTokenRef is required.", false);
        }
        if (!raw || !BASE64URL_RE.test(raw)) {
          throw new GatewayError("bad_request", "raw must be base64url RFC822 content.", false);
        }
        if (!idempotencyKey || idempotencyKey.length > 256) {
          throw new GatewayError("bad_request", "idempotencyKey is required.", false);
        }

        const cached = await deps.idem.get(`gmail:${idempotencyKey}`);
        if (cached) {
          return { status: cached.status, body: cached.body };
        }

        let accessToken = callerAccessToken;
        if (!accessToken) {
          const clientId = requireSecret("GMAIL_OAUTH_CLIENT_ID");
          const clientSecret = requireSecret("GMAIL_OAUTH_CLIENT_SECRET");
          const refreshToken = await resolveRefreshToken(deps, refreshTokenRef);

          const tokenRes = await deps.http.request({
            origin: OAUTH_ORIGIN,
            path: "/token",
            method: "POST",
            headers: { "Content-Type": "application/x-www-form-urlencoded" },
            body: new URLSearchParams({
              refresh_token: refreshToken,
              client_id: clientId,
              client_secret: clientSecret,
              grant_type: "refresh_token",
            }).toString(),
            timeoutMs: cfg.timeoutMs,
            idempotent: false,
          });

          const tokenJson = vendorResponseOrThrow("gmail_oauth", tokenRes) as Record<string, unknown>;
          accessToken = typeof tokenJson.access_token === "string" ? tokenJson.access_token : "";
          if (!accessToken) {
            throw new GatewayError("vendor_error", "Google OAuth did not return access_token.", false);
          }
        }

        const sendRes = await deps.http.request({
          origin: GMAIL_ORIGIN,
          path: "/gmail/v1/users/me/messages/send",
          method: "POST",
          headers: {
            Authorization: `Bearer ${accessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ raw }),
          timeoutMs: cfg.timeoutMs,
          idempotent: false,
        });

        if (sendRes.status === 401) {
          throw new GatewayError("unauthenticated", "Gmail rejected the access token.", false);
        }
        const parsed = vendorResponseOrThrow("gmail", sendRes);
        await deps.idem.put(`gmail:${idempotencyKey}`, { status: 200, body: parsed });
        return { body: parsed };
      },
    );
  });
}

import { randomUUID } from "node:crypto";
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

// Strict allowlist of ABHA v3 paths (never a host or URL).
const ABHA_ALLOWED_PATHS: readonly RegExp[] = [
  /^\/profile\/public\/certificate$/,
  /^\/profile\/account\/abha\/search$/,
  /^\/phr\/web\/login\/abha\/search$/,
  /^\/enrollment\/request\/otp$/,
  /^\/enrollment\/enrol\/byAadhaar$/,
  /^\/enrollment\/auth\/byAbdm$/,
  /^\/enrollment\/enrol\/suggestion$/,
  /^\/enrollment\/enrol\/abha-address$/,
  /^\/profile\/login\/request\/otp$/,
  /^\/profile\/login\/verify$/,
  /^\/phr\/web\/login\/abha\/request\/otp$/,
  /^\/phr\/web\/login\/abha\/verify$/,
  /^\/profile\/account$/,
  /^\/phr\/web\/login\/profile\/abha-profile$/,
];

const ABHA_BINARY_ALLOWED_PATHS: readonly RegExp[] = [
  /^\/profile\/account\/abha-card$/,
  /^\/phr\/web\/login\/profile\/abha\/phr-card$/,
];

// Strict allowlist of ABDM gateway paths.
const GATEWAY_ALLOWED_PATHS: readonly RegExp[] = [
  /^\/patient-share\/v3\/on-share$/,
  /^\/gateway\/v3\/sessions$/,
];

const SAFE_HEADER_NAME_RE = /^[A-Za-z0-9_-]{1,64}$/;
const BLOCKED_CALLER_HEADERS = new Set([
  "host",
  "authorization",
  "x-cm-id",
  "cookie",
  "content-length",
  "connection",
  "forwarded",
]);

function isAllowedPath(path: string, allowlist: readonly RegExp[]): boolean {
  if (
    !path.startsWith("/") ||
    path.startsWith("//") ||
    path.includes("..") ||
    path.includes("@") ||
    /[\s\r\n]/.test(path)
  ) {
    return false;
  }
  return allowlist.some((re) => re.test(path));
}

function getAbdmEndpoints(envOverride?: unknown): {
  gatewayOrigin: string;
  gatewayPrefix: string;
  abhaOrigin: string;
  abhaPrefix: string;
  cmId: string;
} {
  const raw = (
    typeof envOverride === "string" && envOverride.trim()
      ? envOverride
      : process.env.ABDM_ENV || "sandbox"
  )
    .trim()
    .toLowerCase();
  if (raw === "production" || raw === "prod") {
    return {
      gatewayOrigin: "https://apis.abdm.gov.in",
      gatewayPrefix: "/api/hiecm",
      abhaOrigin: "https://abha.abdm.gov.in",
      abhaPrefix: "/api/abha/v3",
      cmId: "abdm",
    };
  }
  return {
    gatewayOrigin: "https://dev.abdm.gov.in",
    gatewayPrefix: "/api/hiecm",
    abhaOrigin: "https://abhasbx.abdm.gov.in",
    abhaPrefix: "/abha/api/v3",
    cmId: "sbx",
  };
}

function abdmUpstreamError(resStatus: number): GatewayError {
  if (resStatus === 404) {
    return new GatewayError("vendor_error", "Vendor abdm returned HTTP 404 (not found).", false);
  }
  return new GatewayError(
    "vendor_error",
    `Vendor abdm returned HTTP ${resStatus}.`,
    resStatus === 429 || resStatus >= 500,
  );
}

export function registerAbdmRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  const cachedTokens = new Map<string, { token: string; expiresAtMs: number }>();

  async function fetchGatewaySession(
    clientId: string,
    clientSecret: string,
    envOverride: unknown,
    timeoutMs: number,
  ): Promise<{ accessToken: string; expiresIn: number }> {
    const endpoints = getAbdmEndpoints(envOverride);
    const envKey = `${endpoints.cmId}:${clientId}`;
    const now = Date.now();
    const cached = cachedTokens.get(envKey);
    if (cached && now < cached.expiresAtMs - 60_000) {
      return {
        accessToken: cached.token,
        expiresIn: Math.max(1, Math.floor((cached.expiresAtMs - now) / 1000)),
      };
    }

    const res = await deps.http.request({
      origin: endpoints.gatewayOrigin,
      path: `${endpoints.gatewayPrefix}/gateway/v3/sessions`,
      method: "POST",
      headers: {
        "REQUEST-ID": randomUUID(),
        TIMESTAMP: new Date().toISOString(),
        "Content-Type": "application/json",
        "X-CM-ID": endpoints.cmId,
      },
      body: JSON.stringify({
        clientId,
        clientSecret,
        grantType: "client_credentials",
      }),
      timeoutMs,
      idempotent: false,
    });

    const data = vendorResponseOrThrow("abdm", res) as Record<string, unknown>;
    const token = typeof data.accessToken === "string" ? data.accessToken : "";
    const expiresIn = typeof data.expiresIn === "number" ? data.expiresIn : 900;
    if (!token) {
      throw new GatewayError("vendor_error", "ABDM session did not return accessToken.", true);
    }
    cachedTokens.set(envKey, {
      token,
      expiresAtMs: now + Math.max(expiresIn, 60) * 1000,
    });
    return { accessToken: token, expiresIn };
  }

  // POST /v1/abdm/call (backend: getGatewayToken, getPublicKey, requestAbha, requestAbhaBinary, requestGateway)
  app.post("/v1/abdm/call", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      {
        vendor: "abdm",
        op: (r) => {
          const b = r.body as Record<string, unknown> | undefined;
          return typeof b?.operation === "string" && b.operation.trim() ? b.operation.trim() : "call";
        },
        allow: ["backend"],
      },
      async ({ cfg }) => {
        const clientId = requireSecret("ABDM_CLIENT_ID");
        const clientSecret = requireSecret("ABDM_CLIENT_SECRET");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const operation = typeof body.operation === "string" ? body.operation.trim() : "";
        const opBody =
          body.body && typeof body.body === "object" && !Array.isArray(body.body)
            ? (body.body as Record<string, unknown>)
            : {};
        assertNoCallerUrlFields(opBody);

        const endpoints = getAbdmEndpoints(opBody.env);

        if (operation === "getGatewayToken") {
          const session = await fetchGatewaySession(
            clientId,
            clientSecret,
            opBody.env,
            cfg.timeoutMs,
          );
          return { body: session };
        }

        if (operation === "getPublicKey") {
          const { accessToken } = await fetchGatewaySession(
            clientId,
            clientSecret,
            opBody.env,
            cfg.timeoutMs,
          );
          const res = await deps.http.request({
            origin: endpoints.abhaOrigin,
            path: `${endpoints.abhaPrefix}/profile/public/certificate`,
            method: "GET",
            headers: {
              "REQUEST-ID": randomUUID(),
              TIMESTAMP: new Date().toISOString(),
              "Content-Type": "application/json",
              Authorization: `Bearer ${accessToken}`,
            },
            timeoutMs: cfg.timeoutMs,
            idempotent: true,
          });
          if (res.status >= 400) throw abdmUpstreamError(res.status);
          const parsed = parseJsonBuffer(res.body);
          if (parsed === null) {
            throw new GatewayError("vendor_error", "Vendor abdm returned invalid JSON.", true);
          }
          return { body: parsed };
        }

        if (operation === "requestAbha") {
          const methodRaw = typeof opBody.method === "string" ? opBody.method.trim().toUpperCase() : "";
          if (methodRaw !== "GET" && methodRaw !== "POST") {
            throw new GatewayError("bad_request", "method must be GET or POST.", false);
          }
          const path = typeof opBody.path === "string" ? opBody.path.trim() : "";
          if (!isAllowedPath(path, ABHA_ALLOWED_PATHS)) {
            throw new GatewayError("bad_request", "ABHA path is not in allowlist.", false);
          }

          const headers: Record<string, string> = {
            "REQUEST-ID": randomUUID(),
            TIMESTAMP: new Date().toISOString(),
            "Content-Type": "application/json",
          };

          if (opBody.headers && typeof opBody.headers === "object" && !Array.isArray(opBody.headers)) {
            for (const [k, v] of Object.entries(opBody.headers as Record<string, unknown>)) {
              const lower = k.toLowerCase();
              if (
                !SAFE_HEADER_NAME_RE.test(k) ||
                BLOCKED_CALLER_HEADERS.has(lower) ||
                lower.startsWith("x-forwarded-")
              ) {
                continue;
              }
              if (typeof v === "string" && !/[\r\n]/.test(v)) {
                headers[k] = v;
              }
            }
          }

          if (opBody.skipAuth !== true) {
            const { accessToken } = await fetchGatewaySession(
              clientId,
              clientSecret,
              opBody.env,
              cfg.timeoutMs,
            );
            headers.Authorization = `Bearer ${accessToken}`;
          }

          if (typeof opBody.xToken === "string" && opBody.xToken.trim()) {
            const tok = opBody.xToken.trim();
            headers["X-token"] = tok.startsWith("Bearer ") ? tok : `Bearer ${tok}`;
          }

          const res = await deps.http.request({
            origin: endpoints.abhaOrigin,
            path: `${endpoints.abhaPrefix}${path}`,
            method: methodRaw,
            headers,
            body: opBody.body !== undefined ? JSON.stringify(opBody.body) : undefined,
            timeoutMs: cfg.timeoutMs,
            idempotent: methodRaw === "GET",
          });
          if (res.status >= 400) throw abdmUpstreamError(res.status);
          const parsed = parseJsonBuffer(res.body);
          if (parsed === null) {
            throw new GatewayError("vendor_error", "Vendor abdm returned invalid JSON.", true);
          }
          return { body: parsed };
        }

        if (operation === "requestAbhaBinary") {
          const path = typeof opBody.path === "string" ? opBody.path.trim() : "";
          if (!isAllowedPath(path, ABHA_BINARY_ALLOWED_PATHS)) {
            throw new GatewayError("bad_request", "ABHA binary path is not in allowlist.", false);
          }
          const xToken = typeof opBody.xToken === "string" ? opBody.xToken.trim() : "";
          if (!xToken) {
            throw new GatewayError("bad_request", "xToken is required.", false);
          }
          const { accessToken } = await fetchGatewaySession(
            clientId,
            clientSecret,
            opBody.env,
            cfg.timeoutMs,
          );
          const res = await deps.http.request({
            origin: endpoints.abhaOrigin,
            path: `${endpoints.abhaPrefix}${path}`,
            method: "GET",
            headers: {
              "REQUEST-ID": randomUUID(),
              TIMESTAMP: new Date().toISOString(),
              Authorization: `Bearer ${accessToken}`,
              "X-token": xToken.startsWith("Bearer ") ? xToken : `Bearer ${xToken}`,
            },
            timeoutMs: cfg.timeoutMs,
            idempotent: true,
          });
          if (res.status >= 400) throw abdmUpstreamError(res.status);
          return {
            body: {
              contentType: res.headers["content-type"] || "image/png",
              base64: res.body.toString("base64"),
            },
          };
        }

        if (operation === "requestGateway") {
          const methodRaw = typeof opBody.method === "string" ? opBody.method.trim().toUpperCase() : "";
          if (methodRaw !== "GET" && methodRaw !== "POST" && methodRaw !== "PATCH") {
            throw new GatewayError("bad_request", "method must be GET, POST, or PATCH.", false);
          }
          const path = typeof opBody.path === "string" ? opBody.path.trim() : "";
          if (!isAllowedPath(path, GATEWAY_ALLOWED_PATHS)) {
            throw new GatewayError("bad_request", "ABDM gateway path is not in allowlist.", false);
          }
          const { accessToken } = await fetchGatewaySession(
            clientId,
            clientSecret,
            opBody.env,
            cfg.timeoutMs,
          );
          const res = await deps.http.request({
            origin: endpoints.gatewayOrigin,
            path: `${endpoints.gatewayPrefix}${path}`,
            method: methodRaw,
            headers: {
              "REQUEST-ID": randomUUID(),
              TIMESTAMP: new Date().toISOString(),
              "Content-Type": "application/json",
              "X-CM-ID": endpoints.cmId,
              Authorization: `Bearer ${accessToken}`,
            },
            body: opBody.body !== undefined ? JSON.stringify(opBody.body) : undefined,
            timeoutMs: cfg.timeoutMs,
            idempotent: methodRaw === "GET",
          });
          if (res.status >= 400) throw abdmUpstreamError(res.status);
          const parsed = parseJsonBuffer(res.body);
          if (parsed === null) {
            throw new GatewayError("vendor_error", "Vendor abdm returned invalid JSON.", true);
          }
          return { body: parsed };
        }

        throw new GatewayError("bad_request", "Unknown ABDM operation.", false);
      },
    );
  });
}

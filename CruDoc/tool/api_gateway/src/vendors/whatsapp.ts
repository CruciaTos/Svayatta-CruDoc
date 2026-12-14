import type { FastifyInstance } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";
import { requireSecret } from "../secrets";

const GRAPH_ORIGIN = "https://graph.facebook.com";
const PHONE_ID_RE = /^[0-9]{3,32}$/;
const MEDIA_ID_RE = /^[A-Za-z0-9_-]{3,128}$/;

// Strict allowlist of Meta Graph API paths (never a host).
const GRAPH_OAUTH_PATH_RE = /^\/v\d+(?:\.\d+)?\/oauth\/access_token$/;
const GRAPH_PATH_ALLOWLIST: Record<"GET" | "POST", readonly RegExp[]> = {
  GET: [
    /^\/v\d+(?:\.\d+)?\/\d+\/(?:message_templates|phone_numbers|subscribed_apps)(?:\?fields=[A-Za-z0-9_,]+)?$/,
    /^\/v\d+(?:\.\d+)?\/\d+(?:\?fields=[A-Za-z0-9_,]+)?$/,
  ],
  POST: [
    /^\/v\d+(?:\.\d+)?\/\d+\/(?:message_templates|subscribed_apps)$/,
    GRAPH_OAUTH_PATH_RE,
  ],
};

function graphVersion(): string {
  const v = (process.env.WHATSAPP_GRAPH_VERSION || "v23.0").trim();
  return /^v\d+\.\d+$/.test(v) ? v : "v23.0";
}

function isAllowedGraphPath(method: "GET" | "POST", path: string): boolean {
  if (
    !path.startsWith("/") ||
    path.startsWith("//") ||
    path.includes("..") ||
    path.includes("@") ||
    /[\s\r\n]/.test(path)
  ) {
    return false;
  }
  return GRAPH_PATH_ALLOWLIST[method].some((re) => re.test(path));
}

export function registerWhatsAppRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/whatsapp/send (backend only, idempotent via idempotencyKey)
  app.post("/v1/whatsapp/send", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "whatsapp", op: "send", allow: ["backend"] },
      async ({ cfg }) => {
        const token = requireSecret("WHATSAPP_ACCESS_TOKEN");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const phoneNumberId =
          typeof body.phoneNumberId === "string" ? body.phoneNumberId.trim() : "";
        if (!PHONE_ID_RE.test(phoneNumberId)) {
          throw new GatewayError("bad_request", "Invalid phoneNumberId.", false);
        }
        if (!body.payload || typeof body.payload !== "object" || Array.isArray(body.payload)) {
          throw new GatewayError("bad_request", "payload object is required.", false);
        }
        const idempotencyKey =
          typeof body.idempotencyKey === "string" ? body.idempotencyKey.trim() : "";
        if (!idempotencyKey || idempotencyKey.length > 256) {
          throw new GatewayError("bad_request", "idempotencyKey is required.", false);
        }

        const cached = await deps.idem.get(`whatsapp:${idempotencyKey}`);
        if (cached) {
          return { status: cached.status, body: cached.body };
        }

        const res = await deps.http.request({
          origin: GRAPH_ORIGIN,
          path: `/${graphVersion()}/${encodeURIComponent(phoneNumberId)}/messages`,
          method: "POST",
          headers: {
            Authorization: `Bearer ${token}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify(body.payload),
          timeoutMs: cfg.timeoutMs,
          idempotent: false,
        });

        const parsed = vendorResponseOrThrow("whatsapp", res);
        await deps.idem.put(`whatsapp:${idempotencyKey}`, { status: 200, body: parsed });
        return { body: parsed };
      },
    );
  });

  // POST /v1/whatsapp/media (backend only -> media bytes)
  app.post("/v1/whatsapp/media", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "whatsapp", op: "media", allow: ["backend"] },
      async ({ cfg }) => {
        const token = requireSecret("WHATSAPP_ACCESS_TOKEN");
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const mediaId = typeof body.mediaId === "string" ? body.mediaId.trim() : "";
        if (!MEDIA_ID_RE.test(mediaId)) {
          throw new GatewayError("bad_request", "Invalid mediaId.", false);
        }

        const metaRes = await deps.http.request({
          origin: GRAPH_ORIGIN,
          path: `/${graphVersion()}/${encodeURIComponent(mediaId)}`,
          method: "GET",
          headers: { Authorization: `Bearer ${token}` },
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        const meta = vendorResponseOrThrow("whatsapp", metaRes) as Record<string, unknown>;
        const mediaUrlStr = typeof meta.url === "string" ? meta.url : "";
        let mediaUrl: URL;
        try {
          mediaUrl = new URL(mediaUrlStr);
        } catch {
          throw new GatewayError("vendor_error", "Meta did not return a valid media URL.", true);
        }
        if (
          mediaUrl.protocol !== "https:" ||
          (!mediaUrl.hostname.endsWith(".fbsbx.com") &&
            !mediaUrl.hostname.endsWith(".facebook.com"))
        ) {
          throw new GatewayError("vendor_error", "Unexpected Meta media host.", false);
        }

        const bytesRes = await deps.http.request({
          origin: mediaUrl.origin,
          path: `${mediaUrl.pathname}${mediaUrl.search}`,
          method: "GET",
          headers: { Authorization: `Bearer ${token}` },
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        if (bytesRes.status >= 400) {
          throw new GatewayError(
            "vendor_error",
            `Vendor whatsapp media returned HTTP ${bytesRes.status}.`,
            bytesRes.status === 429 || bytesRes.status >= 500,
          );
        }

        return {
          raw: true,
          body: bytesRes.body,
          contentType: bytesRes.headers["content-type"] || "application/octet-stream",
        };
      },
    );
  });

  // POST /v1/whatsapp/graph (backend only -> allowlisted Graph paths)
  app.post("/v1/whatsapp/graph", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "whatsapp", op: "graph", allow: ["backend"] },
      async ({ cfg }) => {
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const method = typeof body.method === "string" ? body.method.toUpperCase() : "";
        if (method !== "GET" && method !== "POST") {
          throw new GatewayError("bad_request", "method must be GET or POST.", false);
        }

        const graphPath = typeof body.path === "string" ? body.path.trim() : "";
        if (!isAllowedGraphPath(method, graphPath)) {
          throw new GatewayError("bad_request", "Graph path is not in allowlist.", false);
        }

        const isOauthExchange = method === "POST" && GRAPH_OAUTH_PATH_RE.test(graphPath);
        const headers: Record<string, string> = {};
        let payload: unknown = body.body;

        if (isOauthExchange) {
          const oauthBody =
            payload && typeof payload === "object" && !Array.isArray(payload)
              ? { ...(payload as Record<string, unknown>) }
              : {};
          if (!oauthBody.client_secret) {
            oauthBody.client_secret = requireSecret("WHATSAPP_APP_SECRET");
          }
          payload = oauthBody;
          headers["Content-Type"] = "application/json";
        } else {
          const token = requireSecret("WHATSAPP_ACCESS_TOKEN");
          headers.Authorization = `Bearer ${token}`;
          if (payload !== undefined) {
            headers["Content-Type"] = "application/json";
          }
        }

        const res = await deps.http.request({
          origin: GRAPH_ORIGIN,
          path: graphPath,
          method,
          headers,
          body: payload !== undefined ? JSON.stringify(payload) : undefined,
          timeoutMs: cfg.timeoutMs,
          idempotent: method === "GET",
        });

        return { body: vendorResponseOrThrow("whatsapp", res) };
      },
    );
  });
}

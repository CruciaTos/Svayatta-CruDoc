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

const SAFE_ID_RE = /^[A-Za-z0-9_+-]{1,128}$/;

function voiceServiceOrigin(): string {
  const raw = (process.env.VOICE_SERVICE_URL || "").trim().replace(/\/+$/, "");
  if (!raw) {
    throw new GatewayError("disabled", "VOICE_SERVICE_URL is not configured.", false);
  }
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    throw new GatewayError("disabled", "VOICE_SERVICE_URL is invalid.", false);
  }
  if (url.protocol !== "https:" && url.hostname !== "localhost" && url.hostname !== "127.0.0.1") {
    throw new GatewayError("disabled", "VOICE_SERVICE_URL must use HTTPS.", false);
  }
  return url.origin;
}

function buildVoicebotRequest(
  operation: string,
  body: Record<string, unknown>,
): { method: "GET" | "PUT" | "DELETE"; path: string; payload?: unknown } {
  switch (operation) {
    case "status": {
      const qs = body.deep === true ? "?deep=true" : "";
      return { method: "GET", path: `/api/admin/status${qs}` };
    }
    case "config":
      return { method: "GET", path: "/api/admin/config" };
    case "listCalls": {
      const p = new URLSearchParams();
      if (typeof body.clinicId === "string" && body.clinicId.trim()) p.set("clinic_external_id", body.clinicId.trim());
      if (typeof body.twilioNumber === "string" && body.twilioNumber.trim()) p.set("twilio_number", body.twilioNumber.trim());
      if (typeof body.days === "number") p.set("days", String(Math.floor(body.days)));
      if (typeof body.limit === "number") p.set("limit", String(Math.floor(body.limit)));
      const q = p.toString();
      return { method: "GET", path: `/api/admin/calls${q ? `?${q}` : ""}` };
    }
    case "listAppointments": {
      const p = new URLSearchParams();
      if (typeof body.clinicId === "string" && body.clinicId.trim()) p.set("clinic_external_id", body.clinicId.trim());
      if (typeof body.days === "number") p.set("days", String(Math.floor(body.days)));
      if (typeof body.limit === "number") p.set("limit", String(Math.floor(body.limit)));
      const q = p.toString();
      return { method: "GET", path: `/api/admin/appointments${q ? `?${q}` : ""}` };
    }
    case "listLines": {
      const clinicId = typeof body.clinicId === "string" ? body.clinicId.trim() : "";
      const q = clinicId ? `?clinic_external_id=${encodeURIComponent(clinicId)}` : "";
      return { method: "GET", path: `/api/admin/receptionist-lines${q}` };
    }
    case "upsertLine": {
      const num = typeof body.twilioNumber === "string" ? body.twilioNumber.trim() : "";
      if (!SAFE_ID_RE.test(num)) {
        throw new GatewayError("bad_request", "Invalid twilioNumber.", false);
      }
      return {
        method: "PUT",
        path: `/api/admin/receptionist-lines/${encodeURIComponent(num)}`,
        payload: body.line ?? body,
      };
    }
    case "deactivateLine": {
      const num = typeof body.twilioNumber === "string" ? body.twilioNumber.trim() : "";
      if (!SAFE_ID_RE.test(num)) {
        throw new GatewayError("bad_request", "Invalid twilioNumber.", false);
      }
      return {
        method: "DELETE",
        path: `/api/admin/receptionist-lines/${encodeURIComponent(num)}`,
      };
    }
    case "setEntitlement": {
      const clinicId = typeof body.clinicId === "string" ? body.clinicId.trim() : "";
      if (!SAFE_ID_RE.test(clinicId)) {
        throw new GatewayError("bad_request", "Invalid clinicId.", false);
      }
      return {
        method: "PUT",
        path: `/api/admin/clinics/${encodeURIComponent(clinicId)}/entitlement`,
        payload: { enabled: body.enabled === true },
      };
    }
    default:
      throw new GatewayError("bad_request", "Unknown voicebot operation.", false);
  }
}

export function registerVoicebotRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  // POST /v1/voicebot/call (backend)
  app.post("/v1/voicebot/call", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      {
        vendor: "voicebot",
        op: (r) => {
          const b = r.body as Record<string, unknown> | undefined;
          return typeof b?.operation === "string" && b.operation.trim() ? b.operation.trim() : "call";
        },
        allow: ["backend"],
      },
      async ({ cfg }) => {
        const adminKey = requireSecret("VOICE_SERVICE_ADMIN_KEY");
        const origin = voiceServiceOrigin();
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const operation = typeof body.operation === "string" ? body.operation.trim() : "";
        const opBody =
          body.body && typeof body.body === "object" && !Array.isArray(body.body)
            ? (body.body as Record<string, unknown>)
            : {};
        assertNoCallerUrlFields(opBody);

        const spec = buildVoicebotRequest(operation, opBody);

        const res = await deps.http.request({
          origin,
          path: spec.path,
          method: spec.method,
          headers: {
            "x-api-key": adminKey,
            "content-type": "application/json",
          },
          body: spec.payload !== undefined ? JSON.stringify(spec.payload) : undefined,
          timeoutMs: cfg.timeoutMs,
          idempotent: spec.method === "GET",
        });

        return { body: vendorResponseOrThrow("voicebot", res) };
      },
    );
  });
}

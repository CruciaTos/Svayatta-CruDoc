import type { FastifyInstance } from "fastify";
import {
  asPlainObject,
  assertNoCallerUrlFields,
  runRoute,
  vendorResponseOrThrow,
  type GatewayDeps,
} from "../context";
import { GatewayError } from "../errors";

const PLACES_ORIGIN = "https://places.googleapis.com";
const MAPS_ORIGIN = "https://maps.googleapis.com";
const MAPS_KEY_CACHE_TTL_MS = 5 * 60 * 1000;

const PLACE_ID_RE = /^[A-Za-z0-9_-]{3,256}$/;
const FIELD_MASK_RE = /^[A-Za-z0-9_.,*]+$/;

export function registerPlacesRoutes(
  app: FastifyInstance,
  deps: GatewayDeps,
  nowFn: () => number = () => Date.now(),
): void {
  let cachedMapsKey = "";
  let cachedMapsKeyExpiresAt = 0;

  async function requireGoogleMapsApiKey(): Promise<string> {
    const now = nowFn();
    if (cachedMapsKey && now < cachedMapsKeyExpiresAt) {
      return cachedMapsKey;
    }
    if (!deps.db) {
      throw new GatewayError("disabled", "Google Maps API key is not configured.", false);
    }
    const snap = await deps.db.collection("system_config").doc("client_keys").get();
    const raw = snap.exists ? snap.data()?.googleMapsApiKey : undefined;
    const key = typeof raw === "string" ? raw.trim() : "";
    if (!key) {
      cachedMapsKey = "";
      cachedMapsKeyExpiresAt = 0;
      throw new GatewayError("disabled", "Google Maps API key is not configured.", false);
    }
    cachedMapsKey = key;
    cachedMapsKeyExpiresAt = now + MAPS_KEY_CACHE_TTL_MS;
    return key;
  }

  // POST /v1/places/autocomplete (user)
  app.post("/v1/places/autocomplete", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "places", op: "autocomplete", allow: ["user"] },
      async ({ cfg }) => {
        const apiKey = await requireGoogleMapsApiKey();
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body, new Set(["origin"]));

        const input = typeof body.input === "string" ? body.input.trim() : "";
        if (!input) {
          throw new GatewayError("bad_request", "input is required.", false);
        }

        const payload: Record<string, unknown> = { input };
        for (const key of ["includedRegionCodes", "locationBias", "locationRestriction", "origin", "sessionToken"]) {
          if (body[key] !== undefined) payload[key] = body[key];
        }

        const res = await deps.http.request({
          origin: PLACES_ORIGIN,
          path: "/v1/places:autocomplete",
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "X-Goog-Api-Key": apiKey,
          },
          body: JSON.stringify(payload),
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        return { body: vendorResponseOrThrow("places", res) };
      },
    );
  });

  // POST /v1/places/details (user)
  app.post("/v1/places/details", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "places", op: "details", allow: ["user"] },
      async ({ cfg }) => {
        const apiKey = await requireGoogleMapsApiKey();
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const placeId = typeof body.placeId === "string" ? body.placeId.trim() : "";
        if (!PLACE_ID_RE.test(placeId)) {
          throw new GatewayError("bad_request", "Invalid placeId.", false);
        }

        const fieldMask =
          typeof body.fieldMask === "string" && body.fieldMask.trim()
            ? body.fieldMask.trim()
            : "id,formattedAddress,location";
        if (!FIELD_MASK_RE.test(fieldMask)) {
          throw new GatewayError("bad_request", "Invalid fieldMask.", false);
        }

        const res = await deps.http.request({
          origin: PLACES_ORIGIN,
          path: `/v1/places/${encodeURIComponent(placeId)}`,
          method: "GET",
          headers: {
            "X-Goog-Api-Key": apiKey,
            "X-Goog-FieldMask": fieldMask,
          },
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        return { body: vendorResponseOrThrow("places", res) };
      },
    );
  });

  // POST /v1/maps/geocode (user)
  app.post("/v1/maps/geocode", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "places", op: "geocode", allow: ["user"] },
      async ({ cfg }) => {
        const apiKey = await requireGoogleMapsApiKey();
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        const params = new URLSearchParams();
        if (typeof body.address === "string" && body.address.trim()) {
          params.set("address", body.address.trim());
          params.set("region", typeof body.region === "string" && body.region.trim() ? body.region.trim() : "in");
        } else if (typeof body.latlng === "string" && body.latlng.trim()) {
          params.set("latlng", body.latlng.trim());
        } else if (typeof body.latitude === "number" && typeof body.longitude === "number") {
          params.set("latlng", `${body.latitude},${body.longitude}`);
        } else {
          throw new GatewayError("bad_request", "address or latlng is required.", false);
        }
        params.set("key", apiKey);

        const res = await deps.http.request({
          origin: MAPS_ORIGIN,
          path: `/maps/api/geocode/json?${params.toString()}`,
          method: "GET",
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        return { body: vendorResponseOrThrow("places", res) };
      },
    );
  });

  // POST /v1/maps/static (user -> image bytes)
  app.post("/v1/maps/static", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "places", op: "static", allow: ["user"] },
      async ({ cfg }) => {
        const apiKey = await requireGoogleMapsApiKey();
        const body = asPlainObject(req.body);
        assertNoCallerUrlFields(body);

        let center = typeof body.center === "string" ? body.center.trim() : "";
        if (!center && typeof body.latitude === "number" && typeof body.longitude === "number") {
          center = `${body.latitude},${body.longitude}`;
        }
        if (!center) {
          throw new GatewayError("bad_request", "center or latitude/longitude is required.", false);
        }

        const params = new URLSearchParams({
          center,
          zoom: String(typeof body.zoom === "number" || typeof body.zoom === "string" ? body.zoom : 15),
          size: typeof body.size === "string" && /^\d+x\d+$/.test(body.size) ? body.size : "600x300",
          scale: String(typeof body.scale === "number" || typeof body.scale === "string" ? body.scale : 2),
          markers: typeof body.markers === "string" && body.markers.trim() ? body.markers.trim() : `color:red|${center}`,
          key: apiKey,
        });

        const res = await deps.http.request({
          origin: MAPS_ORIGIN,
          path: `/maps/api/staticmap?${params.toString()}`,
          method: "GET",
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        if (res.status >= 400) {
          throw new GatewayError(
            "vendor_error",
            `Vendor maps static returned HTTP ${res.status}.`,
            res.status === 429 || res.status >= 500,
          );
        }

        return {
          raw: true,
          body: res.body,
          contentType: res.headers["content-type"] || "image/png",
        };
      },
    );
  });
}

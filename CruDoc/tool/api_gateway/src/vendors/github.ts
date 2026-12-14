import type { FastifyInstance } from "fastify";
import { runRoute, vendorResponseOrThrow, type GatewayDeps } from "../context";

const GITHUB_ORIGIN = "https://api.github.com";
const CACHE_TTL_MS = 10 * 60 * 1000;

interface CachedRelease {
  expiresAtMs: number;
  data: {
    tag: string;
    url: string;
    assets: Array<{
      name: string;
      url: string;
      size: number;
      contentType: string;
    }>;
  };
}

export function registerGithubRoutes(app: FastifyInstance, deps: GatewayDeps): void {
  let cache: CachedRelease | null = null;

  // GET /v1/github/latest-release (user, cached 10 min)
  app.get("/v1/github/latest-release", async (req, reply) => {
    await runRoute(
      deps,
      req,
      reply,
      { vendor: "github", op: "latestRelease", allow: ["user"] },
      async ({ cfg }) => {
        const now = Date.now();
        if (cache && cache.expiresAtMs > now) {
          return { body: cache.data };
        }

        const repoSlug = (process.env.GITHUB_RELEASE_REPO || "CruciaTos/crudoc-releases").trim();
        if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(repoSlug)) {
          throw new Error("Invalid GITHUB_RELEASE_REPO");
        }

        const res = await deps.http.request({
          origin: GITHUB_ORIGIN,
          path: `/repos/${repoSlug}/releases/latest`,
          method: "GET",
          headers: {
            Accept: "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "CruDoc-ApiGateway",
          },
          timeoutMs: cfg.timeoutMs,
          idempotent: true,
        });

        const raw = vendorResponseOrThrow("github", res) as Record<string, unknown>;
        const rawAssets = Array.isArray(raw.assets) ? raw.assets : [];
        const assets = rawAssets
          .filter((a): a is Record<string, unknown> => Boolean(a && typeof a === "object"))
          .map((a) => ({
            name: String(a.name ?? ""),
            url: String(a.browser_download_url ?? ""),
            size: typeof a.size === "number" ? a.size : 0,
            contentType: String(a.content_type ?? "application/octet-stream"),
          }));

        const data = {
          tag: String(raw.tag_name ?? ""),
          url: String(raw.html_url ?? ""),
          assets,
        };
        cache = { expiresAtMs: now + CACHE_TTL_MS, data };
        return { body: data };
      },
    );
  });
}

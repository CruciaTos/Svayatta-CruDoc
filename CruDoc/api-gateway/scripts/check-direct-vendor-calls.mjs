#!/usr/bin/env node
/**
 * Phase 4 check: lists every place in the CruDoc repo that still talks to a
 * vendor directly, or still reads a vendor secret, outside the gateway.
 *
 *   node api-gateway/scripts/check-direct-vendor-calls.mjs [repoDir]
 *
 * Vendor secrets are listed wherever they are read; vendor addresses only in
 * files that don't send through a gateway client (vendorFetch, ApiGateway,
 * Curo's api_gateway_url). Run it from the CruDoc folder (or pass its path).
 * It exits 1 while anything
 * is listed, so it can also run in CI once phase 4 is done. Lines that go
 * through the gateway clients on purpose carry "gateway-ok" and are skipped.
 */
import {readdirSync, readFileSync, statSync} from "node:fs";
import {join, relative} from "node:path";

const root = process.argv[2] ?? process.cwd();

const HOSTS = [
  "generativelanguage.googleapis.com", "api.sarvam.ai", "apps.sarvam.ai",
  "graph.facebook.com", "oauth2.googleapis.com", "gmail.googleapis.com",
  "places.googleapis.com", "maps.googleapis.com", "abdm.gov.in",
  "api.github.com",
];
const SECRETS = [
  "SARVAM_API_KEY", "SARVAM_AGENTS_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
  "WHATSAPP_ACCESS_TOKEN", "GMAIL_OAUTH_CLIENT_SECRET", "GOOGLE_DESKTOP_OAUTH_CLIENT_SECRET",
  "GOOGLE_MAPS_API_KEY", "ABDM_CLIENT_SECRET", "GITHUB_TOKEN",
];
// The gateway itself, and each caller's gateway client, are where vendor
// addresses are supposed to live.
const ALLOWED = [
  /^api-gateway\//,
  /functions\/src\/gateway\.ts$/,
  /functions-admin\/src\/gateway\.ts$/,
  /lib\/core\/services\/api_gateway\.dart$/,
  // Only base addresses; abdm/client.ts sends to them through vendorFetch.
  /functions\/src\/abdm\/config\.ts$/,
];
const SKIP_DIRS = new Set(["node_modules", "lib", "build", ".dart_tool", ".git", "test", "coverage", ".venv", "__pycache__"]);
const EXT = /\.(ts|js|mjs|dart|py)$/;

const hits = [];
function walk(dir, top) {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    const rel = relative(root, full).replaceAll("\\\\", "/").replaceAll("\\", "/");
    const st = statSync(full);
    if (st.isDirectory()) {
      // Flutter's lib/ is source, the functions' lib/ is compiled output.
      if (SKIP_DIRS.has(name) && !(name === "lib" && top)) continue;
      walk(full, false);
    } else if (EXT.test(name) && !ALLOWED.some((r) => r.test(rel))) {
      const text = readFileSync(full, "utf8");
      // A vendor address is fine in a file that sends through a gateway
      // client: the client rewrites it to the gateway at run time.
      const viaGateway = /vendorFetch|ApiGateway|api_gateway_url|GATEWAY_URL/.test(text);
      text.split(/\r?\n/).forEach((line, i) => {
        if (line.includes("gateway-ok")) return;
        const host = viaGateway ? undefined : HOSTS.find((h) => line.includes(h));
        const secret = SECRETS.find((s) => new RegExp(`\\b${s}\\b`).test(line));
        if (host || secret) hits.push(`${rel}:${i + 1}  ${host ?? secret}  ${line.trim().slice(0, 100)}`);
      });
    }
  }
}
walk(root, true);

if (hits.length) {
  console.log(`${hits.length} direct vendor use(s) outside the gateway:\n`);
  for (const h of hits) console.log("  " + h);
  console.log("\nEach should go through the gateway client (vendorFetch, ApiGateway, Curo's GeminiModel) " +
    "before its secret is removed. See api-gateway/docs/phase4-runbook.md.");
  process.exit(1);
}
console.log("No direct vendor calls or vendor secrets outside the gateway.");

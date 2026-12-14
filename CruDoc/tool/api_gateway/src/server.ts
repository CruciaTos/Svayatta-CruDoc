import admin from "firebase-admin";
import { GoogleAuth, type IdTokenClient } from "google-auth-library";
import { buildApp } from "./app";
import { Authenticator, createFirebaseAuthDeps } from "./auth";
import { ConfigStore } from "./config";
import type { GatewayDeps } from "./context";
import { PooledHttpClient } from "./http";
import { IdempotencyStore } from "./idempotency";
import { RateLimiter } from "./limits";
import { syncSecretVersions } from "./secrets";
import { UsageRecorder } from "./usage";

const PORT = Number(process.env.PORT || 8080);

async function main(): Promise<void> {
  if (admin.apps.length === 0) {
    admin.initializeApp();
  }

  const db = admin.firestore();
  const firebaseAuth = admin.auth();
  const appCheck = admin.appCheck();

  const config = new ConfigStore(db);
  config.start();
  await syncSecretVersions(db).catch((err) => {
    console.warn("[server] syncSecretVersions failed:", (err as Error).message);
  });

  const limits = new RateLimiter();
  const usage = new UsageRecorder(db);
  usage.start();

  const idem = new IdempotencyStore(db);
  const http = new PooledHttpClient();
  const googleAuth = new GoogleAuth();
  const idTokenClients = new Map<string, Promise<IdTokenClient>>();

  const auth = new Authenticator(
    createFirebaseAuthDeps({ auth: firebaseAuth, appCheck, db }),
    config,
  );

  const deps: GatewayDeps = {
    auth,
    config,
    limits,
    usage,
    idem,
    http,
    db,
    verifyFirebaseToken: async (token: string) => {
      const decoded = await firebaseAuth.verifyIdToken(token);
      return { uid: decoded.uid };
    },
    mintIdToken: async (targetUrl: string) => {
      let pending = idTokenClients.get(targetUrl);
      if (!pending) {
        pending = googleAuth.getIdTokenClient(targetUrl).catch((err) => {
          idTokenClients.delete(targetUrl);
          throw err;
        });
        idTokenClients.set(targetUrl, pending);
      }
      const client = await pending;
      const authHeaders = new Headers(await client.getRequestHeaders(targetUrl));
      const authHeader = authHeaders.get("authorization") || "";
      return authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : authHeader.trim();
    },
  };

  const app = buildApp({ deps });

  const shutdown = async (): Promise<void> => {
    config.stop();
    await usage.stop();
    await app.close();
    await http.close();
    process.exit(0);
  };

  process.on("SIGTERM", () => void shutdown());
  process.on("SIGINT", () => void shutdown());

  await app.listen({ port: PORT, host: "0.0.0.0" });
  console.log(`[api-gateway] listening on :${PORT}`);
}

void main().catch((err) => {
  console.error("[api-gateway] fatal startup error:", err);
  process.exit(1);
});

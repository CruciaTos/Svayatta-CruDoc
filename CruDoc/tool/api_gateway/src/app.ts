import fastify, { type FastifyInstance } from "fastify";
import multipart from "@fastify/multipart";
import type { GatewayDeps } from "./context";
import { errorBody, isGatewayError } from "./errors";
import { registerWebhookRoutes, type ReplayCache } from "./hooks";
import { attachSarvamStreamServer } from "./routes/sarvamStream";
import { registerAbdmRoutes } from "./vendors/abdm";
import { registerDigilockerRoutes } from "./vendors/digilocker";
import { registerGeminiRoutes } from "./vendors/gemini";
import { registerGithubRoutes } from "./vendors/github";
import { registerGmailRoutes } from "./vendors/gmail";
import { registerGoogleRoutes } from "./vendors/google";
import { registerPlacesRoutes } from "./vendors/places";
import { registerRazorpayRoutes } from "./vendors/razorpay";
import { registerSarvamRoutes } from "./vendors/sarvam";
import { registerVoicebotRoutes } from "./vendors/voicebot";
import { registerWhatsAppRoutes } from "./vendors/whatsapp";
import { registerYoupiRoutes } from "./vendors/youpi";

export interface BuildAppOptions {
  deps: GatewayDeps;
  replayCache?: ReplayCache;
  nowFn?: () => number;
  attachWs?: boolean;
}

export function buildApp(options: BuildAppOptions): FastifyInstance {
  const { deps } = options;
  const app = fastify({
    logger: false,
    // Highest route cap is 20 MB (Gemini inline media); per-vendor limits enforced inside runRoute.
    bodyLimit: 25 * 1024 * 1024,
  });

  void app.register(multipart, {
    limits: {
      fileSize: 12 * 1024 * 1024,
      files: 1,
      fields: 20,
    },
  });

  app.setErrorHandler((err, _req, reply) => {
    if (isGatewayError(err)) {
      return reply.code(err.statusCode).send(err.toJSON());
    }
    const status = (err as { statusCode?: number })?.statusCode ?? 400;
    const code = (err as { code?: string })?.code ?? "";
    if (status === 413 || code === "FST_ERR_CTP_BODY_TOO_LARGE") {
      return reply.code(413).send(errorBody("too_large", "Request payload too large.", false));
    }
    if (status >= 400 && status < 500) {
      const msg = err instanceof Error && err.message ? err.message : "Bad request.";
      return reply.code(400).send(errorBody("bad_request", msg, false));
    }
    return reply.code(502).send(errorBody("vendor_error", "Internal gateway error.", true));
  });

  app.setNotFoundHandler((_req, reply) => {
    return reply.code(400).send(errorBody("bad_request", "Route not found.", false));
  });

  app.get("/healthz", async () => ({ ok: true }));

  registerGeminiRoutes(app, deps);
  registerSarvamRoutes(app, deps);
  registerWhatsAppRoutes(app, deps);
  registerGmailRoutes(app, deps);
  registerGoogleRoutes(app, deps);
  registerPlacesRoutes(app, deps, options.nowFn);
  registerAbdmRoutes(app, deps);
  registerVoicebotRoutes(app, deps);
  registerYoupiRoutes(app, deps);
  registerRazorpayRoutes(app, deps);
  registerDigilockerRoutes(app, deps);
  registerGithubRoutes(app, deps);

  registerWebhookRoutes(app, deps, {
    replayCache: options.replayCache,
    nowFn: options.nowFn,
  });

  if (options.attachWs !== false) {
    attachSarvamStreamServer(app.server, deps);
  }

  return app;
}

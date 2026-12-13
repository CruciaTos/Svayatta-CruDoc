# Brief for Smit: Super Admin API gateway (security middle layer)

**Goal.** No app, function or server ever calls an outside API directly. Every
request to a third-party service goes **app/backend → Svayatta gateway →
vendor**, and every reply and webhook comes back the same way. The gateway
holds all vendor keys, checks who is calling, applies limits, and logs every
call. The Super Admin console (superadmin.svayatta.in) is where we control
it.

Out of scope: Firebase itself (Auth, Firestore, Storage, Functions, FCM).
That's our own backend, not an outside API.

---

## 1. What calls outside services today (all must move behind the gateway)

| Vendor | Used for | Called from today | Secret now in |
|---|---|---|---|
| Sarvam | speech-to-text REST + **realtime WebSocket**, doc-AI OCR, translate, conversations webhook | `functions/src/scan-extract.ts`, `functions/src/voice/*`, `tool/voice_server/server.py`, new `functions/src/voice-transcribe.ts`, new voice relay (`tool/voice_relay/`, in progress) | `SARVAM_API_KEY`, `SARVAM_WEBHOOK_SECRET` |
| Google Gemini | AI everywhere (forms, scan, Curo, voice agent) | **directly from the app**: `firebase_ai` in ~13 Dart files + `generativelanguage.googleapis.com`; functions; Curo server (`voice-receptionist/app/curo/llm.py`) | `GEMINI_API_KEY` |
| Meta WhatsApp Cloud API | reminders, campaigns, coexistence | functions (`graph.facebook.com`) + inbound webhooks | `WHATSAPP_ACCESS_TOKEN`, `WHATSAPP_WEBHOOK_*` |
| Google OAuth + Gmail API | email reminders, Google sign-in on Windows | app (`oauth2.googleapis.com`, `gmail.googleapis.com`) + functions | `GMAIL_OAUTH_CLIENT_*` |
| Google Places / Maps | clinic address lookup | app (`places.googleapis.com`, `maps.googleapis.com`) | key in app |
| ABDM (ABHA, PHR) | health ID, M1 | functions (`*.abdm.gov.in`) + inbound callbacks | `ABDM_CLIENT_ID`, `ABDM_CLIENT_SECRET`, `ABDM_CALLBACK_KEY` |
| Voice bot / Pipecat / Vobiz, Youpi | AI receptionist, calls | functions + webhooks | `VOICE_BOT_API_KEY`, `VOICE_SERVICE_ADMIN_KEY`, `YOUPI_WEBHOOK_SECRET` |
| GitHub API | update check | app (`api.github.com`) | none |

Please re-check this list with a full grep of `lib/`, `functions/src`,
`functions-admin/src`, `voice-receptionist/app` and `CrudocSuper-admin`
before you start. It was made from a quick scan.

## 2. Architecture (recommended)

- **Hosting:** one **Cloud Run** service, `api-gateway`, in **asia-south1**
  (patient data stays in India, per DPDP; same region as our functions, so
  it adds about 10–30 ms). Domain: `api.svayatta.in`. Don't put it on Vercel:
  the Super Admin site there is static, and health data shouldn't pass through
  US edge functions. The **Super Admin console is the control panel**, not
  the proxy itself.
- **Language:** Node + TypeScript (matches our functions), Fastify or
  Express, plus `ws` for WebSockets.
- **Not an open proxy.** Routes are an allowlist:
  `POST /v1/{vendor}/{operation}` (for example `/v1/sarvam/stt`,
  `/v1/gemini/generate`, `/v1/whatsapp/send-template`). The gateway builds the
  vendor URL itself; the caller can never pass a URL or host (prevents SSRF).
- **Streaming:** `wss://api.svayatta.in/v1/sarvam/stt-stream` for live
  speech. Copy the protocol of the PC relay in `tool/voice_server/server.py`
  (port 8766), so the app's existing client code works. This **replaces**
  the separate `tool/voice_relay` Cloud Run service now being built.
  Coordinate with Soham so it isn't built twice. The app already reads the
  relay address from `--dart-define=VOICE_RELAY_URL`.
- **Gemini streaming** (server-sent events) must pass through without
  buffering.

## 3. Who may call (auth layer)

Every request carries:
1. **The caller's identity.**
   - App users: Firebase ID token, checked with `verifyIdToken`, plus a
     custom-claims or clinic-membership check (reuse the clinic role and
     permission model from `lib/core/clinic/`).
   - Our backends (functions, Curo server): a **Google service-account ID
     token** (Cloud Run IAM), not a shared key.
2. **App Check token** for app traffic. This is SEC task "App Check" in
   `docs/security_plan.md`. Windows needs the custom provider noted there.
3. Per-route policy: which roles and which callers may use which operation
   (for example, only backends may send WhatsApp; any clinic member may call
   speech-to-text).

Vendor keys live **only** in the gateway's Secret Manager entries. After
migration, delete them from functions, the app and `.env` files, and rotate
them. Old keys are in public git history (see repo-history-secrets).

## 4. Inbound (webhooks and callbacks)

Meta WhatsApp, Sarvam conversations, Youpi, ABDM and the voice bot all post to
`https://api.svayatta.in/hooks/{vendor}`. The gateway:
- verifies the vendor signature
- rejects replays (timestamp + nonce)
- forwards to the internal handler (the existing functions), authenticated
  with a service-account token

Then change the webhook URLs in each vendor's dashboard.

## 5. Controls in the Super Admin console

- **Kill switch** per vendor and per operation (turn off Sarvam or Gemini
  instantly).
- **Limits:** rate limits per user, per clinic and globally. Request size
  caps (audio clips at most 30 s / 1 MB; uploads as each vendor allows).
  Timeouts per route.
- **Usage and cost** per clinic per vendor. Fold in the existing
  `ApiUsage.record` / `functions/src/api-usage.ts` counters, so there's one
  place to see spend.
- **Audit log** for every call: time, caller uid and clinic, vendor,
  operation, status, latency, bytes. **Never** log request or response
  bodies; they contain patient data. Keep logs 180 days (CERT-In, in the
  security plan).
- **Alerts:** error-rate spikes, quota near the limit, a vendor down.
- **Key rotation** screen: shows which secret version is live. Rotating
  happens in Secret Manager.

## 6. Reliability

- Keep connection pools to vendors warm. Use `min-instances=1` so the first
  voice request isn't slow (voice navigation needs to feel instant).
- Retries only for idempotent calls, with an idempotency key for sends
  (WhatsApp, email), so a retry never double-sends.
- Clear error shape back to callers: `{error: code, message, retryable}`.
- Health check `/healthz`. Uptime check in Cloud Monitoring.

## 7. Client changes (after the gateway is live)

- **App:** one `GatewayClient` (Firebase ID token + App Check headers, base
  URL from `--dart-define=API_GATEWAY_URL`), in `crudoc_shared` so the Super
  Admin app can use it too. Move every direct vendor call in §1 onto it.
  Biggest job: the `firebase_ai` calls in the app. Gemini must go through
  `/v1/gemini/*` instead of Firebase AI Logic.
- **Functions and the Curo server:** replace vendor SDK and HTTP calls with
  gateway calls (service-account auth).
- After everything has moved: remove the vendor secrets from functions, then
  confirm with a grep that no vendor host is left in the app or backends.

## 8. Suggested phases

1. Gateway skeleton, auth (ID token + service account + App Check), audit
   log, kill switch. Sarvam STT (REST + stream) and Gemini first, because the
   voice and Curo work in progress needs them.
2. WhatsApp, Gmail/OAuth, Places, plus all inbound webhooks.
3. ABDM, voice bot, Youpi, GitHub.
4. Remove the old secrets and direct calls, rotate the keys, and add a
   load/latency test (target: under 50 ms added at p95 for REST).

## 9. Decisions to confirm with Soham before starting

- Cloud Run `api-gateway` in asia-south1 at `api.svayatta.in` (recommended),
  or inside the `functions-admin` codebase.
- Whether the gateway also **masks patient data** before it reaches AI
  vendors (like Curo's `Redactor` in `voice-receptionist/app/curo/privacy.py`),
  or leaves that to each caller.
- Owner of the GCP IAM changes (the Firebase CLI account can't set IAM; the
  project owner has to).

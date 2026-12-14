# API gateway contract (source of truth for all workers)

Built from `handoff/smit_api_gateway.md`. Decisions made 2026-12-14:
- Cloud Run service `api-gateway`, asia-south1, `https://api.svayatta.in`. Code in `tool/api_gateway/` (Node 20 + TypeScript, Fastify 5, `ws`, `firebase-admin`). Grows out of `tool/voice_relay/` (its protocol is kept as `/v1/sarvam/stt-stream`).
- **The gateway masks patient data** before text reaches AI vendors (Gemini, Sarvam text APIs), and restores it in the reply.
- Every client keeps its old direct path **until its gateway URL is set** (`API_GATEWAY_URL` dart-define in the app, `API_GATEWAY_URL` env in functions/Curo). Every push to main ships to users, so nothing may break while the gateway is not deployed.

## 1. Auth (every request)

| Caller | Header |
|---|---|
| App user | `Authorization: Bearer <Firebase ID token>` + `X-Firebase-AppCheck: <token>` (App Check is enforced only when config `enforceAppCheck` is true; Windows sends none) |
| Our backend (functions, Curo server) | `Authorization: Bearer <Google service-account ID token>`, audience `https://api.svayatta.in`. Allowed SA emails come from env `BACKEND_SERVICE_ACCOUNTS` (comma list). |
| Clinic context (optional) | `X-Clinic-Id: <clinicId>`; for app users the gateway checks membership in Firestore `clinics/{clinicId}/members/{uid}` (status active). Backends may pass any clinic. |

Caller kinds: `user` or `backend`. Each route declares `allow: ["user"]`, `["backend"]` or both.

## 2. Routes (allowlist only; the caller never passes a URL or host)

All JSON. Errors are always `{ "error": "<code>", "message": "...", "retryable": bool }` with codes: `unauthenticated` 401, `forbidden` 403, `disabled` 503 (kill switch), `rate_limited` 429, `too_large` 413, `bad_request` 400, `vendor_error` 502, `timeout` 504.

| Route | Allow | Body → reply |
|---|---|---|
| `POST /v1/gemini/generate` | user, backend | `{ model, contents, systemInstruction?, generationConfig?, tools?, toolConfig?, safetySettings?, mask? }` (Gemini REST `generateContent` shape) → Gemini's response JSON unchanged (after unmasking) |
| `POST /v1/gemini/stream` | user, backend | same body → `text/event-stream`, each `data:` line is one Gemini `streamGenerateContent?alt=sse` chunk, passed through unbuffered (after unmasking) |
| `POST /v1/gemini/count-tokens` | user, backend | `{ model, contents }` → vendor reply |
| `POST /v1/sarvam/stt` | user, backend | multipart: `file` (wav/mp3/ogg, ≤1 MB / 30 s), `model?`, `language_code?`, `mode?` → Sarvam reply |
| `WS /v1/sarvam/stt-stream` | user | exact protocol of `tool/voice_relay` README (auth message first, then config, PCM16 frames, `{"event":"end"}`) |
| `POST /v1/sarvam/translate` | user, backend | Sarvam translate body → reply (masked) |
| `POST /v1/sarvam/doc-ocr` | user, backend | multipart `file` (≤ 10 MB) + options → reply |
| `POST /v1/whatsapp/send` | backend | `{ phoneNumberId, payload, idempotencyKey }` → Graph reply. `payload` is the Graph `/messages` body |
| `POST /v1/whatsapp/media` | backend | `{ mediaId }` → media bytes |
| `POST /v1/whatsapp/graph` | backend | `{ method: "GET"|"POST", path, body? }` — `path` must match the allowlist regex in code (`^/v2[0-9.]+/[0-9]+/(message_templates|phone_numbers|subscribed_apps)$` etc.); never a host |
| `POST /v1/gmail/send` | backend | `{ refreshTokenRef, raw, idempotencyKey }` (raw = base64url RFC822) → Gmail reply |
| `POST /v1/google/oauth-token` | user, backend | `{ grant_type, code?, refresh_token?, redirect_uri?, code_verifier?, client: "desktop"|"gmail" }` → token reply (client secret added by gateway) |
| `POST /v1/places/autocomplete`, `/v1/places/details`, `/v1/maps/geocode`, `/v1/maps/static` | user | Places API (New) / Geocoding bodies → reply (static map returns image bytes) |
| `POST /v1/abdm/call` | backend | `{ operation, body }` — `operation` from a fixed map in code to ABDM paths → reply |
| `POST /v1/voicebot/call` | backend | `{ operation, body }` fixed map → reply |
| `POST /v1/youpi/call` | backend | `{ operation, body }` fixed map → reply |
| `POST /v1/razorpay/call` | backend | `{ operation, body, idempotencyKey? }` fixed map (orders, payment links, payments fetch, refunds) → reply |
| `POST /v1/digilocker/call` | backend | `{ operation, body }` fixed map (token, issued docs, file, eaadhaar) → reply |
| `GET /v1/github/latest-release` | user | → `{ tag, url, assets }` (cached 10 min) |
| `GET /healthz` | none | `{ ok: true }` |

Inbound webhooks: `POST|GET /hooks/{whatsapp|sarvam|youpi|abdm|voicebot|razorpay}`. The gateway verifies the vendor signature (Meta `X-Hub-Signature-256` HMAC with app secret, GET verify-token handshake; Sarvam/Youpi/voicebot HMAC header with their secret; ABDM `ABDM_CALLBACK_KEY`; Razorpay `X-Razorpay-Signature` HMAC with `RAZORPAY_WEBHOOK_SECRET`), rejects replays (timestamp older than 5 min or nonce/body-hash seen in the last 10 min), then forwards the raw body and the vendor's headers to the internal function URL from env `HOOK_TARGET_<VENDOR>` with a service-account ID token, and returns the function's status and body.

## 3. Masking (AI text routes: gemini/*, sarvam/translate)

- Always masked: phone numbers (Indian 10-digit, +91 forms), emails, Aadhaar (12 digits), ABHA numbers (14 digits / xx-xxxx-xxxx-xxxx), PAN, ABHA addresses (`name@abdm`/`@sbx`).
- Names: the caller sends `mask: { names: ["Ravi Kumar", ...], off?: false }`. The gateway also masks each name's first token and full form, longest first, case-insensitive, whole words.
- Each value becomes a marker `⟦P1⟧`, `⟦PHONE1⟧`, `⟦EMAIL1⟧`, ... held in a per-request vault (memory only, never logged). The reply text is unmasked before it is returned. In streams, a trailing partial marker (`⟦` without `⟧`) is held back and joined to the next chunk.
- `mask.off: true` is honoured only for `backend` callers (Curo already redacts with its own Redactor).
- Port of the idea in `voice-receptionist/app/curo/privacy.py`, simplified.

## 4. Control data (Super Admin console writes, gateway reads)

Firestore (default database of the project the gateway runs in), collection `gatewayConfig`:
- `gatewayConfig/global`: `{ enforceAppCheck: bool, maskingEnabled: bool, updatedAt, updatedBy }`
- `gatewayConfig/{vendor}` (vendor ∈ gemini, sarvam, whatsapp, gmail, google, places, abdm, voicebot, youpi, razorpay, digilocker, github): `{ enabled: bool, disabledOps: string[], rateLimits: { perUserPerMin, perClinicPerMin, globalPerMin }, timeoutMs, maxBodyBytes, updatedAt, updatedBy }`
- The gateway caches these 15 s (listener). Missing doc = enabled with code defaults.

Usage, collection `gatewayUsage`, doc id `{yyyymm}_{clinicId|none}_{vendor}`: `{ month, clinicId, vendor, calls, errors, bytesIn, bytesOut, latencyMsSum, byOp: { op: calls } }` updated with `FieldValue.increment` (batched every 10 s in memory).

Daily rollup for alerts, `gatewayHealth/{yyyymmdd}_{vendor}`: `{ calls, errors, p95Ms }` (approximate p95 from an in-memory histogram flushed with usage).

Audit log: one structured Cloud Logging line per call (`jsonPayload.kind = "gateway_call"`): time, callerKind, uid hash (sha256 first 16 hex), clinicId, vendor, op, status, latencyMs, bytesIn, bytesOut. **Never bodies, never names, never transcripts.** Retention 180 days via a log bucket (setup command in the README).

Rules: `gatewayConfig`, `gatewayUsage`, `gatewayHealth` readable and `gatewayConfig` writable only by super admins (same check as the existing super admin rules); no client writes to usage/health.

Key rotation screen reads `gatewayConfig/global.secretVersions` (`{ SECRET_NAME: "versionNumber" }`) which the gateway writes on start from Secret Manager metadata.

## 5. Secrets (Secret Manager, gateway only)

`GEMINI_API_KEY, SARVAM_API_KEY, SARVAM_WEBHOOK_SECRET, WHATSAPP_ACCESS_TOKEN, WHATSAPP_APP_SECRET, WHATSAPP_WEBHOOK_VERIFY_TOKEN, GMAIL_OAUTH_CLIENT_ID, GMAIL_OAUTH_CLIENT_SECRET, GOOGLE_DESKTOP_CLIENT_ID, GOOGLE_DESKTOP_CLIENT_SECRET, PLACES_API_KEY, ABDM_CLIENT_ID, ABDM_CLIENT_SECRET, ABDM_CALLBACK_KEY, VOICE_BOT_API_KEY, VOICE_SERVICE_ADMIN_KEY, YOUPI_API_KEY, YOUPI_WEBHOOK_SECRET, RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET, RAZORPAY_WEBHOOK_SECRET, DIGILOCKER_CLIENT_ID, DIGILOCKER_CLIENT_SECRET`. A route whose secret is missing returns `disabled`.

## 6. Reliability

- Keep-alive agents (undici Pool) per vendor host; `min-instances=1`.
- Retries (2, jittered) only for idempotent ops (GET, gemini generate/count, stt, translate, ocr). Sends use `idempotencyKey`: the gateway stores `gatewayIdem/{sha256(key)}` with the reply for 24 h and returns the stored reply on a repeat.
- Timeouts per vendor config; defaults: gemini 60 s (stream 120 s), sarvam 30 s, others 15 s.

## 7. Clients

- **App** (`lib/core/services/gateway_client.dart`, next to `callable_client.dart`): `GatewayClient` with `baseUrl` from `String.fromEnvironment('API_GATEWAY_URL')`; `bool get enabled => baseUrl.isNotEmpty`. Adds ID token, App Check token, `X-Clinic-Id`. Every vendor call site: `if (GatewayClient.instance.enabled) gateway path else old path`.
- **Functions / Curo**: helper `callGateway(route, body)` using a Google ID token for audience `https://api.svayatta.in`, used when `process.env.API_GATEWAY_URL` is set; old path otherwise. Webhook functions keep working when called directly, and also accept the gateway's forward.
- Phase 4 (after deploy, done by Soham): set the URLs, move webhooks in vendor dashboards, then delete the old paths and secrets and rotate keys.

## 8. Keys are entered only in Super Admin (added 2026-12-14)

- **The only place a vendor key is typed in is the Super Admin console.** The one exception is the Google Maps key, which the app needs on the device: it stays in `system_config/client_keys.googleMapsApiKey`, the app reads it as today, and static map images keep calling Google directly.
- Super Admin → callable `setGatewaySecret({name, value})` in **functions-admin** (super admin + `isTwoFAVerified` claim only) → adds a new version of that secret in **Google Secret Manager** (same project; secret ids are the names in §5) and disables older versions. Then it sets `gatewayConfig/global.secretsUpdatedAt = serverTimestamp()` and `gatewayConfig/global.secretVersions.{name} = <version>`. It writes an audit log entry with the secret name only, never the value. The value is never written to Firestore and never sent back.
- `listGatewaySecrets()` (same auth) → `[{name, set: bool, version, updatedAt}]` from Secret Manager metadata only.
- `migrateLegacyKeys()` (same auth): moves each non-empty field of `system_config/api_keys_config` into Secret Manager (chatbotGeminiApiKey→GEMINI_API_KEY, sarvamApiKey→SARVAM_API_KEY, whatsappAccessToken→WHATSAPP_ACCESS_TOKEN, whatsappVerifyToken→WHATSAPP_WEBHOOK_VERIFY_TOKEN, voiceBotApiKey→VOICE_BOT_API_KEY), then deletes those fields from the doc. googleMapsApiKey stays. Returns the names moved.
- **Gateway** reads every §5 secret from Secret Manager (`accessSecretVersion latest`) on start, and again whenever `gatewayConfig/global.secretsUpdatedAt` changes. No redeploy is needed after a key change. Env values are only a fallback for local runs. Places/Maps routes use `system_config/client_keys.googleMapsApiKey`, so `PLACES_API_KEY` is dropped.
- Functions (`defineSecret`) and the voice server (Cloud Run `--set-secrets`) mount the same Secret Manager secrets, so they also get their keys only from what Super Admin entered. They pick up a new key on their next deploy or restart.
- New route `POST /v1/sarvam/tts` (user, backend): Sarvam text-to-speech body → Sarvam reply (base64 audio). Not masked: the audio must say the real words, and nothing comes back as text to unmask.

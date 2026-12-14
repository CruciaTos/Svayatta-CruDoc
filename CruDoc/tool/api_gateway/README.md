# Svayatta API Gateway

Cloud Run middle layer (`api-gateway`, `asia-south1`, `https://api.svayatta.in`) sitting between CruDoc apps/backends and all external third-party vendors. Holds all vendor secrets, verifies caller identity, enforces kill switches and token-bucket rate limits, masks PII for AI text routes, logs structured audit lines (never bodies/names/transcripts), and verifies/relays inbound webhooks.

## Routes

| Route | Allow | Description |
|---|---|---|
| `GET /healthz` | none | Health check → `{ ok: true }` |
| `POST /v1/gemini/generate` | user, backend | Gemini REST `generateContent` (PII masked/unmasked) |
| `POST /v1/gemini/stream` | user, backend | Gemini `streamGenerateContent?alt=sse` unbuffered pass-through (PII masked/unmasked) |
| `POST /v1/gemini/count-tokens` | user, backend | Gemini `countTokens` |
| `POST /v1/sarvam/stt` | user, backend | Multipart audio (`wav/mp3/ogg`, ≤ 1 MB) → Sarvam `/speech-to-text` |
| `WS /v1/sarvam/stt-stream` | user | Exact `tool/voice_relay` protocol → Sarvam realtime STT WS |
| `POST /v1/sarvam/translate` | user, backend | Sarvam `/translate` (PII masked/unmasked) |
| `POST /v1/sarvam/tts` | user, backend | Sarvam `/text-to-speech` (not masked, text ≤ 2500 chars) → Sarvam JSON reply |
| `POST /v1/sarvam/doc-ocr` | user, backend | Multipart file (≤ 10 MB) → Sarvam `/doc-ai/v1/job/extract` (+ polling) |
| `POST /v1/whatsapp/send` | backend | `{ phoneNumberId, payload, idempotencyKey }` → Graph `/messages` (24 h idempotency) |
| `POST /v1/whatsapp/media` | backend | `{ mediaId }` → Graph media bytes |
| `POST /v1/whatsapp/graph` | backend | Allowlisted Graph paths (`oauth/access_token` w/ app secret injection, `message_templates`, `phone_numbers`, `subscribed_apps`, `/{phoneId}?fields=...`) |
| `POST /v1/gmail/send` | backend | `{ refreshTokenRef, raw, idempotencyKey, accessToken? }` → Gmail send (24 h idempotency) |
| `POST /v1/google/oauth-token` | user, backend | OAuth token exchange/refresh (`desktop` or `gmail` client secret injected) |
| `POST /v1/places/autocomplete` | user | Google Places API (New) autocomplete |
| `POST /v1/places/details` | user | Google Places API (New) place details |
| `POST /v1/maps/geocode` | user | Google Maps Geocoding |
| `POST /v1/maps/static` | user | Google Static Maps image bytes |
| `POST /v1/abdm/call` | backend | ABDM operations (`getGatewayToken`, `getPublicKey`, `requestAbha`, `requestAbhaBinary`, `requestGateway` with allowlisted paths & optional `env`) |
| `POST /v1/voicebot/call` | backend | Fixed Voicebot admin operation map (`status`, `config`, `listCalls`, `listAppointments`, `listLines`, `upsertLine`, `deactivateLine`, `setEntitlement`) |
| `POST /v1/youpi/call` | backend | YouPI operations (`createPayment` `{ idempotencyKey, merchantId?, payload }`, `cancelCheckout` `{ paymentId, merchantId? }`, `getPayment` `{ paymentId, merchantId? }`) |
| `POST /v1/razorpay/call` | backend | Per-clinic Razorpay operations (`listPayments`, `createQrCode`, `createPaymentLink`, `fetchQrPayments`, `fetchPaymentLink`, `fetchPayment`, `closeQrCode`, `cancelPaymentLink`, allowlisted `request`) with `{ method, path, payload?, keyId, keySecret }` → `{ ok, status, body }` |
| `POST /v1/digilocker/call` | backend | DigiLocker operations (`exchangeCode`, `readUser` `{ access_token }`, `revokeTokens`) |
| `GET /v1/github/latest-release` | user | Latest release `{ tag, url, assets }` (cached 10 min) |
| `POST\|GET /hooks/{vendor}` | vendor | Inbound webhook signature + replay check → forwarded with SA ID token to `HOOK_TARGET_<VENDOR>` (`whatsapp`, `sarvam`, `youpi`, `abdm`, `voicebot`, `razorpay`) |

## Keys

Vendor keys are entered only in the **Super Admin** console (`functions-admin` writes new versions to Google Secret Manager and updates `gatewayConfig/global.secretsUpdatedAt`). On start, the gateway reads every secret below via Secret Manager (`accessSecretVersion .../versions/latest`) and reloads all secrets automatically whenever `gatewayConfig/global.secretsUpdatedAt` changes — no redeploy or `--set-secrets` mount is needed. Environment variables are used only as a fallback when Secret Manager is unreachable (local runs).

The one exception is the **Google Maps key**, which the app also needs on the device: it stays in Firestore `system_config/client_keys.googleMapsApiKey` (cached 5 minutes by the gateway's Places/Maps routes; `PLACES_API_KEY` is not used).

## Environment Variables

### Runtime Config
- `PORT` — Listening port (default `8080`)
- `GOOGLE_CLOUD_PROJECT` — Optional project ID override for local runs (on Cloud Run, resolved automatically via `google-auth-library` `getProjectId()`)
- `GATEWAY_AUDIENCE` — Expected audience for backend Google SA ID tokens (default `https://api.svayatta.in`)
- `BACKEND_SERVICE_ACCOUNTS` — Comma-separated allowlist of backend service account emails
- `ABDM_ENV` — `sandbox` (default) or `production`
- `WHATSAPP_GRAPH_VERSION` — Graph API version (default `v23.0`)
- `VOICE_SERVICE_URL` — Base HTTPS URL of the AI voice service
- `YOUPI_BASE_URL` — Base HTTPS URL of YouPI PG
- `YOUPI_MERCHANT_ID` — Optional YouPI `X-Merchant-Id` header
- `PATIENT_KEK_PEPPER` — Required only if `gmail/send` unseals `clinics/{id}/private/gmail` directly
- `GITHUB_RELEASE_REPO` — GitHub `owner/repo` slug (default `CruciaTos/crudoc-releases`)
- `SARVAM_STT_MODEL` / `SARVAM_LANGUAGE` — Defaults `saaras:v4` / `en-IN`
- `HOOK_TARGET_WHATSAPP`, `HOOK_TARGET_SARVAM`, `HOOK_TARGET_YOUPI`, `HOOK_TARGET_ABDM`, `HOOK_TARGET_VOICEBOT`, `HOOK_TARGET_RAZORPAY` — Internal Cloud Function URLs for relayed webhooks

### Secret Manager Secrets
`GEMINI_API_KEY`, `SARVAM_API_KEY`, `SARVAM_WEBHOOK_SECRET`, `WHATSAPP_ACCESS_TOKEN`, `WHATSAPP_APP_SECRET`, `WHATSAPP_WEBHOOK_VERIFY_TOKEN`, `GMAIL_OAUTH_CLIENT_ID`, `GMAIL_OAUTH_CLIENT_SECRET`, `GOOGLE_DESKTOP_CLIENT_ID`, `GOOGLE_DESKTOP_CLIENT_SECRET`, `ABDM_CLIENT_ID`, `ABDM_CLIENT_SECRET`, `ABDM_CALLBACK_KEY`, `VOICE_BOT_API_KEY`, `VOICE_SERVICE_ADMIN_KEY`, `YOUPI_API_KEY`, `YOUPI_WEBHOOK_SECRET`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`, `DIGILOCKER_CLIENT_ID`, `DIGILOCKER_CLIENT_SECRET`.

## IAM (Gateway Service Account)

The Cloud Run service account for `api-gateway` needs:
- `roles/secretmanager.secretAccessor` — to read vendor secrets from Secret Manager on start and on `gatewayConfig/global.secretsUpdatedAt` updates.
- Firestore access (e.g., `roles/datastore.user`) — to read `gatewayConfig/*`, `system_config/client_keys`, and `clinics/{id}/members/{uid}`, and to write `gatewayUsage/*`, `gatewayHealth/*`, and `gatewayIdem/*`.

## Deploy

```bash
gcloud run deploy api-gateway --source . --region asia-south1 --min-instances 1 --timeout 3600
```

## Cloud Logging 180-Day Retention (CERT-In)

Create a dedicated Cloud Logging bucket with 180-day retention in `asia-south1` and route `gateway_call` audit logs to it:

```bash
gcloud logging buckets create api-gateway-audit \
  --location=asia-south1 \
  --retention-days=180 \
  --description="180-day audit retention for api-gateway"

gcloud logging sinks create api-gateway-audit-sink \
  "logging.googleapis.com/projects/YOUR_PROJECT_ID/locations/asia-south1/buckets/api-gateway-audit" \
  --log-filter='resource.type="cloud_run_revision" AND resource.labels.service_name="api-gateway" AND jsonPayload.kind="gateway_call"'
```

## Vendor Dashboard Webhook Migration

After deploying `api-gateway` and setting `HOOK_TARGET_*`, update webhook callback URLs in each vendor dashboard:

| Vendor | Dashboard / Location | New Webhook URL |
|---|---|---|
| WhatsApp (Meta) | Meta Developer Console → WhatsApp → Configuration | `https://api.svayatta.in/hooks/whatsapp` |
| Sarvam Conversations | Sarvam Dashboard → Deployment → Post-call Webhook | `https://api.svayatta.in/hooks/sarvam` |
| YouPI PG | YouPI Merchant Admin → Webhooks | `https://api.svayatta.in/hooks/youpi` |
| ABDM | ABDM Sandbox / Production Portal → HIP Callback URL | `https://api.svayatta.in/hooks/abdm` |
| Voice Bot | Voice Receptionist / Telephony provider webhook | `https://api.svayatta.in/hooks/voicebot` |
| Razorpay | Razorpay Dashboard → Account & Settings → Webhooks | `https://api.svayatta.in/hooks/razorpay` |

## Local Verification

```bash
npm install
npm run build
npm test
```

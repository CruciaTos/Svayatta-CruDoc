# api-gateway

The Svayatta API gateway. CruDoc's apps and backends never call an outside
vendor directly: every request goes **app/backend → gateway → vendor**. The
gateway holds the vendor keys, checks who is calling, applies limits, honours
the Super Admin kill switches, and writes one audit record per call (never
the request or response body).

Phase 1 (this code): Sarvam speech-to-text (REST and live stream) and
Gemini. WhatsApp, Gmail/OAuth, Places and the inbound webhooks are phase 2.

| Route | What it does |
|---|---|
| `GET /healthz` | `{"ok": true}` |
| `POST /v1/sarvam/stt` | One clip → transcript. Same contract as the PC voice server's `POST /transcribe` |
| `wss /v1/sarvam/stt-stream` | One utterance, live. Same protocol as the PC voice server's port 8766 |
| `POST /v1/sarvam/form` | One spoken sentence → a form's fields, read by Sarvam's chat model (`SARVAM_FORM_MODEL`). Same contract as `POST /form` in `tool/voice_relay` |
| `POST /v1/gemini/generate` | Gemini `generateContent` |
| `POST /v1/gemini/stream` | Gemini `streamGenerateContent`, server-sent events passed through unbuffered |

Anything else is a 404: callers can't name a vendor URL.

### Relay connectors

`POST /v1/relay/{connector}` makes one allowlisted vendor call from our
backends (and, where marked, apps): the address is fixed, parameters are
checked, the gateway adds the vendor key, and the vendor's own answer comes
back. `X-Relay-Method` and `X-Relay-Params` (JSON) carry the verb and the
connector's parameters; `X-Vendor-Authorization` carries a credential that
is not ours (a user's token, or a clinic's own Razorpay keys). Each
`vendor.op` has its own kill switch, limits and audit line (see
`src/connectors.ts`, `src/policy.ts`).

| Connector | Callers | What it does | Credential |
|---|---|---|---|
| `sarvam.docai`, `sarvam.translate` | backend | Document AI scans, translate | our Sarvam key |
| `sarvam.deployments` | backend | Voice Agents deployments | our Voice Agents key |
| `whatsapp.messages`, `.oauth-token`, `.graph` | backend | Send, connect a clinic number | our token, or the clinic's |
| `google.oauth-token`, `.oauth-revoke`, `.userinfo`, `gmail.send` | app, backend | Google sign-in, Gmail send | our client secret / the user's token |
| `places.autocomplete`, `.details`, `.geocode` | app, backend | Clinic address lookup | our Maps key |
| `abdm.gateway`, `abdm.abha` | backend | ABHA and health information exchange | our ABDM session |
| `youpi.api` | backend | CruDoc UPI payments | merchant id |
| `github.latest-release`, `.release-asset` | app, backend | Update check | optional token |
| `razorpay.read` | backend | GET payments, orders, refunds, QR codes, payment links | the clinic's own keys (Basic) |
| `razorpay.write` | backend | Create UPI QR / payment link / order; close or cancel one | the clinic's own keys (Basic) |
| `razorpay.payment-action` | backend | Capture and refund: the calls that move money, tightest limits | the clinic's own keys (Basic) |
| `digilocker.token`, `.revoke`, `.user` | backend | Patient consent: code exchange, revoke, read profile | our client id and secret; the patient's token for `.user` |
| `voicebot.admin` | backend | Voice receptionist admin: status, lines, calls, entitlements | our admin key |

Razorpay is different from the rest: every clinic collects into its own
Razorpay account, so its keys (`Basic base64(keyId:keySecret)`, opened by the
functions) travel with each call in `X-Vendor-Authorization` and are used
for that call only. Razorpay paths are matched against a short list, bodies
may not contain addresses (`*_url`, `callback`, `webhook`, `redirect`), and
refunds and captures are a separate operation (`razorpay.payment-action`) so
they can be switched off on their own.

DigiLocker's token exchange is rebuilt by the gateway from the checked
fields (code, PKCE verifier, redirect) plus our client id and secret, so a
forged `client_id`, `grant_type` or `scope` from a caller never goes on.
`voicebot.admin` takes `X-Relay-Params: {"action": "status" | "config" |
"listCalls" | "listAppointments" | "listLines" | "upsertLine" |
"deactivateLine" | "setEntitlement", ...}`; the voice service address must
be https (or localhost).

### Idempotency-Key on sends

`whatsapp.messages`, `gmail.send`, `razorpay.write` and
`razorpay.payment-action` take an `Idempotency-Key` header (1-128 of
`A-Za-z0-9_.:-`). Retry with the same key and the same request and the
vendor is not called again: you get the first 2xx answer back with
`idempotent-replayed: true` (audit outcome `replayed`). Two copies at once
share one send. The same key with a different request is a 422
`idempotency_key_reused`. A failed first try is not remembered, so a retry
really retries. Keys are scoped to the caller, clinic and connector. The
memory is **per gateway instance, in memory, for 24 hours** (10,000 keys):
a retry that lands on another instance is not recognised. Without the header
nothing changes.

## Calling it

**From the app** (Firebase-signed-in users):

```
Authorization: Bearer <Firebase ID token>
X-Firebase-AppCheck: <App Check token>
X-Clinic-Id: <clinic id>        optional; defaults to the user's clinic
```

The caller must own the clinic or be an active member of it
(`clinics/{clinicId}/members/{uid}`, as in `firestore.rules`). Super Admins
need the `superAdmin` role and two-factor sign-in.

Speech, REST (drop-in for the PC voice server):

```
POST /v1/sarvam/stt
Content-Type: application/octet-stream
X-Hints: <URL-encoded patient names, comma separated>
X-Mode: dictation            (for a consultation)
<16 kHz mono PCM16 little-endian, at most 30 s / 1 MB>
→ {"text": "...", "ms": 123}
```

Speech, live stream: open `wss://<gateway>/v1/sarvam/stt-stream` with the
headers above, then exactly the PC relay protocol:

```
→ {"hints": "...", "mode": "dictation"|"", "context": "..."}
→ binary PCM16 chunks
→ {"event": "end"}
← {"type": "partial", "text": "..."}
← {"type": "final", "text": "...", "ms": 123}, then close
← {"type": "error", "message": "..."}, then close
```

A browser can't set WebSocket headers, so the first message may carry
`"auth"`, `"appCheck"` and `"clinicId"` instead. Never put tokens in the URL.

**From our backends** (functions, the Curo server): a Google-signed ID token
for the calling service account, with the gateway's URL as the audience. No
shared keys.

```ts
import {GoogleAuth} from "google-auth-library";
const client = await new GoogleAuth().getIdTokenClient(GATEWAY_URL);
const res = await client.request({url: `${GATEWAY_URL}/v1/gemini/generate`, method: "POST", data: body,
  headers: {"X-Clinic-Id": clinicId}});
```

The service account's email must be on `GATEWAY_SERVICE_ACCOUNTS`.

**Errors** always look like:

```json
{"error": "rate_limited", "message": "Too many requests for this user; try again in a minute.", "retryable": true}
```

`unauthenticated` 401 · `forbidden` 403 · `too_large` 413 · `rate_limited` 429 ·
`disabled` 503 (kill switch) · `not_configured` 503 · `vendor_error` 502 ·
`timeout` 504. A vendor's own error body is never passed on (it can echo
patient data); Gemini's status name (e.g. `INVALID_ARGUMENT`) is.

### Masking personal data (Gemini only; Sarvam is never masked)

On by default (global switch in Super Admin). Before text goes to Gemini the gateway replaces personal data with placeholders
(`⟦P1⟧`, `⟦PHONE1⟧` ...) and puts the real values back in the reply (streams
and function-call arguments included). The vault lives for one request, in
memory only. It works **without a name list**, because the native Gemini
route and the Python Curo server can't send one:

* **Names**, by cue, in English, Hinglish and Devanagari: Mr/Mrs/Dr/Shri/Smt/
  श्री/सौ, "Patient name:", "नाव:", s/o d/o w/o c/o, "wife of", "father: ...",
  "referred by", "appointment for ...", greetings, "my name is", "ji/saheb".
  Once a name is found, each of its words is masked everywhere in the request.
  `mask.names` (optional) adds names, case/spacing-insensitive.
* **Identifiers**: phone (+91, 0, spaces, dashes, Devanagari digits), email,
  Aadhaar, ABHA number and address, PAN, passport, driving licence, voter id,
  vehicle plate, patient/MRN/UHID/OPD/file/case numbers when labelled, date of
  birth when labelled (not visit dates), postal addresses and PIN codes, GPS
  coordinates, URLs that carry an identifier. Strings inside function-call
  arguments and function responses are masked too; JSON fields named
  `patientName`, `fullName`, `guardian` ... are masked whole.
* **Never masked**: tooth numbers, doses, amounts, times, BP and lab values,
  drug names, ordinary dates.
* **Fail closed**: after masking, a strict re-scan (phone, email, Aadhaar,
  ABHA, PAN, `Name:` lines) runs over everything going out. A hit means
  `422 unmasked_personal_data`; the vendor is not called and the audit record
  carries the outcome only, never the values.
* **Pictures and audio** (`inlineData` / `fileData`) can't be masked. They are
  sent as they are; a document photo can show a patient's name. When a signed-in
  user's request has them, the audit record says `masked: "partial"`.
* **Known blind spots**: a first name with no cue anywhere in the request
  ("Ramesh has pain" alone), an address with no label and no PIN, names in
  other scripts, spelled-out numbers ("nine eight seven six ..."), obfuscated
  email ("name at gmail dot com"). Callers that know the patient's name should
  still pass `mask.names`.

## Controls

* **Kill switches and protections**: two Firestore sources, both live
  (listeners; a change takes effect in seconds on every instance, and if a
  listener breaks the last state it saw stays in force). **Off wins**: an
  operation is off if either source says off, and neither can switch the
  other back on.
  * `gatewayConfig/*` is what Super Admin → API Gateway writes (the
    `updateGatewayConfig` callable). It is the one to use.
    * `gatewayConfig/<vendor>` (gemini, sarvam, whatsapp, gmail, google,
      places, abdm, voicebot, razorpay, digilocker, github):
      `enabled: false` turns the whole vendor off; `disabledOps: ["stt",
      "hook"]` turns those operations off (names as in the error `disabled`
      and the audit log, e.g. `payment-action`, `hook`).
    * `gatewayConfig/global`: `maskingEnabled: false` stops patient-identifier
      masking; `enforceAppCheck: true` enforces App Check even if
      `APP_CHECK_MODE` is `off` or `monitor` (it never loosens an
      `enforce` set at deploy).
    * Not read, on purpose: `rateLimits`, `timeoutMs`, `maxBodyBytes` (limits
      live in `src/policy.ts`), and `secretsUpdatedAt` (info only).
  * `gateway_config/switches` is the older hand-written shape, still honoured
    and the only way to switch off `youpi` (Super Admin has no document for
    it): `{vendors: {sarvam: {enabled: false}}}` turns a vendor off;
    `{vendors: {sarvam: {ops: {"stt-stream": false}}}}` one operation;
    `{maskingEnabled: false}` turns masking off.
* **Limits** (`src/policy.ts`): who may call each operation, body size,
  timeout, and requests per minute per user, per clinic and overall.
* **Audit log**: `gateway_audit` in Firestore plus one JSON line in Cloud
  Logging per call: time, caller, clinic, vendor, operation, status, outcome,
  latency, bytes, App Check result, Gemini model. Kept 180 days (TTL on
  `expireAt`, set up below). This is also the **usage meter**: every record
  has clinic, vendor, operation, outcome and bytes in and out, so calls and
  errors per clinic per vendor per day come from a query or a BigQuery
  export over `gateway_audit`; there is no separate counter to keep in step.

## Deploy (Cloud Run, asia-south1)

Run from `CruDoc/api-gateway` as a project owner. The Firebase CLI account
can't grant IAM roles, so steps 1–2 need the GCP project owner.

1. **Service account** for the gateway, with read access to every vendor
   secret it holds (and nothing else):

   ```
   gcloud iam service-accounts create api-gateway --project svayatta-crudoc-dev
   SA=api-gateway@svayatta-crudoc-dev.iam.gserviceaccount.com
   gcloud projects add-iam-policy-binding svayatta-crudoc-dev --member serviceAccount:$SA --role roles/datastore.user
   for s in SARVAM_API_KEY SARVAM_AGENTS_API_KEY GEMINI_API_KEY WHATSAPP_ACCESS_TOKEN WHATSAPP_APP_SECRET \
            WHATSAPP_WEBHOOK_VERIFY_TOKEN GMAIL_OAUTH_CLIENT_SECRET GOOGLE_DESKTOP_OAUTH_CLIENT_SECRET \
            GOOGLE_MAPS_API_KEY ABDM_CLIENT_SECRET ABDM_CALLBACK_KEY SARVAM_WEBHOOK_SECRET YOUPI_WEBHOOK_SECRET \
            DIGILOCKER_CLIENT_SECRET VOICE_SERVICE_ADMIN_KEY; do
     gcloud secrets add-iam-policy-binding $s --member serviceAccount:$SA \
       --role roles/secretmanager.secretAccessor --project svayatta-crudoc-dev
   done
   ```

   Each clinic's own WhatsApp token lives in Secret Manager as
   `wa_token_{uid}`; the gateway reads those by name, so it also needs
   `roles/secretmanager.secretAccessor` on the project (or a condition on
   names starting `wa_token_`).

   Create any secret above that doesn't exist yet with
   `gcloud secrets create NAME --data-file file.txt` (never paste keys on the
   command line). `SARVAM_AGENTS_API_KEY` is the Voice Agents workspace key
   (`sk_samvaad_...`, Sarvam → Settings → API Key), not the platform key.

2. **Settings**: copy `deploy/env.example.yaml` to `deploy/env.yaml` and fill
   it in (the first deploy prints the `run.app` URL; put it in
   `GATEWAY_AUDIENCE` and deploy again).

3. **Deploy**:

   ```
   gcloud run deploy api-gateway --source . --region asia-south1 --project svayatta-crudoc-dev \
     --service-account $SA --allow-unauthenticated \
     --min-instances 1 --timeout 300 --cpu 1 --memory 512Mi --concurrency 80 \
     --set-secrets "$(paste -sd, deploy/secrets.txt)" \
     --env-vars-file deploy/env.yaml
   ```

   `deploy/secrets.txt` lists every `NAME=NAME:latest` mapping, one per line.
   `--allow-unauthenticated` is deliberate: app users carry Firebase tokens,
   which Cloud Run's IAM can't check, so the gateway does all the checking
   itself. `--min-instances 1` keeps the first voice request quick.
   `--timeout 300` is the longest a live stream may stay open.

4. **Retention** (once): audit records after 180 days, webhook replay
   markers after 2 days.

   ```
   gcloud firestore fields ttls update expireAt --collection-group gateway_audit --enable-ttl --project svayatta-crudoc-dev
   gcloud firestore fields ttls update expireAt --collection-group gateway_hook_seen --enable-ttl --project svayatta-crudoc-dev
   ```

5. **Firestore rules**: deploy the `gateway_config` and `gateway_audit`
   rules (`firebase deploy --only firestore:rules`). `gateway_hook_seen` is
   gateway-only, so rules deny it to every client.

6. **Check**: `curl https://<run.app URL>/healthz` returns `{"ok":true}`.

7. **Webhooks** move only when the gateway is checked: point each vendor at
   the gateway instead of the functions (the gateway checks the signature,
   drops replays and passes the request on byte for byte, so the functions'
   own checks still run):

   | Vendor | New webhook URL |
   | --- | --- |
   | WhatsApp (Meta app) | `https://<gateway>/hooks/whatsapp` (same verify token) |
   | Sarvam call-ended | `https://<gateway>/hooks/sarvam/call-ended?token=<SARVAM_WEBHOOK_SECRET>` |
   | YouPI | `https://<gateway>/hooks/youpi` (same secret) |
   | ABDM | `https://<gateway>/hooks/abdm/<ABDM_CALLBACK_KEY>` as the bridge URL |
   | Razorpay (each clinic) | `https://<gateway>/hooks/razorpay?clinic=<clinicId>`, in place of `.../razorpayWebhook?clinic=<clinicId>`; the secret stays the clinic's own |

   Razorpay signs each clinic's webhook with that clinic's own secret, which
   only the functions can open, so by default the gateway checks that a
   well-formed `X-Razorpay-Signature` and clinic id are present, drops
   replays, and passes the body and signature on byte for byte; the function
   verifies the HMAC-SHA256. Set the optional secret `RAZORPAY_WEBHOOK_SECRET`
   only if you use one shared account-level webhook: the gateway then
   verifies the signature itself and rejects bad ones (add the secret to
   `deploy/secrets.txt` and grant it to the service account).

8. **Callers** switch over one at a time, and each can switch back by
   unsetting the address:
   * functions and functions-admin: `GATEWAY_URL=https://<gateway>` in
     `functions/.env.<project>` and `functions-admin/.env.<project>`, then
     deploy. Their service account must be in `GATEWAY_SERVICE_ACCOUNTS`.
   * the app: build with `--dart-define=API_GATEWAY_URL=https://<gateway>`.
   * Curo (voice-receptionist): `API_GATEWAY_URL=https://<gateway>`.

   Removing the vendor keys from the callers is phase 4:
   see [docs/phase4-runbook.md](docs/phase4-runbook.md).

### api.svayatta.in

Cloud Run can't map a custom domain directly in asia-south1. Two options:

* **Start with the `run.app` URL.** The app reads the gateway address from
  `--dart-define=API_GATEWAY_URL`, so nothing else changes.
* **Load balancer** (for `api.svayatta.in`): a global external Application
  Load Balancer with a serverless NEG pointing at `api-gateway`, a
  Google-managed certificate for `api.svayatta.in`, and an A record at the
  load balancer's IP. WebSockets work through it. The service itself stays in
  asia-south1. (Firebase Hosting rewrites are not an option: no WebSockets,
  60 s limit.)

## Develop

```
npm install
npm test        # builds and runs the tests (no network, no Firebase)
```

## Still to do

* Cost per clinic, alerts, and the key-rotation screen (call counts per clinic
  already come from `gateway_audit`).
* App Check in every app, then `APP_CHECK_MODE=enforce`.
* Phase 4 (removing vendor keys from the callers and rotating them) is a
  checklist run by hand once the gateway is verified live:
  [docs/phase4-runbook.md](docs/phase4-runbook.md).

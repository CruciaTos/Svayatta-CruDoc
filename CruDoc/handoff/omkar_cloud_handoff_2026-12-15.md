# Cloud and deploy handoff — for Omkar (15 Dec 2026)

Everything below is about the **dev project `svayatta-crudoc-dev`** (Firebase + Google Cloud, region `asia-south1`) and the **Super Admin console** (`CrudocSuper-admin` repo, Vercel). No secret values are in this file; they live in Google Secret Manager and are entered through Super Admin.

---

## 1. Where things stand

| Piece | State |
|---|---|
| Super Admin console | **Live** at https://superadmin.svayatta.in (latest `main`, commit `1284a43`). 2FA is switched **off** on purpose (see §4). |
| Admin functions (`functions-admin`, codebase `admin`) | **Deployed** 14–15 Dec, all callables reachable (they answer 401 without login, which is correct). |
| Main functions (`functions`, codebase `default`) | **Not redeployed** since before these changes. Their old Super Admin check still accepts the new sign-in. Needs a redeploy once real keys are in (§3). |
| Firestore rules | **Deployed** from `main` on 14 Dec. |
| API gateway | **Replaced (18 Dec).** The gateway is now `CruDoc/api-gateway` (its README has the deploy steps); the old `tool/api_gateway` code is gone. The service still running as `api-gateway` on Cloud Run is the old one, with no traffic. Deploying the new one under the same name and service account replaces it (§3.4). |
| Clinic app (`CruDoc`) | Schedule sheet map/address fixes and payments sheet pushed to `main` (each push to `main` builds a release). |
| Google Maps key | **Done**: saved in Super Admin (API Usage & Cost → Google Maps API Key) and as GitHub secret `GOOGLE_MAPS_API_KEY`. |

---

## 2. Keys — what is real and what is not

Checked 15 Dec by reading each secret (never printed) and calling the vendor:

| Secret | Status | Action |
|---|---|---|
| `GEMINI_API_KEY` | **Placeholder** (literal `PLACEHOLDER`, only version). Server AI (transcription, Curo, scan extract) has never had a real key on dev. | New key from Google AI Studio. Don't reuse old keys (repo history was public). |
| `SARVAM_API_KEY` | Looks real but Sarvam answers **403** | Fresh key from Sarvam dashboard; check credit. |
| `GMAIL_OAUTH_CLIENT_ID` / `GMAIL_OAUTH_CLIENT_SECRET` | **Placeholder** | Real OAuth client (reminder emails). |
| `ABDM_CLIENT_ID` / `ABDM_CLIENT_SECRET` / `ABDM_CALLBACK_KEY` | **Placeholder**; ABDM sandbox rejects | From ABDM sandbox registration. |
| `WHATSAPP_ACCESS_TOKEN` | **Placeholder** | Meta developer console. |
| `WHATSAPP_APP_SECRET` | **Missing** (an old copy exists as `WHATSAPP_WEBHOOK_APP_SECRET`, which the gateway does not read) | Enter under the new name. |
| `RAZORPAY_KEY_ID` / `RAZORPAY_KEY_SECRET` / `RAZORPAY_WEBHOOK_SECRET` | **Missing** | Svayatta's own Razorpay account (clinics' keys are per clinic, not here). |
| `DIGILOCKER_CLIENT_ID` / `DIGILOCKER_CLIENT_SECRET` | **Missing** | Only after API Setu approves (applied 27 Nov, pending). |
| `VOICE_SERVICE_ADMIN_KEY` | 6 characters, probably a stand-in | Set when the voice service is real. |
| `GOOGLE_DESKTOP_CLIENT_ID` / `_SECRET` | **Done** (stored 15 Dec from `google_desktop_oauth.json`, client "CruDoc_Desktop", 24 Oct) | — |
| `SARVAM_WEBHOOK_SECRET`, `VOICE_BOT_API_KEY`, `WHATSAPP_WEBHOOK_VERIFY_TOKEN` | Look real | — |
| YouPI keys | **Removed** from the key list (YouPI was never set up). | — |

**How to enter a key:** Super Admin → Vendor Keys. It writes a new Secret Manager version. Saving may create a *pending change* that the other allowlisted admin must approve (two-person rule).

**Who picks up a new key:**
- API gateway: on its next deploy (it reads its keys from Secret Manager at start-up).
- Cloud Functions: **only on the next deploy** (§3).

To re-check keys without printing them, read each with `gcloud secrets versions access latest --secret NAME` inside a script and print only length / `PLACEHOLDER` / the vendor's HTTP status.

---

## 3. Remaining deploy work (in this order)

### 3.1 Enter the real keys (§2), then redeploy the main functions

```powershell
cd C:\Soham\Kamachya_Goshti\Svayatta_CruDoc\CruDoc
$env:FUNCTIONS_DISCOVERY_TIMEOUT='90'
firebase deploy --only functions:default --project svayatta-crudoc-dev
```

Known blockers for the default codebase:
- Secret `YOUPI_WEBHOOK_SECRET` exists, but `planPayments` / `youpiWebhook` were never deployed. YouPI is dropped; consider removing their export from `functions/src/index.ts` before deploying.
- The CLI asks for **every** secret/param in the codebase, even with `--only`. Missing ones fail a non-interactive deploy.
- Live functions with **no source** (`inspectPatients`, `sendAppointmentEmailNotification`) make a full deploy try to delete them. **`inspectPatients` returned 200 without login in October — review it and delete it** (possible patient-data exposure).
- Deploy specific functions with `--only functions:default:name1,functions:default:name2` to avoid deletions.

### 3.2 Admin functions (only if `functions-admin` changes again)

Needs `CruDoc/functions-admin/.env.svayatta-crudoc-dev` (git-ignored) containing:

```
VOICE_SERVICE_URL=https://unused.invalid
```

Live function `admin:manageVoiceLines` has no source; a plain `--only functions:admin` refuses to delete it non-interactively. Deploy by name:

```powershell
$names = 'fillProfileDefaults onSuperAdminAllowlistDeleted onSuperAdminDeactivated startMfaEnrollment confirmMfaEnrollment verifyMfa endSuperAdminSession claimSuperAdmin setClinicSeats setGatewaySecret approveSecretChange rejectSecretChange listGatewaySecrets migrateLegacyKeys updateGatewayConfig manageReceptionistLines'.Split(' ')
$only = ($names | % { "functions:admin:$_" }) -join ','
firebase deploy --only $only --project svayatta-crudoc-dev
```

### 3.3 New callables need public access (every time a NEW function is created)

The org policy forbids `allUsers`, so `firebase deploy` ends with "Failed to set the IAM Policy". The function exists but browsers get Google's 403. Fix per function:

```powershell
& "$env:LOCALAPPDATA\Google\Cloud SDK\google-cloud-sdk\bin\gcloud.cmd" run services update <lowercase-function-name> --no-invoker-iam-check --region asia-south1 --project svayatta-crudoc-dev
```

Check: an unauthenticated `POST` should return the function's own **401**, not 403 HTML. Updating an existing function keeps its access.

### 3.4 Deploy the API gateway and route traffic through it (after all keys are real)

The gateway is `CruDoc/api-gateway`. Follow its README: deploy (same service `api-gateway`, same service account, so it replaces the old one), point the vendor webhooks at `/hooks/{vendor}` (table in the README), then switch callers over:
- Functions and admin functions: set env `GATEWAY_URL=https://<gateway>` and redeploy.
- App: build with `--dart-define=API_GATEWAY_URL=https://<gateway>` (add to `.github/workflows/release.yml`).
- Curo: set `API_GATEWAY_URL=https://<gateway>`.
- Super Admin → API Gateway shows the switches and the call log once traffic flows.
- Not covered by the gateway yet (still called directly): Razorpay, DigiLocker, Curo's Sarvam voice pipeline.
- `api.svayatta.in` is **not** mapped yet (DNS at Hostinger; Cloud Run domain mapping may not be offered in asia-south1, so a load balancer may be needed).

### 3.5 Turn 2FA back on (when ready)

Flip all three switches together, then deploy admin functions + main functions + console:
- `CruDoc/functions-admin/src/admin-guard.ts` → `SUPER_ADMIN_MFA_REQUIRED = true`
- `CruDoc/functions/src/super-admin-guard.ts` → `SUPER_ADMIN_MFA_REQUIRED = true`
- Console: the server stops sending `mfaSkipped`, so it shows the code screens again; nothing to change there.

Spec: `CruDoc/handoff/superadmin_hardening.md`. Allowlist: Firestore `superAdminAllowlist` (two addresses; add no one without the owner).

---

## 4. Super Admin console (Vercel)

- Project `crudoc-super-admin`, team `svayatta`. Domain `superadmin.svayatta.in`.
- **Vercel cannot build Flutter.** Git-push deploys used to publish an empty site (that was the 404 from 17 Nov to 14 Dec). The project's *Ignored Build Step* is now `exit 0`, so **pushes do not deploy**. Deploy only from your PC:

```powershell
cd C:\Soham\Kamachya_Goshti\CrudocSuper-admin
pwsh -File tool/build_web.ps1
```

  (Builds with the App Check reCAPTCHA key and uploads `build/web`. Don't run `vercel link` inside `build/web`; it writes a token file that then gets uploaded.)
- The repo needs `../Svayatta_CruDoc/crudoc_shared` beside it (relative path dependency).
- **CSP** (`web/vercel.json`): it must allow `https://www.gstatic.com/firebasejs/` and FlutterFire's inline loader scripts **by hash**. If a FlutterFire upgrade changes those scripts, the page hangs on a spinner. Fix: open the site, read the console's CSP errors, and add the new `sha256-…` hashes.
- Fixed 15 Dec: an endless spinner on first visit (auth start-up ran inside the notifier's build).

---

## 5. Clinic app (CruDoc) changes today

- Schedule session sheet: one "Home address or Maps link" box (pasted Google Maps links work), suggestions open above the field, the inline map keeps the keyboard up, a picked suggestion animates the map there, the map grows out of the pin button, and the sheet is only as tall as its content.
- Collect payment is a sheet like the other forms, with brand icons (GPay, PhonePe, Paytm, BHIM, banks).
- Not yet tested on a phone.

---

## 6. Tooling notes

- `gcloud` is not on PowerShell's PATH: `& "$env:LOCALAPPDATA\Google\Cloud SDK\google-cloud-sdk\bin\gcloud.cmd"`. Always pass `--project svayatta-crudoc-dev`.
- `firebase deploy` needs `$env:FUNCTIONS_DISCOVERY_TIMEOUT='90'` on this PC.
- In PowerShell, native tools writing to stderr show "NativeCommandError" / exit 255 even on success. Read the actual output.
- Every push to `CruDoc` `main` ships an app release.
- Unrelated pending item: the root `.gitignore` has an uncommitted `*.png` line that would ignore every new PNG. The owner hasn't decided whether to keep it.

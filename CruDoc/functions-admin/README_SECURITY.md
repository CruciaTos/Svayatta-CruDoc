# Super Admin Security & Owner Setup (`functions-admin`)

This document covers the owner-only deployment and GCP/Firebase/Vercel hardening steps from `handoff/superadmin_hardening.md` (Section I).

---

## Required Deploy Order

Deploy in this exact order so active Super Admins are not locked out mid-rollout:

1. **Deploy `functions-admin` first** (adds `claimSuperAdmin`, MFA callables, triggers, two-person approvals, and `updateGatewayConfig`):
   ```bash
   firebase deploy --only functions:admin
   ```
2. **Deploy the Super Admin console (Vercel)** (signs in via `claimSuperAdmin`, enrolls/verifies server-side TOTP to receive the `mfaAt` / `mfaExp` claims, and uses the new callables).
3. **Deploy `firestore.rules` last**:
   ```bash
   firebase deploy --only firestore:rules
   ```
   > **Warning:** Deploying `firestore.rules` immediately locks out any existing Super Admin session that does not yet have the `mfaExp` claim and a `superAdminAllowlist/{lowercased-email}` document.

---

## Owner-Only Setup Steps

Set your project ID and region once for the commands below:

```bash
PROJECT_ID="svayatta-crudoc-dev"
REGION="asia-south1"
```

### 1. Add real Super Admin emails to `superAdminAllowlist`

`superAdminAllowlist/{lowercasedEmail}` has `allow read, write: if false;` in `firestore.rules` and is the root of trust. Only add real Super Admin accounts in the Firebase Console (or via an owner-authenticated Admin script).

In **Firebase Console → Firestore Database → Start collection**:
- Collection ID: `superAdminAllowlist`
- Document ID: exact **lowercased** email address (for example `soham@svayatta.in`)
- Fields:
  - `addedAt`: timestamp (current time)
  - `addedBy`: string (`"owner"`)
  - `note`: string (who this admin is)

> **Lost-phone MFA reset:** If a Super Admin loses their authenticator device, delete `superAdminMfa/{uid}` in the Firebase Console so they can re-enroll on next sign-in.

---

### 2. Enforce strong 2FA on `@svayatta.in` Google Workspace mailboxes

Email-link sign-in is the first factor, so every allowlisted Google Workspace account must require hardware-key or authenticator-app 2-Step Verification (never SMS alone):

1. Open **Google Admin Console → Security → Authentication → 2-Step Verification**.
2. Set enforcement **ON** for the Super Admin organizational unit / group.
3. Disallow SMS/voice codes and require security keys or Google Authenticator / TOTP.

---

### 3. Lock down Vercel (`superadmin.svayatta.in`)

In the **Vercel Dashboard** for the Super Admin project and team:
1. Require **Two-Factor Authentication (2FA)** for all Vercel team members.
2. Restrict the team role to **Owners only** (no external collaborators or viewers with deploy/env access).
3. Enable **Vercel Authentication / Deployment Protection** on all preview deployments.
4. Configure production deployments to deploy **from protected Git branches only** (disable manual CLI/upload production pushes).

---

### 4. Harden domain & DNS (`svayatta.in`)

At your domain registrar and DNS provider:
1. Enable **Registrar Lock** (Transfer Lock).
2. Enable **DNSSEC**.
3. Add **CAA** records restricting certificate issuance to the CAs Vercel uses (for example Let's Encrypt and Google Trust Services):
   ```text
   svayatta.in.  CAA  0 issue "letsencrypt.org"
   svayatta.in.  CAA  0 issue "pki.goog"
   svayatta.in.  CAA  0 issuewild "letsencrypt.org"
   ```

---

### 5. Enable App Check with reCAPTCHA Enterprise

1. Create a reCAPTCHA Enterprise web key for `superadmin.svayatta.in` (replace `<RECAPTCHA_DOMAIN>` if using preview domains too):
   ```bash
   gcloud recaptcha keys create \
     --project="$PROJECT_ID" \
     --display-name="CruDoc Super Admin Web" \
     --web \
     --allow-all-domains=false \
     --domains="superadmin.svayatta.in" \
     --integration-type="score"
   ```
2. Register the resulting site key in **Firebase Console → App Check → Apps** for the Super Admin web app (reCAPTCHA Enterprise provider) and turn on **App Check enforcement** for `functions-admin`.
3. Set `ADMIN_ENFORCE_APP_CHECK=true` for `functions-admin` (for example in `functions-admin/.env.<PROJECT_ID>` or Cloud Run/Functions runtime env) and redeploy `functions-admin`:
   ```bash
   # In functions-admin/.env.<PROJECT_ID> (do not commit secrets; env flag only):
   # ADMIN_ENFORCE_APP_CHECK=true
   firebase deploy --only functions:admin
   ```
4. Pass the same reCAPTCHA Enterprise site key to the console build via `--dart-define=APP_CHECK_RECAPTCHA_KEY=<SITE_KEY>`.

---

### 6. Create the Cloud Monitoring log-based email alert

Every claim denial, MFA lockout, secret request/approval/rejection, protection downgrade, and sensitive callable emits one structured log line with `jsonPayload.kind = "superadmin_alert"`. Because this alert lives in Cloud Monitoring, a compromised console cannot silence it.

1. Create the log-based metric filtered on `jsonPayload.kind="superadmin_alert"`:
   ```bash
   gcloud logging metrics create superadmin_alert_events \
     --project="$PROJECT_ID" \
     --description="Super Admin security alerts and sensitive actions" \
     --log-filter='jsonPayload.kind="superadmin_alert"'
   ```

2. Create an email notification channel (repeat for each Super Admin email or a security mailing list):
   ```bash
   ALERT_EMAIL="security@svayatta.in"

   gcloud beta monitoring channels create \
     --project="$PROJECT_ID" \
     --display-name="Super Admin Security Email" \
     --type=email \
     --channel-labels="email_address=$ALERT_EMAIL"
   ```
   List created channels and copy the channel resource name (`projects/$PROJECT_ID/notificationChannels/<CHANNEL_ID>`):
   ```bash
   gcloud beta monitoring channels list --project="$PROJECT_ID" --format="table(name,displayName,labels.email_address)"
   ```

3. Create the alerting policy from a JSON file (replace `<CHANNEL_ID>` with the ID from step 2):
   ```bash
   CHANNEL_NAME="projects/$PROJECT_ID/notificationChannels/<CHANNEL_ID>"

   cat > /tmp/superadmin-alert-policy.json <<EOF
   {
     "displayName": "Super Admin Security Alert",
     "combiner": "OR",
     "conditions": [
       {
         "displayName": "Any superadmin_alert log entry",
         "conditionThreshold": {
           "filter": "metric.type=\"logging.googleapis.com/user/superadmin_alert_events\" AND resource.type=\"cloud_run_revision\"",
           "comparison": "COMPARISON_GT",
           "thresholdValue": 0,
           "duration": "0s",
           "aggregations": [
             {
               "alignmentPeriod": "60s",
               "perSeriesAligner": "ALIGN_RATE"
             }
           ],
           "trigger": {
             "count": 1
           }
         }
       }
     ],
     "notificationChannels": ["$CHANNEL_NAME"],
     "alertStrategy": {
       "autoClose": "1800s"
     }
   }
   EOF

   gcloud monitoring policies create \
     --project="$PROJECT_ID" \
     --policy-from-file=/tmp/superadmin-alert-policy.json
   ```
   *(If `functions-admin` logs under `cloud_function` rather than `cloud_run_revision` in your project, omit `AND resource.type=...` or verify the resource type in Logs Explorer.)*

---

### 7. Restrict Secret Manager IAM to the `functions-admin` service account

Only the `functions-admin` runtime service account should create/manage secret versions (`SUPERADMIN_MFA_KEY` and gateway vendor secrets). No human user should hold day-to-day Secret Manager roles.

1. Find the `functions-admin` service account (typically `<PROJECT_NUMBER>-compute@developer.gserviceaccount.com` or a dedicated SA):
   ```bash
   PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format="value(projectNumber)")
   ADMIN_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"
   ```
2. Grant Secret Manager management to that service account only:
   ```bash
   gcloud projects add-iam-policy-binding "$PROJECT_ID" \
     --member="serviceAccount:$ADMIN_SA" \
     --role="roles/secretmanager.admin"
   ```
   *(If you pre-create `SUPERADMIN_MFA_KEY` and all 22 gateway secrets ahead of time, you can narrow this to `roles/secretmanager.secretVersionManager` + `roles/secretmanager.secretAccessor` + `roles/secretmanager.viewer`.)*
3. Remove day-to-day Secret Manager roles from human users:
   ```bash
   gcloud projects remove-iam-policy-binding "$PROJECT_ID" \
     --member="user:<HUMAN_ADMIN_EMAIL>" \
     --role="roles/secretmanager.admin"

   gcloud projects remove-iam-policy-binding "$PROJECT_ID" \
     --member="user:<HUMAN_ADMIN_EMAIL>" \
     --role="roles/secretmanager.secretAccessor"
   ```

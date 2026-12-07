# Meta App Review: get the test calls to register (do this BEFORE the screencast)

Why: in Meta, App Review > Allowed usage, both "Get started" buttons stay disabled until Meta has recorded a successful API call per permission. Standard access only works for people with a role on the app (App roles > Roles), so use your own admin Facebook account.

## Checked 2026-12-07
- Hosted page https://svayatta.in/crudoc/connect-whatsapp answers 200.
- Deployed in svayatta-crudoc-dev: startWhatsAppConnect, completeWhatsAppConnect, disconnectWhatsApp, onWhatsAppOutboxQueued, drainWhatsAppOutbox, whatsappWebhook.
- Webhook is reachable (checked 2026-12-07): GET without a valid verify token returns the app's own 403 "Forbidden", POST without a valid signature returns the app's own 401 "Unauthorized". Those are the code's replies (whatsapp-endpoints.ts), not a Google IAM block. Still NOT verified: that Meta's saved verify token matches the secret. Check Meta > WhatsApp > Configuration > "Verify and save" succeeds.
- NOT verified: WHATSAPP_WEBHOOK_APP_SECRET holds the real Meta app secret (the brief said it was still to be updated). Without it completeWhatsAppConnect cannot exchange the code. Meta > App settings > Basic > App secret (Show) must match the secret in Secret Manager.

## Steps
1. Preflight above (secret matches, webhook verifies).
2. Phone: install WhatsApp Business app, number active on it (about a week of use), latest version. This is the clinic number to connect.
3. In the CruDoc app sign in as a clinic owner (uid == clinicId) with the omnichannel_messaging module on.
4. Campaigns > Reminders > Channels > WhatsApp > Connect WhatsApp.
5. In the browser: continue with Facebook using the admin account, pick Svayatta Intelligence portfolio, choose "Connect your existing WhatsApp Business App", scan the QR from the Business app.
   Server then calls: POST /oauth/access_token, GET /{phoneNumberId}, POST /{wabaId}/subscribed_apps. These register the whatsapp_business_management test calls.
6. Back in CruDoc the pill must show Connected with the number.
7. Campaigns > New campaign, pick a test patient whose phone is a second phone, keep WhatsApp ticked, send. Calls POST /{phoneNumberId}/messages with template clinic_campaign_v1. This registers whatsapp_business_messaging.
   Template must be APPROVED on this WABA first (WhatsApp Manager > Message templates): appointment_reminder_v1, recall_reminder_v1, clinic_campaign_v1.
8. Wait up to about 24h. Meta > Use cases > Connect on WhatsApp > Permissions and features: API calls column should be above 0 for both permissions.
9. App Review > Allowed usage: Get started should now be enabled. Paste descriptions from meta_app_review_submission.md section 2.

## Record the screencast during steps 4-7 (script in meta_app_review_submission.md section 3).

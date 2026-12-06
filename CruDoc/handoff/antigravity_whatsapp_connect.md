# Antigravity brief: "Connect WhatsApp" (coexistence) for clinics

Claude plans and reviews; Antigravity builds. Do NOT commit, push, merge or switch branches. Do not touch files outside the lists below. No new tests or goldens unless asked.

## Goal
A doctor/clinic taps **Connect WhatsApp** in CruDoc, signs in with Facebook, scans a QR with the WhatsApp Business app on their phone, and CruDoc can then send reminders and campaigns from THEIR number (coexistence: the number stays usable in the WhatsApp Business app). Tenant store and token store already exist but nothing calls them.

## Meta side (already done by Claude, 2026-12-06)
- Meta app **CruDoc**, ID `4802097520076129`, WhatsApp use case, portfolio Svayatta Intelligence.
- Tech Provider onboarding started; business verification "In review" (App Review and production access still pending, so only admins/testers of the app can complete signup until approved).
- Embedded Signup login configuration: **config_id `1717427199950751`** ("CruDoc Clinic Signup"), ES version v4, session info version 3.
- Coexistence launch extras (used at launch, not in the config):
  `{"version":"v3","featureType":"whatsapp_business_app_onboarding","sessionInfoVersion":"3"}`
- Webhook live: `https://whatsappwebhook-3g3sbngmnq-el.a.run.app/` (function `whatsappWebhook`, asia-south1), one shared webhook for all clinics.
- Secrets in Firebase project `svayatta-crudoc-dev`: `WHATSAPP_WEBHOOK_VERIFY_TOKEN`, `WHATSAPP_WEBHOOK_APP_SECRET` (the Meta app secret, to be updated by Claude/user: do not set it), `WHATSAPP_ACCESS_TOKEN`. App id is not secret.

## Existing code to reuse (verified)
- `CruDoc/functions/src/whatsapp/tenants.ts`: `saveTenant({doctorId, wabaId, phoneNumberId, token, displayPhoneNumber?, verifiedName?, timezone?, defaultLanguage?})` writes token to Secret Manager `wa_token_{doctorId}` and config to `whatsapp_tenants/{doctorId}` plus mirror `whatsapp_connections/{doctorId}`. Also `markReauthRequired`, `getTenantCreds`. Token never goes in Firestore.
- `CruDoc/functions/src/whatsapp-endpoints.ts`: `whatsappWebhook` (do not break it), schedules for reminders.
- `CruDoc/functions/src/reminders/endpoints.ts` L62 `connectClinicGmail` / L122 `disconnectClinicGmail`: pattern for connect/disconnect callables.
- `CruDoc/functions/src/whatsapp/config.ts`: Graph version default v23.0.
- Flutter: `lib/features/campaigns/data/providers/campaign_providers.dart` L34-50 `whatsAppConnectionProvider` already streams `whatsapp_connections`; null means not connected. `lib/features/campaigns/presentation/reminders_panel.dart` L156-176 `_connect/_disconnect` (Gmail) is the UI pattern to copy. `flutter_inappwebview` and `url_launcher` are already in pubspec.

## Design decisions
1. The Flutter app cannot run Facebook JS. A small **hosted page** does the signup, opened in `flutter_inappwebview` (fallback: url_launcher external).
2. Auth bridge: callable **`startWhatsAppConnect`** (auth required) creates a single-use `state` nonce in Firestore `whatsapp_connect_states/{state}` (doctorId = request.auth.uid, expiresAt now+15 min, used=false) and returns the page URL `https://svayatta.in/crudoc/connect-whatsapp?state=<nonce>`.
3. The hosted page loads the Facebook JS SDK (app id 4802097520076129, Graph v23.0), calls `FB.login` with `config_id: '1717427199950751'`, `response_type: 'code'`, `override_default_response_type: true`, and the coexistence `extras` above. It listens for the `message` event (origin facebook.com) with `type: 'WA_EMBEDDED_SIGNUP'` and reads `waba_id` and `phone_number_id` (event FINISH / FINISH_ONLY_WABA etc.; handle CANCEL and errors with a friendly message). It then POSTs `{state, code, wabaId, phoneNumberId}` to **`completeWhatsAppConnect`** (onRequest, asia-south1, CORS limited to https://svayatta.in) and shows success; the webview/app watches `whatsapp_connections/{doctorId}` flip to connected.
4. `completeWhatsAppConnect`: validate state (exists, unused, not expired), mark used, exchange `code` at `https://graph.facebook.com/v23.0/oauth/access_token` (client_id = app id, client_secret = `WHATSAPP_WEBHOOK_APP_SECRET`, code), fetch phone details (`display_phone_number`, `verified_name`, quality) from `/{phoneNumberId}`, call `POST /{wabaId}/subscribed_apps`, then `saveTenant`. **Do NOT call `/{phoneNumberId}/register` for coexistence numbers** (the number stays on the WhatsApp Business app). Return a clean error and write status `pending_register` only if the number is not a coexistence number.
5. Webhook: for coexistence also handle the extra webhook fields (messages sent from the Business app: `smb_message_echoes`; contact/history sync: `smb_app_state_sync`, `history`). First pass: log and ignore them safely, do not crash. Check Meta docs for the exact current field names before coding.
6. Disconnect: callable `disconnectWhatsApp` sets status disconnected in both collections and deletes the Secret Manager token version (mirror `disconnectClinicGmail`).
7. Security: the code and token never go to Firestore or logs; state nonce single-use; callable requires auth; owner-only (clinic owner = uid == clinicId) can connect/disconnect. Remove the `WHATSAPP_DEV_TOKEN` / `WHATSAPP_PHONE_NUMBER_ID` String.fromEnvironment escape hatch in `lib/features/campaigns/data/services/campaign_dispatch_service.dart` L31-38 only if nothing depends on it (a token in a client build is a risk).

## Files you may create or edit
Backend (`CruDoc/functions/src/`): new `whatsapp/connect.ts` (startWhatsAppConnect, completeWhatsAppConnect, disconnectWhatsApp), export from `whatsapp-endpoints.ts` or `index.ts`, small webhook handling for new fields in `whatsapp/webhook.ts`. Firestore rules: `whatsapp_connect_states` server-only (deny all client access) in `firestore.rules`.
Flutter: new `lib/features/campaigns/presentation/connect_whatsapp_sheet.dart` (status, Connect, Disconnect, in-app webview) and an entry in `reminders_panel.dart` (and mobile equivalent in `lib/features/mobile/mobile_campaigns.dart` if a Reminders area exists). Follow the project's UI rules (consistent control positions, no subtext clutter, every element justified).
Website (separate repo, `C:\Soham\Kamachya_Goshti\Website Identity\axion-nextjs\axion\Dzen`): new page `app/crudoc/connect-whatsapp/page.tsx` (client component), no nav link, `noindex`. Do not deploy.
Do NOT deploy functions, set secrets, or edit Meta settings; Claude does that.

## Verify
- `cd CruDoc/functions && npm run build` passes.
- `flutter analyze` on changed Flutter files only.
- Website: `npm run type-check` in Dzen.
- Describe how a test would run end to end once Meta approves (admins/testers of the app can already try it in development).

## Report (short)
Files changed/created, anything surprising, verify results, and what you could not check.

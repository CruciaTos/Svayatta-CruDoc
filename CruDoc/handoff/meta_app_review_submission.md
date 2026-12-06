# Meta App Review Submission Pack — CruDoc (WhatsApp Embedded Signup + Coexistence)

**Meta App:** CruDoc (App ID `4802097520076129`)  
**Business Portfolio:** Svayatta Intelligence  
**Integration Model:** Tech Provider — WhatsApp Embedded Signup with Coexistence (`config_id` `1717427199950751`, ES v4, session info v3, Graph API `v23.0`)  
**Target Region:** India (`asia-south1`, `Asia/Kolkata`)

---

## 1. Permissions to Request (Advanced Access)

Request Advanced Access for **these two permissions ONLY**:

1. `whatsapp_business_management`
2. `whatsapp_business_messaging`

> **IMPORTANT — Remove unused Instagram permissions:**  
> Remove `instagram_branded_content_ads_brand` (and any other Instagram permission) from the App Review submission before submitting. CruDoc does not connect to Instagram, does not use Instagram Graph APIs, and does not run or manage branded content ads anywhere in the app or backend.

---

## 2. Paste-Ready Permission Descriptions

### 2.1 `whatsapp_business_management` (144 words — paste into Meta App Review form)

> CruDoc is a practice management platform for dental and medical clinics in India. We request `whatsapp_business_management` so clinic owners can link their existing WhatsApp Business App number through Meta Embedded Signup (Coexistence) while keeping the app active on their phone.
>
> After the clinic completes Facebook Login and the coexistence QR scan, CruDoc's server exchanges the OAuth code, calls `GET /{phone_number_id}` (`display_phone_number`, `verified_name`, `quality_rating`, `status`, `is_on_biz_app`) to confirm coexistence and display the connected clinic number, and calls `POST /{waba_id}/subscribed_apps` to route delivery statuses and patient replies to CruDoc's webhook. CruDoc never calls `/register` on coexistence numbers.
>
> This is essential for zero-downtime clinic onboarding, appointment reminders, recalls, and campaigns from the clinic's own number. Access tokens stay in Secret Manager, are deleted on disconnect, and no data is ever sold (India DPDP-aware).

### 2.2 `whatsapp_business_messaging` (144 words — paste into Meta App Review form)

> CruDoc requests `whatsapp_business_messaging` so Indian dental and medical clinics can send patient-consented appointment reminders, recall notices, and clinic health campaigns from their own connected WhatsApp Business number via `POST /{phone_number_id}/messages`, and handle patient replies.
>
> Using Meta-approved templates (`appointment_reminder_v1`, `recall_reminder_v1`, `clinic_campaign_v1`), clinics notify patients of upcoming visits, due check-ups, and vaccination or screening camps without exposing diagnosis or treatment details on lock screens. CruDoc's webhook also processes inbound replies inside the 24-hour customer service window to confirm instant opt-outs (`STOP`, `BAND`, `बंद`) or opt-ins (`START`) and log patient replies for clinic staff.
>
> Patients are informed at intake that WhatsApp reminders are sent and can reply `STOP` anytime; opted-out numbers are blocked server-side before every send. Patient data is encrypted per clinic, never sold, and handled in line with India's DPDP Act.

### Code Alignment Notes (`CONFIRM:` before submission)

- **`CONFIRM:` Template approval on the clinic WABA:** `CruDoc/functions/src/whatsapp/templates.ts` defines `appointment_reminder_v1` (UTILITY), `recall_reminder_v1` (UTILITY), and `clinic_campaign_v1` (MARKETING, with `Stop promotions` quick-reply button). Confirm these templates are created and approved in WhatsApp Manager for the test/demo WABA used in the screencast.
- **`CONFIRM:` Day-before reminder sender path:** In `CruDoc/functions/src/whatsapp/reminders.ts`, `sendDayBeforeReminders` (18:00 IST) and `sendMorningCatchUpReminders` (08:00 IST) use the shared `WHATSAPP_ACCESS_TOKEN` / `WHATSAPP_PHONE_NUMBER_ID` `direct` path if those env vars are set, falling back to `whatsapp_outbox` (which uses `getTenantCreds` for the clinic's own connected number) when unset. By contrast, campaigns (`enqueueCampaign`) and recalls (`sendDueRecalls`) queue directly into `whatsapp_outbox` and send from the clinic's own connected number. For the screencast, demonstrating **sending a campaign** (via `New campaign`) immediately triggers `onWhatsAppOutboxQueued` -> `getTenantCreds` -> `POST /{phoneNumberId}/messages` from the clinic's own connected number.
- **`CONFIRM:` Coexistence webhook replies:** `CruDoc/functions/src/whatsapp/webhook.ts` logs and ignores `smb_message_echoes`, `smb_app_state_sync`, and `history` safely, and handles `statuses` and `messages`. Note that `replySafely` (`sendSessionText`) currently reads `getConfig()` (shared env config) rather than looking up the clinic's tenant token by `metadata.phone_number_id`. Confirm if reviewers will test sending an inbound patient reply to the coexistence number.

---

## 3. Screen-Recording Script (Under 5 Minutes, English, Captions Suggested)

**Target length:** ~3 minutes 30 seconds (max 5:00).  
**Format:** Screen recording of CruDoc (desktop or mobile) + external browser + phone screen (picture-in-picture or spliced clip) showing WhatsApp Business QR scan and patient phone receipt. No voiceover required; add brief on-screen captions at each step.  
**Tag legend:** `[BY HAND]` = manual human action during recording; `[IN-APP]` = automated / UI flow inside CruDoc.

1. **0:00 – 0:20 | Login `[BY HAND]` + `[IN-APP]`**
   - `[BY HAND]` Open CruDoc and sign in with the test clinic-owner account (must have the `omnichannel_messaging` module enabled and `uid == clinicId`).
   - *Suggested caption:* `"1. Clinic owner signs in to CruDoc."`

2. **0:20 – 0:45 | Open Connect WhatsApp (Onboarding or Campaigns -> Reminders) `[IN-APP]`**
   - Either reach the **"Remind patients from your own WhatsApp"** step in Onboarding (`OnboardingFlow`), **or** navigate to **Campaigns -> Reminders** (`RemindersPanel`) and show the **Channels -> WhatsApp** row displaying *"Not connected"*.
   - `[BY HAND]` Click **Connect WhatsApp** to open `ConnectWhatsAppSheet` (shows *"Not connected — Send from your clinic number"*), then click **Connect WhatsApp** again.
   - *Suggested caption:* `"2. Clinic owner opens Channels -> Connect WhatsApp."`

3. **0:45 – 1:15 | Hosted Page & Facebook Login Popup `[IN-APP]` + `[BY HAND]`**
   - CruDoc calls `startWhatsAppConnect`, opens `https://svayatta.in/crudoc/connect-whatsapp?state=<nonce>` in the external browser (`launchUrl`), and shows *"Finish signing in with Facebook in your browser"* inside CruDoc.
   - `[BY HAND]` In the browser, click to launch Meta Embedded Signup (`FB.login` with `config_id: 1717427199950751` and `whatsapp_business_app_onboarding` extras), complete **Facebook Login**, select/create the Business Portfolio, and choose **"Connect your existing WhatsApp Business App"**.
   - *Suggested caption:* `"3. Clinic authenticates via Meta Embedded Signup (Coexistence)."`

4. **1:15 – 1:55 | Coexistence QR Scan on Clinic Phone `[BY HAND]`**
   - Embedded Signup displays the **QR code** for WhatsApp Business App coexistence.
   - `[BY HAND]` On the clinic's phone, open **WhatsApp Business** app -> Linked Devices / Business Platform prompt -> scan the QR code shown in the browser and confirm linking.
   - *Suggested caption:* `"4. Clinic scans the coexistence QR code in the WhatsApp Business app (number stays active on phone)."`

5. **1:55 – 2:20 | Success State `[IN-APP]`**
   - Browser receives `WA_EMBEDDED_SIGNUP` (`waba_id`, `phone_number_id`, `code`), POSTs to `completeWhatsAppConnect`, subscribes the WABA, saves the token in Secret Manager, and shows success.
   - Switch back to CruDoc: `ConnectWhatsAppSheet` automatically updates to the green **Connected** pill with the clinic's `displayPhoneNumber` and `verifiedName` (*"Keep using WhatsApp Business on your phone"*). Close the sheet to show `RemindersPanel` displaying *"Sending from +91..."*.
   - *Suggested caption:* `"5. Connected: CruDoc displays the clinic's verified WhatsApp number."`

6. **2:20 – 2:55 | Send a Campaign / Reminder Message `[BY HAND]` + `[IN-APP]`**
   - `[BY HAND]` Switch from **Reminders** to **Campaigns** and click **New campaign** (desktop) or **+** (mobile).
   - Step 1 (Compose): Enter a clinic notice (e.g., dental check-up camp).
   - Step 2 (Audience & Channels): Select a test patient whose phone is the patient test phone and ensure **WhatsApp Message** is checked.
   - Step 3 (Preview) -> Click publish/send. CruDoc calls `enqueueCampaign`, queueing the `clinic_campaign_v1` template in `whatsapp_outbox`, and `onWhatsAppOutboxQueued` immediately dispatches it via `POST /v23.0/{phoneNumberId}/messages` from the clinic's connected number.
   - *Suggested caption:* `"6. Clinic sends a patient update via WhatsApp from its own connected number."`

7. **2:55 – 3:15 | Message Arriving on Patient Phone `[BY HAND]`**
   - `[BY HAND]` Show the **patient test phone** receiving the WhatsApp message from the **clinic's own WhatsApp Business number/name**, containing the approved template body and *"Reply STOP to opt out of these updates"* / *"Stop promotions"* button.
   - *(Optional, +15s)* Also open the clinic's **WhatsApp Business app** briefly to show the number remains usable on the phone (coexistence).
   - *Suggested caption:* `"7. Patient receives the message from the clinic's own number with one-tap opt-out."`

8. **3:15 – 3:40 | Disconnect Flow `[BY HAND]` + `[IN-APP]`**
   - `[BY HAND]` Return to **Campaigns -> Reminders -> Channels -> WhatsApp -> Manage** in CruDoc, click **Disconnect**, and confirm in the **"Disconnect WhatsApp?"** dialog (*"CruDoc will stop sending reminders and campaigns from your number. Your WhatsApp Business app on your phone is not affected."*).
   - Show `ConnectWhatsAppSheet` and `RemindersPanel` flipping back to **Not connected** (backend `disconnectWhatsApp` destroys all Secret Manager token versions and updates Firestore).
   - *Suggested caption:* `"8. Clinic can disconnect anytime; tokens are revoked without affecting WhatsApp Business on the phone."`

---

## 4. App Review Prerequisites Checklist

| Prerequisite | Status | Details & Action Needed |
|---|---|---|
| **Remove Instagram permission** | **To Do (`CONFIRM:`)** | Remove `instagram_branded_content_ads_brand` (and any other Instagram permission) from the submission; keep ONLY `whatsapp_business_management` and `whatsapp_business_messaging`. |
| **App Live Mode** | **Unknown (`CONFIRM:`)** | Currently only app admins/testers can complete Embedded Signup (`antigravity_whatsapp_connect.md`, 2026-12-06). Check Meta App Dashboard top toggle / App Review requirements (`CONFIRM:` whether App Settings are complete enough to submit from Dev mode or switch to Live mode as Meta requires for your app type). |
| **Privacy Policy URL** | **Not set in code (`CONFIRM:`)** | `CruDoc/lib/core/legal_links.dart` has `kPrivacyPolicyUrl = ''`. Confirm the live URL on `svayatta.in` (stating CruDoc acts as clinic processor, no data sold, DPDP compliance) and ensure it matches Meta App Dashboard -> App Settings -> Basic -> **Privacy Policy URL**. |
| **Terms of Service URL** | **Not set in code (`CONFIRM:`)** | `CruDoc/lib/core/legal_links.dart` has `kTermsUrl = ''`. Confirm live Terms URL if populated in Meta App Settings -> Basic. |
| **Data Deletion URL / Instructions** | **Unknown (`CONFIRM:`)** | No data deletion callback or instructions URL is referenced in the inspected repo. Add a public **User Data Deletion** URL or callback in Meta App Dashboard -> App Settings -> Basic. |
| **App Icon (1024×1024)** | **Unknown (`CONFIRM:`)** | Verify in Meta App Dashboard -> App Settings -> Basic that a 1024×1024 CruDoc app icon is uploaded. |
| **Business Verification Status** | **In review (`CONFIRM:`)** | Reported as *"In review"* under portfolio **Svayatta Intelligence** as of 2026-12-06 (`antigravity_whatsapp_connect.md`). Confirm status is **Verified** (or check whether Meta allows submitting App Review while verification finishes). |
| **Tech Provider Enrollment** | **Started (`CONFIRM:`)** | Reported as *"Tech Provider onboarding started"* as of 2026-12-06; Embedded Signup `config_id` `1717427199950751` ("CruDoc Clinic Signup") is created. Confirm all Tech Provider onboarding steps in Meta App Dashboard -> WhatsApp -> Quickstart / Tech Provider are green. |
| **Hosted Signup Page & Secrets Live** | **Unknown (`CONFIRM:`)** | `completeWhatsAppConnect` requires `WHATSAPP_WEBHOOK_APP_SECRET` (`antigravity_whatsapp_connect.md`) and `https://svayatta.in/crudoc/connect-whatsapp` (in the separate Dzen repo) deployed and reachable with valid SSL. Confirm deployed and tested end-to-end with an admin/tester account before recording. |
| **Webhook Live & Subscribed** | **Live (per brief) (`CONFIRM:`)** | `whatsappWebhook` at `https://whatsappwebhook-3g3sbngmnq-el.a.run.app/` (`asia-south1`). `CONFIRM:` `messages` (and coexistence fields `smb_message_echoes`, `smb_app_state_sync`, `history` if desired) are configured in Meta App Dashboard -> WhatsApp -> Configuration. |
| **Test User / Credentials for Reviewer** | **Unknown (`CONFIRM:`)** | Prepare a dedicated CruDoc clinic-owner test account (with `omnichannel_messaging` module active, `uid == clinicId`, and at least one test patient with a valid phone number). Confirm login method (email/password) and whether Meta reviewer needs a test Facebook/WABA setup note. |
| **Test API Calls Needed** | **Unknown (`CONFIRM:`)** | Before submitting, Meta App Review requires recent successful test calls for each permission in your app. Execute an end-to-end test with an app Admin/Tester account so the backend makes: (1) `GET /v23.0/{phoneNumberId}` + `POST /v23.0/{wabaId}/subscribed_apps` (`whatsapp_business_management`), and (2) `POST /v23.0/{phoneNumberId}/messages` (`whatsapp_business_messaging`). Confirm both show green in Meta App Dashboard -> App Review -> Permissions and Features. |

---

## 5. Reviewer Notes (Paste into Meta App Review "Notes for Reviewer")

> Thank you for reviewing **CruDoc** (Meta App ID `4802097520076129`), a clinic management platform for dental and medical clinics in India. We are requesting Advanced Access for **`whatsapp_business_management`** and **`whatsapp_business_messaging`** only.
>
> **How to test:**
> 1. Sign in to CruDoc using the test clinic owner credentials: Email `[CONFIRM: REVIEWER_EMAIL]` / Password `[CONFIRM: REVIEWER_PASSWORD]`.
> 2. Navigate to **Campaigns -> Reminders** (or the WhatsApp step in clinic onboarding) and under **Channels -> WhatsApp**, click **Connect WhatsApp**.
> 3. CruDoc opens our hosted Embedded Signup page (`https://svayatta.in/crudoc/connect-whatsapp?state=...`) using login configuration `1717427199950751` with Coexistence enabled (`whatsapp_business_app_onboarding`).
> 4. Complete Facebook Login and scan the Coexistence QR code using a WhatsApp Business mobile app on a test device. CruDoc exchanges the OAuth code server-side, verifies the phone metadata (`GET /{phone_number_id}`), and subscribes the WABA (`POST /{waba_id}/subscribed_apps`) without calling `/register`.
> 5. Return to CruDoc to confirm the **Connected** status and clinic phone number appear.
> 6. Navigate to **Campaigns -> New campaign**, compose a short clinic notice, choose a test patient, keep **WhatsApp Message** selected, and send. CruDoc dispatches the approved template via `POST /{phone_number_id}/messages` from the connected clinic number.
> 7. To test disconnection, click **Manage -> Disconnect** in **Campaigns -> Reminders**; CruDoc destroys stored token versions and marks the clinic disconnected without affecting the WhatsApp Business app on the phone.

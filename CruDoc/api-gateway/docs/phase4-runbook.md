# Phase 4: take the vendor keys out of the callers

Phases 1–3 put the gateway in front of every vendor. Phase 4 removes the
keys from everything else, so the gateway is the only place they exist, and
then rotates them, so copies already out there (old app builds, a laptop,
a leaked log) stop working.

**Run this by hand, in order, only after the gateway has been live and
checked.** Deleting a secret or rotating a key can't be undone, and a caller
still using the old key breaks the moment it is rotated. Nothing here is
automated on purpose.

## 0. Before you start

- [ ] The gateway is deployed (README → Deploy) and `/healthz` answers.
- [ ] `node scripts/load-test.mjs` against it shows no errors, and p95 for
      `healthz` under ~150 ms from India.
- [ ] Super Admin → API Gateway shows calls arriving and no unexpected
      `x-gateway-error` responses for a few days.
- [ ] Kill switches tested once: turn one vendor off in Super Admin, see the
      app say so, turn it back on.

## 1. Move every caller (one at a time, each can be undone)

| Caller | Switch on | Undo |
| --- | --- | --- |
| functions | `GATEWAY_URL=<gateway>` in `functions/.env.<project>`, deploy | remove the line, deploy |
| functions-admin | `GATEWAY_URL=<gateway>` in `functions-admin/.env.<project>`, deploy | remove the line, deploy |
| app (Windows, Android) | build with `--dart-define=API_GATEWAY_URL=<gateway>`, ship | ship a build without it |
| Curo (voice-receptionist) | `API_GATEWAY_URL=<gateway>` | unset it |
| webhooks | README → Deploy, step 7 | point the vendor back at the function |

After each one, watch Super Admin → API Gateway for a day.

## 2. Check nothing still goes direct

```
cd CruDoc
node api-gateway/scripts/check-direct-vendor-calls.mjs .
```

It lists vendor secrets still read outside the gateway, and vendor
addresses in files that don't use a gateway client. Known items when this
was written, to finish before step 3:

- **Static map images** (`lib/features/appointments/...visits_model.dart`,
  `home_visit_links.dart`): the Maps key is in the image URL. Either add a
  `places.staticmap` connector and load the image with the user's token, or
  give that one key an Android/Windows app restriction and keep it.
- **`tool/voice_server`**: the PC voice server is replaced by the gateway's
  `/v1/sarvam/stt` and `/v1/sarvam/stt-stream`; retire it once the app uses
  the gateway.
- **`voice-receptionist/app/voice/preflight.py`**: the startup checks call
  Sarvam TTS and Gemini directly; skip or reroute them when
  `API_GATEWAY_URL` is set.
- **`tool/paddle_ocr_test`**: a test tool; leave it or delete it.

## 3. Remove the keys from the callers

Only when step 2 is clean for that vendor.

- [ ] functions: drop the `defineSecret(...)` for each vendor key (and the
      `secrets: [...]` entries that use it), deploy, then
      `firebase functions:secrets:destroy NAME` only for secrets **nothing**
      uses any more (the gateway reads its own copies).
- [ ] functions-admin: same for `SARVAM_AGENTS_API_KEY`.
- [ ] app: remove `GEMINI_API_KEY`, `GOOGLE_MAPS_API_KEY`, the desktop OAuth
      client secret and any other `--dart-define` keys from the build scripts
      and CI. Old builds still carry them, which is why step 4 matters.
- [ ] Curo: remove `GOOGLE_API_KEY` from its environment.

## 4. Rotate every key (each is irreversible for the old key)

For each vendor: create the new key, put it in the gateway's secret, deploy
the gateway, check calls work, **then** revoke the old key.

| Key | Where to make a new one | Gateway secret |
| --- | --- | --- |
| Gemini | Google AI Studio / Cloud Console → Credentials | `GEMINI_API_KEY` |
| Sarvam platform | Sarvam dashboard → API keys | `SARVAM_API_KEY` |
| Sarvam Voice Agents | Sarvam Voice Agents → Settings → API Key | `SARVAM_AGENTS_API_KEY` |
| WhatsApp system user token | Meta Business → System users | `WHATSAPP_ACCESS_TOKEN` |
| WhatsApp app secret | Meta app → Settings → Basic (reset) | `WHATSAPP_APP_SECRET` |
| Google OAuth clients (server, desktop) | Cloud Console → Credentials → reset secret | `GMAIL_OAUTH_CLIENT_SECRET`, `GOOGLE_DESKTOP_OAUTH_CLIENT_SECRET` |
| Google Maps | Cloud Console → Credentials | `GOOGLE_MAPS_API_KEY` |
| ABDM | ABDM sandbox / production portal | `ABDM_CLIENT_SECRET` |
| Webhook secrets (Sarvam, YouPI, ABDM callback) | generate locally (`openssl rand -hex 32`) and set on both sides | `SARVAM_WEBHOOK_SECRET`, `YOUPI_WEBHOOK_SECRET`, `ABDM_CALLBACK_KEY` |

Also rotate the CruDoc voice API key that was once pasted in plain text
(`crudoc_api_key` on the Sarvam agent tools and `VOICE_BOT_API_KEY` in
functions): set the new value in both places, then delete the old one.

## 5. Lock it in

- [ ] Add `node api-gateway/scripts/check-direct-vendor-calls.mjs .` to CI,
      so a new direct call fails the build.
- [ ] Turn App Check on in every app, then `APP_CHECK_MODE=enforce`.
- [ ] Restrict each remaining Google key to the gateway's service account or
      its egress, where Google allows it.

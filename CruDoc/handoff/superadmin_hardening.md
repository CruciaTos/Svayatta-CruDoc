# Super Admin hardening (2026-12-14)

The console (superadmin.svayatta.in on Vercel) is a static Flutter web app. Keys never sit on Vercel: they go through admin callables into Google Secret Manager and cannot be read back. The aim is to make a Super Admin account very hard to take over, and to make any change it makes slow down, need a second person, and raise an alarm the attacker can't silence.

## Problems found
1. `claimSuperAdmin` (functions-admin/src/index.ts) grants role=superAdmin to ANY verified @svayatta.in email, with no allowlist.
2. 2FA is not real: the server sets `isTwoFAVerified=true` on every claim; the TOTP check runs in the browser; the TOTP secret sits in plain text in `users/{uid}.twoFASecret`; the 2FA screen is never reached.
3. No idle timeout, LOCAL persistence, no re-auth before sensitive actions, and disabled admins keep their tokens.
4. Vercel: no CSP, no HSTS; CanvasKit comes from the gstatic CDN.
5. Kill switches, plans, subscriptions, users and system_config are written straight from the client, guarded only by rules that trust the fake 2FA claim.

## Design

### A. Who can be a Super Admin (server)
- Firestore `superAdminAllowlist/{lowercased email}`: `{ addedAt, addedBy, note }`. **No client access at all** (rules `if false`). Only the project owner adds rows, in the Firebase console. This is the root of trust.
- `claimSuperAdmin`: allowlisted + `email_verified` + `users/{uid}.isActive !== false` → sets claims `{ role: "superAdmin", isTwoFAVerified: false }` and nothing else. Not allowlisted → removes any super admin claims, calls `revokeRefreshTokens`, logs a `superadmin_alert` (kind `claim_denied`), throws permission-denied.
- Trigger: when an allowlist doc is deleted, or `users/{uid}.isActive` turns false for a super admin, clear the claims and `revokeRefreshTokens(uid)`.

### B. Real two-factor (server-side TOTP)
- Collection `superAdminMfa/{uid}` (no client access): `{ secretEnc, enrolledAt, lastCounter, failures, lockedUntil }`. `secretEnc` is AES-256-GCM-encrypted with a key held in Secret Manager secret `SUPERADMIN_MFA_KEY` (the function creates it on first use if missing: 32 random bytes).
- Callables (all require an allowlisted, email-verified caller with role=superAdmin):
  - `startMfaEnrollment()`: only when not enrolled. Stores the pending secret and returns the `otpauth://` URI once.
  - `confirmMfaEnrollment({code})`: finishes enrolment.
  - `verifyMfa({code})`: RFC 6238 SHA1 / 6 digits / 30 s, ±1 step. Rejects a counter ≤ `lastCounter` (no replays). After 5 failures, locked for 15 minutes, and a `superadmin_alert` (kind `mfa_lockout`) is logged. On success it sets claims `{ role, isTwoFAVerified: true, mfaAt: <unix s>, mfaExp: <unix s + 8h> }`. The client then refreshes its ID token.
  - `endSuperAdminSession()`: sets isTwoFAVerified false and calls revokeRefreshTokens. Used on sign-out and idle timeout.
  - Re-enrolling (a lost phone) is not self-service: the owner deletes the `superAdminMfa/{uid}` doc in the console.
- Remove the client TOTP (`lib/services/totp.dart` use and `twoFASecret` writes). `claimSuperAdmin` deletes any leftover `users/{uid}.twoFASecret` / `isTwoFAEnabled` fields.

### C. Server helper for every admin callable
`requireSuperAdmin(request, { freshMfaSeconds? })` in functions-admin/src/admin-guard.ts:
- `request.auth` present;
- `token.role === "superAdmin"`, `token.isTwoFAVerified === true` and `token.mfaExp > now`;
- the allowlist doc exists for `token.email`;
- if `freshMfaSeconds` is given, `now - token.mfaAt <= freshMfaSeconds`; otherwise throw `failed-precondition` with message `mfa_required`, so the console prompts for a code and retries.
- Sensitive operations use `freshMfaSeconds: 300`: `setGatewaySecret`, `approveSecretChange`, `migrateLegacyKeys`, `updateGatewayConfig`, `manageDoctorAccount`, `setClinicSeats`, `manageReceptionistLines`, `createDoctor`.
- App Check: every functions-admin callable sets `enforceAppCheck: process.env.ADMIN_ENFORCE_APP_CHECK === "true"`, so it can be switched on once the console's reCAPTCHA Enterprise key is set.
- A simple per-uid rate limit in Firestore `adminRate/{uid}` (no client access): 30 sensitive calls per 10 minutes.

### D. Two-person rule for keys and protections
- With 2 or more allowlisted admins, `setGatewaySecret` adds the value as a **disabled** Secret Manager version. It then creates `pendingSecretChanges/{id}` `{ name, version, requestedBy, requestedAt, expiresAt: +30 min }`. The value is never in Firestore.
- `approveSecretChange({id})`: must come from a different admin with fresh MFA, before it expires. It enables that version, disables the older ones, and bumps `gatewayConfig/global.secretsUpdatedAt` and `secretVersions`.
- `rejectSecretChange({id})`: destroys the version.
- With only one allowlisted admin, the change applies at once but still raises an alert.
- `updateGatewayConfig({doc, patch})` follows the same rule when the patch turns `enforceAppCheck` or `maskingEnabled` OFF. Kill-switching a vendor OFF is immediate, because it is a safety action. Turning a vendor back ON is also immediate.
- Clients can no longer write `gatewayConfig` (rules: read only for super admins; writes go through the callable).

### E. Alarms the attacker can't silence
- Every sensitive callable, claim denial, MFA lockout, secret request/approval and protection change writes one structured log line: `console.log(JSON.stringify({ kind: "superadmin_alert", event, actorEmail, target, at }))`. Never values.
- The console also shows an "Activity" list from `adminEvents` (server-written, client read-only).
- The owner creates a Cloud Monitoring log-based alert (command in functions-admin/README_SECURITY.md) that emails every super admin. It lives outside Firestore and the console, so a hijacked console can't turn it off.

### F. Firestore rules
- `isSuperAdmin()` = signed in && role == superAdmin && isTwoFAVerified == true && `request.auth.token.mfaExp > request.time.toMillis() / 1000` && `exists(/databases/$(database)/documents/superAdminAllowlist/$(request.auth.token.email.lower()))`.
- `superAdminAllowlist`, `superAdminMfa`, `adminRate`, `pendingSecretChanges` (read allowed for super admins), `adminEvents` (read for super admins): no client writes.
- `gatewayConfig`: read for super admins only; no client write.
- `users/{uid}`: a super admin update/create may not set `role` to `superAdmin` or touch `twoFASecret`.
- `audit_logs`: unchanged (append-only).

### G. Console (CrudocSuper-admin)
- Sign-in: email link → `claimSuperAdmin` → if not enrolled, an enrolment screen (QR from the otpauth URI plus the text secret) → `verifyMfa` → refresh the token → app. Always ask for the code at each sign-in.
- `setPersistence(Persistence.SESSION)`: closing the tab signs out.
- Idle timeout of 15 minutes (pointer/keyboard activity) → `endSuperAdminSession` + sign-out. A hard cap of 8 h follows `mfaExp`.
- Sensitive actions catch `mfa_required` → a code dialog → `verifyMfa` → retry once.
- Gateway kill switches and toggles go through `updateGatewayConfig`. Secret saves show "Waiting for a second admin" when pending. A "Pending approvals" list has Approve/Reject buttons.
- App Check: `firebase_app_check` with `ReCaptchaEnterpriseProvider(String.fromEnvironment('APP_CHECK_RECAPTCHA_KEY'))`, activated only when that key is set.

### H. Vercel / web
- `web/vercel.json` headers:
  - strict CSP (`default-src 'self'`; script-src self, 'wasm-unsafe-eval' and the reCAPTCHA hosts; connect-src the Firebase/Google API hosts and api.svayatta.in; frame-src reCAPTCHA plus the Firebase auth domain; `frame-ancestors 'none'`; `object-src 'none'`; `base-uri 'self'`; `form-action 'self'`);
  - HSTS with 2-year max-age, includeSubDomains and preload;
  - COOP `same-origin`, CORP `same-origin`;
  - a Permissions-Policy that turns off camera, mic and geolocation.
- Build with `flutter build web --release --no-web-resources-cdn` so CanvasKit is self-hosted (script `tool/build_web.ps1`).

### I. Owner-only steps (can't be done in code)
1. Add each real Super Admin email to `superAdminAllowlist` in the Firebase console.
2. Use hardware-key or app-based 2FA on each @svayatta.in Google Workspace mailbox, because the email link is the first factor.
3. Vercel: account 2FA, only owners on the team, Deployment Protection on previews, deploy from Git only.
4. Domain: registrar lock, DNSSEC, and a CAA record allowing only the CAs Vercel uses.
5. Create the reCAPTCHA Enterprise key, set `ADMIN_ENFORCE_APP_CHECK=true`, and turn on App Check enforcement for functions-admin.
6. Create the log-based email alert.
7. IAM: only the functions-admin service account may add secret versions; no human user holds Secret Manager roles day to day.

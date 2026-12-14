/**
 * Everything taken from DigiLocker's side, in one place.
 *
 * Source: "Requester - Meri Pehchaan API Specification" v2.4 (9 Sep 2026),
 * https://cdn.apisetu.gov.in/portal/assets/Requester-MeriPehchaan-APISpecificationv2.4.pdf
 *
 * Check these again against the partner portal once the application is
 * approved; none has been tried with real credentials.
 */
const BASE = "https://digilocker.meripehchaan.gov.in/public/oauth2/1";

export const DIGILOCKER = {
  authorizeUrl: `${BASE}/authorize`,
  // The spec also lists /oauth2/2/token, the OpenID Connect form. We read the
  // profile from userUrl, so no id_token (and no "openid" scope) is needed.
  tokenUrl: `${BASE}/token`,
  userUrl: `${BASE}/user`,
  revokeUrl: `${BASE}/revoke`,
  // Both are required and shown to the user on the consent screen; letters,
  // digits, spaces and underscores only. v2.3 allowed only kyc, verification,
  // compliance, availing_services or educational for purpose, so it stays
  // one of those.
  purpose: "availing_services",
  serviceName: "CruDoc patient registration",
};

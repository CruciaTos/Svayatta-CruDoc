/**
 * Who is calling, and may they call this operation?
 *
 *   App users      Authorization: Bearer <Firebase ID token>
 *                  X-Firebase-AppCheck: <App Check token>
 *                  X-Clinic-Id: <clinic they act for> (optional; defaults to
 *                  their profile's clinic, else their own uid)
 *   Super Admins   a Firebase ID token with role "superAdmin" and 2FA done
 *   Our backends   Authorization: Bearer <Google service-account ID token>
 *                  whose audience is the gateway's URL and whose email is
 *                  on GATEWAY_SERVICE_ACCOUNTS. No shared keys.
 *
 * Membership follows firestore.rules: a clinic's id is its owner's uid; other
 * doctors and staff are clinics/{clinicId}/members/{uid} with active == true.
 */
import {CallerKind, OperationPolicy} from "./policy";
import {forbidden, unauthenticated} from "./errors";

export type AppCheckResult = "valid" | "missing" | "invalid" | "skipped";
export type AppCheckMode = "off" | "monitor" | "enforce";

export interface Caller {
  kind: CallerKind;
  /** Firebase uid, or the service account's email. */
  uid: string;
  clinicId: string | null;
  appCheck: AppCheckResult;
}

export interface Membership {
  active: boolean;
  roleId?: string;
  perms?: string[];
}

export interface AuthDeps {
  verifyFirebaseToken(token: string): Promise<{uid: string; claims: Record<string, unknown>}>;
  /** Checks signature, expiry and that the audience is this gateway. */
  verifyServiceToken(token: string): Promise<{email: string}>;
  verifyAppCheck(token: string): Promise<void>;
  membership(clinicId: string, uid: string): Promise<Membership | null>;
  /** The clinic on the user's profile (users/{uid}.clinicId), if any. */
  userClinicId(uid: string): Promise<string | null>;
  allowedServiceAccounts: string[];
  appCheckMode: AppCheckMode;
  /** True when Super Admin has switched enforcement on (gatewayConfig/global); only ever tightens appCheckMode. */
  forceAppCheck?: () => boolean;
}

export interface Credentials {
  authorization?: string;
  appCheck?: string;
  clinicId?: string;
}

/** Permissions that open patient records; the admin role needs the owner's grant. */
const CLINICAL_PERMS = new Set(["clinical.view", "clinical.edit"]);

const FIREBASE_ISSUER = "https://securetoken.google.com/";
const GOOGLE_ISSUERS = new Set(["https://accounts.google.com", "accounts.google.com"]);

/** Reads a JWT's issuer without trusting it, only to pick the verifier. */
function issuerOf(token: string): string {
  const part = token.split(".")[1];
  if (!part) return "";
  try {
    const payload = JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
    return typeof payload.iss === "string" ? payload.iss : "";
  } catch {
    return "";
  }
}

function bearer(header: string | undefined): string {
  const m = /^Bearer\s+(.+)$/i.exec(header ?? "");
  return m ? m[1].trim() : "";
}

function cleanId(value: string | undefined): string | null {
  const v = (value ?? "").trim();
  // Firestore document ids: no slashes, sensible length.
  return v && v.length <= 128 && !v.includes("/") ? v : null;
}

export class Authenticator {
  private cache = new Map<string, {value: Membership | null; until: number}>();

  constructor(private deps: AuthDeps, private now: () => number = Date.now) {}

  async authenticate(creds: Credentials, policy: OperationPolicy): Promise<Caller> {
    const token = bearer(creds.authorization);
    if (!token) throw unauthenticated();
    const iss = issuerOf(token);

    let caller: Caller;
    if (iss.startsWith(FIREBASE_ISSUER)) {
      caller = await this.firebaseCaller(token, creds, policy);
    } else if (GOOGLE_ISSUERS.has(iss)) {
      caller = await this.serviceCaller(token, creds);
    } else {
      throw unauthenticated("Unrecognised sign-in token.");
    }

    if (!policy.callers.includes(caller.kind)) {
      throw forbidden(`${policy.vendor} ${policy.op} can't be called by ${caller.kind} callers.`);
    }
    return caller;
  }

  private async firebaseCaller(token: string, creds: Credentials, policy: OperationPolicy): Promise<Caller> {
    let decoded: {uid: string; claims: Record<string, unknown>};
    try {
      decoded = await this.deps.verifyFirebaseToken(token);
    } catch {
      throw unauthenticated("Your sign-in has expired. Sign in again.");
    }
    const appCheck = await this.checkAppCheck(creds.appCheck);
    const {uid, claims} = decoded;

    if (claims.role === "superAdmin") {
      if (claims.isTwoFAVerified !== true) throw forbidden("Finish two-factor sign-in first.");
      return {kind: "superAdmin", uid, clinicId: cleanId(creds.clinicId), appCheck};
    }

    const clinicId = cleanId(creds.clinicId) ?? (await this.deps.userClinicId(uid)) ?? uid;
    await this.checkMember(clinicId, uid, policy.perm, claims);
    return {kind: "user", uid, clinicId, appCheck};
  }

  private async serviceCaller(token: string, creds: Credentials): Promise<Caller> {
    let email: string;
    try {
      ({email} = await this.deps.verifyServiceToken(token));
    } catch {
      throw unauthenticated("Service token was not accepted.");
    }
    if (!this.deps.allowedServiceAccounts.includes(email)) {
      throw forbidden(`${email} is not allowed to use the gateway.`);
    }
    // Backends act for whichever clinic they say; they are trusted callers.
    return {kind: "service", uid: email, clinicId: cleanId(creds.clinicId), appCheck: "skipped"};
  }

  private async checkAppCheck(token: string | undefined): Promise<AppCheckResult> {
    const mode: AppCheckMode = this.deps.forceAppCheck?.() ? "enforce" : this.deps.appCheckMode;
    if (mode === "off") return "skipped";
    let result: AppCheckResult;
    if (!token) {
      result = "missing";
    } else {
      try {
        await this.deps.verifyAppCheck(token);
        result = "valid";
      } catch {
        result = "invalid";
      }
    }
    if (mode === "enforce" && result !== "valid") {
      throw forbidden("This app could not be verified (App Check). Update the app and try again.");
    }
    return result;
  }

  private async checkMember(
    clinicId: string,
    uid: string,
    perm: string,
    claims: Record<string, unknown>,
  ): Promise<void> {
    if (uid === clinicId) {
      // The owner: everything, except clinical records for a manager who
      // set the clinic up as "I manage the clinic".
      if (CLINICAL_PERMS.has(perm) && claims.nonClinicalOwner === true) {
        throw forbidden("Clinic managers can't open medical records.");
      }
      return;
    }
    const m = await this.cachedMembership(clinicId, uid);
    if (!m || m.active !== true) throw forbidden("You're not an active member of this clinic.");
    if (perm === "member") return;
    if (m.roleId === "admin" && !CLINICAL_PERMS.has(perm)) return;
    if ((m.perms ?? []).includes(perm)) return;
    throw forbidden(`Your clinic role doesn't include "${perm}".`);
  }

  /** Membership is re-read at most every 30 s, so a removed member loses access quickly. */
  private async cachedMembership(clinicId: string, uid: string): Promise<Membership | null> {
    const key = `${clinicId}/${uid}`;
    const hit = this.cache.get(key);
    if (hit && hit.until > this.now()) return hit.value;
    const value = await this.deps.membership(clinicId, uid);
    this.cache.set(key, {value, until: this.now() + 30_000});
    if (this.cache.size > 10_000) this.cache.clear();
    return value;
  }
}

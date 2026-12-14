import type { FastifyRequest } from "fastify";
import type { Firestore } from "firebase-admin/firestore";
import type { Auth } from "firebase-admin/auth";
import type { AppCheck } from "firebase-admin/app-check";
import { OAuth2Client } from "google-auth-library";
import type { ConfigStore } from "./config";
import { GatewayError } from "./errors";

export type CallerKind = "user" | "backend";

export interface CallerIdentity {
  kind: CallerKind;
  uid: string;
  clinicId?: string;
}

export interface AuthVerifierDeps {
  verifyFirebaseIdToken(token: string): Promise<{ uid: string }>;
  verifyAppCheckToken(token: string): Promise<void>;
  verifyGoogleIdToken(token: string, audience: string): Promise<{ email?: string; email_verified?: boolean }>;
  isClinicMember(clinicId: string, uid: string): Promise<boolean>;
}

const CLINIC_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

/** Extracts the unverified `iss` claim from a JWT to route between Firebase and Google SA verifiers. */
function peekJwtIssuer(token: string): string {
  const parts = token.split(".");
  if (parts.length !== 3) return "";
  try {
    const json = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8")) as {
      iss?: unknown;
    };
    return typeof json.iss === "string" ? json.iss : "";
  } catch {
    return "";
  }
}

export function createFirebaseAuthDeps(opts: {
  auth: Auth;
  appCheck: AppCheck;
  db: Firestore;
  oauthClient?: OAuth2Client;
}): AuthVerifierDeps {
  const oauth = opts.oauthClient ?? new OAuth2Client();
  return {
    async verifyFirebaseIdToken(token: string) {
      const decoded = await opts.auth.verifyIdToken(token);
      return { uid: decoded.uid };
    },
    async verifyAppCheckToken(token: string) {
      await opts.appCheck.verifyToken(token);
    },
    async verifyGoogleIdToken(token: string, audience: string) {
      const ticket = await oauth.verifyIdToken({ idToken: token, audience });
      const payload = ticket.getPayload();
      return {
        email: payload?.email,
        email_verified: payload?.email_verified,
      };
    },
    async isClinicMember(clinicId: string, uid: string) {
      if (uid === clinicId) return true;
      const snap = await opts.db
        .collection("clinics")
        .doc(clinicId)
        .collection("members")
        .doc(uid)
        .get();
      if (!snap.exists) return false;
      const data = snap.data() || {};
      if (data.status === "active") return true;
      if (data.status === undefined && data.active === true) return true;
      return false;
    },
  };
}

export class Authenticator {
  private readonly audience: string;
  private readonly allowedSAs: Set<string>;

  constructor(
    private readonly deps: AuthVerifierDeps,
    private readonly config: ConfigStore,
    opts?: { audience?: string; backendServiceAccounts?: string },
  ) {
    this.audience = (
      opts?.audience ??
      process.env.GATEWAY_AUDIENCE ??
      "https://api.svayatta.in"
    ).trim();
    const rawSAs =
      opts?.backendServiceAccounts ?? process.env.BACKEND_SERVICE_ACCOUNTS ?? "";
    this.allowedSAs = new Set(
      rawSAs
        .split(",")
        .map((s) => s.trim().toLowerCase())
        .filter(Boolean),
    );
  }

  async authenticate(
    req: FastifyRequest,
    allow: readonly CallerKind[],
  ): Promise<CallerIdentity> {
    const authHeader = req.headers.authorization;
    if (typeof authHeader !== "string" || !authHeader.startsWith("Bearer ")) {
      throw new GatewayError("unauthenticated", "Missing Bearer token.", false);
    }
    const token = authHeader.slice(7).trim();
    if (!token) {
      throw new GatewayError("unauthenticated", "Missing Bearer token.", false);
    }

    const rawClinicId = req.headers["x-clinic-id"];
    let clinicId: string | undefined;
    if (typeof rawClinicId === "string" && rawClinicId.trim().length > 0) {
      const trimmed = rawClinicId.trim();
      if (!CLINIC_ID_RE.test(trimmed)) {
        throw new GatewayError("bad_request", "Invalid X-Clinic-Id header.", false);
      }
      clinicId = trimmed;
    }

    const iss = peekJwtIssuer(token);
    let caller: CallerIdentity;

    if (iss === "https://accounts.google.com" || iss === "accounts.google.com") {
      let payload: { email?: string; email_verified?: boolean };
      try {
        payload = await this.deps.verifyGoogleIdToken(token, this.audience);
      } catch {
        throw new GatewayError("unauthenticated", "Invalid service-account token.", false);
      }
      const email = (payload.email || "").trim().toLowerCase();
      if (!email || payload.email_verified === false) {
        throw new GatewayError("unauthenticated", "Service-account token lacks verified email.", false);
      }
      if (!this.allowedSAs.has(email)) {
        throw new GatewayError("forbidden", "Service account is not allowlisted.", false);
      }
      caller = { kind: "backend", uid: email, clinicId };
    } else {
      // Firebase ID token path
      let decoded: { uid: string };
      try {
        decoded = await this.deps.verifyFirebaseIdToken(token);
      } catch {
        throw new GatewayError("unauthenticated", "Invalid Firebase ID token.", false);
      }

      if (this.config.getGlobal().enforceAppCheck) {
        const appCheckHeader = req.headers["x-firebase-appcheck"];
        const appCheckToken =
          typeof appCheckHeader === "string" ? appCheckHeader.trim() : "";
        if (!appCheckToken) {
          throw new GatewayError("unauthenticated", "Missing App Check token.", false);
        }
        try {
          await this.deps.verifyAppCheckToken(appCheckToken);
        } catch {
          throw new GatewayError("unauthenticated", "Invalid App Check token.", false);
        }
      }

      caller = { kind: "user", uid: decoded.uid, clinicId };
    }

    if (!allow.includes(caller.kind)) {
      throw new GatewayError("forbidden", "Caller kind is not allowed on this route.", false);
    }

    if (caller.kind === "user" && clinicId) {
      const ok = await this.deps.isClinicMember(clinicId, caller.uid);
      if (!ok) {
        throw new GatewayError("forbidden", "Not an active member of this clinic.", false);
      }
    }

    return caller;
  }
}

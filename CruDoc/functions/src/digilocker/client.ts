import {callGateway, GatewayError, gatewayEnabled} from "../gateway";
import {DIGILOCKER} from "./config";
import {AppConfig} from "./store";

/**
 * The DigiLocker calls made after the patient consents. Nothing they return
 * is logged: the replies carry personal details.
 */

const TIMEOUT_MS = 10000;
const MAX_NAME = 100;
const GENDERS: Record<string, Profile["gender"]> = {
  M: "Male",
  F: "Female",
  T: "Other",
};

export interface Tokens {
  accessToken: string;
  refreshToken?: string;
}

/** All of the patient's details we keep. */
export interface Profile {
  name: string;
  dob: string;
  gender: "Male" | "Female" | "Other";
  phone?: string;
}

async function call(
  step: string,
  url: string,
  init: RequestInit,
): Promise<Record<string, unknown>> {
  const res = await fetch(url, {
    ...init,
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  const body = ((await res.json().catch(() => null)) ?? {}) as
    Record<string, unknown>;
  if (!res.ok) {
    const code = /^[a-z_]{1,40}$/.exec(String(body.error ?? ""))?.[0] ?? "";
    throw new Error(`${step} refused: ${res.status} ${code}`);
  }
  return body;
}

export async function exchangeCode(
  config: AppConfig,
  code: string,
  verifier: string,
): Promise<Tokens> {
  let body: Record<string, unknown>;
  if (gatewayEnabled()) {
    try {
      body = await callGateway<Record<string, unknown>>("/v1/digilocker/call", {
        operation: "exchangeCode",
        body: {
          code,
          grant_type: "authorization_code",
          redirect_uri: config.redirectUri,
          code_verifier: verifier,
        },
      }, {signal: AbortSignal.timeout(TIMEOUT_MS)});
    } catch (err) {
      if (err instanceof GatewayError) {
        const errCode = /^[a-z_]{1,40}$/.exec(err.error)?.[0] ?? "";
        throw new Error(`token refused: ${err.status} ${errCode}`);
      }
      throw err;
    }
  } else {
    body = await call("token", DIGILOCKER.tokenUrl, {
      method: "POST",
      headers: {"Content-Type": "application/x-www-form-urlencoded"},
      body: new URLSearchParams({
        code,
        grant_type: "authorization_code",
        client_id: config.clientId,
        client_secret: config.clientSecret,
        redirect_uri: config.redirectUri,
        code_verifier: verifier,
      }).toString(),
    });
  }
  if (typeof body.access_token !== "string" || !body.access_token) {
    throw new Error("token reply had no access token");
  }
  return {
    accessToken: body.access_token,
    refreshToken: typeof body.refresh_token === "string" ?
      body.refresh_token : undefined,
  };
}

export async function readUser(tokens: Tokens): Promise<Record<string, unknown>> {
  if (gatewayEnabled()) {
    try {
      return await callGateway<Record<string, unknown>>("/v1/digilocker/call", {
        operation: "readUser",
        body: {access_token: tokens.accessToken},
      }, {signal: AbortSignal.timeout(TIMEOUT_MS)});
    } catch (err) {
      if (err instanceof GatewayError) {
        const errCode = /^[a-z_]{1,40}$/.exec(err.error)?.[0] ?? "";
        throw new Error(`user refused: ${err.status} ${errCode}`);
      }
      throw err;
    }
  }
  return call("user", DIGILOCKER.userUrl, {
    method: "GET",
    headers: {"Authorization": `Bearer ${tokens.accessToken}`},
  });
}

/** Ends our access. Best effort: the tokens are dropped either way. */
export async function revokeTokens(
  config: AppConfig,
  tokens: Tokens,
): Promise<void> {
  if (gatewayEnabled()) {
    const revokeViaGateway = async (token: string, hint: string) => {
      try {
        await callGateway("/v1/digilocker/call", {
          operation: "revokeTokens",
          body: {token, token_type_hint: hint},
        }, {signal: AbortSignal.timeout(TIMEOUT_MS)});
      } catch (_) {
        console.warn("[DigiLocker] could not revoke a token");
      }
    };
    await Promise.all([
      revokeViaGateway(tokens.accessToken, "access_token"),
      ...(tokens.refreshToken ?
        [revokeViaGateway(tokens.refreshToken, "refresh_token")] : []),
    ]);
    return;
  }
  const basic = Buffer.from(`${config.clientId}:${config.clientSecret}`)
    .toString("base64");
  const revoke = async (token: string, hint: string) => {
    try {
      await fetch(DIGILOCKER.revokeUrl, {
        method: "POST",
        headers: {
          "Authorization": `Basic ${basic}`,
          "Content-Type": "application/x-www-form-urlencoded",
        },
        body: new URLSearchParams({token, token_type_hint: hint}).toString(),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch (_) {
      console.warn("[DigiLocker] could not revoke a token");
    }
  };
  await Promise.all([
    revoke(tokens.accessToken, "access_token"),
    ...(tokens.refreshToken ?
      [revoke(tokens.refreshToken, "refresh_token")] : []),
  ]);
}

/** "31121970" -> "1970-12-31"; null when it is not a date of birth. */
function isoDate(value: unknown): string | null {
  const m = /^(\d{2})[-/]?(\d{2})[-/]?(\d{4})$/.exec(String(value ?? ""));
  if (!m) return null;
  const iso = `${m[3]}-${m[2]}-${m[1]}`;
  const date = new Date(`${iso}T00:00:00Z`);
  if (Number.isNaN(date.getTime()) || date.toISOString().slice(0, 10) !== iso) {
    return null;
  }
  return Number(m[3]) >= 1900 && date.getTime() <= Date.now() ? iso : null;
}

/**
 * Picks the four fields out of the user reply, and nothing else from it
 * (it also carries a photo, email, DigiLocker id and eAadhaar flag).
 */
export function toProfile(user: Record<string, unknown>): Profile | null {
  const name = typeof user.name === "string" ?
    user.name.replace(/\s+/g, " ").trim().slice(0, MAX_NAME) : "";
  const dob = isoDate(user.dob);
  const gender = GENDERS[String(user.gender ?? "").toUpperCase()];
  if (!name || !dob || !gender) return null;
  const mobile = /^(?:\+?91)?([6-9]\d{9})$/.exec(
    String(user.mobile ?? "").replace(/[\s-]/g, ""),
  );
  return {name, dob, gender, ...(mobile ? {phone: mobile[1]} : {})};
}

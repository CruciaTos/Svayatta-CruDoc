import {test} from "node:test";
import assert from "node:assert/strict";

import {BACKEND, FetchCall, MEMBER, makeApp} from "./helpers";

const ok = (body: unknown = {}, status = 200) =>
  async () => new Response(JSON.stringify(body), {status, headers: {"content-type": "application/json"}});

const VERIFIER = "v".repeat(43);

function relay(token: string, name: string, opts: {
  method?: string; body?: string; auth?: string; headers?: Record<string, string>;
} = {}) {
  return {
    method: "POST" as const,
    url: `/v1/relay/${name}`,
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": "application/x-www-form-urlencoded",
      ...(opts.method ? {"x-relay-method": opts.method} : {}),
      ...(opts.auth ? {"x-vendor-authorization": opts.auth} : {}),
      ...(opts.headers ?? {}),
    },
    payload: opts.body ?? "",
  };
}

const hdr = (c: FetchCall, name: string) => (c.init.headers as Record<string, string>)[name];
const form = (c: FetchCall) => new URLSearchParams(Buffer.from(c.init.body as Uint8Array).toString());

const exchange = (extra = "") => `code=abc123&redirect_uri=${encodeURIComponent("https://app.test/digilocker/callback")}` +
  `&code_verifier=${VERIFIER}${extra}`;

test("digilocker token: our client id and secret are added; anything extra the caller sent is dropped", async () => {
  const {app, calls} = await makeApp({fetch: ok({access_token: "at", refresh_token: "rt"})});
  const res = await app.inject(relay(BACKEND, "digilocker.token", {
    body: exchange("&client_secret=forged&client_id=forged&grant_type=password&scope=everything"),
  }));
  assert.equal(res.statusCode, 200);
  assert.equal(res.json().access_token, "at");
  assert.equal(calls[0].url, "https://digilocker.meripehchaan.gov.in/public/oauth2/1/token");
  const f = form(calls[0]);
  assert.equal(f.get("client_id"), "dl-client");
  assert.equal(f.get("client_secret"), "dl-secret");
  assert.equal(f.get("grant_type"), "authorization_code");
  assert.equal(f.get("code"), "abc123");
  assert.equal(f.get("code_verifier"), VERIFIER);
  assert.equal(f.get("scope"), null);
  assert.equal(hdr(calls[0], "content-type"), "application/x-www-form-urlencoded");
});

test("digilocker token: needs a code, a PKCE verifier and a redirect; app users and strangers are refused", async () => {
  const {app, calls} = await makeApp({fetch: ok()});
  for (const body of [
    "", "code=abc", `code=abc&code_verifier=${VERIFIER}`,
    `code=abc&code_verifier=short&redirect_uri=${encodeURIComponent("https://app.test/cb")}`,
    `code=a b&code_verifier=${VERIFIER}&redirect_uri=${encodeURIComponent("https://app.test/cb")}`,
    `code=abc&code_verifier=${VERIFIER}&redirect_uri=${encodeURIComponent("javascript:alert(1)")}`,
  ]) {
    const res = await app.inject(relay(BACKEND, "digilocker.token", {body}));
    assert.equal(res.statusCode, 400, body);
  }
  assert.equal((await app.inject(relay(MEMBER, "digilocker.token", {body: exchange()}))).statusCode, 403);
  assert.equal((await app.inject({method: "POST", url: "/v1/relay/digilocker.token", payload: exchange(),
    headers: {"content-type": "application/x-www-form-urlencoded"}})).statusCode, 401);
  assert.equal(calls.length, 0);
});

test("digilocker revoke: signed in with our client id and secret as Basic auth", async () => {
  const {app, calls} = await makeApp({fetch: ok({})});
  let res = await app.inject(relay(BACKEND, "digilocker.revoke", {body: "token=at-123&token_type_hint=refresh_token"}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://digilocker.meripehchaan.gov.in/public/oauth2/1/revoke");
  assert.equal(hdr(calls[0], "Authorization"), "Basic " + Buffer.from("dl-client:dl-secret").toString("base64"));
  assert.equal(form(calls[0]).get("token"), "at-123");
  assert.equal(form(calls[0]).get("token_type_hint"), "refresh_token");

  await app.inject(relay(BACKEND, "digilocker.revoke", {body: "token=at-123"}));
  assert.equal(form(calls[1]).get("token_type_hint"), "access_token");

  res = await app.inject(relay(BACKEND, "digilocker.revoke", {body: "token=at&token_type_hint=anything"}));
  assert.equal(res.statusCode, 400);
  res = await app.inject(relay(BACKEND, "digilocker.revoke", {body: ""}));
  assert.equal(res.statusCode, 400);
});

test("digilocker user: the patient's own token goes through; ours never does", async () => {
  const {app, calls} = await makeApp({fetch: ok({name: "A Patient", dob: "31121970", gender: "F"})});
  let res = await app.inject(relay(BACKEND, "digilocker.user", {method: "GET"}));
  assert.equal(res.statusCode, 400, "needs the patient's token");
  res = await app.inject(relay(BACKEND, "digilocker.user", {method: "GET", auth: "Basic abc"}));
  assert.equal(res.statusCode, 400, "must be a bearer token");

  res = await app.inject(relay(BACKEND, "digilocker.user", {method: "GET", auth: "Bearer patient-token"}));
  assert.equal(res.statusCode, 200);
  assert.equal(res.json().name, "A Patient");
  assert.equal(calls[0].url, "https://digilocker.meripehchaan.gov.in/public/oauth2/1/user");
  assert.equal(hdr(calls[0], "authorization"), "Bearer patient-token");
  assert.equal(calls[0].init.body, undefined);
  assert.ok(!JSON.stringify(calls[0].init.headers).includes("dl-secret"));
  res = await app.inject(relay(BACKEND, "digilocker.user", {method: "POST", auth: "Bearer t"}));
  assert.equal(res.statusCode, 400, "GET only");
});

test("digilocker: the kill switch, and no patient data or secret in the audit record", async () => {
  const {app, calls, switches, audit} = await makeApp({fetch: ok({name: "A Patient", mobile: "9800000000"})});
  await app.inject(relay(BACKEND, "digilocker.user", {method: "GET", auth: "Bearer patient-token",
    headers: {"x-clinic-id": "clinicA"}}));
  const blob = JSON.stringify(audit.records);
  assert.ok(!blob.includes("A Patient") && !blob.includes("9800000000") && !blob.includes("patient-token") &&
    !blob.includes("dl-secret"));
  assert.equal(audit.records[0].vendor, "digilocker");
  assert.equal(audit.records[0].clinicId, "clinicA");

  switches.set({vendors: {digilocker: {enabled: false}}});
  for (const [name, method] of [["digilocker.token", "POST"], ["digilocker.revoke", "POST"], ["digilocker.user", "GET"]]) {
    const res = await app.inject(relay(BACKEND, name, {method, body: exchange(), auth: "Bearer t"}));
    assert.equal(res.statusCode, 503, name);
  }
  assert.equal(calls.length, 1);
});

test("digilocker: without our credentials on the gateway it says so instead of calling out", async () => {
  const {app, calls, deps} = await makeApp({fetch: ok()});
  deps.vendors.digilocker.clientSecret = "";
  const res = await app.inject(relay(BACKEND, "digilocker.token", {body: exchange()}));
  assert.equal(res.statusCode, 503);
  assert.equal(res.json().error, "not_configured");
  assert.equal(calls.length, 0);
});

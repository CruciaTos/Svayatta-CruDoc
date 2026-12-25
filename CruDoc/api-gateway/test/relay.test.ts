import {test} from "node:test";
import assert from "node:assert/strict";

import {AbdmSession} from "../src/connectors";
import {BACKEND, FetchCall, MEMBER, OWNER, makeApp} from "./helpers";

const ok = (body: unknown = {ok: true}, status = 200) =>
  async () => new Response(JSON.stringify(body), {status, headers: {"content-type": "application/json"}});

function relay(token: string, name: string, opts: {
  method?: string; params?: Record<string, unknown>; body?: string; type?: string;
  headers?: Record<string, string>;
} = {}) {
  return {
    method: "POST" as const,
    url: `/v1/relay/${name}`,
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": opts.type ?? "application/json",
      ...(opts.method ? {"x-relay-method": opts.method} : {}),
      ...(opts.params ? {"x-relay-params": JSON.stringify(opts.params)} : {}),
      ...(opts.headers ?? {}),
    },
    payload: opts.body ?? "",
  };
}

const hdr = (c: FetchCall, name: string) => (c.init.headers as Record<string, string>)[name];

test("whatsapp: the shared number, or a clinic's own, with the token added by the gateway", async () => {
  const {app, calls} = await makeApp({fetch: ok({messages: [{id: "wamid.1"}]})});
  const message = JSON.stringify({messaging_product: "whatsapp", to: "919800000000", type: "text"});

  let res = await app.inject(relay(BACKEND, "whatsapp.messages", {body: message}));
  assert.equal(res.statusCode, 200);
  assert.equal(res.json().messages[0].id, "wamid.1");
  assert.equal(calls[0].url, "https://graph.facebook.com/v23.0/1111111111/messages");
  assert.equal(hdr(calls[0], "Authorization"), "Bearer wa-shared-token");
  assert.equal(Buffer.from(calls[0].init.body as Uint8Array).toString(), message, "body passed on byte for byte");

  res = await app.inject(relay(BACKEND, "whatsapp.messages", {body: message, params: {tenant: "clinicA"}}));
  assert.equal(calls[1].url, "https://graph.facebook.com/v23.0/2222222222/messages");
  assert.equal(hdr(calls[1], "Authorization"), "Bearer wa-clinicA-token");

  // Found by the clinic's own number, as the functions send it.
  res = await app.inject(relay(BACKEND, "whatsapp.messages", {body: message, params: {phoneNumberId: "2222222222"}}));
  assert.equal(hdr(calls[2], "Authorization"), "Bearer wa-clinicA-token");
  res = await app.inject(relay(BACKEND, "whatsapp.messages", {body: message, params: {phoneNumberId: "1111111111"}}));
  assert.equal(hdr(calls[3], "Authorization"), "Bearer wa-shared-token");
});

test("whatsapp: app users can't send; the vendor's own error comes back unchanged", async () => {
  const {app, calls} = await makeApp({fetch: ok({error: {code: 131026, message: "undeliverable"}}, 400)});
  let res = await app.inject(relay(OWNER, "whatsapp.messages", {body: "{}"}));
  assert.equal(res.statusCode, 403);
  assert.equal(res.headers["x-gateway-error"], "1");
  assert.equal(calls.length, 0);

  res = await app.inject(relay(BACKEND, "whatsapp.messages", {body: "{}"}));
  assert.equal(res.statusCode, 400);
  assert.equal(res.json().error.code, 131026, "send.ts reads Meta's error code");
  assert.equal(res.headers["x-gateway-error"], undefined);
});

test("whatsapp connect: our app secret is added to the code exchange; the graph path is pinned", async () => {
  const {app, calls} = await makeApp({fetch: ok({access_token: "clinic-token"})});
  await app.inject(relay(BACKEND, "whatsapp.oauth-token", {body: JSON.stringify({client_id: "1", code: "c", client_secret: "forged"})}));
  assert.deepEqual(JSON.parse(Buffer.from(calls[0].init.body as Uint8Array).toString()),
    {client_id: "1", code: "c", client_secret: "meta-app-secret"});

  let res = await app.inject(relay(BACKEND, "whatsapp.graph", {method: "GET",
    params: {path: "/123456789", fields: "display_phone_number,status"},
    headers: {"x-vendor-authorization": "Bearer clinic-token"}}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[1].url, "https://graph.facebook.com/v23.0/123456789?fields=display_phone_number%2Cstatus");
  assert.equal(hdr(calls[1], "authorization"), "Bearer clinic-token");

  for (const bad of ["/123456789/../me", "/me/accounts", "https://evil.example"]) {
    res = await app.inject(relay(BACKEND, "whatsapp.graph", {method: "GET", params: {path: bad},
      headers: {"x-vendor-authorization": "Bearer t"}}));
    assert.equal(res.statusCode, 400, bad);
  }
  assert.equal(calls.length, 2);
});

test("google: the right OAuth client secret is added to form bodies; Gmail send uses the user's token", async () => {
  const {app, calls} = await makeApp({fetch: ok({access_token: "ya29"})});
  await app.inject(relay(MEMBER, "google.oauth-token", {
    params: {client: "desktop"}, type: "application/x-www-form-urlencoded",
    body: "grant_type=authorization_code&code=abc&redirect_uri=http%3A%2F%2F127.0.0.1",
  }));
  const form = new URLSearchParams(Buffer.from(calls[0].init.body as Uint8Array).toString());
  assert.equal(form.get("client_id"), "desktop-client");
  assert.equal(form.get("client_secret"), "desktop-secret");
  assert.equal(form.get("code"), "abc");

  await app.inject(relay(BACKEND, "google.oauth-token", {params: {client: "server"},
    type: "application/x-www-form-urlencoded", body: "grant_type=refresh_token&refresh_token=r"}));
  assert.equal(new URLSearchParams(Buffer.from(calls[1].init.body as Uint8Array).toString()).get("client_secret"),
    "server-secret");

  let res = await app.inject(relay(MEMBER, "gmail.send", {body: "{}"}));
  assert.equal(res.statusCode, 400, "Gmail send needs the user's own token");
  res = await app.inject(relay(MEMBER, "gmail.send", {body: "{\"raw\":\"x\"}",
    headers: {"x-vendor-authorization": "Bearer ya29.user"}}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[2].url, "https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
  assert.equal(hdr(calls[2], "authorization"), "Bearer ya29.user");
});

test("places: the Maps key is the gateway's; the field mask passes through", async () => {
  const {app, calls} = await makeApp({fetch: ok({suggestions: []})});
  await app.inject(relay(MEMBER, "places.autocomplete", {body: JSON.stringify({input: "Andheri"}),
    headers: {"x-goog-fieldmask": "suggestions.placePrediction.text"}}));
  assert.equal(hdr(calls[0], "X-Goog-Api-Key"), "maps-key");
  assert.equal(hdr(calls[0], "x-goog-fieldmask"), "suggestions.placePrediction.text");

  await app.inject(relay(MEMBER, "places.geocode", {method: "GET", params: {latlng: "19.1197,72.8468"}}));
  assert.equal(calls[1].url, "https://maps.googleapis.com/maps/api/geocode/json?latlng=19.1197%2C72.8468&key=maps-key");
  assert.equal(calls[1].init.body, undefined);

  await app.inject(relay(MEMBER, "routes.compute", {method: "POST", body: "{}", headers: {"x-goog-fieldmask": "routes.duration"}}));
  assert.equal(calls[2].url, "https://routes.googleapis.com/directions/v2:computeRoutes");
  assert.equal(hdr(calls[2], "X-Goog-Api-Key"), "maps-key");
  assert.equal(hdr(calls[2], "x-goog-fieldmask"), "routes.duration");

  const res = await app.inject(relay(MEMBER, "places.details", {method: "GET", params: {placeId: "../../x"}}));
  assert.equal(res.statusCode, 400);
});

test("abdm: the gateway's session and CM id are added; ABDM headers pass through", async () => {
  const {app, calls} = await makeApp({fetch: ok({})});
  await app.inject(relay(BACKEND, "abdm.gateway", {method: "POST", params: {path: "/gateway/v3/hip/patient/care-context/on-discover"},
    body: "{}", headers: {"request-id": "r-1", "timestamp": "2026-12-14T00:00:00Z", "x-hip-id": "HIP1"}}));
  assert.equal(calls[0].url, "https://abdm.test/api/hiecm/gateway/v3/hip/patient/care-context/on-discover");
  assert.equal(hdr(calls[0], "Authorization"), "Bearer abdm-session");
  assert.equal(hdr(calls[0], "X-CM-ID"), "sbx");
  assert.equal(hdr(calls[0], "request-id"), "r-1");
  assert.equal(hdr(calls[0], "x-hip-id"), "HIP1");

  await app.inject(relay(BACKEND, "abdm.abha", {method: "GET", params: {path: "/profile/public/certificate", auth: false}}));
  assert.equal(hdr(calls[1], "Authorization"), undefined);
});

test("abdm session: logs in once and reuses the token until shortly before it expires", async () => {
  let logins = 0;
  let t = 0;
  const session = new AbdmSession(async () => {
    logins++;
    return new Response(JSON.stringify({accessToken: `tok${logins}`, expiresIn: 1200}), {status: 200});
  }, {gatewayBaseUrl: "https://abdm.test", cmId: "sbx", clientId: "id", clientSecret: "s"}, () => t);
  assert.deepEqual(await Promise.all([session.token(), session.token()]), ["tok1", "tok1"]);
  t = 1_000_000;
  assert.equal(await session.token(), "tok1");
  t = 1_150_000;
  assert.equal(await session.token(), "tok2");
  assert.equal(logins, 2);
});

test("youpi and github: fixed addresses only", async () => {
  const {app, calls} = await makeApp({fetch: ok({})});
  await app.inject(relay(BACKEND, "youpi.api", {params: {path: "/api/v1/payments"}, body: "{}",
    headers: {"idempotency-key": "order-1"}}));
  assert.equal(calls[0].url, "https://youpi.test/api/v1/payments");
  assert.equal(hdr(calls[0], "X-Merchant-Id"), "m-1");
  assert.equal(hdr(calls[0], "idempotency-key"), "order-1");

  let res = await app.inject(relay(BACKEND, "youpi.api", {params: {path: "/admin/refund-all"}, body: "{}"}));
  assert.equal(res.statusCode, 400);

  res = await app.inject(relay(OWNER, "github.latest-release", {method: "GET", params: {repo: "svayatta/crudoc-releases"}}));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[1].url, "https://api.github.com/repos/svayatta/crudoc-releases/releases/latest");
  res = await app.inject(relay(OWNER, "github.latest-release", {method: "GET", params: {repo: "someone/else"}}));
  assert.equal(res.statusCode, 400);
  res = await app.inject(relay(OWNER, "github.release-asset", {method: "GET",
    params: {url: "https://github.com/svayatta/crudoc-releases/releases/download/v1.2.0/manifest.json"}}));
  assert.equal(res.statusCode, 200);
  res = await app.inject(relay(OWNER, "github.release-asset", {method: "GET",
    params: {url: "https://evil.example/svayatta/crudoc-releases/releases/download/v1/manifest.json"}}));
  assert.equal(res.statusCode, 400);
});

test("relay: unknown connectors, wrong methods and switched-off vendors are refused before any vendor call", async () => {
  const {app, calls, switches, audit} = await makeApp({fetch: ok()});
  let res = await app.inject(relay(BACKEND, "aws.s3", {body: "{}"}));
  assert.equal(res.statusCode, 404);
  res = await app.inject(relay(BACKEND, "sarvam.translate", {method: "DELETE"}));
  assert.equal(res.statusCode, 400);
  switches.set({vendors: {whatsapp: {enabled: false}}});
  res = await app.inject(relay(BACKEND, "whatsapp.messages", {body: "{}"}));
  assert.equal(res.statusCode, 503);
  assert.equal(calls.length, 0);
  assert.deepEqual(audit.records.map((r) => `${r.vendor}.${r.op}:${r.outcome}`),
    ["sarvam.translate:bad_request", "whatsapp.messages:disabled"]);
});

test("gemini native: Google's REST shape, for SDKs with a base URL", async () => {
  const {app, calls} = await makeApp({fetch: ok({candidates: []})});
  const res = await app.inject({
    method: "POST",
    url: "/v1/gemini/native/v1beta/models/gemini-3.5-flash:generateContent",
    headers: {authorization: `Bearer ${BACKEND}`, "x-goog-api-key": "ignored"},
    payload: {contents: [{role: "user", parts: [{text: "hi"}]}]},
  });
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://gemini.test/v1beta/models/gemini-3.5-flash:generateContent");
  assert.equal(hdr(calls[0], "x-goog-api-key"), "gemini-test-key");
});

test("sarvam deployments: the Voice Agents key, not the platform key; the body passes through", async () => {
  const {app, calls} = await makeApp({fetch: ok({deployment_id: "dep-1", status: "active"})});
  const body = JSON.stringify({name: "CruDoc 918064261740", connection_configs: [{connection_id: "c", phone_numbers: ["+918064261740"]}]});
  const res = await app.inject(relay(BACKEND, "sarvam.deployments", {
    method: "POST", body,
    params: {orgId: "org-1", workspaceId: "ws-1"},
  }));
  assert.equal(res.statusCode, 200);
  assert.equal(calls[0].url, "https://apps.sarvam.ai/api/app-authoring/v1/orgs/org-1/workspaces/ws-1/deployments");
  assert.equal(hdr(calls[0], "X-API-Key"), "sarvam-agents-test-key");
  assert.equal(Buffer.from(calls[0].init.body as Uint8Array).toString(), body);
});

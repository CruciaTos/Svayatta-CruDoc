import {test} from "node:test";
import assert from "node:assert/strict";

import {Authenticator} from "../src/auth";
import {GatewayError} from "../src/errors";
import {POLICIES} from "../src/policy";
import {
  ADMIN, ADMIN_NO_2FA, BACKEND, EXMEMBER, FIREBASE, MEMBER, OWNER, STRANGER_SA, fakeAuthDeps, token,
} from "./helpers";

const stt = POLICIES["sarvam.stt"];
const stream = POLICIES["sarvam.stt-stream"];

async function code(p: Promise<unknown>): Promise<string> {
  try {
    await p;
    return "ok";
  } catch (e) {
    assert.ok(e instanceof GatewayError, String(e));
    return (e as GatewayError).code;
  }
}

const auth = (overrides = {}) => new Authenticator(fakeAuthDeps(overrides).authDeps);

test("the clinic owner is allowed, acting for their own clinic", async () => {
  const c = await auth().authenticate({authorization: `Bearer ${OWNER}`}, stt);
  assert.deepEqual([c.kind, c.uid, c.clinicId], ["user", "clinicA", "clinicA"]);
});

test("an active member is allowed; their clinic comes from their profile", async () => {
  const c = await auth().authenticate({authorization: `Bearer ${MEMBER}`}, stt);
  assert.deepEqual([c.kind, c.clinicId], ["user", "clinicA"]);
});

test("a removed member, or a member of another clinic, is refused", async () => {
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${EXMEMBER}`}, stt)), "forbidden");
  assert.equal(
    await code(auth().authenticate({authorization: `Bearer ${MEMBER}`, clinicId: "clinicB"}, stt)),
    "forbidden",
  );
});

test("a permission other than membership needs the role to carry it", async () => {
  const ai = {...stt, perm: "ai"};
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${MEMBER}`}, ai)), "forbidden");
  const appts = {...stt, perm: "appointments"};
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${MEMBER}`}, appts)), "ok");
});

test("no token, a garbage token, or an unknown issuer is unauthenticated", async () => {
  assert.equal(await code(auth().authenticate({}, stt)), "unauthenticated");
  assert.equal(await code(auth().authenticate({authorization: "Bearer nonsense"}, stt)), "unauthenticated");
  const evil = token("https://evil.example", "owner");
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${evil}`}, stt)), "unauthenticated");
  const forged = token(FIREBASE, "nobody");
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${forged}`}, stt)), "unauthenticated");
});

test("Super Admins need two-factor sign-in", async () => {
  const c = await auth().authenticate({authorization: `Bearer ${ADMIN}`}, stt);
  assert.equal(c.kind, "superAdmin");
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${ADMIN_NO_2FA}`}, stt)), "forbidden");
});

test("backends: only listed service accounts, and only where the route allows services", async () => {
  const c = await auth().authenticate({authorization: `Bearer ${BACKEND}`, clinicId: "clinicA"}, stt);
  assert.deepEqual([c.kind, c.clinicId, c.appCheck], ["service", "clinicA", "skipped"]);
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${STRANGER_SA}`}, stt)), "forbidden");
  // The live stream is for the app only.
  assert.equal(await code(auth().authenticate({authorization: `Bearer ${BACKEND}`}, stream)), "forbidden");
});

test("App Check: monitor records the result, enforce refuses without a valid token", async () => {
  const monitored = await auth().authenticate({authorization: `Bearer ${OWNER}`}, stt);
  assert.equal(monitored.appCheck, "missing");
  const bad = await auth().authenticate({authorization: `Bearer ${OWNER}`, appCheck: "forged"}, stt);
  assert.equal(bad.appCheck, "invalid");

  const strict = auth({appCheckMode: "enforce"});
  assert.equal(await code(strict.authenticate({authorization: `Bearer ${OWNER}`}, stt)), "forbidden");
  const ok = await strict.authenticate({authorization: `Bearer ${OWNER}`, appCheck: "good-appcheck"}, stt);
  assert.equal(ok.appCheck, "valid");
});

test("clinic ids with slashes are ignored rather than used as a path", async () => {
  const c = await auth().authenticate({authorization: `Bearer ${OWNER}`, clinicId: "clinicA/members/x"}, stt);
  assert.equal(c.clinicId, "clinicA");
});

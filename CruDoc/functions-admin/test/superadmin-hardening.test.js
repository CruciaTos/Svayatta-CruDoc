/**
 * Pure-logic unit tests for Super Admin hardening:
 * - RFC 6238 TOTP vectors, ±1 step window, replay rejection, and 5-failure lockout
 * - AES-256-GCM encrypt/decrypt round trip & tamper detection
 * - requireSuperAdmin claim, freshness, allowlist, and rate-limit checks
 * - updateGatewayConfig doc/patch validation
 * - two-person ("needs second approver") decisions
 *
 * Run with:  npm test
 */
const assert = require('assert');
const crypto = require('node:crypto');

const {
  generateTotp,
  verifyTotpCode,
  evaluateMfaAttempt,
  base32Encode,
  base32Decode,
  encryptSecret,
  decryptSecret,
} = require('../lib/superadmin-mfa');
const {
  requireSuperAdmin,
  evaluateRateLimit,
} = require('../lib/admin-guard');
const {
  GATEWAY_VENDORS,
  validateGatewayConfigUpdate,
  needsSecondApprover,
  configPatchNeedsSecondApprover,
} = require('../lib/gateway-config');

async function run() {
  // -------------------------------------------------------------------------
  // 1. TOTP against RFC 6238 Appendix B test vectors
  // -------------------------------------------------------------------------
  const sha1Secret = Buffer.from('12345678901234567890', 'ascii');
  const rfc6238Sha1Vectors = [
    [59, '94287082'],
    [1111111109, '07081804'],
    [1111111111, '14050471'],
    [1234567890, '89005924'],
    [2000000000, '69279037'],
    [20000000000, '65353130'],
  ];
  for (const [timeSeconds, expected] of rfc6238Sha1Vectors) {
    assert.strictEqual(
      generateTotp(sha1Secret, timeSeconds, {
        stepSeconds: 30,
        digits: 8,
        algorithm: 'sha1',
      }),
      expected,
      `RFC 6238 SHA1 vector failed at T=${timeSeconds}`,
    );
  }

  const sha256Secret = Buffer.from('12345678901234567890123456789012', 'ascii');
  assert.strictEqual(
    generateTotp(sha256Secret, 59, {stepSeconds: 30, digits: 8, algorithm: 'sha256'}),
    '46119246',
  );
  assert.strictEqual(
    generateTotp(sha256Secret, 1234567890, {stepSeconds: 30, digits: 8, algorithm: 'sha256'}),
    '91819424',
  );

  const sha512Secret = Buffer.from(
    '1234567890123456789012345678901234567890123456789012345678901234',
    'ascii',
  );
  assert.strictEqual(
    generateTotp(sha512Secret, 59, {stepSeconds: 30, digits: 8, algorithm: 'sha512'}),
    '90693936',
  );
  assert.strictEqual(
    generateTotp(sha512Secret, 1234567890, {stepSeconds: 30, digits: 8, algorithm: 'sha512'}),
    '93441116',
  );

  // Base32 encode/decode round trip
  const rawSecret = crypto.randomBytes(20);
  assert.deepStrictEqual(base32Decode(base32Encode(rawSecret)), rawSecret);

  // -------------------------------------------------------------------------
  // 2. TOTP ±1 step window, replay rejection, and lockout counting
  // -------------------------------------------------------------------------
  const t0 = 1_700_000_010; // counter = 56666667
  const expectedCounter = Math.floor(t0 / 30);
  const currentCode = generateTotp(sha1Secret, t0);
  const prevCode = generateTotp(sha1Secret, t0 - 30);
  const nextCode = generateTotp(sha1Secret, t0 + 30);
  const oldCode = generateTotp(sha1Secret, t0 - 60);

  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, currentCode, {timeSeconds: t0, lastCounter: null}),
    {valid: true, counter: expectedCounter},
  );
  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, prevCode, {timeSeconds: t0, lastCounter: null}),
    {valid: true, counter: expectedCounter - 1},
  );
  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, nextCode, {timeSeconds: t0, lastCounter: null}),
    {valid: true, counter: expectedCounter + 1},
  );
  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, oldCode, {timeSeconds: t0, lastCounter: null}),
    {valid: false, counter: null, reason: 'mismatch'},
  );

  // Replay rejection: counter <= lastCounter must be rejected
  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, currentCode, {
      timeSeconds: t0,
      lastCounter: expectedCounter,
    }),
    {valid: false, counter: expectedCounter, reason: 'replay'},
  );
  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, prevCode, {
      timeSeconds: t0,
      lastCounter: expectedCounter,
    }),
    {valid: false, counter: expectedCounter - 1, reason: 'replay'},
  );
  assert.deepStrictEqual(
    verifyTotpCode(sha1Secret, nextCode, {
      timeSeconds: t0,
      lastCounter: expectedCounter,
    }),
    {valid: true, counter: expectedCounter + 1},
  );

  // Lockout counting: 5 failures -> 15 min lockout
  const wrongCode = currentCode === '000000' ? '111111' : '000000';
  let failures = 0;
  let lockedUntilMs = null;
  for (let i = 1; i <= 4; i++) {
    const res = evaluateMfaAttempt({
      secret: sha1Secret,
      code: wrongCode,
      timeSeconds: t0,
      lastCounter: null,
      failures,
      lockedUntilMs,
    });
    assert.strictEqual(res.ok, false);
    assert.strictEqual(res.reason, 'mismatch');
    assert.strictEqual(res.nextFailures, i);
    assert.strictEqual(res.lockedOut, false);
    assert.strictEqual(res.nextLockedUntilMs, null);
    failures = res.nextFailures;
    lockedUntilMs = res.nextLockedUntilMs;
  }

  // 5th failure locks for 15 minutes
  const fifth = evaluateMfaAttempt({
    secret: sha1Secret,
    code: wrongCode,
    timeSeconds: t0,
    lastCounter: null,
    failures,
    lockedUntilMs,
  });
  assert.strictEqual(fifth.ok, false);
  assert.strictEqual(fifth.nextFailures, 5);
  assert.strictEqual(fifth.lockedOut, true);
  assert.strictEqual(fifth.nextLockedUntilMs, (t0 + 15 * 60) * 1000);

  // Even a valid code is rejected while locked
  const duringLock = evaluateMfaAttempt({
    secret: sha1Secret,
    code: currentCode,
    timeSeconds: t0 + 60,
    lastCounter: null,
    failures: fifth.nextFailures,
    lockedUntilMs: fifth.nextLockedUntilMs,
  });
  assert.strictEqual(duringLock.ok, false);
  assert.strictEqual(duringLock.reason, 'locked');

  // After 15 minutes pass, a valid code succeeds and resets failures
  const afterLock = evaluateMfaAttempt({
    secret: sha1Secret,
    code: generateTotp(sha1Secret, t0 + 15 * 60 + 5),
    timeSeconds: t0 + 15 * 60 + 5,
    lastCounter: null,
    failures: fifth.nextFailures,
    lockedUntilMs: fifth.nextLockedUntilMs,
  });
  assert.strictEqual(afterLock.ok, true);
  assert.strictEqual(afterLock.nextFailures, 0);
  assert.strictEqual(afterLock.nextLockedUntilMs, null);

  // -------------------------------------------------------------------------
  // 3. AES-256-GCM encrypt/decrypt round trip
  // -------------------------------------------------------------------------
  const aesKey = crypto.randomBytes(32);
  const plaintext = base32Encode(rawSecret);
  const encrypted1 = encryptSecret(plaintext, aesKey, 'uid-123');
  const encrypted2 = encryptSecret(plaintext, aesKey, 'uid-123');
  assert.notStrictEqual(encrypted1, encrypted2, 'IV must be random per encryption');
  assert.strictEqual(decryptSecret(encrypted1, aesKey, 'uid-123'), plaintext);
  assert.strictEqual(decryptSecret(encrypted2, aesKey, 'uid-123'), plaintext);

  // Wrong AAD, wrong key, and tampered ciphertext must fail
  assert.throws(() => decryptSecret(encrypted1, aesKey, 'uid-other'));
  assert.throws(() => decryptSecret(encrypted1, crypto.randomBytes(32), 'uid-123'));
  const parts = encrypted1.split(':');
  parts[3] = Buffer.from('tampered').toString('base64');
  assert.throws(() => decryptSecret(parts.join(':'), aesKey, 'uid-123'));

  // -------------------------------------------------------------------------
  // 4. requireSuperAdmin claim checks with fake token & stubbed allowlist
  // -------------------------------------------------------------------------
  const nowSec = 1_700_000_000;
  const allowlistedEmails = new Set(['alice@svayatta.in', 'bob@svayatta.in']);
  let rateLimitConsumed = 0;
  const stubDeps = {
    nowSeconds: () => nowSec,
    isAllowlisted: async (email) => allowlistedEmails.has(email),
    consumeRateLimit: async () => {
      rateLimitConsumed += 1;
    },
  };

  const validToken = {
    role: 'superAdmin',
    isTwoFAVerified: true,
    mfaAt: nowSec - 60,
    mfaExp: nowSec + 3600,
    email: 'Alice@Svayatta.in',
  };

  const ctx = await requireSuperAdmin(
    {auth: {uid: 'u1', token: validToken}},
    {freshMfaSeconds: 300, deps: stubDeps},
  );
  assert.strictEqual(ctx.uid, 'u1');
  assert.strictEqual(ctx.email, 'alice@svayatta.in');
  assert.strictEqual(rateLimitConsumed, 1);

  // Unauthenticated
  await assert.rejects(
    () => requireSuperAdmin({auth: null}, {deps: stubDeps}),
    (err) => err && err.code === 'unauthenticated',
  );

  // Wrong role
  await assert.rejects(
    () =>
      requireSuperAdmin(
        {auth: {uid: 'u1', token: {...validToken, role: 'doctor'}}},
        {deps: stubDeps},
      ),
    (err) => err && err.code === 'permission-denied',
  );

  // Missing 2FA verification
  await assert.rejects(
    () =>
      requireSuperAdmin(
        {auth: {uid: 'u1', token: {...validToken, isTwoFAVerified: false}}},
        {deps: stubDeps},
      ),
    (err) => err && err.code === 'permission-denied',
  );

  // Expired MFA session (mfaExp <= now)
  await assert.rejects(
    () =>
      requireSuperAdmin(
        {auth: {uid: 'u1', token: {...validToken, mfaExp: nowSec}}},
        {deps: stubDeps},
      ),
    (err) => err && err.code === 'permission-denied',
  );

  // Not allowlisted
  await assert.rejects(
    () =>
      requireSuperAdmin(
        {auth: {uid: 'u1', token: {...validToken, email: 'intruder@svayatta.in'}}},
        {deps: stubDeps},
      ),
    (err) => err && err.code === 'permission-denied',
  );

  // Stale MFA when freshMfaSeconds is required -> failed-precondition 'mfa_required'
  // (only while 2FA is switched on).
  if (require('../lib/admin-guard').SUPER_ADMIN_MFA_REQUIRED) await assert.rejects(
    () =>
      requireSuperAdmin(
        {auth: {uid: 'u1', token: {...validToken, mfaAt: nowSec - 301}}},
        {freshMfaSeconds: 300, deps: stubDeps},
      ),
    (err) =>
      err &&
      err.code === 'failed-precondition' &&
      err.message === 'mfa_required',
  );

  // Without freshMfaSeconds, older mfaAt within mfaExp succeeds and does not hit rate limiter
  const beforeRateCount = rateLimitConsumed;
  await requireSuperAdmin(
    {auth: {uid: 'u1', token: {...validToken, mfaAt: nowSec - 3600}}},
    {deps: stubDeps},
  );
  assert.strictEqual(rateLimitConsumed, beforeRateCount);

  // Pure rate limit sliding window helper (30 calls / 10 min)
  const baseMs = 1_700_000_000_000;
  const fullWindow = Array.from({length: 30}, (_, idx) => baseMs - idx * 1000);
  assert.strictEqual(evaluateRateLimit(fullWindow, baseMs).allowed, false);
  const expiredPlus29 = [
    baseMs - 10 * 60 * 1000 - 1,
    ...Array.from({length: 29}, (_, idx) => baseMs - idx * 1000),
  ];
  const rlOk = evaluateRateLimit(expiredPlus29, baseMs);
  assert.strictEqual(rlOk.allowed, true);
  assert.strictEqual(rlOk.nextTimestamps.length, 30);

  // -------------------------------------------------------------------------
  // 5. updateGatewayConfig patch validation
  // -------------------------------------------------------------------------
  assert.deepStrictEqual(
    validateGatewayConfigUpdate('global', {
      enforceAppCheck: true,
      maskingEnabled: false,
    }),
    {
      docId: 'global',
      sanitizedPatch: {enforceAppCheck: true, maskingEnabled: false},
    },
  );

  for (const vendor of GATEWAY_VENDORS) {
    assert.deepStrictEqual(
      validateGatewayConfigUpdate(vendor, {
        enabled: true,
        disabledOps: [' stream '],
        rateLimits: {perUserPerMin: 30, perClinicPerMin: 200, globalPerMin: 1000},
        timeoutMs: 30000,
        maxBodyBytes: 1048576,
      }),
      {
        docId: vendor,
        sanitizedPatch: {
          enabled: true,
          disabledOps: ['stream'],
          rateLimits: {perUserPerMin: 30, perClinicPerMin: 200, globalPerMin: 1000},
          timeoutMs: 30000,
          maxBodyBytes: 1048576,
        },
      },
    );
  }

  for (const [badDoc, badPatch] of [
    ['unknownVendor', {enabled: true}],
    ['global', {}],
    ['global', null],
    ['global', []],
    ['global', {enabled: true}],
    ['global', {secretVersions: {GEMINI_API_KEY: '1'}}],
    ['global', {enforceAppCheck: 'true'}],
    ['global', {maskingEnabled: 1}],
    ['gemini', {enforceAppCheck: false}],
    ['gemini', {unknownField: 123}],
    ['gemini', {updatedAt: 123}],
    ['gemini', {enabled: 'yes'}],
    ['gemini', {disabledOps: 'generate'}],
    ['gemini', {disabledOps: ['']}],
    ['gemini', {rateLimits: {}}],
    ['gemini', {rateLimits: {unknownLimit: 10}}],
    ['gemini', {rateLimits: {perUserPerMin: -1}}],
    ['gemini', {rateLimits: {perUserPerMin: 1.5}}],
    ['gemini', {timeoutMs: 0}],
    ['gemini', {maxBodyBytes: -5}],
  ]) {
    assert.throws(
      () => validateGatewayConfigUpdate(badDoc, badPatch),
      (err) => err && err.code === 'invalid-argument',
      `Expected invalid-argument for doc=${badDoc} patch=${JSON.stringify(badPatch)}`,
    );
  }

  // -------------------------------------------------------------------------
  // 6. "Needs second approver" decisions
  // -------------------------------------------------------------------------
  assert.strictEqual(needsSecondApprover(0), false);
  assert.strictEqual(needsSecondApprover(1), false);
  assert.strictEqual(needsSecondApprover(2), true);
  assert.strictEqual(needsSecondApprover(5), true);

  // With only 1 allowlisted admin, everything applies immediately
  assert.strictEqual(
    configPatchNeedsSecondApprover('global', {enforceAppCheck: false}, 1),
    false,
  );
  assert.strictEqual(
    configPatchNeedsSecondApprover('global', {maskingEnabled: false}, 1),
    false,
  );

  // With 2+ allowlisted admins: disabling enforceAppCheck or maskingEnabled needs approval
  assert.strictEqual(
    configPatchNeedsSecondApprover('global', {enforceAppCheck: false}, 2),
    true,
  );
  assert.strictEqual(
    configPatchNeedsSecondApprover('global', {maskingEnabled: false}, 2),
    true,
  );
  // Turning protections ON is immediate
  assert.strictEqual(
    configPatchNeedsSecondApprover(
      'global',
      {enforceAppCheck: true, maskingEnabled: true},
      2,
    ),
    false,
  );
  // Kill-switching a vendor OFF or turning a vendor back ON is always immediate
  assert.strictEqual(
    configPatchNeedsSecondApprover('gemini', {enabled: false}, 2),
    false,
  );
  assert.strictEqual(
    configPatchNeedsSecondApprover('gemini', {enabled: true}, 2),
    false,
  );

  console.log('superadmin-hardening tests passed');
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});

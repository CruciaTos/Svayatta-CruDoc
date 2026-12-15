/**
 * Tests for Apple In-App Purchase verification, server notifications, and
 * entitlement merging (src/subscription.ts + src/apple-iap.ts).
 *
 * Run with:  npm run build && node test/apple-iap.test.js
 */
process.env.PATIENT_KEK_PEPPER = 'test-pepper-not-the-real-one';

const assert = require('assert');
const {NestedFakeDb, installNestedFake, Timestamp} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

const {
  BASE_MODULES,
  isPaidModule,
  mergeEntitlements,
  writePaidPlan,
} = require('../lib/subscription');
const {
  APPLE_TRANSACTIONS,
  verifyApplePurchase,
  appStoreNotifications,
  setAppleVerifierForTesting,
} = require('../lib/apple-iap');

let passed = 0;
const queue = [];
function test(name, fn) {
  queue.push(async () => {
    db.store.clear();
    setAppleVerifierForTesting(null);
    try {
      await fn();
      passed += 1;
      console.log(`  ok  ${name}`);
    } catch (err) {
      console.error(`FAIL  ${name}`);
      console.error(`      ${err.stack}`);
      process.exitCode = 1;
    }
  });
}
function section(title) {
  queue.push(async () => console.log(`\n${title}`));
}
async function rejects(code, promise) {
  try {
    await promise;
  } catch (err) {
    assert.strictEqual(err.code, code, `expected ${code}, got ${err.code} (${err.message})`);
    return err;
  }
  assert.fail(`expected ${code}, but it succeeded`);
}

async function postNotification(body, method = 'POST') {
  const req = {method, body};
  let status = 200;
  let resBody = null;
  const res = {
    status(c) {
      status = c;
      return res;
    },
    json(b) {
      resBody = b;
      return res;
    },
    send(b) {
      resBody = b;
      return res;
    },
  };
  await appStoreNotifications(req, res);
  return {status, body: resBody};
}

const DR = 'dr-apple';
const callVerify = (data, uid = DR, role = 'doctor') =>
  verifyApplePurchase.run({auth: uid ? {uid, token: {role}} : null, data});

section('mergeEntitlements');

test('UPI only: keeps base + UPI modules while active', () => {
  const now = 1_700_000_000_000;
  const upiExp = now + 86_400_000;
  const out = mergeEntitlements({
    nowMs: now,
    paidPlanModules: ['revenue', 'ai_assistant'],
    paidPlanExpiresMs: upiExp,
  });
  assert.deepStrictEqual(out.modules.sort(), [...BASE_MODULES, 'ai_assistant', 'revenue'].sort());
  assert.strictEqual(out.expiresMs, upiExp);
  assert.strictEqual(out.active, true);
});

test('Apple only: keeps base + active Apple modules', () => {
  const now = 1_700_000_000_000;
  const appleExp = now + 5 * 86_400_000;
  const out = mergeEntitlements({
    nowMs: now,
    appleSubs: {scribe: {expiresMs: appleExp}},
  });
  assert.deepStrictEqual(out.modules.sort(), [...BASE_MODULES, 'scribe'].sort());
  assert.strictEqual(out.expiresMs, appleExp);
  assert.strictEqual(out.active, true);
});

test('both UPI and Apple: unions modules and takes the latest expiry', () => {
  const now = 1_700_000_000_000;
  const upiExp = now + 10 * 86_400_000;
  const appleExp1 = now + 5 * 86_400_000;
  const appleExp2 = now + 20 * 86_400_000;
  const out = mergeEntitlements({
    nowMs: now,
    paidPlanModules: ['revenue'],
    paidPlanExpiresMs: upiExp,
    appleSubs: {
      scribe: {expiresMs: appleExp1},
      ai_assistant: {expiresMs: appleExp2},
    },
  });
  assert.deepStrictEqual(
    out.modules.sort(),
    [...BASE_MODULES, 'ai_assistant', 'revenue', 'scribe'].sort(),
  );
  assert.strictEqual(out.expiresMs, appleExp2);
  assert.strictEqual(out.active, true);
});

test('expired Apple module is dropped while active ones remain', () => {
  const now = 1_700_000_000_000;
  const activeExp = now + 86_400_000;
  const out = mergeEntitlements({
    nowMs: now,
    appleSubs: {
      revenue: {expiresMs: now - 1000},
      scribe: {expiresMs: activeExp},
    },
  });
  assert.deepStrictEqual(out.modules.sort(), [...BASE_MODULES, 'scribe'].sort());
  assert.strictEqual(out.expiresMs, activeExp);
  assert.strictEqual(out.active, true);
});

test('nothing running: returns base modules only, expiresMs 0, active false', () => {
  const now = 1_700_000_000_000;
  const out = mergeEntitlements({
    nowMs: now,
    paidPlanModules: ['revenue'],
    paidPlanExpiresMs: now - 5000,
    appleSubs: {scribe: {expiresMs: 0}},
  });
  assert.deepStrictEqual(out.modules, BASE_MODULES);
  assert.strictEqual(out.expiresMs, 0);
  assert.strictEqual(out.active, false);
});

test('isPaidModule accepts paid modules and rejects base/unknown ones', () => {
  assert.strictEqual(isPaidModule('revenue'), true);
  assert.strictEqual(isPaidModule('scribe'), true);
  assert.strictEqual(isPaidModule('dashboard'), false);
  assert.strictEqual(isPaidModule('unknown_mod'), false);
});

section('writePaidPlan persistence');

test('writePaidPlan writes paidPlanModules and paidPlanExpires alongside enabledModules', async () => {
  db.seed(`users/${DR}`, {name: 'Dr Apple', email: 'dr@clinic.test'});
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(db.doc(`users/${DR}`));
    writePaidPlan(tx, DR, snap.data(), {
      modules: ['revenue'],
      amountInr: 999,
      paymentMethod: 'UPI',
      transactionReference: '412345678901',
    });
  });
  const u = db.peek(`users/${DR}`);
  assert.ok(Array.isArray(u.paidPlanModules));
  assert.ok(u.paidPlanModules.includes('revenue'));
  assert.ok(u.paidPlanExpires instanceof Timestamp);
});

section('verifyApplePurchase');

test('refuses missing auth, superAdmin, non-JWS receipt, and missing certs', async () => {
  await rejects('unauthenticated', callVerify({productId: 'com.crudoc.app.revenue.monthly', receipt: 'a.b.c'}, null));
  await rejects('permission-denied', callVerify({productId: 'com.crudoc.app.revenue.monthly', receipt: 'a.b.c'}, DR, 'superAdmin'));
  await rejects('invalid-argument', callVerify({productId: 'com.crudoc.app.revenue.monthly', receipt: 'not-a-jws'}));
  await rejects('failed-precondition', callVerify({productId: 'com.crudoc.app.revenue.monthly', receipt: 'a.b.c'}));
});

test('verifies JWS, writes transaction, user, doctor_settings and payment receipt', async () => {
  const future = Date.now() + 30 * 86_400_000;
  db.seed(`users/${DR}`, {name: 'Dr Apple', email: 'apple@clinic.test', status: 'expired'});
  setAppleVerifierForTesting({
    async verifyAndDecodeTransaction() {
      return {
        bundleId: 'com.crudoc.app',
        productId: 'com.crudoc.app.revenue.monthly',
        originalTransactionId: 'orig-1001',
        transactionId: 'tx-2001',
        expiresDate: future,
        price: 999000,
        currency: 'INR',
        environment: 'Sandbox',
      };
    },
    async verifyAndDecodeNotification() {
      throw new Error('unused');
    },
  });

  const res = await callVerify({
    productId: 'com.crudoc.app.revenue.monthly',
    transactionId: 'tx-2001',
    receipt: 'hdr.payload.sig',
  });
  assert.deepStrictEqual(res, {ok: true});

  const appleTx = db.peek(`${APPLE_TRANSACTIONS}/orig-1001`);
  assert.strictEqual(appleTx.uid, DR);
  assert.strictEqual(appleTx.moduleKey, 'revenue');
  assert.strictEqual(appleTx.expiresMs, future);

  const u = db.peek(`users/${DR}`);
  assert.strictEqual(u.status, 'active');
  assert.ok(u.enabledModules.includes('revenue'));
  assert.strictEqual(u.appleSubs.revenue.expiresMs, future);
  assert.strictEqual(u.appleSubs.revenue.originalTransactionId, 'orig-1001');

  const ds = db.peek(`doctor_settings/${DR}`);
  assert.ok(ds.enabledModules.includes('revenue'));

  const receipt = db.peek('payment_transactions/apple_tx-2001');
  assert.strictEqual(receipt.paymentMethod, 'apple');
  assert.strictEqual(receipt.amount, 999);
  assert.strictEqual(receipt.currency, 'INR');
  assert.strictEqual(receipt.transactionReference, 'tx-2001');
  assert.ok(receipt.activatedModules.includes('revenue'));
});

test('refuses when originalTransactionId belongs to another user', async () => {
  const future = Date.now() + 30 * 86_400_000;
  db.seed(`${APPLE_TRANSACTIONS}/orig-taken`, {uid: 'other-user', moduleKey: 'revenue'});
  setAppleVerifierForTesting({
    async verifyAndDecodeTransaction() {
      return {
        bundleId: 'com.crudoc.app',
        productId: 'com.crudoc.app.revenue.monthly',
        originalTransactionId: 'orig-taken',
        transactionId: 'tx-999',
        expiresDate: future,
      };
    },
    async verifyAndDecodeNotification() {
      throw new Error('unused');
    },
  });

  await rejects('permission-denied', callVerify({
    productId: 'com.crudoc.app.revenue.monthly',
    transactionId: 'tx-999',
    receipt: 'a.b.c',
  }));
});

section('appStoreNotifications');

test('rejects non-POST and bad signatures with 405 / 400', async () => {
  assert.strictEqual((await postNotification({}, 'GET')).status, 405);
  assert.strictEqual((await postNotification({})).status, 400);
  setAppleVerifierForTesting({
    async verifyAndDecodeTransaction() {
      throw new Error('bad');
    },
    async verifyAndDecodeNotification() {
      throw new Error('bad sig');
    },
  });
  assert.strictEqual((await postNotification({signedPayload: 'bad.jws.sig'})).status, 400);
});

test('handles renewal, deduplicates notificationUUID, and revokes on REFUND while keeping active UPI', async () => {
  const now = Date.now();
  const upiExp = now + 10 * 86_400_000;
  const appleExp1 = now + 5 * 86_400_000;
  const appleExp2 = now + 35 * 86_400_000;

  db.seed(`users/${DR}`, {
    status: 'active',
    paidPlanModules: ['scribe'],
    paidPlanExpires: Timestamp.fromMillis(upiExp),
    appleSubs: {revenue: {expiresMs: appleExp1, originalTransactionId: 'orig-1001'}},
    enabledModules: [...BASE_MODULES, 'scribe', 'revenue'],
  });
  db.seed(`${APPLE_TRANSACTIONS}/orig-1001`, {
    uid: DR,
    productId: 'com.crudoc.app.revenue.monthly',
    moduleKey: 'revenue',
    expiresMs: appleExp1,
  });

  let nextType = 'DID_RENEW';
  let nextUuid = 'uuid-1';
  let nextTxExp = appleExp2;

  setAppleVerifierForTesting({
    async verifyAndDecodeNotification() {
      return {
        notificationType: nextType,
        notificationUUID: nextUuid,
        data: {signedTransactionInfo: 'tx.jws.sig'},
      };
    },
    async verifyAndDecodeTransaction() {
      return {
        originalTransactionId: 'orig-1001',
        expiresDate: nextTxExp,
      };
    },
  });

  // Renewal extends expiry
  const renewRes = await postNotification({signedPayload: 'notif.jws.sig'});
  assert.strictEqual(renewRes.status, 200);
  assert.strictEqual(db.peek(`${APPLE_TRANSACTIONS}/orig-1001`).expiresMs, appleExp2);
  assert.strictEqual(db.peek(`users/${DR}`).appleSubs.revenue.expiresMs, appleExp2);
  assert.strictEqual(db.peek(`users/${DR}`).expiresDate.toMillis(), appleExp2);

  // Duplicate notificationUUID is ignored even if payload would revoke
  nextType = 'REFUND';
  const dupRes = await postNotification({signedPayload: 'notif.jws.sig'});
  assert.strictEqual(dupRes.status, 200);
  assert.strictEqual(db.peek(`${APPLE_TRANSACTIONS}/orig-1001`).expiresMs, appleExp2);

  // New notificationUUID with REFUND drops Apple module, keeps active UPI plan
  nextUuid = 'uuid-2';
  const refundRes = await postNotification({signedPayload: 'notif.jws.sig'});
  assert.strictEqual(refundRes.status, 200);
  const u = db.peek(`users/${DR}`);
  assert.strictEqual(u.appleSubs.revenue.expiresMs, 0);
  assert.ok(!u.enabledModules.includes('revenue'));
  assert.ok(u.enabledModules.includes('scribe'));
  assert.strictEqual(u.status, 'active');
  assert.strictEqual(u.expiresDate.toMillis(), upiExp);
});

(async () => {
  for (const t of queue) await t();
  console.log(`\n${passed} passed`);
})();

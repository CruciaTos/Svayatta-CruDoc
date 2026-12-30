/**
 * Tests for paying for a plan by UPI through YouPI (src/plan-payments.ts).
 *
 * Run with:  npm run build && node test/plan-payments.test.js
 *
 * The real planPayments and youpiWebhook handlers run against the in-memory
 * Firestore fake and a fake YouPI gateway (global fetch). The point of the
 * module is that nothing but a verified payment unlocks a plan, so most of
 * these are the ways it must not.
 */
process.env.YOUPI_BASE_URL = 'https://pay.test';
process.env.YOUPI_MERCHANT_ID = 'merchant-1';
process.env.YOUPI_WEBHOOK_SECRET = 'whsec-test';
process.env.PATIENT_KEK_PEPPER = 'test-pepper-not-the-real-one';

const assert = require('assert');
const crypto = require('crypto');
const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

// ---- fake YouPI ------------------------------------------------------------
// payments: paymentId -> what GET /api/v1/payments/{id} answers.
const gateway = {payments: new Map(), calls: [], createStatus: 201, down: false, echo: null};
let nextPayment = 1;
global.fetch = async (url, init = {}) => {
  const method = init.method || 'GET';
  gateway.calls.push({url, method, headers: init.headers || {}, body: init.body ? JSON.parse(init.body) : null});
  if (gateway.down) throw new Error('connect ECONNREFUSED');
  const json = (status, body) => ({ok: status >= 200 && status < 300, status, json: async () => body});
  const path = url.replace('https://pay.test', '');
  if (method === 'POST' && path === '/api/v1/payments') {
    if (gateway.createStatus !== 201) return json(gateway.createStatus, {error: 'NOPE'});
    const req = JSON.parse(init.body);
    const paymentId = `pay-${nextPayment++}`;
    const amountPaise = String(Math.round(Number(req.amount) * 100));
    gateway.payments.set(paymentId, {paymentId, orderId: req.orderId, amountPaise, status: 'ACTIVE'});
    return json(201, {
      paymentId, orderId: req.orderId, amount: req.amount, amountPaise, currency: 'INR',
      status: 'INITIATED', queuePosition: 0, checkoutUrl: `/checkout/${paymentId}`,
      ...(gateway.echo || {}),
    });
  }
  let m = path.match(/^\/api\/v1\/payments\/(.+)$/);
  if (method === 'GET' && m) {
    const p = gateway.payments.get(decodeURIComponent(m[1]));
    return p ? json(200, {...p, verificationLevel: 1}) : json(404, {error: 'NOT_FOUND'});
  }
  m = path.match(/^\/api\/v1\/checkout\/(.+)\/cancel$/);
  if (method === 'POST' && m) {
    const p = gateway.payments.get(decodeURIComponent(m[1]));
    if (p) p.status = 'CANCELLED';
    return json(200, {success: true, status: 'CANCELLED'});
  }
  return json(404, {});
};

const {
  planPayments, youpiWebhook, priceModules, rupees, normaliseUtr, checkoutUrlFrom,
  verifyGatewaySignature, PLAN_PAYMENTS, STARTS_PER_HOUR, mockPaymentsEnabled,
} = require('../lib/plan-payments');
const subscription = require('../lib/subscription');

// ---- harness ---------------------------------------------------------------
let passed = 0;
const queue = [];
function test(name, fn) {
  queue.push(async () => {
    db.store.clear();
    gateway.payments.clear();
    gateway.calls.length = 0;
    gateway.createStatus = 201;
    gateway.down = false;
    gateway.echo = null;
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

const DR = 'dr-pay';
const call = (data, uid = DR) => planPayments.run({auth: {uid, token: {name: 'Dr Pay'}}, data});

/** Delivers [event] to youpiWebhook, signed with [secret] unless [signature] is given. */
async function deliver(event, {secret = 'whsec-test', signature} = {}) {
  const raw = Buffer.from(JSON.stringify(event));
  const sig = signature ?? `sha256=${crypto.createHmac('sha256', secret).update(raw).digest('hex')}`;
  const headers = {'x-gateway-signature': sig, 'x-gateway-delivery-id': 'd-1'};
  const req = {method: 'POST', rawBody: raw, body: event, get: (h) => headers[h.toLowerCase()]};
  let status = 200;
  let body = null;
  const res = {
    status(c) {
      status = c;
      return res;
    },
    json(b) {
      body = b;
      return res;
    },
    send(b) {
      body = b;
      return res;
    },
  };
  await youpiWebhook(req, res);
  return {status, body};
}

/** Starts a checkout for revenue + AI scribe (₹3,498) and returns it. */
async function started() {
  db.seed(`users/${DR}`, {name: 'Dr Pay', email: 'pay@clinic.test', status: 'expired'});
  return call({action: 'start', modules: ['revenue', 'ai_assistant']});
}

/** The bank paid [order]: the gateway now says SUCCESS. */
function paid(order) {
  gateway.payments.get(order.paymentId).status = 'SUCCESS';
}

const success = (r, extra = {}) => ({
  event: 'SUCCESS', paymentId: r.paymentId, orderId: r.orderId,
  amount: rupees(r.amountPaise), amountPaise: r.amountPaise, currency: 'INR', method: 'UPI',
  utr: '412345678901', completedAt: new Date().toISOString(), ...extra,
});

const order = (id) => db.peek(`${PLAN_PAYMENTS}/${id}`);
const user = () => db.peek(`users/${DR}`);

/** start(), plus the paymentId the app never sees but the gateway sends back. */
async function startedWithPayment() {
  const r = await started();
  return {...r, paymentId: order(r.orderId).paymentId};
}

// ---- tests -----------------------------------------------------------------
section('pricing');

test('only paid modules are sold, at the server price, whatever the app sends', () => {
  const p = priceModules(['AI_ASSISTANT', 'revenue', 'revenue', 'dashboard', 'queue', 'made_up', 42]);
  assert.deepStrictEqual(p.modules, ['revenue', 'ai_assistant']);
  assert.strictEqual(p.amountPaise, (999 + 2499) * 100);
  assert.deepStrictEqual(priceModules('revenue').modules, []);
});

test('amounts, UTRs and checkout links are normalised', () => {
  assert.strictEqual(rupees(349800), '3498.00');
  assert.strictEqual(rupees(5), '0.05');
  assert.strictEqual(normaliseUtr(' 4123 4567-8901 '), '412345678901');
  assert.strictEqual(normaliseUtr('12'), '');
  assert.strictEqual(normaliseUtr(undefined), '');
  assert.strictEqual(checkoutUrlFrom('/checkout/p1', 'https://pay.test'), 'https://pay.test/checkout/p1');
  assert.strictEqual(checkoutUrlFrom('javascript:alert(1)', 'https://pay.test'), null);
});

test('the free activation callable is gone', () => {
  assert.strictEqual(subscription.activateDoctorFeatures, undefined);
});

section('start');

test('creates an order and a gateway session priced on the server', async () => {
  const r = await started();
  assert.strictEqual(r.amountPaise, 349800);
  assert.strictEqual(r.checkoutUrl, `https://pay.test/checkout/${order(r.orderId).paymentId}`);
  const sent = gateway.calls[0];
  assert.strictEqual(sent.body.amount, '3498.00');
  assert.strictEqual(sent.body.orderId, r.orderId);
  assert.strictEqual(sent.headers['Idempotency-Key'], r.orderId);
  assert.strictEqual(sent.headers['X-Merchant-Id'], 'merchant-1');
  const o = order(r.orderId);
  assert.strictEqual(o.status, 'pending');
  assert.strictEqual(o.doctorId, DR);
  assert.ok(gateway.payments.has(o.paymentId));
  // Nothing is unlocked by starting.
  assert.strictEqual(user().status, 'expired');
});

test('refuses signed-out callers, an empty basket and unknown actions', async () => {
  await rejects('unauthenticated', planPayments.run({data: {action: 'start', modules: ['revenue']}}));
  await rejects('invalid-argument', call({action: 'start', modules: ['dashboard']}));
  await rejects('invalid-argument', call({action: 'pay', modules: ['revenue']}));
  assert.strictEqual(gateway.calls.length, 0);
});

test('says so plainly when the gateway is not set up, and never fakes it', async () => {
  const saved = process.env.YOUPI_BASE_URL;
  process.env.YOUPI_BASE_URL = '';
  try {
    await rejects('failed-precondition', call({action: 'start', modules: ['revenue']}));
    process.env.YOUPI_BASE_URL = 'http://pay.test';
    await rejects('failed-precondition', call({action: 'start', modules: ['revenue']}));
  } finally {
    process.env.YOUPI_BASE_URL = saved;
  }
});

test('gateway down, busy elsewhere, or echoing the wrong amount: the order fails', async () => {
  gateway.down = true;
  await rejects('unavailable', call({action: 'start', modules: ['revenue']}));
  gateway.down = false;
  gateway.createStatus = 409;
  await rejects('failed-precondition', call({action: 'start', modules: ['revenue']}));
  gateway.createStatus = 201;
  gateway.echo = {amountPaise: '100'};
  await rejects('internal', call({action: 'start', modules: ['revenue']}));
  const statuses = db.all(PLAN_PAYMENTS).map((d) => d.status).sort();
  assert.deepStrictEqual(statuses, ['failed', 'failed', 'failed']);
});

test(`is rate limited to ${STARTS_PER_HOUR} checkouts an hour`, async () => {
  for (let i = 0; i < STARTS_PER_HOUR; i++) await call({action: 'start', modules: ['revenue']});
  await rejects('resource-exhausted', call({action: 'start', modules: ['revenue']}));
});

section('cancel');

test('frees the gateway slot; only the doctor who started it may cancel', async () => {
  const r = await started();
  await rejects('not-found', call({action: 'cancel', orderId: r.orderId}, 'someone-else'));
  const out = await call({action: 'cancel', orderId: r.orderId});
  assert.strictEqual(out.status, 'cancelled');
  assert.strictEqual(order(r.orderId).status, 'cancelled');
  const paymentId = order(r.orderId).paymentId;
  assert.ok(gateway.calls.some((c) => c.url.endsWith(`/api/v1/checkout/${paymentId}/cancel`)));
});

section('webhook');

test('a verified, confirmed payment unlocks the plan and writes the receipt', async () => {
  const r = await startedWithPayment();
  paid(r);
  const res = await deliver(success(r));
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.outcome, 'paid');

  const o = order(r.orderId);
  assert.strictEqual(o.status, 'paid');
  assert.strictEqual(o.utr, '412345678901');
  const u = user();
  assert.strictEqual(u.status, 'active');
  assert.ok(u.enabledModules.includes('revenue') && u.enabledModules.includes('ai_assistant'));
  assert.ok(u.enabledModules.includes('dashboard'), 'base modules kept');
  assert.ok(!u.enabledModules.includes('home_visits'));
  assert.strictEqual(u.lastPaymentAmount, 3498);
  const receipt = db.peek(`payment_transactions/${o.transactionId}`);
  assert.strictEqual(receipt.status, 'success');
  assert.strictEqual(receipt.transactionReference, '412345678901');
  assert.strictEqual(receipt.gatewayPaymentId, r.paymentId);
  assert.strictEqual(receipt.doctorName, 'Dr Pay');
});

test('the receipt says which features are new and which were renewed', async () => {
  const {Timestamp} = require('firebase-admin/firestore');
  const inDays = (d) => Timestamp.fromMillis(Date.now() + d * 86400000);

  // Coming off a trial: everything paid for is new, even modules tried free.
  let r = await startedWithPayment();
  db.seed(`users/${DR}`, {name: 'Dr Pay', status: 'trial', expiresDate: inDays(5),
    enabledModules: ['dashboard', 'revenue', 'ai_assistant']});
  paid(r);
  await deliver(success(r));
  let receipt = db.peek(`payment_transactions/${order(r.orderId).transactionId}`);
  assert.deepStrictEqual(receipt.addedModules.sort(), ['ai_assistant', 'revenue']);
  assert.deepStrictEqual(receipt.renewedModules, []);
  assert.strictEqual(receipt.previousStatus, 'trial');

  // On a running paid plan with revenue: revenue is renewed, the scribe is new.
  db.store.clear();
  r = await startedWithPayment();
  db.seed(`users/${DR}`, {name: 'Dr Pay', status: 'active', expiresDate: inDays(3),
    enabledModules: ['dashboard', 'revenue']});
  paid(r);
  await deliver(success(r));
  receipt = db.peek(`payment_transactions/${order(r.orderId).transactionId}`);
  assert.deepStrictEqual(receipt.addedModules, ['ai_assistant']);
  assert.deepStrictEqual(receipt.renewedModules, ['revenue']);
  assert.strictEqual(receipt.previousStatus, 'active');

  // A paid plan that has run out owns nothing any more.
  db.store.clear();
  r = await startedWithPayment();
  db.seed(`users/${DR}`, {name: 'Dr Pay', status: 'active', expiresDate: inDays(-1),
    enabledModules: ['dashboard', 'revenue', 'ai_assistant']});
  paid(r);
  await deliver(success(r));
  receipt = db.peek(`payment_transactions/${order(r.orderId).transactionId}`);
  assert.deepStrictEqual(receipt.addedModules.sort(), ['ai_assistant', 'revenue']);
  assert.deepStrictEqual(receipt.renewedModules, []);
});

test('a replayed SUCCESS changes nothing', async () => {
  const r = await startedWithPayment();
  paid(r);
  await deliver(success(r));
  const first = order(r.orderId).transactionId;
  const again = await deliver(success(r));
  assert.strictEqual(again.body.outcome, 'already_paid');
  assert.strictEqual(order(r.orderId).transactionId, first);
  assert.strictEqual(db.all('payment_transactions').length, 1);
});

test('a bad or missing signature is refused before anything is read', async () => {
  const r = await startedWithPayment();
  paid(r);
  assert.strictEqual((await deliver(success(r), {secret: 'guessed'})).status, 401);
  assert.strictEqual((await deliver(success(r), {signature: ''})).status, 401);
  assert.strictEqual(order(r.orderId).status, 'pending');
  assert.strictEqual(user().status, 'expired');
});

test('a signed SUCCESS the gateway does not stand behind goes to review, not paid', async () => {
  const r = await startedWithPayment();
  // The gateway still says ACTIVE: the webhook alone is not enough.
  const res = await deliver(success(r));
  assert.strictEqual(res.body.outcome, 'review');
  assert.strictEqual(order(r.orderId).status, 'review');
  assert.strictEqual(order(r.orderId).review.reason, 'gateway_disagrees');
  assert.strictEqual(user().status, 'expired');
});

test('the wrong amount, or no UTR, goes to review', async () => {
  const a = await startedWithPayment();
  paid(a);
  await deliver(success(a, {amountPaise: 100}));
  assert.strictEqual(order(a.orderId).review.reason, 'amount_mismatch');

  const b = await call({action: 'start', modules: ['revenue']});
  const bPay = order(b.orderId).paymentId;
  gateway.payments.get(bPay).status = 'SUCCESS';
  await deliver(success({...b, paymentId: bPay}, {utr: ''}));
  assert.strictEqual(order(b.orderId).review.reason, 'no_utr');
  assert.strictEqual(user().status, 'expired');
});

test('one UTR pays for one order only', async () => {
  const a = await startedWithPayment();
  paid(a);
  await deliver(success(a));
  const b = await call({action: 'start', modules: ['revenue', 'ai_assistant']});
  const bPay = order(b.orderId).paymentId;
  gateway.payments.get(bPay).status = 'SUCCESS';
  const res = await deliver(success({...b, paymentId: bPay}));
  assert.strictEqual(res.body.outcome, 'review');
  assert.strictEqual(order(b.orderId).review.reason, 'utr_reused');
});

test('a payment that arrives after the doctor cancelled is still honoured', async () => {
  const r = await startedWithPayment();
  await call({action: 'cancel', orderId: r.orderId});
  gateway.payments.get(r.paymentId).status = 'SUCCESS';
  const res = await deliver(success(r));
  assert.strictEqual(res.body.outcome, 'paid');
  assert.strictEqual(user().status, 'active');
});

test('FAILED and EXPIRED close a pending order but never a paid one', async () => {
  const r = await startedWithPayment();
  await deliver({event: 'EXPIRED', paymentId: r.paymentId, orderId: r.orderId});
  assert.strictEqual(order(r.orderId).status, 'expired');

  const s = await call({action: 'start', modules: ['revenue']});
  const sPay = order(s.orderId).paymentId;
  gateway.payments.get(sPay).status = 'SUCCESS';
  await deliver(success({...s, paymentId: sPay}, {utr: '499999999999'}));
  await deliver({event: 'FAILED', paymentId: sPay, orderId: s.orderId});
  assert.strictEqual(order(s.orderId).status, 'paid');
});

test('unknown orders and mismatched payment ids are ignored', async () => {
  const r = await startedWithPayment();
  paid(r);
  assert.strictEqual((await deliver(success(r, {orderId: 'NotAnOrderOfOurs1'}))).body.outcome, 'unknown_order');
  assert.strictEqual((await deliver(success(r, {orderId: '../users/x'}))).body.outcome, 'ignored');
  assert.strictEqual((await deliver(success(r, {paymentId: 'pay-other'}))).body.outcome, 'payment_mismatch');
  assert.strictEqual(order(r.orderId).status, 'pending');
});

test('gateway unreachable while confirming: 503 so YouPI retries, then it settles', async () => {
  const r = await startedWithPayment();
  paid(r);
  gateway.down = true;
  assert.strictEqual((await deliver(success(r))).status, 503);
  assert.strictEqual(order(r.orderId).status, 'pending');
  gateway.down = false;
  assert.strictEqual((await deliver(success(r))).body.outcome, 'paid');
});

test('signature check: no secret configured means refuse, not accept', () => {
  const raw = Buffer.from('{}');
  const sig = `sha256=${crypto.createHmac('sha256', '').update(raw).digest('hex')}`;
  assert.deepStrictEqual(verifyGatewaySignature(raw, sig, ''), {ok: false, reason: 'secret_unset'});
});

section('test payments');

/** Runs [fn] with test payments switched on for [uids] in [project]. */
async function withMock(fn, project = 'svayatta-crudoc-dev', uids = `x, ${DR}`) {
  const saved = {mock: process.env.PLAN_PAYMENTS_MOCK, project: process.env.GCLOUD_PROJECT};
  process.env.PLAN_PAYMENTS_MOCK = 'true';
  process.env.PLAN_PAYMENTS_MOCK_UIDS = uids;
  process.env.GCLOUD_PROJECT = project;
  try {
    await fn();
  } finally {
    delete process.env.PLAN_PAYMENTS_MOCK_UIDS;
    if (saved.mock === undefined) delete process.env.PLAN_PAYMENTS_MOCK;
    else process.env.PLAN_PAYMENTS_MOCK = saved.mock;
    if (saved.project === undefined) delete process.env.GCLOUD_PROJECT;
    else process.env.GCLOUD_PROJECT = saved.project;
  }
}

test('off by default, and off on any project not on the list', async () => {
  assert.strictEqual(mockPaymentsEnabled(DR), false);
  await withMock(async () => {
    assert.strictEqual(mockPaymentsEnabled(DR), false);
    const r = await started();
    assert.ok(r.checkoutUrl, 'went to the real gateway');
    await rejects('failed-precondition', call({action: 'mockPay', orderId: r.orderId}));
    assert.strictEqual(user().status, 'expired');
  }, 'svayatta-crudoc-prod');
});

test('a doctor who is not a listed test account pays for real', async () => {
  for (const uids of ['', 'someone-else', `${DR}-2`]) {
    await withMock(async () => {
      const r = await started();
      assert.ok(r.checkoutUrl, 'went to the real gateway');
      assert.strictEqual(r.mock, undefined);
      await rejects('failed-precondition', call({action: 'mockPay', orderId: r.orderId}));
      assert.strictEqual(user().status, 'expired');
    }, 'svayatta-crudoc-dev', uids);
  }
  // The emulator needs no list.
  await withMock(async () => assert.strictEqual(mockPaymentsEnabled(DR), true), 'demo-crudoc', '');
});

test('a test checkout skips the gateway, then mockPay unlocks the plan with a marked receipt', async () => {
  const {Timestamp} = require('firebase-admin/firestore');
  await withMock(async () => {
    db.seed(`users/${DR}`, {
      name: 'Dr Pay', email: 'pay@clinic.test', status: 'active',
      expiresDate: Timestamp.fromMillis(Date.now() + 10 * 86400000),
      enabledModules: ['dashboard', 'revenue'],
    });
    const r = await call({action: 'start', modules: ['revenue', 'home_visits']});
    assert.strictEqual(r.mock, true);
    assert.strictEqual(r.checkoutUrl, null);
    assert.strictEqual(r.amountPaise, (999 + 1499) * 100);
    assert.strictEqual(gateway.calls.length, 0);
    assert.strictEqual(order(r.orderId).status, 'pending');

    await rejects('not-found', call({action: 'mockPay', orderId: r.orderId}, 'x'));
    const out = await call({action: 'mockPay', orderId: r.orderId});
    assert.strictEqual(out.status, 'paid');

    const o = order(r.orderId);
    assert.strictEqual(o.status, 'paid');
    assert.ok(user().enabledModules.includes('home_visits'));
    assert.strictEqual(user().status, 'active');
    const receipt = db.peek(`payment_transactions/${o.transactionId}`);
    assert.strictEqual(receipt.status, 'success');
    assert.strictEqual(receipt.gateway, 'mock');
    assert.strictEqual(receipt.mock, true);
    assert.strictEqual(receipt.amount, 2498);
    assert.deepStrictEqual(receipt.addedModules, ['home_visits']);
    assert.deepStrictEqual(receipt.renewedModules, ['revenue']);

    // Paying again changes nothing.
    const again = await call({action: 'mockPay', orderId: r.orderId});
    assert.strictEqual(again.transactionId, o.transactionId);
    assert.strictEqual(db.all('payment_transactions').length, 1);
  });
});

test('mockPay never pays a real gateway order or a cancelled one', async () => {
  const real = await started();
  await withMock(async () => {
    await rejects('not-found', call({action: 'mockPay', orderId: real.orderId}));
    const r = await call({action: 'start', modules: ['revenue']});
    await call({action: 'cancel', orderId: r.orderId});
    await rejects('failed-precondition', call({action: 'mockPay', orderId: r.orderId}));
    assert.strictEqual(user().status, 'expired');
  });
});

section('Sarvam page credits');

const credits = () => db.peek(`scan_credits/${DR}`);

/** startPages for [pages], plus the gateway's paymentId. */
async function startedPages(pages = 25, data = {}) {
  db.seed(`users/${DR}`, {name: 'Dr Pay', email: 'pay@clinic.test', status: 'expired', enabledModules: ['patients']});
  const r = await call({action: 'startPages', pages, ...data});
  return {...r, paymentId: order(r.orderId).paymentId};
}

test('startPages prices on the server, from the page count only', async () => {
  const r = await startedPages(25, {amountPaise: 1, amount: 1, price: 1});
  assert.strictEqual(r.amountPaise, 7000);
  assert.strictEqual(r.pages, 25);
  assert.deepStrictEqual(r.modules, []);
  assert.ok(r.checkoutUrl.startsWith('https://pay.test/checkout/'));
  const o = order(r.orderId);
  assert.strictEqual(o.kind, 'scan_pages');
  assert.strictEqual(o.pages, 25);
  assert.strictEqual(o.clinicId, DR);
  assert.strictEqual(o.status, 'pending');
  const sent = gateway.calls.find((c) => c.method === 'POST' && c.url.endsWith('/payments')).body;
  assert.strictEqual(sent.amount, '70.00');
  assert.strictEqual(sent.metadata.kind, 'crudoc_scan_pages');
});

test('startPages refuses a bad page count before anything is created', async () => {
  for (const pages of [9, 501, 0, -10, 12.5, '25', null, undefined, NaN, 1e12]) {
    await rejects('invalid-argument', call({action: 'startPages', pages}));
  }
  assert.strictEqual(db.all(PLAN_PAYMENTS).length, 0);
  await rejects('unauthenticated', planPayments.run({auth: null, data: {action: 'startPages', pages: 10}}));
});

test('a stranger cannot start page orders for someone else\'s clinic', async () => {
  db.seed('clinics/boss', {name: 'C'});
  db.seed('clinics/boss/members/nurse', {active: true, roleId: 'assistant', perms: []});
  db.seed('clinics/boss/members/adm', {active: true, roleId: 'admin', perms: []});
  await rejects('permission-denied', call({action: 'startPages', pages: 10, clinicId: 'boss'}, 'nobody'));
  await rejects('permission-denied', call({action: 'startPages', pages: 10, clinicId: 'boss'}, 'nurse'));
  const r = await call({action: 'startPages', pages: 10, clinicId: 'boss'}, 'adm');
  assert.strictEqual(order(r.orderId).clinicId, 'boss');
  assert.strictEqual(order(r.orderId).doctorId, 'adm');
});

test('a paid page order credits the pages once, leaves the plan alone, and writes a receipt', async () => {
  const r = await startedPages(50);
  assert.strictEqual(r.amountPaise, 12500);
  const before = {...user()};
  paid(r);
  const res = await deliver(success(r));
  assert.strictEqual(res.body.outcome, 'paid');

  assert.strictEqual(credits().balance, 50);
  assert.strictEqual(credits().purchased, 50);
  assert.strictEqual(credits().used, 0);
  const row = db.peek(`scan_credit_ledger/purchase_${r.orderId}`);
  assert.strictEqual(row.reason, 'purchase');
  assert.strictEqual(row.delta, 50);
  assert.strictEqual(row.balanceAfter, 50);
  assert.strictEqual(row.orderId, r.orderId);
  assert.strictEqual(row.clinicId, DR);

  const o = order(r.orderId);
  assert.strictEqual(o.status, 'paid');
  const receipt = db.peek(`payment_transactions/${o.transactionId}`);
  assert.strictEqual(receipt.status, 'success');
  assert.strictEqual(receipt.amount, 125);
  assert.strictEqual(receipt.kind, 'scan_pages');
  assert.strictEqual(receipt.pages, 50);
  assert.strictEqual(receipt.transactionReference, '412345678901');
  // The doctor's subscription is untouched.
  assert.deepStrictEqual(user(), before);
});

test('a replayed webhook, or two at once, never credits twice', async () => {
  const r = await startedPages(10);
  paid(r);
  await deliver(success(r));
  const again = await deliver(success(r));
  assert.strictEqual(again.body.outcome, 'already_paid');
  assert.strictEqual(credits().balance, 10);
  assert.strictEqual(db.all('payment_transactions').length, 1);
  assert.strictEqual(db.all('scan_credit_ledger').length, 1);

  // Even with the order not yet marked paid, the ledger row stops a second credit.
  db.store.set(`${PLAN_PAYMENTS}/${r.orderId}`, {...order(r.orderId), status: 'pending'});
  await deliver(success(r));
  assert.strictEqual(credits().balance, 10);
  assert.strictEqual(db.all('payment_transactions').length, 1);
});

test('page orders go through the same checks: wrong amount, unconfirmed or reused UTR give no credit', async () => {
  const a = await startedPages(10);
  await deliver(success(a, {amountPaise: 100}));
  assert.strictEqual(order(a.orderId).status, 'review');
  const b = await startedPages(10);
  await deliver(success(b)); // gateway never paid it
  assert.strictEqual(order(b.orderId).status, 'review');
  assert.strictEqual(db.peek(`scan_credits/${DR}`), undefined);
  const c = await startedPages(10);
  paid(c);
  await deliver(success(c));
  const d = await startedPages(10);
  paid(d);
  await deliver(success(d)); // same UTR as c
  assert.strictEqual(order(d.orderId).status, 'review');
  assert.strictEqual(credits().balance, 10);
});

test('page credits add to what is left, on the clinic named by the order', async () => {
  db.seed(`scan_credits/${DR}`, {balance: 3, purchased: 10, used: 7});
  const r = await startedPages(10);
  paid(r);
  await deliver(success(r));
  assert.deepStrictEqual(
    [credits().balance, credits().purchased, credits().used], [13, 20, 7]);
});

test('test payments buy pages too, once', async () => {
  await withMock(async () => {
    db.seed(`users/${DR}`, {name: 'Dr Pay', status: 'expired'});
    const r = await call({action: 'startPages', pages: 10});
    assert.strictEqual(r.mock, true);
    assert.strictEqual(r.amountPaise, 3000);
    await call({action: 'mockPay', orderId: r.orderId});
    await call({action: 'mockPay', orderId: r.orderId});
    assert.strictEqual(credits().balance, 10);
    assert.strictEqual(user().status, 'expired');
    assert.strictEqual(db.all('payment_transactions').length, 1);
  });
});

section('AI receptionist number');

/** startVoiceNumber for a doctor on the AI calling plan, plus the gateway's paymentId. */
async function startedNumber(data = {}, modules = ['ai_agentic_calling']) {
  db.seed(`users/${DR}`, {name: 'Dr Pay', email: 'pay@clinic.test', status: 'active', enabledModules: modules});
  const r = await call({action: 'startVoiceNumber', publishedNumber: '98220 11111', ...data});
  return {...r, paymentId: order(r.orderId).paymentId};
}

test('the number costs ₹60 unless Super Admin sets another fee, priced on the server', async () => {
  const r = await startedNumber({amountPaise: 1});
  assert.strictEqual(r.amountPaise, 6000);
  assert.strictEqual(r.kind, 'voice_number');
  const o = order(r.orderId);
  assert.strictEqual(o.kind, 'voice_number');
  assert.strictEqual(o.clinicId, DR);
  assert.strictEqual(o.publishedNumber, '919822011111');
  assert.strictEqual(o.transferNumber, null);
  const sent = gateway.calls.find((c) => c.method === 'POST' && c.url.endsWith('/payments')).body;
  assert.strictEqual(sent.amount, '60.00');
  assert.strictEqual(sent.metadata.kind, 'crudoc_voice_number');

  db.store.clear();
  db.seed('platform_settings/voice_receptionist', {numberFeeInr: 99});
  assert.strictEqual((await startedNumber()).amountPaise, 9900);
});

test('no number without the AI calling plan, a real phone number, or a sensible reception number', async () => {
  db.seed(`users/${DR}`, {name: 'Dr Pay', enabledModules: ['revenue']});
  await rejects('failed-precondition', call({action: 'startVoiceNumber', publishedNumber: '9822011111'}));
  db.seed(`users/${DR}`, {name: 'Dr Pay', enabledModules: ['ai_agentic_calling']});
  await rejects('invalid-argument', call({action: 'startVoiceNumber', publishedNumber: '12345'}));
  await rejects('invalid-argument', call({action: 'startVoiceNumber', publishedNumber: '9822011111', transferNumber: 'x'}));
  await rejects('invalid-argument',
    call({action: 'startVoiceNumber', publishedNumber: '9822011111', transferNumber: '+91 98220 11111'}));
  assert.strictEqual(db.all(PLAN_PAYMENTS).length, 0);
});

test('one number per clinic: refused while one is live or on its way', async () => {
  db.seed('voice_lines/918064261740', {doctorId: DR, released: false});
  await rejects('already-exists', startedNumber());
  db.store.clear();
  db.seed('voice_requests/old', {clinicId: DR, status: 'waiting_number'});
  await rejects('already-exists', startedNumber());
  db.store.clear();
  db.seed('voice_lines/918064261741', {doctorId: 'someone-else', publishedNumber: '919822011111', released: false});
  await rejects('already-exists', startedNumber());
});

test('paid: the request for a number is recorded once, with a receipt, and the plan is untouched', async () => {
  const r = await startedNumber({transferNumber: '9822022222'});
  const before = {...user()};
  paid(r);
  assert.strictEqual((await deliver(success(r))).body.outcome, 'paid');
  assert.strictEqual((await deliver(success(r))).body.outcome, 'already_paid');

  const req = db.peek(`voice_requests/${r.orderId}`);
  assert.strictEqual(req.status, 'paid');
  assert.strictEqual(req.clinicId, DR);
  assert.strictEqual(req.publishedNumber, '919822011111');
  assert.strictEqual(req.transferNumber, '919822022222');
  assert.strictEqual(req.amountInr, 60);
  assert.strictEqual(req.aiNumber, null);
  const o = order(r.orderId);
  assert.strictEqual(o.status, 'paid');
  assert.strictEqual(req.transactionId, o.transactionId);
  const receipt = db.peek(`payment_transactions/${o.transactionId}`);
  assert.strictEqual(receipt.kind, 'voice_number');
  assert.strictEqual(receipt.amount, 60);
  assert.strictEqual(db.all('payment_transactions').length, 1);
  assert.deepStrictEqual(user().enabledModules, before.enabledModules);
  assert.strictEqual(user().status, before.status);
});

test('a test payment records the number request too, once', async () => {
  await withMock(async () => {
    db.seed(`users/${DR}`, {name: 'Dr Pay', enabledModules: ['ai_agentic_calling']});
    const r = await call({action: 'startVoiceNumber', publishedNumber: '9822011111'});
    assert.strictEqual(r.mock, true);
    await call({action: 'mockPay', orderId: r.orderId});
    await call({action: 'mockPay', orderId: r.orderId});
    assert.strictEqual(db.peek(`voice_requests/${r.orderId}`).status, 'paid');
    assert.strictEqual(db.all('voice_requests').length, 1);
    assert.strictEqual(db.all('payment_transactions').length, 1);
  });
});

(async () => {
  for (const t of queue) await t();
  console.log(`\n${passed} passed`);
})();

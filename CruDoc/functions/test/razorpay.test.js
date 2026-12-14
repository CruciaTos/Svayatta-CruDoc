/**
 * Tests for a clinic collecting payments through its own Razorpay account
 * (src/razorpay).
 *
 * Run with:  npm run build && node test/razorpay.test.js
 *
 * The real callables and webhook run against the in-memory Firestore fake and
 * a fake Razorpay (global fetch).
 */
process.env.PATIENT_KEK_PEPPER = 'test-pepper-not-the-real-one';
process.env.GCLOUD_PROJECT = 'demo-crudoc';

const assert = require('assert');
const crypto = require('crypto');
const {NestedFakeDb, installNestedFake, Timestamp} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

// ---- fake Razorpay ---------------------------------------------------------
const rzp = {calls: [], authOk: true, down: false, qrStatus: 200, closeStatus: 200, qrPayments: [], link: {}, payment: null};
let next = 1;
global.fetch = async (url, init = {}) => {
  const method = init.method || 'GET';
  const path = url.replace('https://api.razorpay.com', '');
  rzp.calls.push({path, method, headers: init.headers || {}, body: init.body ? JSON.parse(init.body) : null});
  if (rzp.down) throw new Error('connect ECONNREFUSED');
  const json = (status, body) => ({ok: status >= 200 && status < 300, status, json: async () => body});
  if (!rzp.authOk) return json(401, {error: {code: 'BAD_REQUEST_ERROR'}});
  if (path === '/v1/payments?count=1') return json(200, {items: []});
  if (method === 'POST' && path === '/v1/payments/qr_codes') {
    if (rzp.qrStatus !== 200) return json(rzp.qrStatus, {error: {description: 'UPI QR is not enabled'}});
    const id = `qr_${next++}`;
    return json(200, {id, image_url: `https://rzp.io/i/${id}`});
  }
  if (method === 'POST' && path === '/v1/payment_links/') {
    const id = `plink_${next++}`;
    return json(200, {id, short_url: `https://rzp.io/l/${id}`});
  }
  if (path.endsWith('/payments')) return json(200, {items: rzp.qrPayments});
  if (path.endsWith('/close') || path.endsWith('/cancel')) return json(rzp.closeStatus, {});
  if (path.startsWith('/v1/payment_links/')) return json(200, rzp.link);
  if (path.startsWith('/v1/payments/pay_') && rzp.payment) return json(200, rzp.payment);
  return json(404, {});
};

const {
  razorpayConnect, razorpayDisconnect, razorpayCreateRequest, razorpayCheckRequest, razorpayCancelRequest,
} = require('../lib/razorpay/endpoints');
const {razorpayWebhook} = require('../lib/razorpay/webhook');

// ---- harness ---------------------------------------------------------------
let passed = 0;
const queue = [];
function test(name, fn) {
  queue.push(async () => {
    db.store.clear();
    Object.assign(rzp, {calls: [], authOk: true, down: false, qrStatus: 200, closeStatus: 200, qrPayments: [], link: {}, payment: null});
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
async function rejects(code, promise) {
  try {
    await promise;
  } catch (err) {
    assert.strictEqual(err.code, code, `expected ${code}, got ${err.code} (${err.message})`);
    return err;
  }
  assert.fail(`expected ${code}, but it succeeded`);
}

const OWNER = 'owner-1';
const RECEP = 'recep-1';
const NURSE = 'nurse-1';
const KEYS = {keyId: 'rzp_test_AbCdEf123456', keySecret: 'secret-secret-123'};
const call = (fn, data = {}, uid = OWNER, token = {}) =>
  fn.run({auth: {uid, token}, data: {clinicId: OWNER, ...data}});

function seedTeam() {
  db.seed(`users/${RECEP}`, {clinicId: OWNER});
  db.seed(`users/${NURSE}`, {clinicId: OWNER});
  db.seed(`clinics/${OWNER}/members/${RECEP}`, {active: true, roleId: 'receptionist', perms: ['billing']});
  db.seed(`clinics/${OWNER}/members/${NURSE}`, {active: true, roleId: 'assistant', perms: ['schedule']});
}

/** Connected clinic; returns the webhook secret. */
async function connected() {
  seedTeam();
  return (await call(razorpayConnect, KEYS)).webhookSecret;
}

const create = (extra = {}, uid = RECEP) =>
  call(razorpayCreateRequest, {invoiceId: 'inv-1', amountPaise: 50000, ...extra}, uid);
const request = (id) => db.peek(`clinics/${OWNER}/payment_requests/${id}`);

/** Delivers [event] to the webhook, signed with [secret]. */
async function deliver(event, secret, {clinic = OWNER, method = 'POST', tamper = false} = {}) {
  const raw = Buffer.from(JSON.stringify(event));
  const sig = crypto.createHmac('sha256', secret).update(raw).digest('hex');
  const req = {
    method,
    query: {clinic},
    headers: {'x-razorpay-signature': sig},
    rawBody: tamper ? Buffer.concat([raw, Buffer.from(' ')]) : raw,
    body: event,
    on: () => {},
  };
  let status = 0;
  const res = {
    status(c) {
      status = c;
      return res;
    },
    send: () => res,
    on: () => {},
    setHeader: () => {},
    getHeader: () => undefined,
  };
  await razorpayWebhook(req, res);
  return status;
}

const qrEvent = (rzpId, payment = {}) => ({
  event: 'qr_code.credited',
  payload: {
    payment: {entity: {id: 'pay_1', amount: 50000, status: 'captured', method: 'upi', ...payment}},
    qr_code: {entity: {id: rzpId}},
  },
});
const linkEvent = (rzpId) => ({
  event: 'payment_link.paid',
  payload: {
    payment: {entity: {id: 'pay_2', amount: 50000, status: 'captured', method: 'card'}},
    payment_link: {entity: {id: rzpId}},
  },
});

// ---- tests -----------------------------------------------------------------
test('connect seals both secrets and tells the app only what it may show', async () => {
  const out = await call(razorpayConnect, KEYS);
  assert.strictEqual(out.mode, 'test');
  assert.strictEqual(out.webhookUrl,
    `https://asia-south1-demo-crudoc.cloudfunctions.net/razorpayWebhook?clinic=${OWNER}`);
  const secret = db.peek(`clinics/${OWNER}/private/razorpay`);
  assert.strictEqual(secret.keyId, KEYS.keyId);
  const stored = JSON.stringify(secret);
  assert.ok(!stored.includes(KEYS.keySecret) && !stored.includes(out.webhookSecret));
  const status = db.peek(`clinics/${OWNER}/online_payments/razorpay`);
  assert.strictEqual(status.connected, true);
  assert.strictEqual(status.keyIdMasked, 'rzp_test_****3456');
  assert.ok(!JSON.stringify(status).includes(KEYS.keyId));

  await call(razorpayDisconnect);
  assert.strictEqual(db.peek(`clinics/${OWNER}/private/razorpay`), undefined);
  assert.strictEqual(db.peek(`clinics/${OWNER}/online_payments/razorpay`).connected, false);
  await rejects('failed-precondition', create({}, OWNER));
});

test('connect refuses keys Razorpay does not accept', async () => {
  rzp.authOk = false;
  await rejects('invalid-argument', call(razorpayConnect, KEYS));
  await rejects('invalid-argument', call(razorpayConnect, {keyId: 'nope', keySecret: 'x'}));
  assert.strictEqual(db.peek(`clinics/${OWNER}/private/razorpay`), undefined);
});

test('permissions: owner sets up, billing collects, nobody else does either', async () => {
  await connected();
  await rejects('unauthenticated', razorpayConnect.run({data: {clinicId: OWNER, ...KEYS}}));
  await rejects('permission-denied', call(razorpayConnect, KEYS, RECEP));
  await rejects('permission-denied', call(razorpayDisconnect, {}, RECEP));
  await rejects('permission-denied', create({}, NURSE));
  await rejects('permission-denied', create({}, 'stranger'));
  await rejects('permission-denied', call(razorpayConnect, KEYS, OWNER, {role: 'superAdmin'}));
  await rejects('permission-denied', call(razorpayCreateRequest,
    {invoiceId: 'inv-1', amountPaise: 50000}, OWNER, {role: 'superAdmin'}));
  const {requestId} = await create();
  await rejects('permission-denied', call(razorpayCheckRequest, {requestId}, NURSE));
  await rejects('permission-denied', call(razorpayCancelRequest, {requestId}, NURSE));
});

test('creates a UPI QR once, and hands the same one back while it is open', async () => {
  await connected();
  rzp.calls.length = 0;
  const first = await create({note: 'Root canal, Asha'});
  assert.strictEqual(first.kind, 'qr');
  const sent = rzp.calls[0];
  assert.strictEqual(sent.body.payment_amount, 50000);
  assert.deepStrictEqual(sent.body.notes, {clinicId: OWNER, requestId: first.requestId});
  // The note stays with us.
  assert.ok(!JSON.stringify(sent.body).includes('Asha'));
  const doc = request(first.requestId);
  assert.strictEqual(doc.status, 'waiting');
  assert.strictEqual(doc.createdBy, RECEP);
  assert.strictEqual(doc.expiresAt.toMillis(), first.expiresAt);
  assert.deepStrictEqual(await create(), first);
  assert.strictEqual(rzp.calls.length, 1);
  assert.notStrictEqual((await create({amountPaise: 60000})).requestId, first.requestId);
  await rejects('invalid-argument', create({amountPaise: 99}));
  await rejects('invalid-argument', create({amountPaise: 100.5}));
});

test('falls back to a payment link when UPI QR is refused', async () => {
  await connected();
  rzp.qrStatus = 400;
  const out = await create();
  assert.strictEqual(out.kind, 'link');
  assert.ok(out.url.startsWith('https://rzp.io/l/'));
  const sent = rzp.calls[rzp.calls.length - 1];
  assert.strictEqual(sent.body.amount, 50000);
  assert.strictEqual(sent.body.reference_id, out.requestId);
  assert.ok(out.requestId.length <= 40);
  rzp.qrStatus = 500;
  await rejects('unavailable', create({invoiceId: 'inv-2'}));
});

test('webhook: a bad signature, clinic or method changes nothing', async () => {
  const secret = await connected();
  const {requestId} = await create();
  const event = qrEvent(request(requestId).rzpId);
  assert.strictEqual(await deliver(event, 'wrong-secret'), 401);
  assert.strictEqual(await deliver(event, secret, {tamper: true}), 401);
  assert.strictEqual(await deliver(event, secret, {clinic: 'other-clinic'}), 401);
  assert.strictEqual(await deliver(event, secret, {clinic: 'a/b'}), 401);
  assert.strictEqual(await deliver(event, secret, {method: 'GET'}), 405);
  assert.strictEqual(request(requestId).status, 'waiting');
});

test('webhook: marks paid once, however often the event comes', async () => {
  const secret = await connected();
  const {requestId} = await create();
  const rzpId = request(requestId).rzpId;
  assert.strictEqual(await deliver(qrEvent(rzpId), secret), 200);
  const paid = request(requestId);
  assert.strictEqual(paid.status, 'paid');
  assert.strictEqual(paid.paymentId, 'pay_1');
  assert.strictEqual(paid.method, 'upi');
  assert.ok(paid.paidAt);
  assert.strictEqual(await deliver(qrEvent(rzpId, {id: 'pay_9'}), secret), 200);
  assert.strictEqual(request(requestId).paymentId, 'pay_1');
  assert.ok(db.peek(`clinics/${OWNER}/online_payments/razorpay`).lastWebhookAt);
  assert.strictEqual((await call(razorpayCancelRequest, {requestId})).status, 'paid');
});

test('webhook: wrong amount, unknown ids and unknown events are ignored', async () => {
  const secret = await connected();
  const {requestId} = await create();
  const rzpId = request(requestId).rzpId;
  assert.strictEqual(await deliver(qrEvent(rzpId, {amount: 100}), secret), 200);
  assert.strictEqual(await deliver(qrEvent('qr_unknown'), secret), 200);
  assert.strictEqual(await deliver({event: 'refund.created'}, secret), 200);
  assert.strictEqual(request(requestId).status, 'waiting');
});

test('webhook: money for an expired or cancelled link still counts', async () => {
  const secret = await connected();
  rzp.qrStatus = 400;
  const {requestId} = await create();
  assert.strictEqual((await call(razorpayCancelRequest, {requestId})).status, 'cancelled');
  assert.strictEqual(await deliver(linkEvent(request(requestId).rzpId), secret), 200);
  assert.strictEqual(request(requestId).status, 'paid');
  assert.strictEqual(request(requestId).method, 'card');
});

test('check: finds the payment, or expires an old unpaid request', async () => {
  await connected();
  const {requestId} = await create();
  assert.strictEqual((await call(razorpayCheckRequest, {requestId})).status, 'waiting');
  db.write(`clinics/${OWNER}/payment_requests/${requestId}`,
    {expiresAt: Timestamp.fromMillis(Date.now() - 1000)}, true);
  assert.strictEqual((await call(razorpayCheckRequest, {requestId})).status, 'expired');
  rzp.qrPayments = [{id: 'pay_3', amount: 50000, status: 'captured', method: 'upi'}];
  assert.strictEqual((await call(razorpayCheckRequest, {requestId})).status, 'paid');
  assert.strictEqual(request(requestId).paymentId, 'pay_3');
});

test('check: reads a paid payment link', async () => {
  await connected();
  rzp.qrStatus = 400;
  const {requestId} = await create();
  rzp.link = {status: 'paid', amount_paid: 50000, payments: [{payment_id: 'pay_4', status: 'captured', method: 'netbanking'}]};
  assert.strictEqual((await call(razorpayCheckRequest, {requestId})).status, 'paid');
  assert.strictEqual(request(requestId).paymentId, 'pay_4');
  await rejects('not-found', call(razorpayCheckRequest, {requestId: 'missing'}));
});

test('cancel: looks for the money first, then closes at Razorpay', async () => {
  await connected();
  const a = await create();
  rzp.qrPayments = [{id: 'pay_5', amount: 50000, status: 'captured', method: 'upi'}];
  rzp.calls.length = 0;
  assert.strictEqual((await call(razorpayCancelRequest, {requestId: a.requestId})).status, 'paid');
  assert.ok(!rzp.calls.some((c) => c.path.endsWith('/close')));

  rzp.qrPayments = [];
  const b = await create({invoiceId: 'inv-2'});
  rzp.closeStatus = 500;
  await rejects('unavailable', call(razorpayCancelRequest, {requestId: b.requestId}));
  assert.strictEqual(request(b.requestId).status, 'waiting');
  rzp.closeStatus = 200;
  assert.strictEqual((await call(razorpayCancelRequest, {requestId: b.requestId})).status, 'cancelled');
});

test('fee: kept from the webhook, and only when there is one', async () => {
  const secret = await connected();
  const a = await create();
  assert.strictEqual(await deliver(qrEvent(request(a.requestId).rzpId, {fee: 1180, tax: 180}), secret), 200);
  assert.strictEqual(request(a.requestId).feePaise, 1180);
  const b = await create({invoiceId: 'inv-2'});
  assert.strictEqual(await deliver(qrEvent(request(b.requestId).rzpId, {id: 'pay_8', fee: 0}), secret), 200);
  assert.strictEqual(request(b.requestId).status, 'paid');
  assert.ok(!('feePaise' in request(b.requestId)));
});

test('fee: kept by check and cancel, for QRs and links', async () => {
  await connected();
  const paid = {id: 'pay_6', amount: 50000, status: 'captured', method: 'card', fee: 1000};
  const a = await create();
  const b = await create({invoiceId: 'inv-2'});
  rzp.qrPayments = [paid];
  await call(razorpayCheckRequest, {requestId: a.requestId});
  assert.strictEqual(request(a.requestId).feePaise, 1000);
  await call(razorpayCancelRequest, {requestId: b.requestId});
  assert.strictEqual(request(b.requestId).feePaise, 1000);

  rzp.qrStatus = 400;
  const link = await create({invoiceId: 'inv-3'});
  rzp.link = {status: 'paid', amount_paid: 50000, payments: [{payment_id: 'pay_7', status: 'captured', method: 'card'}]};
  rzp.payment = {id: 'pay_7', fee: 590};
  await call(razorpayCheckRequest, {requestId: link.requestId});
  assert.strictEqual(request(link.requestId).feePaise, 590);
});

const secretDoc = () => db.peek(`clinics/${OWNER}/private/razorpay`);
const expire = (id) => db.write(`clinics/${OWNER}/payment_requests/${id}`,
  {expiresAt: Timestamp.fromMillis(Date.now() - 1000)}, true);

test('disconnect: closes open requests and expires old ones first', async () => {
  await connected();
  const open = await create();
  const old = await create({invoiceId: 'inv-2'});
  expire(old.requestId);
  rzp.calls.length = 0;
  await call(razorpayDisconnect);
  assert.strictEqual(request(open.requestId).status, 'cancelled');
  assert.strictEqual(request(old.requestId).status, 'expired');
  assert.strictEqual(rzp.calls.filter((c) => c.path.endsWith('/close')).length, 1);
  assert.strictEqual(secretDoc(), undefined);
});

test('disconnect: money that already arrived is marked paid', async () => {
  await connected();
  const {requestId} = await create();
  rzp.qrPayments = [{id: 'pay_5', amount: 50000, status: 'captured', method: 'upi'}];
  await call(razorpayDisconnect);
  assert.strictEqual(request(requestId).status, 'paid');
  assert.strictEqual(request(requestId).applied, false);
  assert.strictEqual(secretDoc(), undefined);
});

test('disconnect: keeps the keys when a close can be tried again', async () => {
  await connected();
  const {requestId} = await create();
  rzp.closeStatus = 500;
  await rejects('failed-precondition', call(razorpayDisconnect));
  rzp.closeStatus = 200;
  rzp.down = true;
  await rejects('failed-precondition', call(razorpayDisconnect));
  assert.strictEqual(request(requestId).status, 'waiting');
  assert.ok(secretDoc());
  assert.strictEqual(db.peek(`clinics/${OWNER}/online_payments/razorpay`).connected, true);
});

test('disconnect: goes ahead when Razorpay rejects the keys', async () => {
  await connected();
  await create();
  rzp.authOk = false;
  await call(razorpayDisconnect);
  assert.strictEqual(secretDoc(), undefined);
});

test('connect: other keys settle the old ones\' requests, and are never blocked', async () => {
  await connected();
  const a = await create();
  rzp.calls.length = 0;
  await call(razorpayConnect, KEYS);
  assert.strictEqual(request(a.requestId).status, 'waiting');
  assert.strictEqual(rzp.calls.length, 1);

  await call(razorpayConnect, {keyId: 'rzp_test_ZzZzZz999999', keySecret: KEYS.keySecret});
  assert.strictEqual(request(a.requestId).status, 'cancelled');

  const b = await create({invoiceId: 'inv-2'});
  rzp.closeStatus = 500;
  await call(razorpayConnect, KEYS);
  assert.strictEqual(secretDoc().keyId, KEYS.keyId);
  assert.strictEqual(request(b.requestId).status, 'waiting');
});

(async () => {
  for (const run of queue) await run();
  console.log(`\n${passed} passed`);
})();

/**
 * The WhatsApp reminder for an unpaid visit (src/reminders/payment_due), from
 * the visit write to the request Meta receives.
 *
 * Nothing leaves the machine: `fetch` is replaced and the messages it is
 * asked to send are collected in `whatsapps`.
 *
 * Run with:  npm run build && node test/payment-due.test.js
 */
const assert = require('assert');
const crypto = require('crypto');
const admin = require('firebase-admin');

const PEPPER = 'payment-due-test-pepper';
process.env.PATIENT_KEK_PEPPER = PEPPER;
delete process.env.GATEWAY_URL;
process.env.WHATSAPP_ACCESS_TOKEN = 'token';
process.env.WHATSAPP_MODE = 'live';

const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');
const db = new NestedFakeDb();
installNestedFake(db);
const {Timestamp} = admin.firestore;

let whatsapps = [];
let whatsappStatus = 200;
global.fetch = async (url, init) => {
  const reply = (status, json) => ({
    ok: status < 400, status, json: async () => json, text: async () => JSON.stringify(json),
    headers: new Map(),
  });
  if (String(url).includes('graph.facebook')) {
    if (whatsappStatus !== 200) return reply(whatsappStatus, {error: {code: 132001, message: 'no such template'}});
    whatsapps.push(JSON.parse(init.body));
    return reply(200, {messages: [{id: `wamid.${whatsapps.length}`}]});
  }
  throw new Error(`unexpected request to ${url}`);
};

const {deriveKek, wrapKey, encryptField} = require('../lib/crypto/patientCipher');
const {notePaymentDue, sweepPaymentsDue, isQuietHour} =
  require('../lib/reminders/payment_due');

const CLINIC = 'clinic1';
const DEK = crypto.randomBytes(32);
const MIN = 60_000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
/** Mon 21 Dec 2026, 10:00 IST. */
const START = Date.UTC(2026, 11, 21, 4, 30);
let nowMs;

function reset(user = {}) {
  db.store.clear();
  whatsapps = [];
  whatsappStatus = 200;
  nowMs = START;
  process.env.WHATSAPP_PHONE_NUMBER_ID = '1';
  process.env.WHATSAPP_PAYMENT_TEMPLATES = 'approved';
  db.seed(`doctor_keys/${CLINIC}`, {wrappedKey: wrapKey(DEK, deriveKek(CLINIC, PEPPER))});
  db.seed(`users/${CLINIC}`, {
    displayName: 'Dr Ryuk', clinicName: 'Svayatta Clinic',
    clinicPhone: '9876543210', enabledModules: ['omnichannel_messaging'],
    expiresDate: '2099-01-01', ...user,
  });
  db.seed('patients/p1', {
    doctorId: CLINIC,
    firstName: encryptField('Kavya', DEK), lastName: encryptField('Iyer', DEK),
    phone: encryptField('9123456780', DEK),
  });
}

const deps = () => ({now: () => new Date(nowMs)});

const visit = (extra = {}) => ({
  doctorId: CLINIC, patientId: 'p1', status: 'completed', isPaid: false,
  isDeleted: false, scheduledStart: Timestamp.fromMillis(START - 15 * MIN),
  ...extra,
});

/** Writes the visit and runs its trigger. */
async function write(data, id = 'v1', col = 'appointments') {
  const before = db.peek(`${col}/${id}`);
  db.seed(`${col}/${id}`, data);
  return notePaymentDue(id, col, before, db.peek(`${col}/${id}`), deps());
}

const finish = async (extra = {}) => {
  await write(visit({status: 'scheduled'}));
  return write(visit(extra));
};

async function later(minutes = 30) {
  nowMs += minutes * MIN;
  return sweepPaymentsDue(deps());
}

const nudge = () => db.peek(`clinics/${CLINIC}/money/nudge_v1`);
const log = () => db.peek(`clinics/${CLINIC}/reminder_log/payment_due_v1_once`);
const params = () =>
  whatsapps[0].template.components[0].parameters.map((p) => p.text);

const tests = [];
const test = (name, fn) => tests.push([name, fn]);

test('30 minutes after finishing, one WhatsApp and no email', async () => {
  reset();
  assert.strictEqual(await finish(), 'scheduled');
  assert.strictEqual(nudge().state, 'waiting');
  assert.strictEqual(nudge().dueAt.toMillis(), START + 30 * MIN);
  await later(25);
  assert.strictEqual(whatsapps.length, 0);
  await later(5);
  assert.strictEqual(whatsapps.length, 1);
  assert.strictEqual(whatsapps[0].template.name, 'payment_due_v1');
  assert.strictEqual(whatsapps[0].to, '919123456780');
  assert.deepStrictEqual(params(), ['Kavya', 'Svayatta Clinic', 'Mon, 21 Dec']);
  assert.strictEqual(log().channel, 'whatsapp');
  assert.strictEqual(log().status, 'sent');
  assert.strictEqual(nudge().state, 'sent');
  await later(5);
  assert.strictEqual(whatsapps.length, 1);
});

test('paid before it is due: nothing', async () => {
  reset();
  await finish();
  db.seed('appointments/v1', visit({isPaid: true, amountCharged: 500}));
  await later();
  assert.strictEqual(whatsapps.length, 0);
});

test('No charge (paid 0) drops it', async () => {
  reset();
  await finish();
  assert.strictEqual(
    await write(visit({isPaid: true, amountCharged: 0})), 'cancelled');
  await later();
  assert.strictEqual(whatsapps.length, 0);
});

test('reopened and finished again is still one message', async () => {
  reset();
  await finish();
  assert.strictEqual(await write(visit({status: 'scheduled'})), 'cancelled');
  assert.strictEqual(nudge().state, 'cancelled');
  await later();
  assert.strictEqual(whatsapps.length, 0);
  assert.strictEqual(await write(visit()), 'scheduled');
  await later();
  assert.strictEqual(whatsapps.length, 1);
  await write(visit({status: 'scheduled'}));
  assert.strictEqual(await write(visit()), 'ignored');
  await later();
  assert.strictEqual(whatsapps.length, 1);
});

test('the log stops a second message even if the queue is lost', async () => {
  reset();
  await finish();
  await later();
  db.store.delete(`payment_due/${CLINIC}_v1`);
  await write(visit({status: 'scheduled'}));
  await write(visit());
  await later();
  assert.strictEqual(whatsapps.length, 1);
});

test("Don't send is obeyed, and survives finishing again", async () => {
  reset();
  await finish();
  db.seed(`clinics/${CLINIC}/money/nudge_v1`, {...nudge(), off: true});
  await later();
  assert.strictEqual(whatsapps.length, 0);
  await write(visit({status: 'scheduled'}));
  assert.strictEqual(await write(visit()), 'ignored');
});

test('editing a finished visit notes nothing', async () => {
  reset();
  db.seed('appointments/v1', visit());
  assert.strictEqual(await write(visit({therapistNotes: 'x'})), 'ignored');
});

const covered = [
  ['a payment for the visit', () => db.seed('revenue_entries/r1',
    {doctorId: CLINIC, visitId: 'v1', patientId: 'p1', date: Timestamp.fromMillis(START)})],
  ['a payment from the patient that day', () => db.seed('revenue_entries/r1',
    {doctorId: CLINIC, patientId: 'p1', date: Timestamp.fromMillis(START)})],
  ['a paid invoice', () => db.seed('invoices/i1',
    {doctorId: CLINIC, patientId: 'p1', status: 'Paid', date: START})],
  ['a settled due', () => db.seed('pending_payments/d1',
    {doctorId: CLINIC, visitId: 'v1', isPaid: true})],
  ['a live session package', () => db.seed('dental_records/k1', {
    doctorId: CLINIC, patientId: 'p1', kind: 'physioPackage',
    recordedAt: Timestamp.fromMillis(START - 10 * DAY),
    data: encryptField(JSON.stringify({total: 10, used: []}), DEK),
  })],
  ['an unreadable package', () => db.seed('dental_records/k1', {
    doctorId: CLINIC, patientId: 'p1', kind: 'physioPackage',
    recordedAt: Timestamp.fromMillis(START), data: 'cd1:broken',
  })],
];
for (const [name, seed] of covered) {
  test(`${name}: nothing`, async () => {
    reset();
    await finish();
    seed();
    await later();
    assert.strictEqual(whatsapps.length, 0);
  });
}

test('a finished package, or another clinic\'s payment, does not count', async () => {
  reset();
  db.seed('dental_records/k1', {
    doctorId: CLINIC, patientId: 'p1', kind: 'physioPackage',
    recordedAt: Timestamp.fromMillis(START - 40 * DAY),
    data: encryptField(
      JSON.stringify({total: 1, used: [START - 30 * DAY]}), DEK),
  });
  db.seed('revenue_entries/r1',
    {doctorId: 'other', visitId: 'v1', date: Timestamp.fromMillis(START)});
  await finish();
  await later();
  assert.strictEqual(whatsapps.length, 1);
});

test('the amount is said only when a due has it', async () => {
  reset();
  db.seed('pending_payments/d1', {
    doctorId: CLINIC, visitId: 'v1', isPaid: false,
    amount: encryptField('1500', DEK),
  });
  await finish();
  await later();
  assert.strictEqual(whatsapps[0].template.name, 'payment_due_amount_v1');
  assert.strictEqual(params()[3], '\u20B91,500');
});

const never = [
  ['switched off', () => reset({paymentRemindersEnabled: false})],
  ['no messaging plan', () => reset({enabledModules: []})],
  ['templates not approved', () => {
    reset();
    delete process.env.WHATSAPP_PAYMENT_TEMPLATES;
  }],
  ['no WhatsApp number', () => {
    reset();
    delete process.env.WHATSAPP_PHONE_NUMBER_ID;
  }],
  ['opted out', () => {
    reset();
    db.seed('patients/p1', {...db.peek('patients/p1'), remindersOptOut: true});
  }],
  ['replied STOP', () => {
    reset();
    db.seed('whatsapp_optouts/919123456780', {phone: '919123456780'});
  }],
  ['no phone', () => {
    reset();
    db.seed('patients/p1', {...db.peek('patients/p1'), phone: ''});
  }],
];
for (const [name, setUp] of never) {
  test(`${name}: nothing is noted or sent`, async () => {
    setUp();
    assert.strictEqual(await finish(), 'ignored');
    await later();
    assert.strictEqual(whatsapps.length, 0);
    assert.strictEqual(nudge(), undefined);
  });
}

test('old visits never trigger', async () => {
  reset();
  const extra = {scheduledStart: Timestamp.fromMillis(START - 2 * DAY)};
  assert.strictEqual(await finish(extra), 'ignored');
});

test('quiet hours skip, they do not queue', async () => {
  reset();
  nowMs = START + 10 * HOUR + 45 * MIN; // 8:45 pm, due 9:15 pm
  const extra = {scheduledStart: Timestamp.fromMillis(nowMs - 15 * MIN)};
  assert.strictEqual(await finish(extra), 'ignored');
  assert.ok(isQuietHour(new Date(Date.UTC(2026, 11, 21, 15, 30)))); // 9 pm
  assert.ok(isQuietHour(new Date(Date.UTC(2026, 11, 21, 2, 29)))); // 7:59 am
  assert.ok(!isQuietHour(new Date(Date.UTC(2026, 11, 21, 2, 30)))); // 8 am
});

test('a sweep that runs hours late drops the reminder', async () => {
  reset();
  await finish();
  await later(3 * 60);
  assert.strictEqual(whatsapps.length, 0);
  assert.strictEqual(nudge().state, 'skipped');
});

test('a refused send is logged and not tried again', async () => {
  reset();
  await finish();
  whatsappStatus = 400;
  await later();
  assert.strictEqual(log().status, 'failed');
  whatsappStatus = 200;
  await later(5);
  assert.strictEqual(whatsapps.length, 0);
});

(async () => {
  let failed = 0;
  for (const [name, fn] of tests) {
    try {
      await fn();
      console.log(`ok    ${name}`);
    } catch (err) {
      failed++;
      console.error(`FAIL  ${name}\n      ${err.stack}`);
    }
  }
  console.log(`\n${tests.length - failed}/${tests.length} passed`);
  if (failed) process.exitCode = 1;
})();

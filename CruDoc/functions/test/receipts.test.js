/**
 * The payment receipt (src/reminders/receipts).
 *
 * Covers the gate - which writes send and which must not - and the reading
 * of an encrypted invoice. The Gmail HTTP call itself is not exercised: the
 * clinic in these fixtures has no Gmail connected, so delivery stops at the
 * channel layer with "no_channel", which still proves the money, the name
 * and the wording were all resolved correctly first.
 *
 * Run with:  npm run build && node test/receipts.test.js
 */
const assert = require('assert');
const crypto = require('crypto');

const PEPPER = 'receipts-test-pepper';
process.env.PATIENT_KEK_PEPPER = PEPPER;

const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');
const db = new NestedFakeDb();
installNestedFake(db);

const {deriveKek, wrapKey, encryptField} = require('../lib/crypto/patientCipher');
const {sendReceiptForInvoice, formatRupees} = require('../lib/reminders/receipts');
const {DEFAULT_EMAIL_TEMPLATES, readSettings, renderEmail} =
  require('../lib/reminders/settings');

const CLINIC = 'clinic1';
const PATIENT = 'p1';
const DEK = Buffer.from(Array.from({length: 32}, (_, i) => (i * 11 + 5) & 0xff));

let passed = 0;
const tests = [];
const test = (name, fn) => tests.push([name, fn]);

function reset(userOverrides = {}) {
  db.store.clear();
  db.seed(`doctor_keys/${CLINIC}`, {
    wrappedKey: wrapKey(DEK, deriveKek(CLINIC, PEPPER)),
  });
  db.seed(`users/${CLINIC}`, {
    displayName: 'Dr Ryuk',
    clinicName: 'Svayatta Clinic',
    clinicPhone: '9876543210',
    enabledModules: ['omnichannel_messaging'],
    expiresDate: '2099-01-01',
    receiptsEnabled: true,
    ...userOverrides,
  });
  db.seed(`patients/${PATIENT}`, {
    firstName: encryptField('Kavya', DEK),
    lastName: encryptField('Iyer', DEK),
    phone: encryptField('9123456780', DEK),
    email: encryptField('kavya@example.com', DEK),
  });
}

/** An invoice document as the app writes it: some fields encrypted. */
function invoice(status, extra = {}) {
  return {
    id: 'inv1',
    doctorId: CLINIC,
    patientId: PATIENT,
    status,
    amount: encryptField('1200.0', DEK),
    invoiceNumber: 'INV-007',
    updatedAt: Date.UTC(2026, 11, 21, 6, 0, 0),
    ...extra,
  };
}

const logs = () => db.all(`clinics/${CLINIC}/reminder_log`);

// ------------------------------------------------------------ money wording

test('rupees read the Indian way, with no paise', () => {
  assert.strictEqual(formatRupees(1200), '₹1,200');
  assert.strictEqual(formatRupees(120000), '₹1,20,000');
  assert.strictEqual(formatRupees(999), '₹999');
  assert.strictEqual(formatRupees(1234567), '₹12,34,567');
  // Rounded, not truncated: 1200.6 is 1201 taken, not 1200.
  assert.strictEqual(formatRupees(1200.6), '₹1,201');
});

test('the default receipt says what was paid, and does not offer to stop', () => {
  const out = renderEmail(DEFAULT_EMAIL_TEMPLATES.receipt, {
    patient: 'Kavya', date: '21 Dec 2026', time: '',
    clinic: 'Svayatta Clinic', doctor: 'Dr Ryuk',
    amount: '₹1,200', invoice: 'INV-007',
  }, 'receipt');
  assert.ok(out.subject.includes('Svayatta Clinic'));
  assert.ok(out.body.includes('₹1,200'), 'the amount is in the body');
  assert.ok(out.body.includes('Kavya'));
  // A receipt is a record, not a subscription.
  assert.ok(!/stop these reminders/i.test(out.body), out.body);
});

test('receipts are off until a clinic turns them on', () => {
  assert.strictEqual(readSettings({}).receiptsEnabled, false);
  assert.strictEqual(readSettings({receiptsEnabled: true}).receiptsEnabled, true);
});

// ----------------------------------------------------------------- the gate

test('an invoice crossing into Paid is receipted', async () => {
  reset();
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid'),
  );
  // No Gmail connected in these fixtures, so it stops at the channel.
  assert.strictEqual(out, 'skipped');
  const [log] = logs();
  assert.ok(log, 'the attempt was logged');
  assert.strictEqual(log.kind, 'receipt');
  assert.strictEqual(log.reason, 'no_channel');
  assert.strictEqual(log.patientId, PATIENT);
});

test('an invoice that was already paid is not receipted again', async () => {
  reset();
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Paid'), invoice('Paid', {notes: 'edited'}),
  );
  assert.strictEqual(out, 'ignored');
  assert.strictEqual(logs().length, 0, 'nothing was even logged');
});

test('an invoice still owing money is not receipted', async () => {
  reset();
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Pending'),
  );
  assert.strictEqual(out, 'ignored');
  assert.strictEqual(logs().length, 0);
});

test('a second delivery of the same payment sends nothing twice', async () => {
  reset();
  await sendReceiptForInvoice('inv1', invoice('Pending'), invoice('Paid'));
  const again = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid'),
  );
  assert.strictEqual(again, 'already_handled');
  assert.strictEqual(logs().length, 1, 'one log entry, not two');
});

test('nothing goes out while the clinic has receipts switched off', async () => {
  reset({receiptsEnabled: false});
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid'),
  );
  assert.strictEqual(out, 'ignored');
  assert.strictEqual(logs().length, 0);
});

test('an expired clinic sends no receipt', async () => {
  reset({expiresDate: '2020-01-01'});
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid'),
  );
  assert.strictEqual(out, 'skipped');
});

// ------------------------------------------------------- created already paid

const DAY = 24 * 60 * 60 * 1000;
const NOW = new Date(Date.UTC(2026, 11, 21, 6, 0, 0));
const paidOnCreate = (extra = {}) => sendReceiptForInvoice(
  'inv1', undefined,
  invoice('Paid', {createdAt: NOW.getTime(), date: NOW.getTime(), ...extra}),
  undefined, NOW,
);

test('an invoice created already paid is receipted', async () => {
  reset();
  assert.strictEqual(await paidOnCreate(), 'skipped');
  assert.strictEqual(logs()[0].reason, 'no_channel', 'it reached the channels');
  assert.strictEqual(await paidOnCreate(), 'already_handled');
});

test('an invoice created still owing waits for the payment', async () => {
  reset();
  assert.strictEqual(await paidOnCreate({status: 'Pending'}), 'ignored');
  assert.strictEqual(logs().length, 0);
});

test('a restored or backdated paid invoice is not news', async () => {
  reset();
  const old = NOW.getTime() - 30 * DAY;
  assert.strictEqual(await paidOnCreate({createdAt: old, date: old}), 'ignored');
  assert.strictEqual(await paidOnCreate({date: old}), 'ignored');
  assert.strictEqual(await paidOnCreate({createdAt: undefined}), 'ignored');
  assert.strictEqual(logs().length, 0);
});

// ------------------------------------------------- never say the wrong thing

test('an unreadable amount is never sent as a figure', async () => {
  reset();
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid', {amount: 'enc:v1:rubbish'}),
  );
  assert.strictEqual(out, 'skipped');
  assert.strictEqual(logs()[0].reason, 'no_amount');
});

test('a zero amount is not announced as a payment', async () => {
  reset();
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid', {amount: encryptField('0', DEK)}),
  );
  assert.strictEqual(out, 'skipped');
  assert.strictEqual(logs()[0].reason, 'no_amount');
});

test('an invoice with no patient attached is skipped, not guessed', async () => {
  reset();
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid', {patientId: ''}),
  );
  assert.strictEqual(out, 'skipped');
  assert.strictEqual(logs()[0].reason, 'no_patient');
});

test('a patient we cannot name is skipped rather than greeted blankly', async () => {
  reset();
  db.seed(`patients/${PATIENT}`, {email: encryptField('k@example.com', DEK)});
  const out = await sendReceiptForInvoice(
    'inv1', invoice('Pending'), invoice('Paid'),
  );
  assert.strictEqual(out, 'skipped');
  assert.strictEqual(logs()[0].reason, 'no_patient_name');
});

test('a deletion or an empty write does nothing', async () => {
  reset();
  assert.strictEqual(
    await sendReceiptForInvoice('inv1', invoice('Paid'), undefined), 'ignored',
  );
  assert.strictEqual(logs().length, 0);
});

// ---------------------------------------------------------------------- run

(async () => {
  for (const [name, fn] of tests) {
    try {
      await fn();
      passed++;
      console.log(`  ok  ${name}`);
    } catch (err) {
      console.error(`FAIL  ${name}`);
      console.error(err);
      process.exitCode = 1;
    }
  }
  console.log(`${passed}/${tests.length} receipt tests passed`);
})();

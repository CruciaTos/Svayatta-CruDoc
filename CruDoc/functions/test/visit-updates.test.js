/**
 * Booked, moved, cancelled and on-the-way messages
 * (src/reminders/visit_updates), end to end down to the Gmail request.
 *
 * Nothing leaves the machine: `fetch` is replaced and the emails it is asked
 * to send are collected in `mails`. Waiting for a change to settle is under
 * the test's control: `write()` starts the trigger and leaves it waiting,
 * `settle()` lets every waiting trigger carry on.
 *
 * Run with:  npm run build && node test/visit-updates.test.js
 */
const assert = require('assert');
const crypto = require('crypto');
const admin = require('firebase-admin');

const PEPPER = 'visit-updates-test-pepper';
process.env.PATIENT_KEK_PEPPER = PEPPER;
process.env.GMAIL_OAUTH_CLIENT_ID = 'id';
process.env.GMAIL_OAUTH_CLIENT_SECRET = 'secret';
delete process.env.GATEWAY_URL;
delete process.env.WHATSAPP_VISIT_TEMPLATES;
process.env.WHATSAPP_ACCESS_TOKEN = 'token';
process.env.WHATSAPP_MODE = 'live';

const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');
const db = new NestedFakeDb();
installNestedFake(db);
const {Timestamp} = admin.firestore;

// Firestore runs transactions on one document one after another; the fake
// only does so when they do not overlap.
const runTransaction = db.runTransaction.bind(db);
let queueOfTransactions = Promise.resolve();
db.runTransaction = (fn) => {
  const run = queueOfTransactions.then(() => runTransaction(fn));
  queueOfTransactions = run.catch(() => {});
  return run;
};

let mails = [];
let gmailStatus = 200;
let whatsapps = [];
let whatsappStatus = 200;
let gmailFailures = 0;
let onMail = null;
global.fetch = async (url, init) => {
  const reply = (status, json) => ({
    ok: status < 400, status, json: async () => json, text: async () => JSON.stringify(json),
    headers: new Map(),
  });
  if (String(url).includes('oauth2')) return reply(200, {access_token: 'at'});
  if (String(url).includes('gmail')) {
    if (gmailFailures > 0) {
      gmailFailures--;
      return reply(503, {});
    }
    if (gmailStatus === 200) {
      const mime = Buffer.from(JSON.parse(init.body).raw, 'base64url').toString();
      const [head, body] = mime.split('\r\n\r\n');
      mails.push({
        to: /^To: (.*)$/m.exec(head)[1].trim(),
        subject: Buffer.from(/\?B\?(.*)\?=/.exec(head)[1], 'base64').toString(),
        body: Buffer.from(body, 'base64').toString(),
      });
      if (onMail) onMail(mails[mails.length - 1].to);
    }
    return reply(gmailStatus, {id: 'm1'});
  }
  if (String(url).includes('graph.facebook')) {
    if (whatsappStatus !== 200) return reply(whatsappStatus, {error: {code: 132001, message: 'no such template'}});
    whatsapps.push(JSON.parse(init.body));
    return reply(200, {messages: [{id: `wamid.${whatsapps.length}`}]});
  }
  throw new Error(`unexpected request to ${url}`);
};

const {deriveKek, wrapKey, encryptField} = require('../lib/crypto/patientCipher');
const {sealToken} = require('../lib/reminders/vault');
const {noticeVisitChange, noticeOnTheWay, decideNotice, SETTLE_MS} =
  require('../lib/reminders/visit_updates');
const {sendDayBeforeReminders} = require('../lib/whatsapp/reminders');

const CLINIC = 'clinic1';
const DEK = crypto.randomBytes(32);
const MIN = 60_000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
/** Mon 21 Dec 2026, 10:00 IST. */
const START_OF_TEST = Date.UTC(2026, 11, 21, 4, 30);
/** Tue 22 Dec 2026, 11:00 IST. */
const T1 = Date.UTC(2026, 11, 22, 5, 30);
const T2 = T1 + 4 * HOUR; // same day, 3:00 PM
let nowMs;
let writes;
let waiting;
let running;

function reset(user = {}) {
  db.store.clear();
  mails = [];
  whatsapps = [];
  gmailStatus = 200;
  whatsappStatus = 200;
  gmailFailures = 0;
  onMail = null;
  nowMs = START_OF_TEST;
  writes = 0;
  waiting = [];
  running = [];
  delete process.env.WHATSAPP_PHONE_NUMBER_ID;
  delete process.env.WHATSAPP_VISIT_TEMPLATES;
  db.seed(`doctor_keys/${CLINIC}`, {wrappedKey: wrapKey(DEK, deriveKek(CLINIC, PEPPER))});
  db.seed(`users/${CLINIC}`, {
    displayName: 'Dr Ryuk', clinicName: 'Svayatta Clinic',
    clinicPhone: '9876543210', enabledModules: ['omnichannel_messaging'],
    expiresDate: '2099-01-01', visitUpdatesEnabled: true, ...user,
  });
  db.seed('patients/p1', {
    doctorId: CLINIC,
    firstName: encryptField('Kavya', DEK), lastName: encryptField('Iyer', DEK),
    phone: encryptField('9123456780', DEK),
    email: encryptField('kavya@example.com', DEK),
  });
  db.seed(`clinics/${CLINIC}/private/gmail`, {
    refreshTokenSealed: sealToken(CLINIC, 'refresh'), address: 'clinic@example.com',
  });
  db.seed(`clinics/${CLINIC}/messaging_status/gmail`, {state: 'connected'});
}

const visit = (startMs, extra = {}) => ({
  doctorId: CLINIC, patientId: 'p1', status: 'scheduled', isDeleted: false,
  scheduledStart: Timestamp.fromMillis(startMs),
  createdAt: Timestamp.fromMillis(nowMs), ...extra,
});

const deps = () => ({
  now: () => new Date(nowMs),
  // Only the settling is under the test's control; a retry goes at once.
  wait: (ms) => ms === SETTLE_MS ?
    new Promise((resolve) => waiting.push(resolve)) : Promise.resolve(),
  asOfMs: ++writes,
});

/** Writes a document and fires its trigger, which then waits to settle. */
function write(data, {id = 'v1', in: col = 'appointments', trigger = noticeVisitChange} = {}) {
  const path = `${col}/${id}`;
  const before = db.peek(path);
  if (data) db.seed(path, data);
  else db.store.delete(path);
  const after = db.peek(path);
  running.push(trigger === noticeVisitChange ?
    trigger(id, col, before, after, deps()) : trigger(id, before, after, deps()));
  return new Promise((r) => setImmediate(r));
}

/** Lets everything that is waiting finish, and returns every outcome. */
async function settle() {
  await new Promise((r) => setTimeout(r, 5));
  nowMs += SETTLE_MS;
  waiting.splice(0).forEach((go) => go());
  return Promise.all(running.splice(0));
}

async function change(data, options) {
  await write(data, options);
  return (await settle())[0];
}

const state = () => db.peek(`clinics/${CLINIC}/visit_notices/v1`);
const log = () => db.all(`clinics/${CLINIC}/reminder_log`);

let passed = 0;
const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// ------------------------------------------------------------- the messages

test('a new visit tells the patient when it is', async () => {
  reset();
  assert.strictEqual(await change(visit(T1)), 'sent');
  assert.strictEqual(mails.length, 1);
  assert.strictEqual(mails[0].to, 'kavya@example.com');
  assert.match(mails[0].subject, /booked/);
  assert.match(mails[0].body, /Hi Kavya/);
  assert.match(mails[0].body, /Dr Ryuk/);
  assert.match(mails[0].body, /22 Dec at 11:00 AM/i);
  assert.strictEqual(log()[0].kind, 'booked');
});

test('a moved visit gives the new time and the old one', async () => {
  reset();
  await change(visit(T1));
  assert.strictEqual(await change(visit(T2)), 'sent');
  assert.match(mails[1].subject, /new time/);
  assert.match(mails[1].body, /now on .*22 Dec at 3:00 PM/i);
  assert.match(mails[1].body, /It was on .*22 Dec at 11:00 AM/i);
});

// An urgent patient pushes the day back; the app says so on the visit.
const quiet = (given, start) => visit(start, {
  givenStart: Timestamp.fromMillis(given),
  quietStart: Timestamp.fromMillis(start),
});

for (const user of [{}, {visitUpdatesEnabled: false, remindersEnabled: true}]) {
  test(`a quiet move is not messaged, nor is its undo ${JSON.stringify(user)}`, async () => {
    reset(user);
    if (user.remindersEnabled) {
      db.seed('appointments/v1', visit(T1));
      await sendDayBeforeReminders(new Date(nowMs)).catch(() => {});
    } else {
      await change(visit(T1));
    }
    const before = mails.length;
    assert.strictEqual(await change(quiet(T1, T1 + 15 * MIN)), 'ignored');
    assert.strictEqual(await change(quiet(T1, T1 + 30 * MIN)), 'ignored');
    assert.strictEqual(await change(visit(T1)), 'ignored');
    assert.strictEqual(mails.length, before);
  });
}

test('an ordinary move after a quiet one gives the time they knew', async () => {
  reset();
  await change(visit(T1));
  await change(quiet(T1, T1 + 15 * MIN));
  // Left over from the quiet move, as an older app would.
  assert.strictEqual(await change({
    ...quiet(T1, T1 + 15 * MIN), scheduledStart: Timestamp.fromMillis(T2),
  }), 'sent');
  assert.match(mails[1].body, /now on .*22 Dec at 3:00 PM/i);
  assert.match(mails[1].body, /It was on .*22 Dec at 11:00 AM/i);
});

test('told by the clinic itself: not messaged, and remembered', async () => {
  reset();
  await change(visit(T1));
  const late = T1 + 30 * MIN;
  await change(quiet(T1, late));
  assert.strictEqual(await change(quiet(late, late)), 'ignored');
  assert.strictEqual(mails.length, 1);
  assert.strictEqual(state().startMs, late);
  // Back to the first time: that is news again.
  assert.strictEqual(await change(visit(T1)), 'sent');
  assert.match(mails[1].body, /It was on .*22 Dec at 11:30 AM/i);
});

test('a move just before a quiet one is still told', async () => {
  reset();
  await change(visit(T1));
  await write(visit(T2));
  await write(quiet(T2, T2 + 15 * MIN));
  await settle();
  assert.strictEqual(mails.length, 2);
  assert.match(mails[1].body, /now on .*22 Dec at 3:00 PM/i);
});

// Pushed back a long way, and we are to tell the patient.
const delayed = (start) => visit(start, {
  quietStart: Timestamp.fromMillis(start), givenStart: null,
});
const LATE = T1 + 40 * MIN;

for (const user of [
  {}, {visitUpdatesEnabled: false},
  {visitUpdatesEnabled: false, whatsappRemindersEnabled: false},
]) {
  test(`a long delay is messaged whatever the switches ${JSON.stringify(user)}`, async () => {
    reset(user);
    db.seed('appointments/v1', visit(T1));
    assert.strictEqual(await change(delayed(LATE)), 'sent');
    assert.strictEqual(mails.length, 1);
    assert.match(mails[0].body, /now on .*22 Dec at 11:40 AM/i);
    assert.match(mails[0].body, /It was on .*22 Dec at 11:00 AM/i);
    // Later writes to the visit say nothing more.
    assert.strictEqual(await change({...delayed(LATE), notes: 'x'}), 'ignored');
    // Taken back after they were told: put right.
    assert.strictEqual(await change(visit(T1)), 'sent');
    assert.match(mails[1].body, /now on .*22 Dec at 11:00 AM/i);
  });

  test(`a long delay undone at once says nothing ${JSON.stringify(user)}`, async () => {
    reset(user);
    db.seed('appointments/v1', visit(T1));
    await write(delayed(LATE));
    await write(visit(T1));
    await settle();
    assert.strictEqual(mails.length, 0);
  });
}

test('short delays, then a long one: one message, with the time they knew', async () => {
  reset({visitUpdatesEnabled: false, whatsappRemindersEnabled: false});
  db.seed('appointments/v1', visit(T1));
  assert.strictEqual(await change(quiet(T1, T1 + 15 * MIN)), 'ignored');
  assert.strictEqual(await change(delayed(LATE)), 'sent');
  assert.strictEqual(mails.length, 1);
  assert.match(mails[0].body, /It was on .*22 Dec at 11:00 AM/i);
});

test('moved by hand after a delay, updates off: the mark is stale', async () => {
  reset({visitUpdatesEnabled: false, whatsappRemindersEnabled: false});
  db.seed('appointments/v1', visit(T1));
  assert.strictEqual(await change({
    ...delayed(LATE), scheduledStart: Timestamp.fromMillis(T2),
  }), 'ignored');
  assert.strictEqual(mails.length, 0);
});

test('a cancelled visit says which one', async () => {
  reset();
  await change(visit(T1));
  assert.strictEqual(await change(visit(T1, {status: 'cancelled'})), 'sent');
  assert.match(mails[1].subject, /cancelled/);
  assert.match(mails[1].body, /22 Dec at 11:00 AM is cancelled/i);
});

test('a visit booked before the update is still told when it moves', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  assert.strictEqual(await change(visit(T2)), 'sent');
  assert.match(mails[0].body, /It was on .*11:00 AM/i);
});

test('the doctor who sees the patient is named, not the owner', async () => {
  reset();
  db.seed('users/doc2', {displayName: 'Dr Mehta'});
  await change(visit(T1, {attendingDoctorUid: 'doc2'}));
  assert.match(mails[0].body, /Dr Mehta/);
  assert.doesNotMatch(mails[0].body, /Ryuk/);
});

// ---------------------------------------------------------- settling and undo

test('a move undone within seconds says nothing', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await write(visit(T2));
  await write(visit(T1));
  assert.deepStrictEqual(await settle(), ['superseded', 'ignored']);
  assert.strictEqual(mails.length, 0);
});

test('a cancel undone within seconds says nothing', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await write(visit(T1, {status: 'cancelled'}));
  await write(visit(T1));
  await settle();
  assert.strictEqual(mails.length, 0);
});

test('two quick moves are one message, about the last', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await write(visit(T2));
  await write(visit(T2 + HOUR));
  await settle();
  assert.strictEqual(mails.length, 1);
  assert.match(mails[0].body, /now on .*4:00 PM/i);
  assert.match(mails[0].body, /It was on .*11:00 AM/i);
});

test('out, back and out again is one message', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await write(visit(T2));
  await write(visit(T1));
  await write(visit(T2));
  await settle();
  assert.strictEqual(mails.length, 1);
});

test('events that arrive the wrong way round still undo', async () => {
  reset();
  const a = visit(T1);
  const b = visit(T2);
  db.seed('appointments/v1', a);
  // The undo (b to a) is delivered before the move it undid.
  running.push(noticeVisitChange('v1', 'appointments', b, a, {...deps(), asOfMs: 2}));
  await new Promise((r) => setTimeout(r, 5));
  running.push(noticeVisitChange('v1', 'appointments', a, b, {...deps(), asOfMs: 1}));
  await settle();
  assert.strictEqual(mails.length, 0);
});

test('moved, and later moved back, tells them each time', async () => {
  reset();
  await change(visit(T1));
  await change(visit(T2));
  await change(visit(T1));
  await change(visit(T2));
  assert.strictEqual(mails.length, 4);
});

test('the same change delivered twice is one message', async () => {
  reset();
  const before = visit(T1);
  const after = visit(T2);
  db.seed('appointments/v1', after);
  running.push(noticeVisitChange('v1', 'appointments', before, after, deps()));
  running.push(noticeVisitChange('v1', 'appointments', before, after, deps()));
  await settle();
  assert.strictEqual(mails.length, 1);
  assert.strictEqual(state().told, true);
});

test('booked and cancelled in one breath says nothing', async () => {
  reset();
  await write(visit(T1));
  await write(visit(T1, {status: 'cancelled'}));
  await settle();
  assert.strictEqual(mails.length, 0);
});

// -------------------------------------------------------------- what is not news

test('notes, payment and completion are not news', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await change(visit(T1, {isPaid: true, therapistNotes: 'x'}));
  await change(visit(T1, {status: 'completed'}));
  assert.strictEqual(mails.length, 0);
  assert.strictEqual(state(), undefined, 'and nothing is written for them');
});

test('a restored backup does not announce old bookings', async () => {
  reset();
  await change(visit(T1, {createdAt: Timestamp.fromMillis(nowMs - 5 * DAY)}));
  assert.strictEqual(mails.length, 0);
});

test('a past or about-to-start visit is not announced', async () => {
  reset();
  await change(visit(nowMs - DAY));
  await change(visit(nowMs + 2 * MIN), {id: 'v2'});
  assert.strictEqual(mails.length, 0);
});

test('cancelling a visit that already passed says nothing', async () => {
  reset();
  db.seed('appointments/v1', visit(nowMs - HOUR));
  await change(visit(nowMs - HOUR, {status: 'cancelled'}));
  assert.strictEqual(mails.length, 0);
});

test('a slot the patient picked on WhatsApp is not confirmed twice', async () => {
  reset();
  await change(visit(T1, {source: 'whatsapp_followup'}));
  assert.strictEqual(mails.length, 0);
  await change(visit(T2, {source: 'whatsapp_followup'}));
  assert.strictEqual(mails.length, 1, 'but a later move is news');
});

test('a deleted visit is called off only for someone who was told', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await change(null);
  assert.strictEqual(mails.length, 0, 'never told');

  reset();
  await change(visit(T1));
  await change(null);
  assert.strictEqual(mails.length, 2);
  assert.match(mails[1].subject, /cancelled/);
});

test('a clinic visit turned into a home visit is not cancelled', async () => {
  reset();
  await change(visit(T1));
  await write(visit(T1, {visitType: 'home'}), {in: 'visitations'});
  await write(null);
  await settle();
  assert.strictEqual(mails.length, 1, 'only the booking');
});

test('deleting the account cancels nothing', async () => {
  reset();
  await change(visit(T1));
  await write(null);
  db.store.delete(`users/${CLINIC}`);
  await settle();
  assert.strictEqual(mails.length, 1, 'only the booking');
});

// ------------------------------------------------------------------ the gates

test('off until the clinic turns it on', async () => {
  reset({visitUpdatesEnabled: false});
  await change(visit(T1));
  await change(visit(T2));
  await change(visit(T2, {status: 'cancelled'}));
  assert.strictEqual(mails.length, 0);
  assert.strictEqual(log().length, 0);
  assert.strictEqual(state(), undefined);
});

test('an opted-out patient gets nothing', async () => {
  reset();
  db.seed('whatsapp_optouts/919123456780', {});
  assert.strictEqual(await change(visit(T1)), 'skipped');
  assert.strictEqual(mails.length, 0);
  assert.strictEqual(log()[0].reason, 'opted_out');
});

test('an expired plan sends nothing', async () => {
  reset({expiresDate: '2020-01-01'});
  assert.strictEqual(await change(visit(T1)), 'ignored');
});

test('a failed send is not counted as told', async () => {
  reset();
  await change(visit(T1));
  gmailStatus = 500;
  assert.strictEqual(await change(visit(T2)), 'failed');
  gmailStatus = 200;
  await change(visit(T2 + HOUR));
  assert.match(mails[1].body, /It was on .*11:00 AM/i, 'what they last heard');
});

// ----------------------------------------- a reminder that has become wrong

async function eveningReminder() {
  nowMs = Date.UTC(2026, 11, 21, 12, 30); // 18:00 IST
  await sendDayBeforeReminders(new Date(nowMs));
}

test('moved the same day after the reminder: told, even with updates off', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('appointments/v1', visit(T1));
  await eveningReminder();
  assert.strictEqual(mails.length, 1);
  assert.match(mails[0].body, /11:00 AM/);
  assert.strictEqual(await change(visit(T2)), 'sent');
  assert.match(mails[1].body, /now on .*3:00 PM/i);
  // And again, now that the time they know is the second one.
  assert.strictEqual(await change(visit(T2 + HOUR)), 'sent');
  assert.match(mails[2].body, /It was on .*3:00 PM/i);
});

test('moved to next week after the reminder: told, and reminded again then', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('appointments/v1', visit(T1));
  await eveningReminder();
  await change(visit(T1 + 7 * DAY));
  assert.strictEqual(mails.length, 2);
  await sendDayBeforeReminders(new Date(nowMs + 7 * DAY));
  assert.strictEqual(mails.length, 3);
  assert.match(mails[2].body, /29 Dec at 11:00 AM/i);
});

test('moved before any reminder, updates off: the reminder has the new time', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('appointments/v1', visit(T1));
  await change(visit(T2));
  assert.strictEqual(mails.length, 0);
  await eveningReminder();
  assert.strictEqual(mails.length, 1);
  assert.match(mails[0].body, /3:00 PM/);
});

test('reminders switched off too: nothing is corrected', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('appointments/v1', visit(T1));
  await eveningReminder();
  db.write(`users/${CLINIC}`, {whatsappRemindersEnabled: false}, true);
  assert.strictEqual(await change(visit(T2)), 'ignored');
  assert.strictEqual(mails.length, 1);
});

test('a reminder of the new time replaces what a failed notice left', async () => {
  reset();
  await change(visit(T1));
  gmailStatus = 500;
  await change(visit(T2));
  gmailStatus = 200;
  await eveningReminder(); // tells them T2
  assert.match(mails[1].body, /3:00 PM/);
  await change(visit(T1));
  assert.match(mails[2].body, /now on .*11:00 AM/i, 'back to T1 is news again');
});

// ------------------------------------------------------------------- WhatsApp

test('until Meta approves, a move goes by the reminder template, a booking by email', async () => {
  reset();
  process.env.WHATSAPP_PHONE_NUMBER_ID = '1';
  await change(visit(T1));
  assert.strictEqual(mails.length, 1);
  assert.strictEqual(db.all('whatsapp_outbox').length, 0);
  assert.strictEqual(await change(visit(T2)), 'sent');
  assert.strictEqual(whatsapps[0].template.name, 'appointment_reminder_v1');
  assert.match(JSON.stringify(whatsapps[0]), /3:00.PM/);
  assert.strictEqual(mails.length, 1, 'WhatsApp or email, not both');
});

test('once approved, a booking goes by WhatsApp with every blank filled', async () => {
  reset();
  process.env.WHATSAPP_PHONE_NUMBER_ID = '1';
  process.env.WHATSAPP_VISIT_TEMPLATES = 'approved';
  assert.strictEqual(await change(visit(T1)), 'sent');
  const {template} = whatsapps[0];
  assert.strictEqual(template.name, 'visit_booked_v1');
  assert.strictEqual(template.components[0].parameters.length, 6);
  assert.strictEqual(mails.length, 0);
});

test('WhatsApp refuses: the email goes instead', async () => {
  reset();
  process.env.WHATSAPP_PHONE_NUMBER_ID = '1';
  whatsappStatus = 400;
  db.seed('appointments/v1', visit(T1));
  assert.strictEqual(await change(visit(T2)), 'sent');
  assert.strictEqual(mails.length, 1);
});

test('no shared number: a clinic with its own has it queued', async () => {
  reset();
  db.seed(`whatsapp_tenants/${CLINIC}`, {status: 'connected'});
  db.seed('appointments/v1', visit(T1));
  assert.strictEqual(await change(visit(T2)), 'queued');
  assert.strictEqual(db.all('whatsapp_outbox')[0].kind, 'reschedule');
});

// ------------------------------------------------------- found in review

test('cancelled through Curo (cancelled and deleted at once) is told', async () => {
  reset();
  db.seed('appointments/v1', visit(T1));
  await change(visit(T1, {status: 'cancelled', isDeleted: true}));
  assert.match(mails[0].subject, /cancelled/);
  assert.match(mails[0].body, /11:00 AM/);
});

test('an imported visit still to come is not announced, but its move is', async () => {
  reset();
  await change(visit(T1, {reminderStatus: 'imported'}));
  assert.strictEqual(mails.length, 0);
  await change(visit(T2, {reminderStatus: 'imported'}));
  assert.match(mails[0].subject, /new time/);
});

test('one failed send is tried again', async () => {
  reset();
  gmailFailures = 1;
  assert.strictEqual(await change(visit(T1)), 'sent');
  assert.strictEqual(mails.length, 1);
});

test('booked then cancelled, delivered the wrong way round, says nothing', async () => {
  reset();
  const made = visit(T1);
  const off = visit(T1, {status: 'cancelled'});
  db.seed('appointments/v1', off);
  running.push(noticeVisitChange('v1', 'appointments', made, off, {...deps(), asOfMs: 10}));
  await new Promise((r) => setTimeout(r, 5));
  running.push(noticeVisitChange('v1', 'appointments', undefined, made, {...deps(), asOfMs: 9}));
  await settle();
  assert.strictEqual(mails.length, 0);
});

for (const updates of [true, false]) {
  test(`reminded, then made a home visit at a new time (updates ${updates ? 'on' : 'off'})`, async () => {
    reset({visitUpdatesEnabled: updates});
    const at = (ms) => ({updatedAt: Timestamp.fromMillis(ms)});
    const made = {createdAt: Timestamp.fromMillis(nowMs - 5 * DAY)};
    db.seed('appointments/v1', visit(T1, {...made, ...at(1)}));
    await eveningReminder();
    // The app leaves the clinic copy behind.
    await change(visit(T2, {...made, ...at(2), visitType: 'home'}), {in: 'visitations'});
    assert.strictEqual(mails.length, 2);
    assert.match(mails[1].body, /now on .*3:00 PM/i);
    // And the copy left behind is never what the reminder reads.
    await sendDayBeforeReminders(new Date(nowMs));
    assert.strictEqual(mails.length, 2);
  });
}

test('type first, then the time, seconds apart', async () => {
  reset();
  const at = (ms) => ({
    updatedAt: Timestamp.fromMillis(ms), createdAt: Timestamp.fromMillis(nowMs - 5 * DAY),
  });
  db.seed('appointments/v1', visit(T1, at(1)));
  await eveningReminder();
  await write(visit(T1, at(2)), {in: 'visitations'});
  await write(visit(T2, at(3)), {in: 'visitations'});
  await settle();
  assert.strictEqual(mails.length, 2);
  assert.match(mails[1].body, /It was on .*11:00 AM/i);
});

test('moved while the evening reminders are going out: the new time wins', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('patients/p0', {...db.peek('patients/p1'), email: encryptField('first@example.com', DEK)});
  db.seed('appointments/v0', visit(T1 - HOUR, {patientId: 'p0'}));
  db.seed('appointments/v1', visit(T1));
  onMail = (to) => {
    if (to === 'first@example.com') db.seed('appointments/v1', visit(T2));
  };
  await eveningReminder();
  assert.strictEqual(mails.length, 2);
  assert.match(mails[1].body, /3:00 PM/);
});

test('cancelled while the evening reminders are going out: not reminded', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('patients/p0', {...db.peek('patients/p1'), email: encryptField('first@example.com', DEK)});
  db.seed('appointments/v0', visit(T1 - HOUR, {patientId: 'p0'}));
  db.seed('appointments/v1', visit(T1));
  onMail = () => db.seed('appointments/v1', visit(T1, {status: 'cancelled'}));
  await eveningReminder();
  assert.strictEqual(mails.length, 1);
});

// ----------------------------------------------------------------- on the way

const entry = (extra = {}) => ({
  doctorId: CLINIC, patientId: 'p1', status: 'waiting', isDeleted: false,
  linkedVisitId: 'v1', queueDate: '2026-12-21', travelStartedAt: null,
  arrivedAt: null, ...extra,
});
const queue = {id: 'q1', in: 'walk_in_queue', trigger: noticeOnTheWay};

test('setting off tells the patient, once', async () => {
  reset();
  db.seed('walk_in_queue/q1', entry());
  const left = () => entry({travelStartedAt: Timestamp.fromMillis(nowMs)});
  assert.strictEqual(await change(left(), queue), 'sent');
  assert.match(mails[0].body, /Dr Ryuk from Svayatta Clinic has left for your home visit/);
  await change(entry(), queue);
  assert.strictEqual(await change(left(), queue), 'already_handled');
  assert.strictEqual(mails.length, 1);
});

test('setting off by mistake, undone, says nothing', async () => {
  reset();
  db.seed('walk_in_queue/q1', entry());
  await write(entry({travelStartedAt: Timestamp.fromMillis(nowMs)}), queue);
  await write(entry(), queue);
  await settle();
  assert.strictEqual(mails.length, 0);
});

test('a journey synced an hour late, or already over, says nothing', async () => {
  reset();
  db.seed('walk_in_queue/q1', entry());
  await change(entry({travelStartedAt: Timestamp.fromMillis(nowMs - HOUR)}), queue);
  db.seed('walk_in_queue/q1', entry());
  await change(entry({
    travelStartedAt: Timestamp.fromMillis(nowMs - 5 * MIN),
    arrivedAt: Timestamp.fromMillis(nowMs),
  }), queue);
  assert.strictEqual(mails.length, 0);
});

test('on the way is off with the rest', async () => {
  reset({visitUpdatesEnabled: false});
  db.seed('walk_in_queue/q1', entry());
  await change(entry({travelStartedAt: Timestamp.fromMillis(nowMs)}), queue);
  assert.strictEqual(mails.length, 0);
});

// ----------------------------------------------------------------- the choice

test('a missed visit given a new time counts as moved', () => {
  const told = {status: 'missed', startMs: T1 - 7 * DAY, told: true};
  assert.strictEqual(
    decideNotice(told, {status: 'scheduled', startMs: T1}, START_OF_TEST), 'moved',
  );
});

test('a cancelled visit put back is booked again', () => {
  const told = {status: 'cancelled', startMs: T1, told: true};
  assert.strictEqual(
    decideNotice(told, {status: 'scheduled', startMs: T1}, START_OF_TEST), 'booked',
  );
});

(async () => {
  const quiet = console.log;
  for (const [name, fn] of tests) {
    try {
      console.log = () => {};
      await fn();
      console.log = quiet;
      passed++;
      console.log(`  ok  ${name}`);
    } catch (err) {
      console.log = quiet;
      console.error(`FAIL  ${name}`);
      console.error(err);
      process.exitCode = 1;
    }
  }
  console.log(`${passed}/${tests.length} visit update tests passed`);
})();

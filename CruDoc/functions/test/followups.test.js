/**
 * Tests for the WhatsApp follow-up booking flow (src/followups).
 *
 * Everything runs against the in-memory Firestore with injected senders, so
 * nothing touches the network.
 *
 * Run with:  npm run build && node test/followups.test.js
 */
const assert = require('assert');

const {NestedFakeDb, installNestedFake, Timestamp} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

const {parseSlotReply, parseClockTime, askOnFor, checkTargetDate, nearestTimes, timesInPart} =
  require('../lib/followups/slots');
const {scheduleFollowUpImpl} = require('../lib/followups/endpoints');
const {runFollowUpSweep, FollowUpSendError} = require('../lib/followups/sweep');
const {handleFollowUpReply} = require('../lib/followups/reply');
const {bookFollowUpAppointment} = require('../lib/appointments');
const {processWebhook} = require('../lib/whatsapp/webhook');
const {sendSessionInteractiveList, sendTemplateMessage} = require('../lib/whatsapp/send');
const {FOLLOWUP_SLOT_REQUEST, APPOINTMENT_REMINDER, RECALL_REMINDER, buildMessageComponents} =
  require('../lib/whatsapp/templates');

let passed = 0;
const tests = [];
const test = (name, fn) => tests.push([name, fn]);

// Saturday 12 Dec 2026, 10:30 IST. The follow-up day, Monday 21 Dec, is 9 days on.
const NOW = new Date('2026-12-12T05:00:00Z');
const SWEEP_DAY = new Date('2026-12-16T05:30:00Z'); // 11:00 IST, the day the ask is due
const TARGET = '2026-12-21';
// processWebhook reads the real clock unless it is given one. These tests
// book a slot on TARGET, so without this they pass only while TARGET is
// still ahead and the hour has not gone by — they began failing of their
// own accord the morning TARGET became today. 08:30 IST on the target day:
// every slot the tests pick is still to come.
const WEBHOOK_NOW = new Date('2026-12-21T03:00:00Z');
const webhookDeps = () => ({now: WEBHOOK_NOW});
const webhookStamp = () => String(Math.floor(WEBHOOK_NOW.getTime() / 1000));

const CLINIC = 'clinic1';
const DOC = 'doc1';

function reset() {
  db.store.clear();
  db.seed(`users/${CLINIC}`, {
    displayName: 'Mehta', clinicName: 'Smile Dental',
    enabledModules: ['omnichannel_messaging'],
  });
  db.seed(`users/${DOC}`, {displayName: 'Rao', clinicId: CLINIC});
  db.seed(`clinics/${CLINIC}/members/staff1`, {active: true, roleId: 'receptionist', perms: ['schedule']});
  db.seed(`clinics/${CLINIC}/members/noperm`, {active: true, roleId: 'x', perms: ['inventory']});
  db.seed('patients/p1', {doctorId: CLINIC, firstName: 'Rahul', phone: '9876543210'});
}

// seed() replaces a document; patch() merges into it.
const patch = (path, data) => db.write(path, data, true);

const keyring = {dekFor: async () => null};

function recorder() {
  const sent = [];
  return {
    sent,
    sendAsk: async (a) => {
      sent.push(a);
    },
  };
}

function seedRequest(id, extra = {}) {
  db.seed(`followup_requests/${id}`, {
    doctorId: CLINIC, attendingDoctorUid: DOC, patientId: 'p1', visitId: id,
    targetDate: TARGET, askOn: '2026-12-16', status: 'pending',
    createdByUid: 'staff1', unresolvedReplies: 0, ...extra,
  });
}

function seedAsked(id = 'v1', extra = {}) {
  seedRequest(id, {status: 'asked', ...extra});
  db.seed('followup_threads/919876543210', {requestId: id, doctorId: CLINIC});
}

const req = (uid, data) => ({auth: {uid, token: {}}, data});

function replyDeps() {
  const texts = [];
  const lists = [];
  return {
    texts, lists,
    deps: {
      now: new Date('2026-12-18T06:00:00Z'),
      sendText: async (p) => {
        texts.push(p);
        return {messageId: 'x'};
      },
      sendList: async (p) => {
        lists.push(p);
        return {messageId: 'x'};
      },
    },
  };
}

const say = (over = {}) => ({
  from: '919876543210', text: '', messageId: 'wamid.1',
  receivedAt: new Date('2026-12-18T06:00:00Z'), ...over,
});

const status = (id = 'v1') => db.peek(`followup_requests/${id}`).status;

// ------------------------------------------------------------ parseSlotReply

test('parseSlotReply: every branch', () => {
  const cases = [
    [['', 'fu:v1:1766300000000'], {kind: 'slot', visitId: 'v1', startMs: 1766300000000}],
    [['5pm'], {kind: 'time', time: '17:00'}],
    [['5 pm'], {kind: 'time', time: '17:00'}],
    [['5:30 pm'], {kind: 'time', time: '17:30'}],
    [['5.30 PM'], {kind: 'time', time: '17:30'}],
    [['17:00'], {kind: 'time', time: '17:00'}],
    [['1730'], {kind: 'time', time: '17:30'}],
    [['at 5'], {kind: 'time', time: '17:00'}],
    [['10 am please'], {kind: 'time', time: '10:00'}],
    [['12 pm'], {kind: 'time', time: '12:00'}],
    [['12am'], {kind: 'time', time: '00:00'}],
    [['9:30'], {kind: 'time', time: '09:30'}],
    [['5'], {kind: 'time', time: '17:00'}],
    [['can we do 11 a.m.?'], {kind: 'time', time: '11:00'}],
    [['morning'], {kind: 'part', part: 'morning'}],
    [['Afternoon please'], {kind: 'part', part: 'afternoon'}],
    [['evening'], {kind: 'part', part: 'evening'}],
    [['yes'], {kind: 'any'}],
    [['OK'], {kind: 'any'}],
    [['sure'], {kind: 'any'}],
    [['any time'], {kind: 'any'}],
    [['anytime'], {kind: 'any'}],
    [['no problem'], {kind: 'any'}],
    [['no'], {kind: 'refuse'}],
    [["can't"], {kind: 'refuse'}],
    [['I can’t come'], {kind: 'refuse'}],
    [['cannot'], {kind: 'refuse'}],
    [['another day'], {kind: 'refuse'}],
    [['different date please'], {kind: 'refuse'}],
    [['reschedule'], {kind: 'refuse'}],
    [['call me'], {kind: 'refuse'}],
    [['no, 5 pm does not work'], {kind: 'refuse'}],
    [['hello'], {kind: 'unclear'}],
    [['21 Dec'], {kind: 'unclear'}],
    [['21.12'], {kind: 'unclear'}],
    [[''], {kind: 'unclear'}],
    [[null], {kind: 'unclear'}],
  ];
  for (const [args, want] of cases) {
    assert.deepStrictEqual(parseSlotReply(...args), want, JSON.stringify(args));
  }
  assert.strictEqual(parseClockTime('25:00'), null);
  assert.strictEqual(parseClockTime('13 pm'), null);
});

test('date helpers: askOn is five days ahead, never in the past', () => {
  assert.strictEqual(askOnFor('2026-12-21', '2026-12-12'), '2026-12-16');
  assert.strictEqual(askOnFor('2026-12-15', '2026-12-12'), '2026-12-12');
  assert.strictEqual(askOnFor('2027-01-03', '2026-12-30'), '2026-12-30');
  assert.strictEqual(askOnFor('2027-01-10', '2026-12-30'), '2027-01-05');
  assert.deepStrictEqual(checkTargetDate('2026-12-13', '2026-12-12'), {ok: false, reason: 'too_soon'});
  assert.deepStrictEqual(checkTargetDate('2026-12-14', '2026-12-12'), {ok: true, date: '2026-12-14'});
  assert.strictEqual(checkTargetDate('2026-02-30', '2026-12-12').reason, 'invalid');
  assert.strictEqual(checkTargetDate('tomorrow', '2026-12-12').reason, 'invalid');
  assert.strictEqual(checkTargetDate('2028-01-30', '2026-12-12').reason, 'too_far');
});

test('slot selection: nearest and windows', () => {
  const free = ['09:00', '09:30', '10:00', '12:00', '13:00', '17:00', '17:30', '18:00'];
  assert.deepStrictEqual(nearestTimes(free, '12:30', 2), ['12:00', '13:00']);
  assert.deepStrictEqual(timesInPart(free, 'morning'), {times: ['09:00', '09:30', '10:00'], inWindow: true});
  assert.deepStrictEqual(timesInPart(['13:00', '14:00'], 'evening', 5), {times: ['13:00', '14:00'], inWindow: false});
});

// ----------------------------------------------------------- the templates

test('template: registered, positional order, own name', () => {
  assert.strictEqual(FOLLOWUP_SLOT_REQUEST.name, 'followup_slot_request_v1');
  const c = buildMessageComponents(FOLLOWUP_SLOT_REQUEST, {
    patientFirstName: 'Rahul', clinicName: 'Smile', doctorName: 'Dr Rao', date: 'Mon, 21 Dec',
  });
  assert.deepStrictEqual(c[0].parameters.map((p) => p.text), ['Rahul', 'Dr Rao', 'Smile', 'Mon, 21 Dec']);
});

test('shared-number config no longer renames every template', async () => {
  const bodies = [];
  const realFetch = global.fetch;
  global.fetch = async (url, init) => {
    bodies.push(JSON.parse(init.body));
    return {ok: true, status: 200, json: async () => ({messages: [{id: 'wamid.x'}]})};
  };
  try {
    const config = {
      token: 't', phoneNumberId: '1', graphVersion: 'v23.0',
      templateName: 'appointment_reminder_v1', mode: 'live',
    };
    await sendTemplateMessage({
      to: '919876543210', spec: FOLLOWUP_SLOT_REQUEST, config,
      params: {patientFirstName: 'R', clinicName: 'C', doctorName: 'D', date: 'x'},
    });
    await sendTemplateMessage({
      to: '919876543210', spec: RECALL_REMINDER, config,
      params: {patientFirstName: 'R', clinicName: 'C', doctorName: 'D', date: 'x', clinicPhone: '1'},
    });
    await sendTemplateMessage({
      to: '919876543210', spec: APPOINTMENT_REMINDER, config: {...config, templateName: 'custom_override'},
      params: {patientFirstName: 'R', clinicName: 'C', doctorName: 'D', date: 'x', time: 't', clinicPhone: '1'},
    });
  } finally {
    global.fetch = realFetch;
  }
  assert.deepStrictEqual(bodies.map((b) => b.template.name),
    ['followup_slot_request_v1', 'recall_reminder_v1', 'custom_override']);
});

test('interactive list: payload shape and Meta limits', async () => {
  const bodies = [];
  const realFetch = global.fetch;
  global.fetch = async (url, init) => {
    bodies.push(JSON.parse(init.body));
    return {ok: true, status: 200, json: async () => ({messages: [{id: 'wamid.x'}]})};
  };
  const config = {token: 't', phoneNumberId: '1', graphVersion: 'v23.0', templateName: '', mode: 'live'};
  const base = {
    to: '919876543210', body: 'Pick', buttonLabel: 'Choose a time', sectionTitle: 'Free times',
    rows: [{id: 'a', title: '5:00 PM', description: 'Mon, 21 Dec'}], config,
  };
  try {
    await sendSessionInteractiveList(base);
    const b = bodies[0];
    assert.strictEqual(b.type, 'interactive');
    assert.strictEqual(b.interactive.type, 'list');
    assert.strictEqual(b.interactive.action.button, 'Choose a time');
    assert.deepStrictEqual(b.interactive.action.sections[0].rows[0], {id: 'a', title: '5:00 PM', description: 'Mon, 21 Dec'});
    const rows = (n) => Array.from({length: n}, (_, i) => ({id: String(i), title: 't'}));
    await assert.rejects(sendSessionInteractiveList({...base, rows: rows(11)}), /1-10 rows/);
    await assert.rejects(sendSessionInteractiveList({...base, rows: []}), /1-10 rows/);
    await assert.rejects(sendSessionInteractiveList({...base, body: 'x'.repeat(1025)}), /body/);
    await assert.rejects(sendSessionInteractiveList({...base, buttonLabel: 'x'.repeat(21)}), /button/);
    await assert.rejects(sendSessionInteractiveList({...base, rows: [{id: 'a', title: 'x'.repeat(25)}]}), /row title/);
    await assert.rejects(sendSessionInteractiveList({
      ...base, rows: [{id: 'a', title: 't', description: 'x'.repeat(73)}],
    }), /description/);
    assert.strictEqual(bodies.length, 1);
  } finally {
    global.fetch = realFetch;
  }
});

// -------------------------------------------------------- scheduleFollowUp

test('scheduleFollowUp: creates a pending request with the right askOn', async () => {
  reset();
  const out = await scheduleFollowUpImpl(
    req('staff1', {patientId: 'p1', visitId: 'v1', targetDate: TARGET, enabled: true}), NOW);
  assert.deepStrictEqual(out, {status: 'pending', askOn: '2026-12-16'});
  const doc = db.peek('followup_requests/v1');
  assert.strictEqual(doc.doctorId, CLINIC);
  assert.strictEqual(doc.attendingDoctorUid, 'staff1'); // no visit synced: the caller
  assert.strictEqual(doc.patientId, 'p1');
  assert.strictEqual(doc.createdByUid, 'staff1');
  assert.strictEqual(doc.unresolvedReplies, 0);
});

test('scheduleFollowUp: uses the visit\'s attending doctor when it has synced', async () => {
  reset();
  db.seed('appointments/v1', {doctorId: CLINIC, attendingDoctorUid: DOC});
  await scheduleFollowUpImpl(req('staff1', {patientId: 'p1', visitId: 'v1', targetDate: TARGET, enabled: true}), NOW);
  assert.strictEqual(db.peek('followup_requests/v1').attendingDoctorUid, DOC);
});

test('scheduleFollowUp: a date under 5 days away is asked today', async () => {
  reset();
  const out = await scheduleFollowUpImpl(
    req('staff1', {patientId: 'p1', visitId: 'v1', targetDate: '2026-12-15', enabled: true}), NOW);
  assert.deepStrictEqual(out, {status: 'pending', askOn: '2026-12-12'});
});

test('scheduleFollowUp: too soon writes nothing; bad input is rejected', async () => {
  reset();
  const out = await scheduleFollowUpImpl(
    req('staff1', {patientId: 'p1', visitId: 'v1', targetDate: '2026-12-13', enabled: true}), NOW);
  assert.deepStrictEqual(out, {status: 'too_soon', askOn: null});
  assert.strictEqual(db.peek('followup_requests/v1'), undefined);
  const bad = (data, code) => assert.rejects(
    scheduleFollowUpImpl(req('staff1', data), NOW), (e) => e.code === code);
  await bad({patientId: 'p1', visitId: 'v1', targetDate: '2026-02-30', enabled: true}, 'invalid-argument');
  await bad({patientId: 'p1', visitId: 'v1', targetDate: '2028-06-01', enabled: true}, 'invalid-argument');
  await bad({patientId: 'p1', visitId: 'v1', targetDate: TARGET}, 'invalid-argument');
  await bad({patientId: 'nobody', visitId: 'v1', targetDate: TARGET, enabled: true}, 'invalid-argument');
  await bad({visitId: 'v1', targetDate: TARGET, enabled: true}, 'invalid-argument');
});

test('scheduleFollowUp: only members of the patient\'s clinic, with the schedule permission', async () => {
  reset();
  const data = {patientId: 'p1', visitId: 'v1', targetDate: TARGET, enabled: true};
  await assert.rejects(scheduleFollowUpImpl({auth: null, data}, NOW), (e) => e.code === 'unauthenticated');
  await assert.rejects(scheduleFollowUpImpl(req('stranger', data), NOW), (e) => e.code === 'permission-denied');
  await assert.rejects(scheduleFollowUpImpl(req('noperm', data), NOW), (e) => e.code === 'permission-denied');
  db.seed('users/boss', {role: 'superAdmin'});
  await assert.rejects(scheduleFollowUpImpl(req('boss', data), NOW), (e) => e.code === 'permission-denied');
  // the owner may
  const out = await scheduleFollowUpImpl(req(CLINIC, data), NOW);
  assert.strictEqual(out.status, 'pending');
  // a request for the same visit id owned by another clinic is untouchable
  db.seed('followup_requests/v9', {doctorId: 'other', status: 'pending', targetDate: TARGET});
  await assert.rejects(
    scheduleFollowUpImpl(req('staff1', {...data, visitId: 'v9'}), NOW),
    (e) => e.code === 'permission-denied');
});

test('scheduleFollowUp: idempotent; a changed date restarts; booked stays booked', async () => {
  reset();
  const data = {patientId: 'p1', visitId: 'v1', targetDate: TARGET, enabled: true};
  await scheduleFollowUpImpl(req('staff1', data), NOW);
  const created = db.peek('followup_requests/v1').createdAt;
  const again = await scheduleFollowUpImpl(req('staff1', data), NOW);
  assert.deepStrictEqual(again, {status: 'pending', askOn: '2026-12-16'});
  assert.deepStrictEqual(db.peek('followup_requests/v1').createdAt, created);
  assert.strictEqual(db.all('followup_requests').length, 1);

  // asked, then the doctor moves the date: back to pending with new dates
  patch('followup_requests/v1', {status: 'asked', unresolvedReplies: 2, askAttempts: 1});
  db.seed('followup_threads/919876543210', {requestId: 'v1'});
  const moved = await scheduleFollowUpImpl(req('staff1', {...data, targetDate: '2026-12-28'}), NOW);
  assert.deepStrictEqual(moved, {status: 'pending', askOn: '2026-12-23'});
  const doc = db.peek('followup_requests/v1');
  assert.strictEqual(doc.status, 'pending');
  assert.strictEqual(doc.targetDate, '2026-12-28');
  assert.strictEqual(doc.unresolvedReplies, 0);
  assert.strictEqual(db.peek('followup_threads/919876543210'), undefined);

  // booked is final
  patch('followup_requests/v1', {status: 'booked', bookedAppointmentId: 'a1'});
  const booked = await scheduleFollowUpImpl(req('staff1', {...data, targetDate: '2026-12-30'}), NOW);
  assert.strictEqual(booked.status, 'booked');
  assert.strictEqual(db.peek('followup_requests/v1').targetDate, '2026-12-28');
});

test('scheduleFollowUp: enabled false cancels, unless booked', async () => {
  reset();
  const data = {patientId: 'p1', visitId: 'v1', targetDate: TARGET, enabled: true};
  await scheduleFollowUpImpl(req('staff1', data), NOW);
  const off = await scheduleFollowUpImpl(req('staff1', {...data, enabled: false}), NOW);
  assert.deepStrictEqual(off, {status: 'cancelled', askOn: null});
  assert.strictEqual(status(), 'cancelled');
  // switched on again: restarts
  const on = await scheduleFollowUpImpl(req('staff1', data), NOW);
  assert.strictEqual(on.status, 'pending');
  patch('followup_requests/v1', {status: 'booked'});
  const kept = await scheduleFollowUpImpl(req('staff1', {...data, enabled: false}), NOW);
  assert.strictEqual(kept.status, 'booked');
  assert.strictEqual(status(), 'booked');
  // nothing to cancel
  const none = await scheduleFollowUpImpl(req('staff1', {...data, visitId: 'zzz', enabled: false}), NOW);
  assert.strictEqual(none.status, 'cancelled');
  assert.strictEqual(db.peek('followup_requests/zzz'), undefined);
});

// ------------------------------------------------------------------- sweep

const sweepDeps = (rec, extra = {}) => ({now: SWEEP_DAY, keyring, sendAsk: rec.sendAsk, ...extra});

test('sweep: asks once, with its own template params, and opens a thread', async () => {
  reset();
  seedRequest('v1');
  const rec = recorder();
  const s = await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(s.asked, 1);
  assert.strictEqual(rec.sent.length, 1);
  assert.strictEqual(rec.sent[0].toPhone, '919876543210');
  assert.deepStrictEqual(rec.sent[0].params, {
    patientFirstName: 'Rahul', clinicName: 'Smile Dental', doctorName: 'Dr Rao', date: 'Mon, 21 Dec',
  });
  assert.strictEqual(status(), 'asked');
  assert.ok(db.peek('followup_requests/v1').askedAt);
  assert.strictEqual(db.peek('followup_threads/919876543210').requestId, 'v1');
  // a second run sends nothing
  await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 1);
});

test('sweep: the default sender queues one outbox row, deduplicated', async () => {
  reset();
  seedRequest('v1');
  await runFollowUpSweep({now: SWEEP_DAY, keyring});
  const rows = db.all('whatsapp_outbox');
  assert.strictEqual(rows.length, 1);
  assert.strictEqual(rows[0].templateKey, 'followup_slot_request');
  assert.strictEqual(rows[0].kind, 'followup');
  assert.strictEqual(rows[0].id, 'followup_v1_2026-12-21');
});

test('sweep: not before askOn, not once the day has come', async () => {
  reset();
  seedRequest('v1');
  seedRequest('v2', {targetDate: '2026-12-16'}); // today: too late to ask
  const rec = recorder();
  await runFollowUpSweep({now: new Date('2026-12-15T05:30:00Z'), keyring, sendAsk: rec.sendAsk});
  assert.strictEqual(rec.sent.length, 0);
  await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 1);
  assert.strictEqual(status('v2'), 'pending');
});

test('sweep: a claimed request is not sent again', async () => {
  reset();
  seedRequest('v1', {status: 'asking', claimedAtMs: SWEEP_DAY.getTime() - 1000});
  const rec = recorder();
  await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 0);
  // a crashed claim goes stale and is retaken
  patch('followup_requests/v1', {claimedAtMs: SWEEP_DAY.getTime() - 3_600_000});
  await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 1);
});

test('sweep: skips, with a recorded reason', async () => {
  const cases = [
    ['no phone', () => patch('patients/p1', {phone: ''}), 'no_phone'],
    ['patient opted out', () => patch('patients/p1', {remindersOptOut: true}), 'opted_out'],
    ['number opted out', () => db.seed('whatsapp_optouts/919876543210', {phone: '919876543210'}), 'opted_out'],
    ['clinic not eligible', () => patch(`users/${CLINIC}`, {enabledModules: []}), 'module_not_enabled'],
    ['subscription expired', () => patch(`users/${CLINIC}`, {status: 'expired'}), 'subscription_expired'],
    ['no clinic profile', () => db.store.delete(`users/${CLINIC}`), 'no_doctor_profile'],
    ['wrong clinic patient', () => patch('patients/p1', {doctorId: 'other'}), 'no_patient'],
  ];
  for (const [name, arrange, reason] of cases) {
    reset();
    seedRequest('v1');
    arrange();
    const rec = recorder();
    const s = await runFollowUpSweep(sweepDeps(rec));
    assert.strictEqual(rec.sent.length, 0, name);
    assert.strictEqual(s.skipped[reason], 1, `${name}: ${JSON.stringify(s.skipped)}`);
    assert.strictEqual(status(), 'pending', name);
    assert.strictEqual(db.peek('followup_requests/v1').lastSkipReason, reason, name);
  }
});

test('sweep: a second patient on the same phone waits for the first', async () => {
  reset();
  seedAsked('v1');
  db.seed('patients/p2', {doctorId: CLINIC, firstName: 'Asha', phone: '9876543210'});
  seedRequest('v2', {patientId: 'p2'});
  const rec = recorder();
  const s = await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 0);
  assert.strictEqual(s.skipped.phone_busy, 1);
});

test('sweep: no free slot hands the request to the clinic', async () => {
  reset();
  seedRequest('v1', {targetDate: '2026-12-20'}); // a Sunday: closed by default
  const rec = recorder();
  const s = await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 0);
  assert.strictEqual(s.needsClinic, 1);
  assert.strictEqual(status(), 'needs_clinic');
  assert.strictEqual(db.peek('followup_requests/v1').needsClinicReason, 'no_free_slot');
});

test('needs_clinic: tells the clinic once, never leaks a phone number, and never breaks the flow', async () => {
  reset();
  seedRequest('v1');
  const {markNeedsClinic} = require('../lib/followups/store');
  await markNeedsClinic('v1', 'patient_declined');
  assert.strictEqual(status('v1'), 'needs_clinic');
  const logged = [...db.store.entries()].filter(([k]) => k.includes('followup_clinic_v1'));
  assert.ok(logged.length >= 1, 'the clinic was considered for a push');
  const text = JSON.stringify(logged);
  assert.ok(!text.includes('9876543210'));
  await markNeedsClinic('v1', 'patient_declined'); // second call still succeeds
  assert.strictEqual(status('v1'), 'needs_clinic');
});

test('sweep: expires old requests and closes their threads', async () => {
  reset();
  seedAsked('v1', {targetDate: '2026-12-10'});
  seedRequest('v2', {targetDate: '2026-12-01'});
  seedRequest('v3', {status: 'booked', targetDate: '2026-12-01'});
  const s = await runFollowUpSweep(sweepDeps(recorder()));
  assert.strictEqual(s.expired, 2);
  assert.strictEqual(status('v1'), 'expired');
  assert.strictEqual(status('v2'), 'expired');
  assert.strictEqual(status('v3'), 'booked');
  assert.strictEqual(db.peek('followup_threads/919876543210'), undefined);
});

test('sweep: transient failure retries once, then hands over; permanent hands over at once', async () => {
  reset();
  seedRequest('v1');
  const boom = async () => {
    throw new Error('network');
  };
  const quiet = console.error;
  console.error = () => {};
  try {
    await runFollowUpSweep({now: SWEEP_DAY, keyring, sendAsk: boom});
    assert.strictEqual(status(), 'pending');
    assert.strictEqual(db.peek('followup_requests/v1').askAttempts, 1);
    assert.strictEqual(db.peek('followup_threads/919876543210'), undefined);
    await runFollowUpSweep({now: SWEEP_DAY, keyring, sendAsk: boom});
    assert.strictEqual(status(), 'needs_clinic');
    assert.strictEqual(db.peek('followup_requests/v1').needsClinicReason, 'send_failed');

    reset();
    seedRequest('v1');
    await runFollowUpSweep({
      now: SWEEP_DAY, keyring,
      sendAsk: async () => {
        throw new FollowUpSendError('x', true);
      },
    });
    assert.strictEqual(status(), 'needs_clinic');
    assert.strictEqual(db.peek('followup_requests/v1').needsClinicReason, 'send_rejected');
  } finally {
    console.error = quiet;
  }
});

test('sweep: at most 100 asks per clinic per run', async () => {
  reset();
  for (let i = 0; i < 103; i++) {
    db.seed(`patients/q${i}`, {doctorId: CLINIC, firstName: 'A', phone: `98765${String(10000 + i)}`});
    seedRequest(`r${i}`, {patientId: `q${i}`});
  }
  const rec = recorder();
  const s = await runFollowUpSweep(sweepDeps(rec));
  assert.strictEqual(rec.sent.length, 100);
  assert.strictEqual(s.skipped.over_clinic_cap, 3);
});

// ------------------------------------------------------------- reply flow

test('reply: no thread, or a request not waiting, is not consumed', async () => {
  reset();
  const r = replyDeps();
  assert.strictEqual(await handleFollowUpReply(say({text: '5 pm'}), r.deps), false);
  seedRequest('v1', {status: 'pending'});
  db.seed('followup_threads/919876543210', {requestId: 'v1'});
  assert.strictEqual(await handleFollowUpReply(say({text: '5 pm'}), r.deps), false);
  seedRequest('v1', {status: 'booked'});
  assert.strictEqual(await handleFollowUpReply(say({text: '5 pm'}), r.deps), false);
  assert.strictEqual(db.peek('followup_threads/919876543210'), undefined); // leftover cleared
  assert.strictEqual(r.texts.length + r.lists.length, 0);
});

test('reply: a typed free time books it and confirms', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  assert.strictEqual(await handleFollowUpReply(say({text: '5 pm'}), r.deps), true);
  const doc = db.peek('followup_requests/v1');
  assert.strictEqual(doc.status, 'booked');
  assert.strictEqual(doc.bookedStartMs, new Date('2026-12-21T11:30:00Z').getTime());
  const appt = db.peek(`appointments/${doc.bookedAppointmentId}`);
  assert.strictEqual(appt.doctorId, CLINIC);
  assert.strictEqual(appt.attendingDoctorUid, DOC);
  assert.strictEqual(appt.patientId, 'p1');
  assert.strictEqual(appt.status, 'scheduled');
  assert.strictEqual(appt.source, 'whatsapp_followup');
  assert.strictEqual(appt.isDeleted, false);
  assert.strictEqual(appt.visitType, 'clinic');
  assert.strictEqual(appt.isPaid, false);
  assert.strictEqual(appt.durationMinutes, 30);
  assert.strictEqual(db.peek('followup_threads/919876543210'), undefined);
  assert.strictEqual(r.texts.length, 1);
  assert.strictEqual(
    r.texts[0].text,
    'Booked: Mon, 21 Dec, 5:00 PM with Dr Rao at Smile Dental. See you then! Reply STOP to stop messages.');
});

test('reply: a list pick books that slot', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  const startMs = new Date('2026-12-21T05:30:00Z').getTime(); // 11:00 IST
  await handleFollowUpReply(say({text: '11:00 AM', listReplyId: `fu:v1:${startMs}`}), r.deps);
  assert.strictEqual(status(), 'booked');
  assert.strictEqual(db.peek('followup_requests/v1').bookedStartMs, startMs);
});

test('reply: a list pick from another visit, or off the day, is not booked', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: 'x', listReplyId: 'fu:other:1766300000000'}), r.deps);
  assert.strictEqual(status(), 'asked');
  assert.strictEqual(r.lists.length, 1);
});

test('reply: a busy time offers the five nearest free ones', async () => {
  reset();
  seedAsked();
  db.seed('appointments/busy1', {
    doctorId: CLINIC, attendingDoctorUid: DOC, status: 'scheduled', isDeleted: false,
    scheduledStart: Timestamp.fromDate(new Date('2026-12-21T11:30:00Z')), durationMinutes: 30,
  });
  const r = replyDeps();
  await handleFollowUpReply(say({text: '5pm'}), r.deps);
  assert.strictEqual(status(), 'asked');
  assert.strictEqual(r.lists.length, 1);
  const rows = r.lists[0].rows;
  assert.strictEqual(rows.length, 5);
  const titles = rows.map((x) => x.title);
  assert.ok(!titles.includes('5:00 PM'));
  assert.ok(titles.includes('4:30 PM') && titles.includes('5:30 PM'));
  assert.ok(rows.every((x) => x.id.startsWith('fu:v1:')));
  assert.ok(r.lists[0].buttonLabel.length <= 20);
  assert.ok(rows.every((x) => x.title.length <= 24 && x.description.length <= 72));
});

test('reply: morning lists its window; evening with none free lists the nearest', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: 'morning', messageId: 'a'}), r.deps);
  assert.deepStrictEqual(r.lists[0].rows.map((x) => x.title),
    ['9:00 AM', '9:30 AM', '10:00 AM', '10:30 AM', '11:00 AM', '11:30 AM']);
  // fill the whole evening (17:00-20:00 IST is 11:30-14:30 UTC; the day closes at 18:00)
  for (const t of ['11:30', '12:00']) {
    db.seed(`appointments/e${t}`, {
      doctorId: CLINIC, attendingDoctorUid: DOC, status: 'scheduled',
      scheduledStart: Timestamp.fromDate(new Date(`2026-12-21T${t}:00Z`)), durationMinutes: 30,
    });
  }
  await handleFollowUpReply(say({text: 'evening', messageId: 'b'}), r.deps);
  assert.strictEqual(r.lists[1].rows.length, 10);
  assert.ok(r.lists[1].body.includes('Nothing is free'));
  assert.strictEqual(status(), 'asked');
});

test('reply: yes lists the first ten slots', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: 'any time'}), r.deps);
  assert.strictEqual(r.lists[0].rows.length, 10);
  assert.strictEqual(r.lists[0].rows[0].title, '9:00 AM');
});

test('reply: a refusal hands over to the clinic', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  assert.strictEqual(await handleFollowUpReply(say({text: 'can\'t, call me'}), r.deps), true);
  assert.strictEqual(status(), 'needs_clinic');
  assert.strictEqual(db.peek('followup_requests/v1').needsClinicReason, 'patient_declined');
  assert.strictEqual(r.texts[0].text, 'No problem, the clinic will contact you to find a day that works.');
  assert.strictEqual(db.peek('followup_threads/919876543210'), undefined);
});

test('reply: gibberish gets the list; the third unresolved reply hands over', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: 'hmm', messageId: '1'}), r.deps);
  await handleFollowUpReply(say({text: 'what', messageId: '2'}), r.deps);
  assert.strictEqual(r.lists.length, 2);
  assert.strictEqual(db.peek('followup_requests/v1').unresolvedReplies, 2);
  assert.strictEqual(status(), 'asked');
  await handleFollowUpReply(say({text: '???', messageId: '3'}), r.deps);
  assert.strictEqual(status(), 'needs_clinic');
  assert.strictEqual(db.peek('followup_requests/v1').needsClinicReason, 'unresolved_replies');
  assert.strictEqual(r.texts.length, 1);
});

test('reply: a day with no free slot hands over', async () => {
  reset();
  seedAsked('v1', {targetDate: '2026-12-20'}); // Sunday
  const r = replyDeps();
  await handleFollowUpReply(say({text: '5pm'}), r.deps);
  assert.strictEqual(status(), 'needs_clinic');
});

test('reply: a duplicate delivery never double-books', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: '5 pm'}), r.deps);
  // Meta redelivers: the thread is gone, nothing more is booked or sent
  assert.strictEqual(await handleFollowUpReply(say({text: '5 pm'}), r.deps), false);
  assert.strictEqual(db.all('appointments').length, 1);
  assert.strictEqual(r.texts.length, 1);

  // redelivery while the request is still open (list, same message id)
  reset();
  seedAsked();
  const r2 = replyDeps();
  await handleFollowUpReply(say({text: 'morning', messageId: 'same'}), r2.deps);
  assert.strictEqual(await handleFollowUpReply(say({text: 'morning', messageId: 'same'}), r2.deps), true);
  assert.strictEqual(r2.lists.length, 1);

  // two different messages racing to book: only one appointment results
  reset();
  seedAsked();
  const r3 = replyDeps();
  await Promise.all([
    handleFollowUpReply(say({text: '5 pm', messageId: 'm1'}), r3.deps),
    handleFollowUpReply(say({text: '6 pm', messageId: 'm2'}), r3.deps),
  ]);
  assert.strictEqual(db.all('appointments').length, 1);
  assert.strictEqual(status(), 'booked');
});

test('reply: a retried booking finds the appointment instead of making a second', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: '5 pm'}), r.deps);
  const id = db.peek('followup_requests/v1').bookedAppointmentId;
  // a crash after the appointment was written but before "booked": same id found
  const again = await bookFollowUpAppointment({
    clinicId: CLINIC, attendingDoctorUid: DOC, patientId: 'p1',
    start: new Date('2026-12-21T11:30:00Z'), source: 'whatsapp_followup', id: 'fu_v1',
  });
  assert.strictEqual(again, id);
  assert.strictEqual(db.all('appointments').length, 1);
});

test('reply: outside the 24-hour window nothing is sent, but the booking stands', async () => {
  reset();
  seedAsked();
  const r = replyDeps();
  await handleFollowUpReply(say({text: '5 pm', receivedAt: new Date('2026-12-16T06:00:00Z')}), r.deps);
  assert.strictEqual(status(), 'booked');
  assert.strictEqual(r.texts.length, 0);
});

test('reply: an opted-out number is never messaged', async () => {
  reset();
  seedAsked();
  db.seed('whatsapp_optouts/919876543210', {phone: '919876543210'});
  const r = replyDeps();
  assert.strictEqual(await handleFollowUpReply(say({text: '5 pm'}), r.deps), true);
  assert.strictEqual(status(), 'asked');
  assert.strictEqual(r.texts.length + r.lists.length, 0);
});

// ---------------------------------------------------------------- booking

test('booking: refuses an overlap inside the transaction, accepts a clear slot', async () => {
  reset();
  db.seed('appointments/x', {
    doctorId: CLINIC, attendingDoctorUid: DOC, status: 'scheduled',
    scheduledStart: Timestamp.fromDate(new Date('2026-12-21T04:00:00Z')), durationMinutes: 60,
  });
  const base = {clinicId: CLINIC, attendingDoctorUid: DOC, patientId: 'p1', source: 'whatsapp_followup'};
  // 09:45 IST overlaps the 09:30-10:30 visit
  assert.strictEqual(await bookFollowUpAppointment({...base, start: new Date('2026-12-21T04:15:00Z')}), null);
  assert.strictEqual(db.all('appointments').length, 1);
  // another doctor's calendar is free at that time
  assert.ok(await bookFollowUpAppointment({
    ...base, attendingDoctorUid: 'doc2', start: new Date('2026-12-21T04:15:00Z'),
  }));
  // abutting is fine
  assert.ok(await bookFollowUpAppointment({...base, start: new Date('2026-12-21T05:00:00Z')}));
  // cancelled visits do not block
  db.seed('appointments/c', {
    doctorId: CLINIC, attendingDoctorUid: DOC, status: 'cancelled',
    scheduledStart: Timestamp.fromDate(new Date('2026-12-21T06:00:00Z')), durationMinutes: 30,
  });
  assert.ok(await bookFollowUpAppointment({...base, start: new Date('2026-12-21T06:00:00Z')}));
});

test('booking: the document carries every field the app model reads', async () => {
  reset();
  const id = await bookFollowUpAppointment({
    clinicId: CLINIC, attendingDoctorUid: DOC, patientId: 'p1',
    start: new Date('2026-12-21T04:00:00Z'), reason: 'Follow-up', source: 'whatsapp_followup',
  });
  const a = db.peek(`appointments/${id}`);
  for (const k of ['doctorId', 'patientId', 'scheduledStart', 'durationMinutes', 'address', 'latitude',
    'longitude', 'mapsLink', 'visitType', 'status', 'isPaid', 'amountCharged', 'isDeleted', 'invoiceId',
    'packageId', 'groupId', 'treatmentType', 'therapistNotes', 'therapistNotesAt', 'reminderStatus',
    'calendarEventId', 'attendingDoctorUid', 'createdByUid', 'createdAt', 'updatedAt']) {
    assert.ok(k in a, `missing ${k}`);
  }
  assert.strictEqual(a.treatmentType, 'Follow-up');
});

// ---------------------------------------------------------------- webhook

const inbound = (m) => ({
  entry: [{changes: [{field: 'messages', value: {metadata: {phone_number_id: ''}, messages: [m]}}]}],
});

test('webhook: STOP still wins over an open follow-up', async () => {
  reset();
  seedAsked();
  const quiet = console.error;
  const log = console.log;
  console.error = () => {};
  console.log = () => {};
  try {
    await processWebhook(inbound({id: 'w1', from: '919876543210', type: 'text', text: {body: 'STOP'}}));
  } finally {
    console.error = quiet;
    console.log = log;
  }
  assert.ok(db.peek('whatsapp_optouts/919876543210'));
  assert.strictEqual(status(), 'asked');
  assert.strictEqual(db.all('appointments').length, 0);
});

test('webhook: a text reply and a list pick are routed to the follow-up', async () => {
  reset();
  seedAsked();
  const quiet = console.error;
  console.error = () => {}; // the confirmation cannot send: no WhatsApp config in tests
  try {
    await processWebhook(inbound({
      id: 'w2', from: '919876543210', type: 'text', text: {body: '5 pm'}, timestamp: webhookStamp(),
    }), webhookDeps());
  } finally {
    console.error = quiet;
  }
  assert.strictEqual(status(), 'booked');
  // no "not monitored" auto-reply was recorded
  assert.strictEqual(db.peek('whatsapp_autoreplies/919876543210'), undefined);

  reset();
  seedAsked();
  const startMs = new Date('2026-12-21T05:30:00Z').getTime(); // 11:00 IST
  console.error = () => {};
  try {
    await processWebhook(inbound({
      id: 'w3', from: '919876543210', type: 'interactive',
      interactive: {type: 'list_reply', list_reply: {id: `fu:v1:${startMs}`, title: '11:00 AM'}},
      timestamp: webhookStamp(),
    }), webhookDeps());
  } finally {
    console.error = quiet;
  }
  assert.strictEqual(status(), 'booked');
});

test('webhook: someone with no open follow-up still gets the usual notice path', async () => {
  reset();
  const quiet = console.error;
  console.error = () => {};
  try {
    await processWebhook(inbound({id: 'w4', from: '919811111111', type: 'text', text: {body: 'hello'}}));
  } finally {
    console.error = quiet;
  }
  assert.ok(db.peek('whatsapp_autoreplies/919811111111'));
});

// -------------------------------------------------------------------- run

(async () => {
  for (const [name, fn] of tests) {
    try {
      await fn();
      passed++;
      console.log(`  ok  ${name}`);
    } catch (err) {
      console.error(`FAIL  ${name}`);
      console.error(`      ${err.stack || err.message}`);
      process.exitCode = 1;
    }
  }
  console.log(`${passed}/${tests.length} follow-up tests passed`);
})();

/**
 * Curo AI's data access (src/curo/data.ts): who may reach what, and that
 * nothing it returns for the model carries a name, phone or email.
 *
 * Run with:  npm run build && node test/curo.test.js
 *
 * Calls the real callable (curoData.run) against the in-memory Firestore
 * that understands subcollections, so loadCaller, the plan check, the
 * permission checks and the assignment scope all run as in production.
 */
process.env.PATIENT_KEK_PEPPER = 'test-pepper';

const assert = require('assert');
const {NestedFakeDb, installNestedFake, Timestamp} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

const {curoData} = require('../lib/curo/data');
const schedule = require('../lib/voice/schedule');
const {deriveKek, wrapKey, encryptField, phoneIndexOf} = require('../lib/crypto/patientCipher');

const C = 'clinic-owner';
const DR2 = 'dr-two';
const DESK = 'front-desk';
const SCOPED = 'dr-scoped';
const DEK = Buffer.alloc(32, 9);
const RAMESH_PHONE = '919890155555';
const SECRET_WORDS = ['Ramesh', 'Patil', 'Sunita', 'Kulkarni', 'Sharma', '9890155555', 'migraine@'];

const OPEN_ALL_WEEK = {
  hours: Object.fromEntries(['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']
    .map((d) => [d, [['10:00', '13:00'], ['17:00', '21:00']]])),
  slotMinutes: 30,
};
const DAY = schedule.addDays(schedule.localDateOf(new Date()), 2);

function at(date, time) {
  const [h, m] = time.split(':').map(Number);
  const [y, mo, d] = date.split('-').map(Number);
  return Timestamp.fromDate(new Date(Date.UTC(y, mo - 1, d, h, m) - 330 * 60000));
}

function seed({scope = 'clinic', modules = ['ai_assistant']} = {}) {
  db.store.clear();
  db.seed(`doctor_keys/${C}`, {wrappedKey: wrapKey(DEK, deriveKek(C, 'test-pepper'))});
  db.seed(`clinics/${C}`, {ownerUid: C, clinicalAccessScope: scope});
  db.seed(`users/${C}`, {displayName: 'Sharma', enabledModules: modules, aiReceptionist: OPEN_ALL_WEEK});
  for (const [uid, kind, perms] of [
    [DR2, 'doctor', ['ai', 'schedule', 'patients.view', 'clinical.view']],
    [DESK, 'staff', ['ai', 'schedule', 'patients.view']],
    [SCOPED, 'doctor', ['ai', 'schedule', 'patients.view', 'clinical.view']],
  ]) {
    db.seed(`clinics/${C}/members/${uid}`, {active: true, kind, roleId: kind, perms});
    db.seed(`users/${uid}`, {clinicId: C, displayName: `Doctor ${uid}`, aiReceptionist: OPEN_ALL_WEEK});
  }
  db.seed('patients/p_ramesh', {
    doctorId: C,
    firstName: encryptField('Ramesh', DEK),
    lastName: encryptField('Patil', DEK),
    phone: encryptField('9890155555', DEK),
    phoneIndex: phoneIndexOf(RAMESH_PHONE, DEK),
    gender: encryptField('Male', DEK),
    diagnosis: encryptField(JSON.stringify(['Migraine']), DEK),
    dateOfBirth: Timestamp.fromDate(new Date(1980, 0, 1)),
    assignedDoctorUids: [DR2],
    createdAt: Timestamp.now(),
  });
  db.seed('patients/p_sunita', {
    doctorId: C,
    firstName: encryptField('Sunita', DEK),
    lastName: encryptField('Kulkarni', DEK),
    assignedDoctorUids: [],
  });
  db.seed('patients/p_other_clinic', {doctorId: 'someone-else', firstName: 'X'});
}

const call = (uid, op, args = {}, {token = {}, clinicId = C} = {}) =>
  curoData.run({auth: uid ? {uid, token} : undefined, data: {clinicId, op, args}});

async function rejects(promise, code) {
  try {
    await promise;
  } catch (err) {
    assert.strictEqual(err.code, code, `expected ${code}, got ${err.code}: ${err.message}`);
    return;
  }
  assert.fail(`expected ${code}, but it succeeded`);
}

function assertNoIdentity(result) {
  const text = JSON.stringify(result);
  for (const w of SECRET_WORDS) assert.ok(!text.includes(w), `"${w}" leaked into ${text}`);
}

let passed = 0;
const tests = [];
const test = (name, fn) => tests.push({name, fn});

// ------------------------------------------------------------ who may ask

test('signed out, Super Admin, outsiders and roles without ai are refused', async () => {
  seed();
  await rejects(call(null, 'context'), 'unauthenticated');
  await rejects(call(C, 'context', {}, {token: {role: 'superAdmin'}}), 'permission-denied');
  await rejects(call('stranger', 'context'), 'permission-denied');
  db.seed(`clinics/${C}/members/${DESK}`, {active: true, kind: 'staff', perms: ['schedule']});
  await rejects(call(DESK, 'context'), 'permission-denied');
});

test('a plan without ai_assistant is refused', async () => {
  seed({modules: ['dashboard', 'patients']});
  await rejects(call(C, 'context'), 'permission-denied');
});

test('context: what the user may do, and doctors by id only', async () => {
  seed();
  const r = await call(DR2, 'context');
  assert.deepStrictEqual(r.doctor_uids.sort(), [C, DR2, SCOPED].sort());
  assert.strictEqual(r.user.is_doctor, true);
  assert.ok(r.user.permissions.includes('clinical.view'));
  assertNoIdentity(r);
});

// ------------------------------------------------------------ patients

test('directory: names for the service, scoped to who may see them', async () => {
  seed({scope: 'assigned'});
  const owner = await call(C, 'directory');
  assert.deepStrictEqual(owner.patients.map((p) => p.first).sort(), ['Ramesh', 'Sunita']);
  assert.ok(owner.doctors.some((d) => d.uid === C && d.name === 'Sharma'));
  // A scoped doctor sees unassigned patients and their own, not others'.
  const scoped = await call(SCOPED, 'directory');
  assert.deepStrictEqual(scoped.patients.map((p) => p.uid), ['p_sunita']);
  assert.ok(!JSON.stringify(owner).includes('someone-else'));
});

test('patient summary: ids and facts, never names; diagnoses only for clinical roles', async () => {
  seed();
  const doctor = await call(DR2, 'patientSummary', {patientUid: 'p_ramesh'});
  assert.strictEqual(doctor.age >= 40, true);
  assert.deepStrictEqual(doctor.diagnoses, ['Migraine']);
  assertNoIdentity({...doctor, diagnoses: []});
  const desk = await call(DESK, 'patientSummary', {patientUid: 'p_ramesh'});
  assert.strictEqual(desk.diagnoses, undefined);
  await rejects(call(DR2, 'patientSummary', {patientUid: 'p_other_clinic'}), 'not-found');
});

test('patient summary: a placeholder date of birth gives no age', async () => {
  seed();
  const age = async (dob, createdAt, notes) => {
    db.seed('patients/p_dob', {
      doctorId: C,
      ...(dob ? {dateOfBirth: at(dob, '00:00')} : {}),
      createdAt: at(createdAt, '12:00'),
      ...(notes ? {notes: encryptField(notes, DEK)} : {}),
    });
    return (await call(DR2, 'patientSummary', {patientUid: 'p_dob'})).age;
  };
  const imported = 'Date of birth not in the imported file\nImported from a.csv on 05/03/2024';
  assert.strictEqual(await age(null, '2024-03-05'), null);
  assert.strictEqual(await age('2024-03-05', '2024-03-05'), null);
  assert.strictEqual(await age('1994-01-01', '2024-03-05', 'Added quickly'), null);
  assert.strictEqual(await age('1994-01-01', '2024-03-05', 'Added from a radiology referral'), null);
  assert.strictEqual(await age('2024-03-05', '2025-01-01', imported), null);
  assert.strictEqual(typeof await age('1994-01-01', '2024-03-05'), 'number');
  assert.strictEqual(typeof await age('1980-06-15', '2024-03-05', imported), 'number');
});

test('a scoped doctor cannot reach another doctor\'s patient', async () => {
  seed({scope: 'assigned'});
  await rejects(call(SCOPED, 'patientSummary', {patientUid: 'p_ramesh'}), 'not-found');
  await rejects(call(SCOPED, 'clinicalNotes', {patientUid: 'p_ramesh'}), 'not-found');
  const own = await call(SCOPED, 'patientSummary', {patientUid: 'p_sunita'});
  assert.strictEqual(own.patient_uid, 'p_sunita');
});

test('find by phone returns ids', async () => {
  seed();
  const r = await call(DESK, 'findByPhone', {phone: '+91 98901 55555'});
  assert.deepStrictEqual(r.patient_uids, ['p_ramesh']);
  assertNoIdentity(r);
});

test('clinical notes: confirmed only, decrypted, and only for clinical roles', async () => {
  seed();
  const base = {doctorId: C, patientId: 'p_ramesh', createdAt: at(DAY, '10:00')};
  db.seed('consultation_notes/n1', {
    ...base, status: 'confirmed', authorUid: DR2,
    chiefComplaint: encryptField('Headache', DEK),
    notes: encryptField('Presenting complaint\nThrobbing headache.', DEK),
    medicines: encryptField(JSON.stringify([{name: 'Paracetamol', dosage: '500 mg', instructions: 'SOS'}]), DEK),
  });
  db.seed('consultation_notes/n2', {...base, status: 'draft', notes: encryptField('UNREVIEWED', DEK)});
  db.seed('homeopathy_session_notes/h1', {
    doctorId: C, patientId: 'p_ramesh', sessionDate: at(DAY, '11:00'),
    problemToday: encryptField('Better', DEK), remedyGiven: encryptField('Bryonia', DEK), potency: '200C',
  });
  const r = await call(DR2, 'clinicalNotes', {patientUid: 'p_ramesh'});
  assert.strictEqual(r.notes.length, 2);
  assert.ok(!JSON.stringify(r).includes('UNREVIEWED'), 'a draft reached the model');
  assert.strictEqual(r.notes.find((n) => n.note_id === 'n1').notes, 'Presenting complaint\nThrobbing headache.');
  const rx = await call(DR2, 'prescriptions', {patientUid: 'p_ramesh'});
  assert.deepStrictEqual(rx.prescriptions.map((p) => p.remedy || p.medicines[0].name).sort(), ['Bryonia', 'Paracetamol']);
  await rejects(call(DESK, 'clinicalNotes', {patientUid: 'p_ramesh'}), 'permission-denied');
});

// ------------------------------------------------------------ the diary

test('availability leaves out booked time', async () => {
  seed();
  db.seed('appointments/a1', {
    doctorId: C, attendingDoctorUid: DR2, patientId: 'p_sunita', status: 'scheduled',
    scheduledStart: at(DAY, '17:30'), durationMinutes: 30,
  });
  const r = await call(DESK, 'availability', {doctorUid: DR2, date: DAY});
  assert.ok(r.free_slots.includes('17:00') && !r.free_slots.includes('17:30'));
  await rejects(call(DESK, 'availability', {doctorUid: 'someone-else', date: DAY}), 'not-found');
});

test('book: locks the slot, a retried confirmation books once, a clash is refused', async () => {
  seed();
  const args = {patientUid: 'p_ramesh', doctorUid: DR2, date: DAY, time: '11:00', requestId: 'act1'};
  const first = await call(DESK, 'book', args);
  assert.strictEqual(first.outcome, 'booked');
  const appt = db.peek('appointments/curo_act1');
  assert.strictEqual(appt.source, 'curo_ai');
  assert.strictEqual(appt.createdByUid, DESK);
  assert.strictEqual(appt.attendingDoctorUid, DR2);
  assert.ok(db.peek(`slot_locks/${DR2}_${at(DAY, '11:00').toMillis()}`));
  assert.strictEqual((await call(DESK, 'book', args)).outcome, 'already_booked');
  await rejects(call(DESK, 'book', {...args, patientUid: 'p_sunita', requestId: 'act2'}), 'already-exists');
  await rejects(call(DESK, 'book', {...args, time: '15:00', requestId: 'act3'}), 'failed-precondition');
  assertNoIdentity(first);
});

test('cancel: frees the slot; another clinic\'s appointment is not found', async () => {
  seed();
  await call(DESK, 'book', {patientUid: 'p_sunita', doctorUid: DR2, date: DAY, time: '12:00', requestId: 'b1'});
  const r = await call(DESK, 'cancel', {appointmentId: 'curo_b1'});
  assert.strictEqual(r.outcome, 'cancelled');
  assert.strictEqual(db.peek('appointments/curo_b1').status, 'cancelled');
  assert.ok(!db.peek(`slot_locks/${DR2}_${at(DAY, '12:00').toMillis()}`));
  db.seed('appointments/foreign', {doctorId: 'someone-else', scheduledStart: at(DAY, '12:00')});
  await rejects(call(DESK, 'cancel', {appointmentId: 'foreign'}), 'not-found');
});

test('team needs the team permission', async () => {
  seed();
  await rejects(call(DESK, 'team'), 'permission-denied');
  const r = await call(C, 'team');
  assert.ok(r.members.some((m) => m.member_uid === DR2 && m.kind === 'doctor'));
  assertNoIdentity(r);
});

(async () => {
  for (const {name, fn} of tests) {
    try {
      await fn();
      passed++;
    } catch (err) {
      console.error(`FAIL  ${name}`);
      console.error(err);
      process.exitCode = 1;
    }
  }
  console.log(`curo: ${passed}/${tests.length} passed`);
})();

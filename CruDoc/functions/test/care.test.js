/**
 * The patient's care page (src/care): who may send to it, what it holds, and
 * who can open it.
 *
 * Run with:  npm run build && node test/care.test.js
 */
const assert = require('assert');
process.env.PATIENT_KEK_PEPPER = process.env.PATIENT_KEK_PEPPER || 'test-pepper';
const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');
const db = new NestedFakeDb();
installNestedFake(db);
const {shareCareSessionImpl, readCarePage} = require('../lib/care/endpoints');

const tests = [];
const test = (name, fn) => tests.push([name, fn]);
const NOW = new Date('2026-12-23T10:00:00Z');
const later = (days) => new Date(NOW.getTime() + days * 86400000);

const squat = {exerciseId: 'knee-bodyweight-squat', name: 'Squat', sets: 3, reps: 12, hold: 0, perDay: 2};
const us = {id: 'us', name: 'Ultrasound', side: 'R', area: 'shoulder', place: 'Shoulder'};
const send = (over = {}, uid = 'clinic1', now = NOW) => shareCareSessionImpl({
  auth: {uid, token: {}},
  data: {patientId: 'p1', sessionKey: 'v1', date: '2026-12-23', firstName: 'Asha', clinicName: 'Move Well',
    doctorName: 'Dr Rao', exercises: [squat], treatments: [us], ...over},
}, now);
const secret = (r) => r.url.split('#')[1];
const refused = (p, code) => assert.rejects(p, (e) => e.code === code);

function reset() {
  db.store.clear();
  db.seed('users/clinic1', {displayName: 'Rao'});
  db.seed('users/clinic2', {displayName: 'Other'});
  db.seed('clinics/clinic1/members/physio', {active: true, roleId: 'x', perms: ['clinical.edit', 'clinical.view', 'patients.view']});
  db.seed('clinics/clinic1/members/desk', {active: true, roleId: 'receptionist', perms: ['schedule', 'patients.view']});
  db.seed('patients/p1', {doctorId: 'clinic1'});
  db.seed('patients/p2', {doctorId: 'clinic1'});
}

test('the link opens what was sent, and nothing else', async () => {
  const r = await send();
  assert.match(r.url, /^https:\/\/crudoc-care\.vercel\.app\/#[A-Za-z0-9_-]{22}$/);
  assert.deepStrictEqual(await readCarePage(secret(r), NOW), {
    first: 'Asha', clinic: 'Move Well', by: 'Dr Rao',
    sessions: [{date: '2026-12-23', exercises: [squat], treatments: [us]}],
  });
});

test('a patient keeps one link, newest session first; sending again replaces that session', async () => {
  const a = await send({sessionKey: 'v0', date: '2026-12-16'});
  const b = await send();
  const c = await send({exercises: [{...squat, reps: 5}], treatments: []});
  assert.strictEqual(a.url, b.url);
  assert.strictEqual(b.url, c.url);
  const page = await readCarePage(secret(c), NOW);
  assert.deepStrictEqual(page.sessions.map((s) => s.date), ['2026-12-23', '2026-12-16']);
  assert.strictEqual(page.sessions[0].exercises[0].reps, 5);
  assert.deepStrictEqual(page.sessions[0].treatments, []);
});

test('every patient has their own page', async () => {
  const a = await send();
  const b = await send({patientId: 'p2', firstName: 'Ravi', exercises: [{...squat, reps: 7}]});
  assert.notStrictEqual(a.url, b.url);
  assert.strictEqual((await readCarePage(secret(a), NOW)).first, 'Asha');
  assert.strictEqual((await readCarePage(secret(b), NOW)).first, 'Ravi');
});

test('neither the secret nor the contents are readable in the database', async () => {
  const r = await send();
  const raw = JSON.stringify(db.store.get('care_pages/p1'));
  for (const s of [secret(r), 'Asha', 'Squat', 'Move Well']) assert.ok(!raw.includes(s), s);
});

test('a page copied onto another patient does not open', async () => {
  const a = await send();
  await send({patientId: 'p2'});
  const one = db.store.get('care_pages/p1');
  db.store.delete('care_pages/p1');
  db.seed('care_pages/p2', {...one});
  assert.strictEqual(await readCarePage(secret(a), NOW), null);
});

test('only clinic staff who may edit records can send', async () => {
  await send({}, 'physio');
  await refused(send({}, 'desk'), 'permission-denied');
  await refused(send({}, 'clinic2'), 'permission-denied');
  await refused(shareCareSessionImpl({data: {patientId: 'p1'}}), 'unauthenticated');
  await refused(send({patientId: 'nobody'}), 'not-found');
  await refused(send({patientId: 'p1/x'}), 'invalid-argument');
});

test('turning the link off closes it, and the next one is different', async () => {
  const a = await send();
  assert.deepStrictEqual(await send({stop: true}), {url: null});
  assert.strictEqual(await readCarePage(secret(a), NOW), null);
  const b = await send();
  assert.notStrictEqual(a.url, b.url);
  assert.strictEqual(await readCarePage(secret(a), NOW), null);
  await refused(send({stop: true}, 'desk'), 'permission-denied');
});

test('it closes after 180 days without anything sent, and with the patient', async () => {
  const a = await send();
  assert.ok(await readCarePage(secret(a), later(179)));
  assert.strictEqual(await readCarePage(secret(a), later(181)), null);
  assert.strictEqual(db.store.get('care_pages/p1'), undefined);
  const b = await send();
  db.seed('patients/p1', {doctorId: 'clinic1', isDeleted: true});
  assert.strictEqual(await readCarePage(secret(b), NOW), null);
});

test('markup, odd numbers and unknown fields never reach the page', async () => {
  const r = await send({
    firstName: '<img src=x onerror=alert(1)>', clinicName: 'Rao & Sons\' "Clinic"',
    exercises: [{...squat, name: '<b>Squat</b>', sets: 'x', reps: 1e9, evil: 1}, {exerciseId: '../x', name: 'no'}],
    treatments: [{...us, place: '"><script>', at: [1, 2, 'x'], n: [0, 0, 1], findings: 'secret'}],
  });
  const page = await readCarePage(secret(r), NOW);
  assert.ok(!/[<>"`&]|evil|findings|secret/.test(JSON.stringify(page).replace(/[{}[\]:,"]/g, '')), JSON.stringify(page));
  assert.strictEqual(page.clinic, 'Rao and Sons’ Clinic');
  assert.deepStrictEqual(page.sessions[0].exercises.map((e) => [e.name, e.sets, e.reps]), [['b Squat /b', 1, 200]]);
  await refused(send({exercises: [], treatments: []}), 'invalid-argument');
});

test('a guess or a wrong value opens nothing', async () => {
  await send();
  for (const v of [undefined, '', 'x', 'A'.repeat(22), {}, ['a'], 'A'.repeat(5000)]) {
    assert.strictEqual(await readCarePage(v, NOW), null);
  }
});

(async () => {
  for (const [name, fn] of tests) {
    reset();
    try {
      await fn();
      console.log('ok  ', name);
    } catch (e) {
      console.error('FAIL', name, '\n', e);
      process.exitCode = 1;
    }
  }
})();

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
const {shareCareSessionImpl, readCarePage, saveCareReport, careReportsImpl} = require('../lib/care/endpoints');
const {switches} = require('../lib/care/switch');
const realSwitch = switches.homeReports;
switches.homeReports = async () => true;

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
    first: 'Asha', clinic: 'Move Well', by: 'Dr Rao', stopAt: 7, asks: true,
    sessions: [{date: '2026-12-23', exercises: [squat], treatments: [us]}], reports: {},
  });
});

const items = [{id: 'pacemaker', label: 'Pacemaker'}, {id: 'bp', label: 'High <b>pressure</b>'}];
const askHealth = (over = {}, now = NOW) => send({sessionKey: undefined, date: undefined, exercises: [], treatments: [], health: items, ...over}, 'clinic1', now);
const pulled = async (since = 0) => (await careReportsImpl({auth: {uid: 'clinic1', token: {}}, data: {clinicId: 'clinic1', since}}, NOW)).patients;

test('health questions go out without a session, and the answers come back once sent', async () => {
  const link = secret(await askHealth());
  let page = await readCarePage(link, NOW);
  assert.deepStrictEqual(page.sessions, []);
  assert.deepStrictEqual(page.health, {items: [items[0], {id: 'bp', label: 'High b pressure /b'}], sent: false});
  assert.deepStrictEqual(await pulled(), []);
  const at = later(0.01);
  assert.deepStrictEqual(await saveCareReport({link, health: {has: ['pacemaker', 'made-up'], medicines: 'Ecosprin <75>', allergies: ''}}, at), {ok: true, call: false});
  page = await readCarePage(link, at);
  assert.strictEqual(page.health.sent, true);
  // The link can be passed on, so it never shows what was answered.
  assert.ok(!JSON.stringify(page).includes('Ecosprin'));
  assert.ok(!JSON.stringify([...db.store.values()]).includes('Ecosprin'));
  assert.deepStrictEqual(await pulled(), [{patientId: 'p1', stopAt: 7, days: {},
    health: {answers: {pacemaker: true, bp: false}, medicines: 'Ecosprin 75', allergies: '', at: at.getTime()}}]);
  assert.deepStrictEqual(await pulled(at.getTime()), []);
});

test('a session sent later keeps the questions and answers, and asking again asks again', async () => {
  const link = secret(await askHealth());
  await saveCareReport({link, health: {has: [], medicines: '', allergies: ''}}, NOW);
  assert.strictEqual(secret(await send()), link);
  let page = await readCarePage(link, NOW);
  assert.strictEqual(page.sessions.length, 1);
  assert.strictEqual(page.health.sent, true);
  assert.strictEqual((await pulled())[0].health.answers.pacemaker, false);
  assert.strictEqual(secret(await askHealth({}, later(1))), link);
  page = await readCarePage(link, later(1));
  assert.strictEqual(page.sessions.length, 1);
  assert.strictEqual(page.health.sent, false);
});

test('health answers are refused when not asked for, malformed, or switched off', async () => {
  const link = secret(await send());
  assert.strictEqual((await readCarePage(link, NOW)).health, undefined);
  await refused(saveCareReport({link, health: {has: []}}, NOW), 'invalid-argument');
  const asked = secret(await askHealth());
  for (const health of [null, 'x', {}, {has: 'pacemaker'}]) {
    await refused(saveCareReport({link: asked, health}, NOW), 'invalid-argument');
  }
  switches.homeReports = async () => false;
  try {
    assert.strictEqual((await readCarePage(asked, NOW)).health, undefined);
    await refused(saveCareReport({link: asked, health: {has: []}}, NOW), 'failed-precondition');
  } finally {
    switches.homeReports = async () => true;
  }
  for (let i = 0; i < 60; i++) await saveCareReport({link: asked, health: {has: []}}, NOW);
  await refused(saveCareReport({link: asked, health: {has: []}}, NOW), 'resource-exhausted');
  await refused(askHealth({health: [{id: '<', label: 'x'}]}), 'invalid-argument');
});

test('switched off, the page asks nothing and takes nothing, and still opens', async () => {
  const link = secret(await send());
  switches.homeReports = async () => false;
  try {
    const page = await readCarePage(link, NOW);
    assert.strictEqual(page.asks, false);
    assert.strictEqual(page.sessions.length, 1);
    await refused(saveCareReport({link, day: '2026-12-23', done: [squat.exerciseId], pain: 9}, NOW), 'failed-precondition');
    assert.strictEqual(await saveCareReport({link: 'x'.repeat(22)}, NOW), null);
  } finally {
    switches.homeReports = async () => true;
  }
});

test('a switch that cannot be read leaves it on', async () => {
  assert.strictEqual(await realSwitch(), true);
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

const DAY = '2026-12-23';
const say = (link, over = {}, now = NOW) =>
  saveCareReport({link, day: DAY, done: [squat.exerciseId], pain: 3, feel: {}, ...over}, now);
const read = (over = {}, uid = 'physio') =>
  careReportsImpl({auth: {uid, token: {}}, data: {clinicId: 'clinic1', ...over}}, NOW);

test('what the patient ticks comes back to the clinic, and to their own page', async () => {
  const link = secret(await send());
  assert.deepStrictEqual(await say(link, {feel: {[squat.exerciseId]: 'hard'}}), {ok: true, call: false});
  const report = {done: [squat.exerciseId], pain: 3, feel: {[squat.exerciseId]: 'hard'}};
  assert.deepStrictEqual((await readCarePage(link, NOW)).reports, {[DAY]: report});
  assert.deepStrictEqual((await read()).patients, [{patientId: 'p1', stopAt: 7, days: {[DAY]: report}}]);
});

test('sending a day again replaces it; another day is added', async () => {
  const link = secret(await send());
  await say(link);
  await say(link, {done: [], pain: null});
  await say(link, {day: '2026-12-24', pain: 2}, later(1));
  const {days} = (await read()).patients[0];
  assert.deepStrictEqual(Object.keys(days).sort(), [DAY, '2026-12-24']);
  assert.deepStrictEqual(days[DAY], {done: [], pain: null, feel: {}});
});

test('sending a new session keeps the answers; turning the link off drops them', async () => {
  const link = secret(await send());
  await say(link);
  await send({sessionKey: 'v2', date: '2026-12-24'});
  assert.strictEqual((await read()).patients.length, 1);
  await send({stop: true});
  assert.strictEqual((await read()).patients.length, 0);
  assert.strictEqual(await say(link), null);
});

test('only what the page could send is kept', async () => {
  const link = secret(await send());
  await say(link, {done: ['nope', squat.exerciseId, squat.exerciseId, 5], note: 'free text',
    feel: {[squat.exerciseId]: 'awful', nope: 'hard', __proto__: 'hard'}});
  assert.deepStrictEqual((await read()).patients[0].days[DAY], {done: [squat.exerciseId], pain: 3, feel: {}});
  for (const pain of [-1, 11, 2.5, '3', {}, NaN]) await refused(say(link, {pain}), 'invalid-argument');
  for (const day of [undefined, '', '2026-12-20', '2026-12-26', 'x']) await refused(say(link, {day}), 'invalid-argument');
  for (const v of [undefined, '', 'A'.repeat(22), {}]) assert.strictEqual(await say(v), null);
});

test('one link can only send so often', async () => {
  const link = secret(await send());
  for (let i = 0; i < 60; i++) await say(link);
  await refused(say(link), 'resource-exhausted');
  await say(link, {}, new Date(NOW.getTime() + 3600000));
});

test('the pain the physio set decides when to say call', async () => {
  const link = secret(await send({stopAt: 5}));
  assert.strictEqual((await say(link, {pain: 4})).call, false);
  assert.strictEqual((await say(link, {pain: 5})).call, true);
  assert.strictEqual((await readCarePage(link, NOW)).stopAt, 5);
  // Sending again without a level keeps it.
  await send({sessionKey: 'v2'});
  assert.strictEqual((await readCarePage(link, NOW)).stopAt, 5);
  const said = [...db.store.entries()].filter(([k]) => k.includes('care_pain_'));
  assert.ok(said.length > 0);
  assert.ok(!JSON.stringify(said).includes('Asha'));
});

test('only clinic staff who may see records can read the answers', async () => {
  await say(secret(await send()));
  await refused(read({}, 'desk'), 'permission-denied');
  await refused(read({}, 'clinic2'), 'permission-denied');
  await refused(careReportsImpl({data: {clinicId: 'clinic1'}}), 'unauthenticated');
  assert.strictEqual((await read({clinicId: 'clinic2'}, 'clinic2')).patients.length, 0);
  assert.strictEqual((await read({clinicId: 'clinic2', patientId: 'p1'}, 'clinic2')).patients.length, 0);
  assert.strictEqual((await read({patientId: 'p1'})).patients.length, 1);
  assert.strictEqual((await read({since: NOW.getTime()})).patients.length, 0);
  assert.strictEqual((await read({since: NOW.getTime() - 1})).patients.length, 1);
});

test('a doctor kept to their own patients gets only theirs', async () => {
  db.seed('clinics/clinic1', {clinicalAccessScope: 'assigned'});
  for (const uid of ['physio', 'other']) {
    db.seed(`clinics/clinic1/members/${uid}`, {active: true, kind: 'doctor', roleId: 'x', perms: ['clinical.view']});
  }
  db.seed('patients/p1', {doctorId: 'clinic1', assignedDoctorUids: ['other']});
  await say(secret(await send()));
  assert.strictEqual((await read({}, 'physio')).patients.length, 0);
  assert.strictEqual((await read({}, 'other')).patients.length, 1);
  assert.strictEqual((await read({}, 'clinic1')).patients.length, 1);
});

test('the answers cannot be read in the database, nor moved to another patient', async () => {
  await say(secret(await send()));
  const one = db.store.get('care_pages/p1');
  assert.ok(!JSON.stringify(one).includes(squat.exerciseId));
  await send({patientId: 'p2'});
  db.seed('care_pages/p2', {...db.store.get('care_pages/p2'), reports: one.reports, reportedAt: one.reportedAt});
  const p2 = (await read({patientId: 'p2'})).patients[0];
  assert.deepStrictEqual(p2.days, {});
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

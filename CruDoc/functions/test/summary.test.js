/**
 * Tests for the morning summary (src/notify/summary.ts).
 *
 * The sweep's two range queries (today's visits, and doctors whose plan has
 * not expired) are not covered here: the nested fake only does equality
 * filters. Everything that decides what a doctor actually reads is.
 *
 * Run with:  npm run build && node test/summary.test.js
 */
const assert = require('assert');

process.env.NOTIFY_DRY_RUN = 'false';

const {NestedFakeDb, installNestedFake, Timestamp} =
  require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

const {
  summaryLines, planLine, inMorningWindow,
} = require('../lib/notify/summary');

// Wednesday 2026-12-09. 02:00Z is 07:30 local, inside the 90 minutes
// before a 09:00 opening; 05:30Z is 11:00, by which time it is too late.
const BEFORE_OPEN = new Date('2026-12-09T02:00:00Z');
const OPEN = new Date('2026-12-09T05:30:00Z');
const HOURS = {hours: {wed: [['09:00', '18:00']]}};
const day = (n) => 86400000 * n;

(async () => {
  // ------------------------------------------------- the morning window

  assert.strictEqual(
    inMorningWindow({aiReceptionist: HOURS}, BEFORE_OPEN), true);
  // Once the clinic is open, the moment has passed.
  assert.strictEqual(inMorningWindow({aiReceptionist: HOURS}, OPEN), false);
  // Too early: 22:00Z the night before is 03:30 local, hours ahead of the
  // window, and a doctor asleep is exactly who this must not reach.
  assert.strictEqual(
    inMorningWindow({aiReceptionist: HOURS},
      new Date('2026-12-08T22:00:00Z')), false);
  // A day off gets no summary at all.
  assert.strictEqual(
    inMorningWindow(
      {aiReceptionist: {...HOURS, daysOff: ['2026-12-09']}}, BEFORE_OPEN),
    false,
  );
  // A doctor who never set hours still gets the 9-to-6 default.
  assert.strictEqual(inMorningWindow({}, BEFORE_OPEN), true);

  // --------------------------------------------- the quiet plan notices

  const planFull = (days, status = 'active') => planLine(
    {status, expiresDate: Timestamp.fromDate(
      new Date(BEFORE_OPEN.getTime() + day(days)))},
    BEFORE_OPEN,
  );
  // Only the hook is pinned; the body is wording, not behaviour.
  const plan = (days, status) => {
    const line = planFull(days, status);
    return line === null ? null : line.title;
  };
  assert.strictEqual(plan(7), '📅 7 days left on your plan');
  assert.strictEqual(plan(3), '📅 3 days left on your plan');
  assert.strictEqual(plan(3, 'trial'), '📅 3 days left on your free trial');
  // Every other day is silence: one is the buzz's job, the rest is noise.
  assert.strictEqual(plan(5), null);
  assert.strictEqual(plan(1), null);
  assert.strictEqual(planLine({}, BEFORE_OPEN), null);

  // ------------------------------------------------ nothing worth saying

  db.store.set('users/quiet', {});
  assert.deepStrictEqual(
    (await summaryLines('quiet', {}, [], BEFORE_OPEN)).map((l) => l.title), []);

  // ------------------------------------------------------- a full morning

  const u = 'u_busy';
  db.store.set(`medicines/m1`, {
    doctorId: u, name: 'Composite A2', currentStock: 2,
    reorderThreshold: 5, isActive: true,
  });
  db.store.set(`medicines/m2`, {
    doctorId: u, name: 'Gloves', currentStock: 1,
    reorderThreshold: 10, isActive: true,
  });
  db.store.set(`medicines/m3`, {
    doctorId: u, name: 'Lignocaine', currentStock: 50,
    reorderThreshold: 10, isActive: true,
    expiryDate: Timestamp.fromDate(new Date(BEFORE_OPEN.getTime() + day(10))),
  });
  // Inactive stock is not the doctor's problem this morning.
  db.store.set(`medicines/m4`, {
    doctorId: u, name: 'Old stock', currentStock: 0,
    reorderThreshold: 5, isActive: false,
  });
  // Another clinic's stock must never leak into this summary.
  db.store.set(`medicines/m5`, {
    doctorId: 'someone_else', name: 'Not mine', currentStock: 0,
    reorderThreshold: 5, isActive: true,
  });

  db.store.set('invoices/i1', {
    doctorId: u, status: 'pending', date: BEFORE_OPEN.getTime() - day(45),
  });
  db.store.set('invoices/i2', {
    doctorId: u, status: 'overdue', date: BEFORE_OPEN.getTime() - day(10),
  });
  // Settled bills are not owed, whatever case they were saved in.
  db.store.set('invoices/i3', {
    doctorId: u, status: 'Paid', date: BEFORE_OPEN.getTime() - day(90),
  });
  db.store.set('invoices/i4', {
    doctorId: u, status: 'Cancelled', date: BEFORE_OPEN.getTime() - day(99),
  });

  db.store.set(`clinics/${u}/invites/inv1`, {status: 'pending'});
  db.store.set(`clinics/${u}/invites/inv2`, {status: 'accepted'});

  // Two due today and one long overdue. The done one and the one due next
  // month are both silence: a task with time left is not morning news.
  db.store.set(`clinics/${u}/todos/t1`, {
    createdBy: u, done: false,
    dueAt: Timestamp.fromDate(new Date('2026-12-09T09:00:00Z')),
  });
  db.store.set(`clinics/${u}/todos/t2`, {
    assignedTo: u, done: false,
    dueAt: Timestamp.fromDate(new Date('2026-12-09T11:00:00Z')),
  });
  db.store.set(`clinics/${u}/todos/t3`, {
    assignedTo: u, done: false,
    dueAt: Timestamp.fromDate(new Date(BEFORE_OPEN.getTime() - day(4))),
  });
  db.store.set(`clinics/${u}/todos/t4`, {
    createdBy: u, done: true,
    dueAt: Timestamp.fromDate(new Date(BEFORE_OPEN.getTime() - day(2))),
  });
  db.store.set(`clinics/${u}/todos/t5`, {
    createdBy: u, done: false,
    dueAt: Timestamp.fromDate(new Date(BEFORE_OPEN.getTime() + day(30))),
  });
  // Made by this person and given to them: one task, not two.
  db.store.set(`clinics/${u}/todos/t6`, {
    createdBy: u, assignedTo: u, done: true,
  });
  // Somebody else's task in the same clinic.
  db.store.set(`clinics/${u}/todos/t7`, {
    createdBy: 'other', assignedTo: 'other', done: false,
    dueAt: Timestamp.fromDate(new Date(BEFORE_OPEN.getTime() - day(1))),
  });

  const visits = [
    {doctorId: u, startsAt: new Date('2026-12-09T06:30:00Z')},
    {doctorId: u, startsAt: new Date('2026-12-09T04:30:00Z')},
    {doctorId: u, startsAt: new Date('2026-12-09T08:00:00Z')},
  ];

  const lineObjects = await summaryLines(
    u,
    {status: 'trial', expiresDate: Timestamp.fromDate(
      new Date(BEFORE_OPEN.getTime() + day(3)))},
    visits,
    BEFORE_OPEN,
  );

  // The exact wording rotates with the date, so this pins one morning.
  const lines = lineObjects.map((l) => l.title);
  assert.deepStrictEqual(lines, [
    // Earliest of the three, in clinic-local time.
    '🗓️ 3 patients on the list today',
    '📋 2 tasks need you today',
    '📅 3 days left on your free trial',
    "👋 Someone's at the front desk",
    '🩺 2 bills are still awaiting treatment',
    '📦 Running on fumes',
    '⏳ Shelf-life check',
  ]);

  // ------------------------------------------ a channel that has broken

  const b = 'u_broken';
  // Gmail was connected once (the token is stored) and has since lapsed.
  db.store.set(`clinics/${b}/private/gmail`, {address: 'c@example.com'});
  db.store.set(`clinics/${b}/messaging_status/gmail`, {state: 'revoked'});
  assert.deepStrictEqual(
    (await summaryLines(b, {}, [], BEFORE_OPEN)).map((l) => l.title),
    ['Gmail disconnected'],
  );

  // Its own WhatsApp number has dropped out too.
  db.store.set('whatsapp_tenants/u_broken', {status: 'disconnected'});
  assert.deepStrictEqual(
    (await summaryLines(b, {}, [], BEFORE_OPEN)).map((l) => l.title),
    ['Gmail and WhatsApp disconnected'],
  );

  // Both healthy again: silence.
  db.store.set(`clinics/${b}/messaging_status/gmail`, {state: 'connected'});
  db.store.set('whatsapp_tenants/u_broken', {status: 'connected'});
  assert.deepStrictEqual(await summaryLines(b, {}, [], BEFORE_OPEN), []);

  // A clinic that never connected Gmail is making a choice, not a mistake,
  // and must not be nagged about it.
  const n = 'u_never';
  db.store.set('clinics/u_never/messaging_status/gmail', {state: 'revoked'});
  assert.deepStrictEqual(await summaryLines(n, {}, [], BEFORE_OPEN), []);

  // Reminders switched off means nothing is being lost.
  db.store.set(`clinics/${b}/messaging_status/gmail`, {state: 'revoked'});
  assert.deepStrictEqual(
    (await summaryLines(b, {whatsappRemindersEnabled: false}, [], BEFORE_OPEN))
      .map((l) => l.title),
    [],
  );

  // ------------------------------------------------- one of each, singular

  const s = 'u_single';
  db.store.set('invoices/j1', {
    doctorId: s, status: 'pending', date: BEFORE_OPEN.getTime() - day(1),
  });
  db.store.set('medicines/n1', {
    doctorId: s, name: 'Cement', currentStock: 1,
    reorderThreshold: 4, isActive: true,
  });
  db.store.set(`clinics/${s}/todos/s1`, {
    createdBy: s, done: false,
    dueAt: Timestamp.fromDate(new Date(BEFORE_OPEN.getTime() - day(3))),
  });
  assert.deepStrictEqual(
    (await summaryLines(s, {}, [
      {doctorId: s, startsAt: new Date('2026-12-09T03:45:00Z')},
    ], BEFORE_OPEN)).map((l) => l.title),
    [
      '🗓️ 1 patient on the list today',
      '📋 1 task overdue a check-up',
      '🩺 A bill is still awaiting treatment',
      '📦 Running on fumes',
    ],
  );

  console.log('summary: all assertions passed');
})().catch((err) => {
  console.error(err);
  process.exit(1);
});

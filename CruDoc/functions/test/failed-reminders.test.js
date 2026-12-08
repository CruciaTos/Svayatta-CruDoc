/**
 * Tests for the failed-reminder alert (src/notify/failed_reminders.ts).
 *
 * The thing worth getting right is what counts as a failure. Over-report
 * and a doctor learns to ignore it; under-report and a patient quietly
 * never hears from the clinic and the slot is wasted.
 *
 * Run with:  npm run build && node test/failed-reminders.test.js
 */
const assert = require('assert');

process.env.NOTIFY_DRY_RUN = 'false';

const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

const {
  failureCount, messageFor, targetDayKey,
} = require('../lib/notify/failed_reminders');

// 11:30 and 23:30 in the clinic's zone on 2026-12-09.
const MORNING = new Date('2026-12-09T03:15:00Z');
const EVENING = new Date('2026-12-09T13:15:00Z');

(async () => {
  // ------------------------------------------- which day a run is about

  // The morning run follows the catch-up sweep: it is about today.
  assert.strictEqual(targetDayKey(MORNING), '2026-12-09');
  // The evening run follows the 18:00 sweep, which sent tomorrow's.
  assert.strictEqual(targetDayKey(EVENING), '2026-12-10');

  // ------------------------------------------------ what counts as a miss

  const c = 'clinic1';
  const log = (id, fields) =>
    db.store.set(`clinics/${c}/reminder_log/${id}`, fields);

  // Sent, queued and already-handled are all fine.
  log('a', {kind: 'reminder', dayKey: '2026-12-10', status: 'sent'});
  log('b', {kind: 'reminder', dayKey: '2026-12-10', status: 'queued'});
  log('c', {
    kind: 'reminder', dayKey: '2026-12-10',
    status: 'skipped', reason: 'already_sent',
  });
  // The patient asked not to be messaged. That is not a fault to chase,
  // and chasing it would be worse than useless.
  log('d', {
    kind: 'reminder', dayKey: '2026-12-10',
    status: 'skipped', reason: 'opted_out',
  });
  assert.strictEqual(await failureCount(c, '2026-12-10'), 0);

  // A send that went wrong, and a patient with no phone or email: both
  // are the clinic's to fix, and both mean an empty chair.
  log('e', {kind: 'reminder', dayKey: '2026-12-10', status: 'failed'});
  log('f', {
    kind: 'reminder', dayKey: '2026-12-10',
    status: 'skipped', reason: 'no_channel',
  });
  assert.strictEqual(await failureCount(c, '2026-12-10'), 2);

  // A failed recall costs nobody their slot tomorrow.
  log('g', {kind: 'recall', dayKey: '2026-12-10', status: 'failed'});
  assert.strictEqual(await failureCount(c, '2026-12-10'), 2);

  // Another day's trouble is not this run's business.
  log('h', {kind: 'reminder', dayKey: '2026-12-11', status: 'failed'});
  assert.strictEqual(await failureCount(c, '2026-12-10'), 2);

  // Another clinic's log must never be counted here.
  db.store.set('clinics/clinic2/reminder_log/x', {
    kind: 'reminder', dayKey: '2026-12-10', status: 'failed',
  });
  assert.strictEqual(await failureCount(c, '2026-12-10'), 2);

  // ------------------------------------------------------- the wording

  // Nothing wrong means nothing said.
  assert.strictEqual(messageFor(0, '2026-12-10', EVENING), null);

  assert.deepStrictEqual(messageFor(1, '2026-12-10', EVENING), {
    title: "1 patient won't get their reminder",
    body: 'Their phone or email is missing or wrong. ' +
      'They are booked for tomorrow.',
  });

  assert.deepStrictEqual(messageFor(3, '2026-12-09', MORNING), {
    title: "3 patients won't get their reminder",
    body: 'Their phone or email is missing or wrong. ' +
      'They are booked for today.',
  });

  console.log('failed reminders: all assertions passed');
})().catch((err) => {
  console.error(err);
  process.exit(1);
});

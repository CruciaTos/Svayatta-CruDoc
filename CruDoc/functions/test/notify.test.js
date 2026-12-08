/**
 * Tests for the notification gate (src/notify/guard.ts) and the plan
 * expiry sweep (src/notify/plan_expiry.ts).
 *
 * What matters here is not that a notification can be sent. It is that the
 * gate refuses the right ones, and that a refusal it may revisit does not
 * burn the key, because a plan-expiry warning silently swallowed by a
 * closed clinic is worse than no gate at all.
 *
 * Run with:  npm run build && node test/notify.test.js
 */
const assert = require('assert');
const admin = require('firebase-admin');

// Read before the gate is loaded: DRY_RUN is fixed at module load.
process.env.NOTIFY_DRY_RUN = 'false';

const {NestedFakeDb, installNestedFake, Timestamp} =
  require('./fake-firestore-nested');

const db = new NestedFakeDb();
installNestedFake(db);

/** Every push the gate let through. */
const sent = [];
Object.defineProperty(admin, 'messaging', {
  value: () => ({
    sendEachForMulticast: async (message) => {
      sent.push(message);
      return {responses: message.tokens.map(() => ({success: true}))};
    },
  }),
  configurable: true,
  writable: true,
});

const {notify, DAILY_CAP, isOpenAt} = require('../lib/notify/guard');
const {messageFor} = require('../lib/notify/plan_expiry');
const {retryQueued} = require('../lib/notify/queue');

// 2026-12-09 is a Wednesday. 05:30Z is 11:00 in the clinic's zone (+05:30),
// inside a 09:00-18:00 day; 02:00Z is 07:30, before it opens.
const OPEN = new Date('2026-12-09T05:30:00Z');
const CLOSED = new Date('2026-12-09T02:00:00Z');
const HOURS = {hours: {wed: [['09:00', '18:00']], thu: [['09:00', '18:00']]}};

function seedDoctor(uid, extra = {}) {
  db.store.set(`users/${uid}`, {aiReceptionist: HOURS, ...extra});
  db.store.set(`users/${uid}/device_tokens/d1`, {token: `tok_${uid}`});
}

/** The claimed-key document, or undefined when the key is still free. */
const keyDoc = (uid, key) => db.store.get(`users/${uid}/notify_log/${key}`);

const base = (uid, key) => ({
  uid, key, type: 'plan_expiry', title: 'T', body: 'B',
});

(async () => {
  // ---------------------------------------------------------- what to say

  // The day before, named by the plan's own expiry date.
  assert.deepStrictEqual(
    messageFor(new Date('2026-12-10T06:00:00Z'), 'active', OPEN),
    {
      key: 'plan_ends_tomorrow_2026-12-10',
      title: 'Your CruDoc plan ends tomorrow',
      body: 'Renew to keep adding visits. Your records stay safe either way.',
    },
  );

  // Once it has lapsed. Records are safe, and the wording says so.
  assert.deepStrictEqual(
    messageFor(new Date('2026-12-09T04:00:00Z'), 'active', OPEN),
    {
      key: 'plan_ended_2026-12-09',
      title: 'Your CruDoc plan has ended',
      body: 'Your records are safe. Renew to add new visits.',
    },
  );

  // A trial is not a plan, and saying "plan" to someone who never paid
  // reads like a bill they do not owe.
  assert.strictEqual(
    messageFor(new Date('2026-12-10T06:00:00Z'), 'trial', OPEN).title,
    'Your free trial ends tomorrow',
  );

  // Seven and three days out are quiet lines in the morning summary, not
  // a buzz, so nothing is said here.
  assert.strictEqual(
    messageFor(new Date('2026-12-14T06:00:00Z'), 'active', OPEN), null);

  // ------------------------------------------------------- clinic hours

  assert.strictEqual(isOpenAt({aiReceptionist: HOURS}, OPEN), true);
  assert.strictEqual(isOpenAt({aiReceptionist: HOURS}, CLOSED), false);
  // A doctor who never set hours still gets the 9-to-6 default.
  assert.strictEqual(isOpenAt({}, OPEN), true);
  // A day off beats the hours.
  assert.strictEqual(
    isOpenAt({aiReceptionist: {...HOURS, daysOff: ['2026-12-09']}}, OPEN),
    false,
  );

  // ------------------------------------- a closed clinic holds, not drops

  seedDoctor('u_closed');
  const held = await notify(base('u_closed', 'k1'), CLOSED);
  assert.strictEqual(held.outcome, 'closed');
  assert.strictEqual(held.retryable, true);
  assert.strictEqual(sent.length, 0);
  // The whole point: the key is still free, so the next sweep can send it.
  assert.strictEqual(keyDoc('u_closed', 'k1'), undefined);

  const later = await notify(base('u_closed', 'k1'), OPEN);
  assert.strictEqual(later.outcome, 'sent');
  assert.strictEqual(sent.length, 1);
  assert.deepStrictEqual(sent[0].tokens, ['tok_u_closed']);
  assert.strictEqual(keyDoc('u_closed', 'k1').outcome, 'sent');

  // Said once, and only once.
  const again = await notify(base('u_closed', 'k1'), OPEN);
  assert.strictEqual(again.outcome, 'duplicate');
  assert.strictEqual(again.retryable, false);
  assert.strictEqual(sent.length, 1);

  // The summary lands before the doors open, so it may say so.
  const early = await notify(
    {...base('u_closed', 'k2'), ignoreHours: true}, CLOSED);
  assert.strictEqual(early.outcome, 'sent');

  // ------------------------------------------------------- the daily cap

  seedDoctor('u_cap');
  for (let i = 0; i < DAILY_CAP; i++) {
    const r = await notify(base('u_cap', `cap${i}`), OPEN);
    assert.strictEqual(r.outcome, 'sent', `buzz ${i} should go out`);
  }
  const over = await notify(base('u_cap', 'cap_extra'), OPEN);
  assert.strictEqual(over.outcome, 'capped');
  assert.strictEqual(over.retryable, true);
  // Tomorrow this is still worth saying, so the key must be free.
  assert.strictEqual(keyDoc('u_cap', 'cap_extra'), undefined);

  // The summary is not an interruption and does not spend a slot.
  const summary = await notify(
    {...base('u_cap', 'summary_day'), countsTowardCap: false}, OPEN);
  assert.strictEqual(summary.outcome, 'sent');

  // ------------------------------------------------------------ muting

  seedDoctor('u_mute');
  db.store.set('users/u_mute/notify_state/mutes', {types: ['plan_expiry']});
  const muted = await notify(base('u_mute', 'm1'), OPEN);
  assert.strictEqual(muted.outcome, 'muted');
  // Unmuting later must not find the key already spent.
  assert.strictEqual(keyDoc('u_mute', 'm1'), undefined);

  // A different kind is unaffected by that mute.
  const other = await notify(
    {...base('u_mute', 'm2'), type: 'referral'}, OPEN);
  assert.strictEqual(other.outcome, 'sent');

  // -------------------------------------------- a doctor with no device

  db.store.set('users/u_nodev', {aiReceptionist: HOURS});
  const nodev = await notify(base('u_nodev', 'n1'), OPEN);
  // pushTo simply finds no tokens; it must not blow up the sweep.
  assert.strictEqual(nodev.outcome, 'sent');

  // ------------------------------- an event held overnight is not lost

  // A referral arrives after closing. A sweep would simply run again, but
  // nothing re-runs an event, so it has to be queued or it is gone.
  seedDoctor('u_evening');
  const sentBeforeNight = sent.length;
  const queued = await notify(
    {...base('u_evening', 'referral_new_abc'), queueIfHeld: true}, CLOSED);
  assert.strictEqual(queued.outcome, 'closed');
  assert.strictEqual(sent.length, sentBeforeNight, 'nothing sent at night');

  const qPath = 'users/u_evening/notify_queue/referral_new_abc';
  assert.ok(db.store.get(qPath), 'it should be waiting in the queue');
  assert.strictEqual(db.store.get(qPath).uid, 'u_evening');

  // Still shut an hour later: it waits rather than giving up.
  const stillShut = await retryQueued(CLOSED);
  assert.strictEqual(stillShut.stillHeld, 1);
  assert.strictEqual(stillShut.sent, 0);
  assert.ok(db.store.get(qPath), 'still queued while the clinic is shut');

  // The clinic opens, and now it goes out.
  const opened = await retryQueued(OPEN);
  assert.strictEqual(opened.sent, 1);
  assert.strictEqual(
    sent[sent.length - 1].tokens[0], 'tok_u_evening');
  // Delivered, so it must not be carried any further.
  assert.strictEqual(db.store.get(qPath), undefined, 'queue entry cleared');

  // And a second sweep has nothing left to do.
  const empty = await retryQueued(OPEN);
  assert.strictEqual(empty.considered, 0);

  // Too old to be worth saying: thrown away unsent rather than arriving
  // days late.
  seedDoctor('u_stale');
  await notify(
    {...base('u_stale', 'referral_new_old'), queueIfHeld: true}, CLOSED);
  const stalePath = 'users/u_stale/notify_queue/referral_new_old';
  assert.ok(db.store.get(stalePath));
  const muchLater = new Date(CLOSED.getTime() + 48 * 60 * 60 * 1000);
  const aged = await retryQueued(muchLater);
  assert.strictEqual(aged.expired, 1);
  assert.strictEqual(aged.sent, 0);
  assert.strictEqual(db.store.get(stalePath), undefined);

  console.log('notify: all assertions passed');
})().catch((err) => {
  console.error(err);
  process.exit(1);
});

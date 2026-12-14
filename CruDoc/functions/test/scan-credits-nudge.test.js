/**
 * Tests for the low-credit WhatsApp notice (src/scan-credits-nudge.ts and its
 * hook in scanExtract). In-memory Firestore; the sender is a stub, nothing
 * leaves this machine and no WhatsApp API is called.
 *
 * Run with:  npm run build && node test/scan-credits-nudge.test.js
 */
const assert = require('node:assert/strict');
const {describe, it, beforeEach} = require('node:test');
const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');

const {reserveScanCredit, refundScanCredit, creditPurchase, readPurchase} =
  require('../lib/scan-credits');
const {nudgeLowCredits, nudgeParams} = require('../lib/scan-credits-nudge');
const {grantScanCredits} = require('../lib/super-admin');
const {MetaSendError} = require('../lib/whatsapp/send');
const {SCAN_CREDITS_LOW, buildMessageComponents} = require('../lib/whatsapp/templates');

const CLINIC = 'c1';
const CONFIG = {token: 't', phoneNumberId: 'platform-number', graphVersion: 'v23.0', templateName: 'x', mode: 'live'};
const SA = {auth: {uid: 'sa1', token: {role: 'superAdmin', email: 'a@svayatta.in', isTwoFAVerified: true,
  mfaAt: Math.floor(Date.now() / 1000), mfaExp: Math.floor(Date.now() / 1000) + 3600}}};

let db;
let sent;
let config;
let sendError;
const deps = {
  config: () => config,
  send: async (p) => {
    if (sendError) throw sendError;
    sent.push(p);
    return {messageId: 'm'};
  },
};

beforeEach(() => {
  db = new NestedFakeDb();
  installNestedFake(db);
  db.seed('superAdminAllowlist/a@svayatta.in', {note: 'test'});
  sent = [];
  config = CONFIG;
  sendError = null;
  db.seed(`users/${CLINIC}`, {phone: '9812345678'});
});

/** One read: take a credit, then the notice, as scanExtract does. */
async function read() {
  const charge = await reserveScanCredit(CLINIC, 'scan_extract');
  await nudgeLowCredits(CLINIC, deps);
  return charge;
}
const left = () => db.peek(`scan_credits/${CLINIC}`).balance;

describe('low-credit notice', () => {
  it('sends once at each line: below 10, below 5, and 0', async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 11, purchased: 11, used: 0});
    await read(); // 10: not yet
    assert.equal(sent.length, 0);
    await read(); // 9
    assert.equal(sent.length, 1);
    assert.equal(sent[0].to, '919812345678');
    assert.equal(sent[0].params.creditsLeft, '9 credits');
    assert.equal(sent[0].config.phoneNumberId, 'platform-number');
    for (let i = 0; i < 4; i++) await read(); // 8, 7, 6, 5
    assert.equal(sent.length, 1);
    await read(); // 4
    assert.equal(sent.length, 2);
    assert.equal(sent[1].params.creditsLeft, '4 credits');
    for (let i = 0; i < 3; i++) await read(); // 3, 2, 1
    assert.equal(sent.length, 2);
    await read(); // 0
    assert.equal(sent.length, 3);
    assert.equal(sent[2].params.creditsLeft, 'no credits');
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel, 0);
    assert.equal(left(), 0);
  });

  it('resets on a grant that brings the balance to 10+', async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0});
    await read();
    assert.equal(sent.length, 1);
    await grantScanCredits.run({auth: SA.auth, data: {clinicId: CLINIC, pages: 5, note: 'n'}});
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel ?? null, null);
    for (let i = 0; i < 5; i++) await read(); // 14 -> 9
    assert.equal(sent.length, 2);
  });

  it('a top-up that stays under 10 does not reset', async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0});
    for (let i = 0; i < 8; i++) await read(); // 2 left, nudges at 9 and 4
    assert.equal(sent.length, 2);
    await grantScanCredits.run({auth: SA.auth, data: {clinicId: CLINIC, pages: 3, note: 'n'}});
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel, 5);
    await read();
    await read(); // 3 -> 2 -> 1... still level 5
    assert.equal(sent.length, 2);
  });

  it('resets on a purchase to 10 or more', async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0, nudgeLevel: 10});
    await db.runTransaction(async (tx) => {
      const r = await readPurchase(tx, CLINIC, 'o1');
      creditPurchase(tx, CLINIC, 'o1', 25, r);
    });
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel ?? null, null);
  });

  it('never sends on a refund, and a refund does not reset', async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 11, purchased: 11, used: 0});
    await read(); // 10
    const charge = await read(); // 9, sent
    assert.equal(sent.length, 1);
    await refundScanCredit(CLINIC, charge, 'scan_extract'); // back to 10
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel, 10);
    assert.equal(sent.length, 1);
    await read(); // 9 again: same line, no resend
    assert.equal(sent.length, 1);
    // A refund at a fresh crossing is not a notice either.
    db.seed(`scan_credits/${CLINIC}`, {balance: 5, purchased: 5, used: 0, nudgeLevel: 10});
    const c = await reserveScanCredit(CLINIC, 'x'); // 4, no nudge call made
    await refundScanCredit(CLINIC, c, 'x');
    assert.equal(sent.length, 1);
  });

  it('sends nothing, and does not throw, when WhatsApp is not configured', async () => {
    config = null;
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0});
    await read();
    assert.equal(sent.length, 0);
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel ?? null, null);
    // Switched on later: the same line still earns its notice.
    config = CONFIG;
    await read();
    assert.equal(sent.length, 1);
  });

  it('skips a missing phone and an opted-out one, without throwing', async () => {
    db.seed(`users/${CLINIC}`, {name: 'x'});
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0});
    await read();
    assert.equal(sent.length, 0);
    db.seed(`users/${CLINIC}`, {phone: '9812345678'});
    db.seed('whatsapp_optouts/919812345678', {phone: '919812345678'});
    for (let i = 0; i < 5; i++) await read(); // crosses 5
    assert.equal(sent.length, 0);
  });

  it('a failed send never throws; a temporary one is tried again, a permanent one is not', async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0});
    sendError = new Error('network');
    await read(); // 9, fails, level released
    assert.equal(sent.length, 0);
    sendError = null;
    await read(); // 8, retried
    assert.equal(sent.length, 1);
    db.seed(`scan_credits/${CLINIC}`, {balance: 5, purchased: 5, used: 0, nudgeLevel: 10});
    sendError = new MetaSendError('no template', 132001, true);
    await read(); // 4, permanent: level kept
    sendError = null;
    await read();
    assert.equal(sent.length, 1);
  });
});

describe('who is told', () => {
  const crossing = async () => {
    db.seed(`scan_credits/${CLINIC}`, {balance: 10, purchased: 10, used: 0});
    await read(); // 9
  };
  const member = (uid, data) => db.seed(`clinics/${CLINIC}/members/${uid}`, {active: true, ...data});

  it('tells the owner and each receptionist once; no one else', async () => {
    member('r1', {roleId: 'receptionist', phone: '9000000001'});
    member('r2', {roleId: 'receptionist', phone: '+91 90000 00002'});
    member('d1', {roleId: 'doctor', phone: '9000000003'});
    member('a1', {roleId: 'admin', phone: '9000000004'});
    await crossing();
    assert.deepEqual(sent.map((s) => s.to).sort(), ['919000000001', '919000000002', '919812345678']);
    await read();
    assert.equal(sent.length, 3); // same line: no repeat
  });

  it('sends once to a number two people share', async () => {
    member('r1', {roleId: 'receptionist', phone: '98123 45678'});
    await crossing();
    assert.deepEqual(sent.map((s) => s.to), ['919812345678']);
  });

  it('skips a receptionist without a number (user record used when the member has none)', async () => {
    member('r1', {roleId: 'receptionist'});
    member('r2', {roleId: 'receptionist', phone: 'abc'});
    member('r3', {roleId: 'receptionist'});
    db.seed('users/r3', {phone: '9000000009'});
    member('r4', {roleId: 'receptionist', phone: '9000000008', active: false});
    await crossing();
    assert.deepEqual(sent.map((s) => s.to).sort(), ['919000000009', '919812345678']);
  });

  it('one recipient failing still sends to the other, and the line stays claimed', async () => {
    member('r1', {roleId: 'receptionist', phone: '9000000001'});
    const orig = deps.send;
    deps.send = async (p) => {
      if (p.to === '919812345678') throw new Error('network');
      return orig(p);
    };
    try {
      await crossing();
    } finally {
      deps.send = orig;
    }
    assert.deepEqual(sent.map((s) => s.to), ['919000000001']);
    assert.equal(db.peek(`scan_credits/${CLINIC}`).nudgeLevel, 10);
    await read();
    assert.equal(sent.length, 1);
  });
});

describe('the template', () => {
  it('fills two values and says "no credits" at zero', () => {
    assert.deepEqual(nudgeParams(0).creditsLeft, 'no credits');
    assert.equal(nudgeParams(1).creditsLeft, '1 credit');
    const parts = buildMessageComponents(SCAN_CREDITS_LOW, nudgeParams(7))[0].parameters.map((p) => p.text);
    assert.deepEqual(parts, ['7 credits', 'Buy more in Subscription & Billing.']);
  });
});

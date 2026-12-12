/**
 * Tests for prepaid Sarvam page credits (src/scan-credits.ts) and the Super
 * Admin grantScanCredits callable. In-memory Firestore; nothing leaves this machine.
 *
 * Run with:  npm run build && node test/scan-credits.test.js
 */
const assert = require('node:assert/strict');
const {describe, it, beforeEach} = require('node:test');
const {NestedFakeDb, installNestedFake} = require('./fake-firestore-nested');

const {
  priceScanPages, SCAN_PAGE_PACKS_INR, getScanCredits, reserveScanCredit, refundScanCredit,
} = require('../lib/scan-credits');
const {grantScanCredits} = require('../lib/super-admin');

let db;
beforeEach(() => {
  db = new NestedFakeDb();
  installNestedFake(db);
});

const SA = {auth: {uid: 'sa1', token: {role: 'superAdmin', email: 'a@svayatta.in'}}};
const grant = (data, auth = SA.auth) => grantScanCredits.run({auth, data});

describe('priceScanPages', () => {
  it('sells the packs at their price and every other count at 3 rupees a page', () => {
    assert.deepEqual(SCAN_PAGE_PACKS_INR, {10: 30, 25: 70, 50: 125});
    assert.equal(priceScanPages(10), 30);
    assert.equal(priceScanPages(25), 70);
    assert.equal(priceScanPages(50), 125);
    assert.equal(priceScanPages(11), 33);
    assert.equal(priceScanPages(49), 147);
    assert.equal(priceScanPages(51), 153);
    assert.equal(priceScanPages(500), 1500);
  });

  it('takes whole pages from 10 to 500 only', () => {
    for (const bad of [9, 501, 0, -25, 10.5, '10', null, undefined, NaN, Infinity, {}]) {
      assert.throws(() => priceScanPages(bad), (e) => e.code === 'invalid-argument', String(bad));
    }
  });
});

describe('use and refund', () => {
  it('refunds once however often it is asked', async () => {
    db.seed('scan_credits/c1', {balance: 2, purchased: 2, used: 0});
    const charge = await reserveScanCredit('c1', 'scan_extract');
    assert.equal((await getScanCredits('c1')).balance, 1);
    await refundScanCredit('c1', charge, 'scan_extract');
    await refundScanCredit('c1', charge, 'scan_extract');
    assert.deepEqual(await getScanCredits('c1'), {balance: 2, purchased: 2, used: 0});
    assert.equal(db.all('scan_credit_ledger').filter((r) => r.reason === 'refund').length, 1);
  });

  it('never goes below zero', async () => {
    await assert.rejects(reserveScanCredit('c1', 'x'), (e) => e.details?.code === 'no-credits');
    assert.equal(db.peek('scan_credits/c1'), undefined);
  });
});

describe('grantScanCredits', () => {
  beforeEach(() => db.seed('users/c1', {name: 'C'}));

  it('is for Super Admin only', async () => {
    for (const auth of [null, {uid: 'u', token: {}}, {uid: 'u', token: {role: 'doctor'}}]) {
      await assert.rejects(grant({clinicId: 'c1', pages: 10}, auth), (e) => e.code === 'permission-denied');
    }
    assert.equal(db.peek('scan_credits/c1'), undefined);
  });

  it('adds pages with a grant row, and a note', async () => {
    const out = await grant({clinicId: 'c1', pages: 40, note: ' welcome gift '});
    assert.equal(out.balance, 40);
    const row = db.peek(`scan_credit_ledger/${out.ledgerId}`);
    assert.equal(row.reason, 'grant');
    assert.equal(row.delta, 40);
    assert.equal(row.balanceAfter, 40);
    assert.equal(row.note, 'welcome gift');
    assert.equal(row.clinicId, 'c1');
    const c = await getScanCredits('c1');
    assert.deepEqual(c, {balance: 40, purchased: 0, used: 0});
  });

  it('corrects downwards but never below zero', async () => {
    await grant({clinicId: 'c1', pages: 10});
    assert.equal((await grant({clinicId: 'c1', pages: -4})).balance, 6);
    await assert.rejects(grant({clinicId: 'c1', pages: -7}), (e) => e.code === 'failed-precondition');
    assert.equal((await getScanCredits('c1')).balance, 6);
    assert.equal((await grant({clinicId: 'c1', pages: -6})).balance, 0);
  });

  it('refuses bad input, an unknown clinic, and a repeated requestId changes nothing', async () => {
    for (const data of [{pages: 5}, {clinicId: 'c1'}, {clinicId: 'c1', pages: 0}, {clinicId: 'c1', pages: 1.5},
      {clinicId: 'c1', pages: 99999}, {clinicId: 'a/b', pages: 5}, {clinicId: 'c1', pages: 5, requestId: 'a b'}]) {
      await assert.rejects(grant(data), (e) => e.code === 'invalid-argument', JSON.stringify(data));
    }
    await assert.rejects(grant({clinicId: 'ghost', pages: 5}), (e) => e.code === 'not-found');
    const a = await grant({clinicId: 'c1', pages: 5, requestId: 'r1'});
    const b = await grant({clinicId: 'c1', pages: 5, requestId: 'r1'});
    assert.equal(a.ledgerId, b.ledgerId);
    assert.equal(b.applied, false);
    assert.equal((await getScanCredits('c1')).balance, 5);
  });
});

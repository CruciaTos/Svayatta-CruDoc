import {HttpsError} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
import {createHash} from "crypto";
import {FieldValue} from "firebase-admin/firestore";

/**
 * Prepaid Sarvam page credits.
 *
 * A clinic buys packs of pages by UPI (planPayments{startPages}); each page
 * read by scanExtract takes one credit. Two collections, both written only
 * from here (the rules give clients read access and no writes):
 *
 *   scan_credits/{clinicId}     {balance, purchased, used, updatedAt}
 *   scan_credit_ledger/{id}     {clinicId, delta, reason, orderId?, feature?,
 *                                balanceAfter, createdAt, ...}
 *
 * The clinic id is the clinic owner's uid, as everywhere else.
 *
 * `balance` is what is left. `purchased` counts pages bought, and `used` pages
 * spent net of refunds; a Super Admin grant moves `balance` only. Every
 * change to `balance` happens in a transaction that writes its ledger row too,
 * so the ledger always explains the balance.
 */

export const SCAN_CREDITS = "scan_credits";
export const SCAN_CREDIT_LEDGER = "scan_credit_ledger";

export const MIN_SCAN_PAGES = 10;
export const MAX_SCAN_PAGES = 500;

/** Pack prices in rupees. Any other page count costs SCAN_PAGE_RATE_INR a page. */
export const SCAN_PAGE_PACKS_INR: Readonly<Record<number, number>> = {
  10: 30,
  25: 70,
  50: 125,
};
export const SCAN_PAGE_RATE_INR = 3;

/** The biggest correction (or gift) one Super Admin grant may make. */
export const MAX_GRANT_PAGES = 10_000;

export type ScanCreditReason = "purchase" | "use" | "refund" | "grant";

export interface ScanCredits {
  balance: number;
  purchased: number;
  used: number;
}

/**
 * What [pages] cost in rupees. The only place a page pack is priced: the
 * client never sends an amount. Whole pages only, from 10 to 500.
 */
export function priceScanPages(pages: unknown): number {
  if (typeof pages !== "number" || !Number.isSafeInteger(pages)) {
    throw new HttpsError("invalid-argument", "Pages must be a whole number.");
  }
  if (pages < MIN_SCAN_PAGES || pages > MAX_SCAN_PAGES) {
    throw new HttpsError("invalid-argument",
      `Choose between ${MIN_SCAN_PAGES} and ${MAX_SCAN_PAGES} pages.`);
  }
  return SCAN_PAGE_PACKS_INR[pages] ?? pages * SCAN_PAGE_RATE_INR;
}

const creditsRef = (clinicId: string) =>
  admin.firestore().collection(SCAN_CREDITS).doc(clinicId);
const ledgerRef = (id: string) =>
  admin.firestore().collection(SCAN_CREDIT_LEDGER).doc(id);

const newLedgerId = () => admin.firestore().collection(SCAN_CREDIT_LEDGER).doc().id;

function whole(raw: unknown): number {
  const n = Number(raw);
  return Number.isSafeInteger(n) ? n : 0;
}

function creditsOf(data: admin.firestore.DocumentData | undefined): ScanCredits {
  return {
    balance: whole(data?.balance),
    purchased: whole(data?.purchased),
    used: whole(data?.used),
  };
}

/** The clinic's credits as they stand now (zeros when it never had any). */
export async function getScanCredits(clinicId: string): Promise<ScanCredits> {
  return creditsOf((await creditsRef(clinicId).get()).data());
}

/**
 * Writes the new balance and its ledger row. Inside a transaction, after
 * every read: [before] is what the same transaction read, so the write is
 * always against the balance it saw. Returns the balance after.
 */
function writeCredit(
  tx: admin.firestore.Transaction,
  clinicId: string,
  before: ScanCredits,
  change: {balance: number; purchased?: number; used?: number},
  ledgerId: string,
  row: {reason: ScanCreditReason} & Record<string, unknown>,
): number {
  const balance = before.balance + change.balance;
  if (balance < 0) throw new Error("scan credit balance would go below zero");
  tx.set(creditsRef(clinicId), {
    balance,
    purchased: before.purchased + (change.purchased ?? 0),
    used: Math.max(0, before.used + (change.used ?? 0)),
    updatedAt: FieldValue.serverTimestamp(),
  }, {merge: true});
  tx.set(ledgerRef(ledgerId), {
    clinicId,
    delta: change.balance,
    balanceAfter: balance,
    createdAt: FieldValue.serverTimestamp(),
    ...row,
  });
  return balance;
}

// ---------------------------------------------------------------------------
// Purchases
// ---------------------------------------------------------------------------

/** The ledger row id of an order's purchase: one per order, ever. */
export const purchaseLedgerId = (orderId: string) => `purchase_${orderId}`;

/**
 * Reads what [creditPurchase] needs. Call it with the transaction's other
 * reads, before any write.
 */
export async function readPurchase(
  tx: admin.firestore.Transaction, clinicId: string, orderId: string,
): Promise<{before: ScanCredits; alreadyCredited: boolean}> {
  const [credits, row] = await Promise.all([
    tx.get(creditsRef(clinicId)), tx.get(ledgerRef(purchaseLedgerId(orderId))),
  ]);
  return {before: creditsOf(credits.data()), alreadyCredited: row.exists};
}

/**
 * Credits a paid order's pages, once. The ledger row's id is derived from the
 * order, so a webhook delivered again, or settled by two instances at once,
 * finds the row already there and adds nothing. Returns whether pages were
 * added.
 */
export function creditPurchase(
  tx: admin.firestore.Transaction,
  clinicId: string,
  orderId: string,
  pages: number,
  read: {before: ScanCredits; alreadyCredited: boolean},
): boolean {
  if (read.alreadyCredited) return false;
  if (!Number.isSafeInteger(pages) || pages <= 0) {
    throw new Error(`order ${orderId} has no pages to credit`);
  }
  writeCredit(tx, clinicId, read.before, {balance: pages, purchased: pages},
    purchaseLedgerId(orderId), {reason: "purchase", orderId});
  return true;
}

// ---------------------------------------------------------------------------
// Use and refund
// ---------------------------------------------------------------------------

export const NO_CREDITS_MESSAGE =
  "No Sarvam page credits left. Buy a pack in Subscription & Billing.";

export interface CreditCharge {
  /** The ledger row of the page's use; hand it back to [refundScanCredit]. */
  ledgerId: string;
  /** False when this request had already been charged (a retry): nothing was taken now. */
  charged: boolean;
}

/**
 * Takes one credit for one page read, with its ledger row, or refuses with
 * `resource-exhausted` / details {code: "no-credits"}.
 *
 * With a [requestId] (the app's id for one scan, reused when it retries) the
 * row id comes from the clinic and the id, so a retry of a request that was
 * charged and not refunded is not charged again. Without one, every call is a
 * new charge.
 */
export async function reserveScanCredit(
  clinicId: string,
  feature: string,
  requestId?: string,
): Promise<CreditCharge> {
  const ledgerId = requestId ?
    `use_${createHash("sha256").update(`${clinicId}\u0000${requestId}`).digest("hex").slice(0, 40)}` :
    newLedgerId();
  const useRef = ledgerRef(ledgerId);
  return admin.firestore().runTransaction(async (tx) => {
    const [credits, use] = await Promise.all([tx.get(creditsRef(clinicId)), tx.get(useRef)]);
    if (use.exists && use.data()?.refunded !== true) return {ledgerId, charged: false};
    const before = creditsOf(credits.data());
    if (before.balance < 1) {
      throw new HttpsError("resource-exhausted", NO_CREDITS_MESSAGE, {code: "no-credits"});
    }
    writeCredit(tx, clinicId, before, {balance: -1, used: 1}, ledgerId, {
      reason: "use", feature, refunded: false, ...(requestId ? {requestId} : {}),
    });
    return {ledgerId, charged: true};
  });
}

/**
 * Gives back the credit [charge] took: a 'refund' ledger row, and the use row
 * marked refunded, so refunding twice gives back once. Never throws: it runs
 * while another error is on its way to the caller and must not hide it.
 */
export async function refundScanCredit(
  clinicId: string,
  charge: CreditCharge,
  feature: string,
): Promise<void> {
  if (!charge.charged) return;
  const useRef = ledgerRef(charge.ledgerId);
  try {
    await admin.firestore().runTransaction(async (tx) => {
      const [credits, use] = await Promise.all([tx.get(creditsRef(clinicId)), tx.get(useRef)]);
      if (!use.exists || use.data()?.refunded === true) return;
      writeCredit(tx, clinicId, creditsOf(credits.data()), {balance: 1, used: -1},
        newLedgerId(), {reason: "refund", feature, useId: charge.ledgerId});
      tx.update(useRef, {refunded: true});
    });
  } catch (err) {
    console.error(`[scanCredits] a credit for ${clinicId} was not given back:`, (err as Error).message);
  }
}

// ---------------------------------------------------------------------------
// Super Admin grants
// ---------------------------------------------------------------------------

/**
 * Adds [pages] (or, as a correction, takes them away) with a 'grant' row. The
 * balance never goes below zero: a correction bigger than the balance is
 * refused. With a [requestId] a repeated call changes nothing and returns the
 * first result.
 */
export async function grantScanCredits(
  clinicId: string,
  pages: number,
  note: string,
  by: string,
  requestId?: string,
): Promise<{balance: number; ledgerId: string; applied: boolean}> {
  const ledgerId = requestId ?
    `grant_${createHash("sha256").update(`${clinicId}\u0000${requestId}`).digest("hex").slice(0, 40)}` :
    newLedgerId();
  return admin.firestore().runTransaction(async (tx) => {
    const [credits, row] = await Promise.all([tx.get(creditsRef(clinicId)), tx.get(ledgerRef(ledgerId))]);
    const before = creditsOf(credits.data());
    if (row.exists) return {balance: whole(row.data()?.balanceAfter), ledgerId, applied: false};
    if (before.balance + pages < 0) {
      throw new HttpsError("failed-precondition",
        `This clinic has ${before.balance} pages; that would take it below zero.`);
    }
    const balance = writeCredit(tx, clinicId, before, {balance: pages}, ledgerId, {
      reason: "grant", note, grantedBy: by,
    });
    return {balance, ledgerId, applied: true};
  });
}

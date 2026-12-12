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
 * `nudgeLevel` (10 | 5 | 0 | null) is the lowest low-balance notice already
 * sent to the clinic (see scan-credits-nudge.ts); a top-up to 10 or more
 * resets it to null. It is not money and has no ledger row.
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

/** Balances a low-credit notice is sent below, highest first. */
export const LOW_CREDIT_LINES = [10, 5, 0] as const;
export type NudgeLevel = 10 | 5 | 0;

/**
 * The notice a balance has earned: 10 when under 10, 5 when under 5, 0 when
 * empty, null from 10 up.
 */
export function nudgeLevelFor(balance: number): NudgeLevel | null {
  if (balance <= 0) return 0;
  if (balance < 5) return 5;
  if (balance < 10) return 10;
  return null;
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
  change: {balance: number; purchased?: number; used?: number; topUp?: boolean},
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
    // A top-up that lifts the balance back to the first line starts the
    // notices afresh. A refund never resets: only buying or a grant does.
    ...(change.topUp && balance >= LOW_CREDIT_LINES[0] ? {nudgeLevel: null} : {}),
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
  writeCredit(tx, clinicId, read.before, {balance: pages, purchased: pages, topUp: true},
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
 * sha256 over the exact bytes of every image a request sends to Sarvam, in
 * order. Each page is length-prefixed and the page count comes first, so
 * ("ab","c") and ("a","bc") differ, as do one page and the same page twice.
 * [label] (the reading's kind) keeps a page reading and a session-note
 * reading of the same photo apart. Always computed server-side from the
 * decoded bytes, never taken from the client.
 */
export function digestImages(pages: Buffer[], label = ""): string {
  const h = createHash("sha256");
  h.update(`${label}\u0000${pages.length}\u0000`);
  for (const page of pages) {
    h.update(`${page.length}\u0000`);
    h.update(page);
  }
  return h.digest("hex");
}

/** Free repeats of one charged request (same requestId and image). */
export const MAX_FREE_RETRIES = 3;
/** A runaway guard: blocks of (MAX_FREE_RETRIES + 1) identical requests. */
const MAX_RETRY_BLOCKS = 25;

const useLedgerId = (clinicId: string, requestId: string, imageDigest: string, block: number) =>
  `use_${createHash("sha256")
    .update(`${clinicId}\u0000${requestId}\u0000${imageDigest}\u0000${block}`)
    .digest("hex").slice(0, 40)}`;

/**
 * Takes one credit for one page read, with its ledger row, or refuses with
 * `resource-exhausted` / details {code: "no-credits"}.
 *
 * With a [requestId] (the app's id for one scan, reused when it retries) and
 * the [imageDigest] of what is being read (see [digestImages]), the use row's
 * id is sha256(clinicId, requestId, imageDigest, block). The same request
 * with the same image is the same use, so a retry of one that was charged and
 * not refunded is free, at most MAX_FREE_RETRIES (3) times: the row counts
 * them in `retries`. The next repeat is a new use in the next block
 * (block 0, 1, 2, ...; one block per 3 + 1 identical requests), charged like
 * any other. A different image under the same requestId has a different
 * digest, so it is a new use and is charged. A use that was refunded is
 * charged again in its own block (the row is written afresh, retries 0).
 *
 * Without a [requestId] every call is a new charge.
 */
export async function reserveScanCredit(
  clinicId: string,
  feature: string,
  requestId?: string,
  imageDigest?: string,
): Promise<CreditCharge> {
  if (requestId && !imageDigest) {
    throw new Error("reserveScanCredit: a requestId needs the image digest");
  }
  if (!requestId) {
    const ledgerId = newLedgerId();
    return admin.firestore().runTransaction(async (tx) => {
      const credits = await tx.get(creditsRef(clinicId));
      const before = creditsOf(credits.data());
      if (before.balance < 1) {
        throw new HttpsError("resource-exhausted", NO_CREDITS_MESSAGE, {code: "no-credits"});
      }
      writeCredit(tx, clinicId, before, {balance: -1, used: 1}, ledgerId, {
        reason: "use", feature, refunded: false,
      });
      return {ledgerId, charged: true};
    });
  }
  return admin.firestore().runTransaction(async (tx) => {
    const credits = await tx.get(creditsRef(clinicId));
    // The first block with room: unused, refunded, or with free retries left.
    // A block that is charged and has used all its free retries is full.
    let ledgerId = "";
    let use: admin.firestore.DocumentSnapshot | undefined;
    for (let block = 0; block < MAX_RETRY_BLOCKS; block++) {
      ledgerId = useLedgerId(clinicId, requestId, imageDigest!, block);
      use = await tx.get(ledgerRef(ledgerId));
      const row = use.data();
      if (!use.exists || row?.refunded === true) break;
      if (whole(row?.retries) < MAX_FREE_RETRIES) {
        tx.update(ledgerRef(ledgerId), {retries: whole(row?.retries) + 1});
        return {ledgerId, charged: false};
      }
      use = undefined;
    }
    if (!use) {
      throw new HttpsError("resource-exhausted", "Too many repeats of the same scan.");
    }
    const before = creditsOf(credits.data());
    if (before.balance < 1) {
      throw new HttpsError("resource-exhausted", NO_CREDITS_MESSAGE, {code: "no-credits"});
    }
    writeCredit(tx, clinicId, before, {balance: -1, used: 1}, ledgerId, {
      reason: "use", feature, refunded: false, retries: 0, requestId,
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
    const balance = writeCredit(tx, clinicId, before, {balance: pages, topUp: pages > 0}, ledgerId, {
      reason: "grant", note, grantedBy: by,
    });
    return {balance, ledgerId, applied: true};
  });
}

// ---------------------------------------------------------------------------
// Low-balance notice bookkeeping
// ---------------------------------------------------------------------------

/**
 * Claims the notice the clinic's balance has just earned, once. In a
 * transaction: it reads the balance and the stored `nudgeLevel`, and only
 * when the earned level is LOWER than the stored one (10 > 5 > 0; none
 * counts as above 10) does it store the new level and return it, so two
 * reads racing across a line cannot both send. Writes nothing otherwise.
 * Never used by a refund.
 */
export async function claimLowCreditNudge(
  clinicId: string,
): Promise<{level: NudgeLevel; balance: number; previous: NudgeLevel | null} | null> {
  return admin.firestore().runTransaction(async (tx) => {
    const snap = await tx.get(creditsRef(clinicId));
    const balance = creditsOf(snap.data()).balance;
    const level = nudgeLevelFor(balance);
    if (level === null) return null;
    const raw = snap.data()?.nudgeLevel;
    const previous: NudgeLevel | null = raw === 10 || raw === 5 || raw === 0 ? raw : null;
    if (previous !== null && level >= previous) return null;
    tx.set(creditsRef(clinicId), {nudgeLevel: level}, {merge: true});
    return {level, balance, previous};
  });
}

/**
 * Puts the stored level back to [previous] after a notice that could not be
 * sent, so the next read tries again. Only when it still holds [level] (a
 * top-up or a lower notice in between is left alone). Never throws.
 */
export async function releaseLowCreditNudge(
  clinicId: string, level: NudgeLevel, previous: NudgeLevel | null,
): Promise<void> {
  try {
    await admin.firestore().runTransaction(async (tx) => {
      const snap = await tx.get(creditsRef(clinicId));
      if (snap.data()?.nudgeLevel !== level) return;
      tx.set(creditsRef(clinicId), {nudgeLevel: previous}, {merge: true});
    });
  } catch (err) {
    console.error(`[scanCredits] nudge level for ${clinicId} not released:`, (err as Error).message);
  }
}

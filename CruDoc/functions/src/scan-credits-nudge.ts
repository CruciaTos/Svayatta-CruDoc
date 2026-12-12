import * as admin from "firebase-admin";
import {claimLowCreditNudge, NudgeLevel, releaseLowCreditNudge} from "./scan-credits";
import {getConfig, WhatsAppConfig} from "./whatsapp/config";
import {normalisePhone} from "./whatsapp/format";
import {OPTOUTS_COLLECTION} from "./whatsapp/optouts";
import {MetaSendError, sendTemplateMessage} from "./whatsapp/send";
import {SCAN_CREDITS_LOW, TemplateSpec} from "./whatsapp/templates";
import {decryptProfileField} from "./crypto/profileCipher";

/**
 * Tells the clinic owner and receptionists by WhatsApp when their Sarvam page credits run low.
 *
 * Called by scanExtract after a page has been read and a credit used. The
 * notice goes out once per line crossed: below 10, below 5, and at 0 (the
 * level is kept in scan_credits/{clinicId}.nudgeLevel, claimed in a
 * transaction before sending; see scan-credits.ts). Buying or being granted
 * pages up to 10 or more starts the notices again.
 *
 * SENDER: the PLATFORM number (CruDoc's own, behind the WHATSAPP_* secrets,
 * getConfig()), never a clinic's own connected number (whatsapp_tenants +
 * Secret Manager wa_token_{uid}, used for patient messages): the owner would
 * be messaged from their own number otherwise. This file does not import the
 * tenant code.
 *
 * It sends from the shared CruDoc number with the approved template
 * SCAN_CREDITS_LOW, to the owner and the receptionists (see
 * nudgeRecipients), one message per distinct phone. It does
 * nothing, and logs once per instance, until it is switched on:
 *   - WHATSAPP_ACCESS_TOKEN and WHATSAPP_PHONE_NUMBER_ID are set, and
 *     WHATSAPP_MODE is not dry_run, and
 *   - SCAN_CREDITS_NUDGE_ENABLED=true (set it once Meta has approved the
 *     scan_credits_low_v1 template).
 * It never throws: a failed notice must not fail or slow a read.
 */

export const NUDGE_SWITCH = "SCAN_CREDITS_NUDGE_ENABLED";
/** The longest a read waits on the notice. */
const NUDGE_BUDGET_MS = 5000;

export interface NudgeDeps {
  /** The WhatsApp config, or null when sending is not set up (nothing sent). */
  config: () => WhatsAppConfig | null;
  send: (params: {
    to: string; spec: TemplateSpec; params: Record<string, string>; config: WhatsAppConfig;
  }) => Promise<unknown>;
}

export const liveNudgeDeps: NudgeDeps = {
  config: () => {
    if ((process.env[NUDGE_SWITCH] || "").trim() !== "true") return null;
    try {
      const config = getConfig();
      return config.mode === "dry_run" ? null : config;
    } catch (_) {
      return null;
    }
  },
  send: (p) => sendTemplateMessage(p),
};

let loggedOff = false;

/** The template's two values for a balance. */
export function nudgeParams(balance: number): {creditsLeft: string; buyHint: string} {
  return {
    creditsLeft: balance <= 0 ? "no credits" : `${balance} ${balance === 1 ? "credit" : "credits"}`,
    buyHint: "Buy more in Subscription & Billing.",
  };
}

/** The role id of the clinic's receptionists (ROLE_TEMPLATES in clinic.ts). */
export const RECEPTIONIST_ROLE = "receptionist";

function phoneOf(uid: string, ...raws: unknown[]): string | null {
  for (const raw of raws) {
    const phone = normalisePhone(decryptProfileField(raw, uid));
    if (phone) return phone;
  }
  return null;
}

/**
 * Who is told: the clinic owner (users/{clinicId}.phone, else clinicPhone,
 * else contactNumber) and every active receptionist (clinics/{clinicId}/
 * members/{uid} with roleId "receptionist", phone from the member record,
 * else from users/{uid}.phone). Doctors, admins and other roles are not told.
 * Normalised, so one number shared by two people is listed once. Anyone
 * without a valid mobile is left out.
 */
export async function nudgeRecipients(clinicId: string): Promise<string[]> {
  const db = admin.firestore();
  const phones = new Set<string>();
  const owner = (await db.collection("users").doc(clinicId).get()).data();
  const ownerPhone = owner ? phoneOf(clinicId, owner.phone, owner.clinicPhone, owner.contactNumber) : null;
  if (ownerPhone) phones.add(ownerPhone);

  const members = await db.collection("clinics").doc(clinicId).collection("members")
    .where("roleId", "==", RECEPTIONIST_ROLE).get();
  for (const doc of members.docs) {
    const m = doc.data();
    if (m.active === false) continue;
    let phone = phoneOf(doc.id, m.phone);
    if (!phone) {
      const user = (await db.collection("users").doc(doc.id).get()).data();
      phone = user ? phoneOf(doc.id, user.phone) : null;
    }
    if (phone) phones.add(phone);
  }
  return [...phones];
}

async function nudge(clinicId: string, deps: NudgeDeps): Promise<void> {
  const config = deps.config();
  if (!config) {
    if (!loggedOff) {
      loggedOff = true;
      console.log("[scanCredits] low-credit WhatsApp notice is off (not configured); nothing is sent");
    }
    return;
  }
  const claim = await claimLowCreditNudge(clinicId);
  if (!claim) return;
  let delivered = 0;
  let retryable = false;
  try {
    const phones = await nudgeRecipients(clinicId);
    if (!phones.length) console.log(`[scanCredits] ${clinicId}: no usable phone; low-credit notice skipped`);
    for (const phone of phones) {
      // One person failing never stops the next.
      try {
        // Reply STOP lands in this list, keyed by the plain phone.
        if ((await admin.firestore().collection(OPTOUTS_COLLECTION).doc(phone).get()).exists) continue;
        await deps.send({to: phone, spec: SCAN_CREDITS_LOW, params: nudgeParams(claim.balance), config});
        delivered++;
      } catch (err) {
        console.error(`[scanCredits] low-credit notice for ${clinicId} not sent:`, (err as Error).message);
        // A permanent refusal (template missing, number not on WhatsApp)
        // would fail every time; anything else is tried again.
        if (!(err instanceof MetaSendError && err.permanent)) retryable = true;
      }
    }
  } catch (err) {
    console.error(`[scanCredits] low-credit notice for ${clinicId} failed:`, (err as Error).message);
    retryable = true;
  }
  // Nobody was told and it may work next time: leave the line unclaimed.
  if (!delivered && retryable) {
    await releaseLowCreditNudge(clinicId, claim.level as NudgeLevel, claim.previous);
  }
}

/** Never throws, and waits at most NUDGE_BUDGET_MS. */
export async function nudgeLowCredits(
  clinicId: string,
  deps: NudgeDeps = liveNudgeDeps,
): Promise<void> {
  let timer: NodeJS.Timeout | undefined;
  try {
    await Promise.race([
      nudge(clinicId, deps),
      new Promise<void>((resolve) => {
        timer = setTimeout(resolve, NUDGE_BUDGET_MS);
      }),
    ]);
  } catch (err) {
    console.error(`[scanCredits] low-credit notice for ${clinicId} failed:`, (err as Error).message);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

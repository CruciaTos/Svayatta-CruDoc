import * as crypto from "crypto";
import * as admin from "firebase-admin";
import {getDb} from "./db";
import {getWebhookAppSecret, getWebhookVerifyToken} from "./config";
import {applyStatusEvent, lastClinicFor, LogStatus} from "./logs";
import {classifyReply, optIn, optOut} from "./optouts";
import {sendSessionText} from "./send";
import {WhatsAppConfig, getMode} from "./config";
import {getTenantCreds} from "./tenants";
import {handleFollowUpReply, ReplyDeps} from "../followups/reply";

/**
 * Meta's callbacks: delivery receipts, and anything a patient writes back.
 *
 * Replying is only legal inside the 24 hours a patient's own message opens,
 * which is exactly the situation here, so the confirmations and the auto-reply
 * are plain text rather than templates. They are also free.
 */

const AUTOREPLY_COLLECTION = "whatsapp_autoreplies";

/** What patients wrote back, readable by their clinic (Notifications). */
const REPLIES_COLLECTION = "whatsapp_replies";

/** One auto-reply per phone per day, so a chatty patient is not spammed. */
const AUTOREPLY_COOLDOWN_MS = 24 * 60 * 60 * 1000;

/** Answers Meta's subscription handshake. */
export function verifySubscription(query: Record<string, unknown>): string | null {
  const mode = query["hub.mode"];
  const token = query["hub.verify_token"];
  const challenge = query["hub.challenge"];
  const expected = getWebhookVerifyToken();

  if (mode !== "subscribe" || typeof token !== "string" || !expected) {
    return null;
  }

  const a = Buffer.from(token);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;

  return typeof challenge === "string" ? challenge : "";
}

/**
 * Checks Meta signed the request.
 *
 * Refuses when the secret is unset. The previous implementation wrapped this
 * whole check in `if (appSecret)`, and the repository shipped with the secret
 * unset — so every unsigned POST was accepted and anyone who found the URL
 * could forge delivery receipts.
 *
 * Uses the raw body only. Re-serialising the parsed body produces different
 * bytes, so comparing against that can never match.
 */
export function verifySignature(
  rawBody: Buffer | undefined,
  header: string | undefined,
): {ok: boolean; reason?: string} {
  const secret = getWebhookAppSecret();
  if (!secret) return {ok: false, reason: "app_secret_unset"};
  if (!rawBody) return {ok: false, reason: "no_raw_body"};
  if (!header || !header.startsWith("sha256=")) {
    return {ok: false, reason: "signature_missing"};
  }

  const given = Buffer.from(header.slice(7), "utf8");
  const expected = Buffer.from(
    crypto.createHmac("sha256", secret).update(rawBody).digest("hex"),
    "utf8",
  );

  if (given.length !== expected.length) {
    return {ok: false, reason: "signature_mismatch"};
  }
  if (!crypto.timingSafeEqual(given, expected)) {
    return {ok: false, reason: "signature_mismatch"};
  }

  return {ok: true};
}

function metaStatusToLogStatus(raw: string): LogStatus | null {
  switch (raw) {
  case "sent": return "sent";
  case "delivered": return "delivered";
  case "read": return "read";
  case "failed": return "failed";
  default: return null;
  }
}

function timestampFrom(seconds: unknown): Date {
  const n = Number(seconds);
  return Number.isFinite(n) && n > 0 ? new Date(n * 1000) : new Date();
}

async function handleStatuses(
  statuses: Array<Record<string, any>>,
): Promise<void> {
  for (const s of statuses) {
    const status = metaStatusToLogStatus(String(s.status || ""));
    const messageId = String(s.id || "");
    if (!status || !messageId) continue;

    const error = Array.isArray(s.errors) ? s.errors[0] : undefined;

    try {
      await applyStatusEvent({
        messageId,
        status,
        at: timestampFrom(s.timestamp),
        errorCode: error?.code,
        errorTitle: error?.title || error?.message,
      });
    } catch (err) {
      console.error(`[WhatsApp Webhook] status ${messageId} failed`, err);
    }
  }
}

/** True when this phone has not had an auto-reply in the last day. */
async function mayAutoReply(phone: string): Promise<boolean> {
  const ref = getDb().collection(AUTOREPLY_COLLECTION).doc(phone);

  return getDb().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const last = (snap.data()?.lastRepliedAt as admin.firestore.Timestamp)
      ?.toMillis?.() ?? 0;

    if (Date.now() - last < AUTOREPLY_COOLDOWN_MS) return false;

    tx.set(ref, {
      phone,
      lastRepliedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});
    return true;
  });
}

/**
 * The clinic whose own (coexistence) number received this callback, if any.
 * Replies to it must go out from that number with that clinic's token, not
 * from the shared CruDoc number.
 */
async function tenantSendConfigFor(
  phoneNumberId: string,
): Promise<WhatsAppConfig | null> {
  if (!phoneNumberId) return null;
  try {
    const snap = await getDb().collection("whatsapp_tenants")
      .where("phoneNumberId", "==", phoneNumberId).limit(1).get();
    if (snap.empty) return null;
    const creds = await getTenantCreds(snap.docs[0].id);
    return {
      token: creds.token,
      phoneNumberId: creds.phoneNumberId,
      graphVersion: (process.env.WHATSAPP_GRAPH_VERSION || "v23.0").trim(),
      templateName: "",
      mode: getMode(),
    };
  } catch (err) {
    console.error("[WhatsApp Webhook] tenant lookup failed", err);
    return null;
  }
}

async function replySafely(
  to: string,
  text: string,
  config?: WhatsAppConfig | null,
): Promise<void> {
  try {
    await sendSessionText({to, text, config: config ?? undefined});
  } catch (err) {
    // A reply failing must not fail the webhook: Meta disables a callback that
    // keeps returning errors.
    console.error(`[WhatsApp Webhook] reply to ${to} failed`, err);
  }
}

/** Keeps what a patient wrote, so their clinic sees it in Notifications. */
async function recordReply(
  m: Record<string, any>,
  from: string,
  text: string,
  kind: "text" | "stop" | "start",
): Promise<void> {
  try {
    const clinic = await lastClinicFor(from);
    if (!clinic?.doctorId) return;
    const id = String(m.id || "") || `${from}_${Date.now()}`;
    await getDb().collection(REPLIES_COLLECTION).doc(id).set({
      doctorId: clinic.doctorId,
      patientId: clinic.patientId ?? null,
      visitId: clinic.visitId ?? null,
      name: clinic.recipientName ?? "",
      phone: from,
      kind,
      text: text.slice(0, 500),
      receivedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  } catch (err) {
    console.error("[WhatsApp] could not record reply", err);
  }
}

async function handleInbound(
  messages: Array<Record<string, any>>,
  phoneNumberId = "",
  deps: ReplyDeps = {},
): Promise<void> {
  const tenantConfig = await tenantSendConfigFor(phoneNumberId);

  for (const m of messages) {
    const from = String(m.from || "").replace(/\D/g, "");
    if (!from) continue;

    // A pick from a list we sent (the follow-up slot menu) arrives as
    // interactive.list_reply with the row's id and title.
    const listReply = m.interactive?.list_reply;
    const listReplyId = typeof listReply?.id === "string" ? listReply.id : "";

    const text = m.type === "text" ?
      String(m.text?.body || "") :
      String(
        m.button?.text || m.interactive?.button_reply?.title ||
        listReply?.title || "",
      );

    const intent = classifyReply(text);
    await recordReply(
      m,
      from,
      text,
      intent === "stop" ? "stop" : intent === "start" ? "start" : "text",
    );

    if (intent === "stop") {
      await optOut(from, "reply");
      await replySafely(
        from,
        "You won't get reminders from CruDoc any more. " +
        "Reply START to turn them back on.",
        tenantConfig,
      );
      console.log(`[WhatsApp] ${from} opted out`);
      continue;
    }

    if (intent === "start") {
      await optIn(from);
      await replySafely(
        from,
        "Appointment reminders are back on. Reply STOP at any time to stop them.",
        tenantConfig,
      );
      console.log(`[WhatsApp] ${from} opted back in`);
      continue;
    }

    // A patient answering a follow-up ask ("which time suits you?") is
    // booked here. After STOP/START so opting out always wins, before the
    // generic reply so a patient mid-booking is not told this number is
    // unmonitored.
    try {
      const consumed = await handleFollowUpReply({
        from,
        text,
        listReplyId,
        messageId: String(m.id || ""),
        receivedAt: timestampFrom(m.timestamp),
        config: tenantConfig,
      }, deps);
      if (consumed) continue;
    } catch (err) {
      console.error("[WhatsApp Webhook] follow-up reply failed", err);
    }

    // A clinic's own number is watched by the clinic in its WhatsApp Business
    // app, so only the shared CruDoc number sends the "not monitored" notice.
    if (tenantConfig) continue;

    // Anything else: tell them this number is not watched, and point them at
    // the clinic that last messaged them.
    if (!(await mayAutoReply(from))) continue;

    const clinic = await lastClinicFor(from);
    const where = clinic?.clinicName ?
      `${clinic.clinicName}` :
      "your clinic";

    await replySafely(
      from,
      "This number only sends appointment reminders and is not monitored. " +
      `Please call ${where} directly.`,
    );
  }
}

/**
 * Processes one callback.
 *
 * Never throws: Meta disables a webhook that keeps failing, and a routing
 * problem on one event must not cost every later one.
 *
 * `deps` is handed to the follow-up reply handler, which already takes a
 * clock and its senders that way. Production passes nothing and gets the
 * real ones; tests pass a fixed clock, so a booking test does not depend on
 * the hour the suite happens to run at.
 */
export async function processWebhook(
  body: any,
  deps: ReplyDeps = {},
): Promise<void> {
  const entries: Array<Record<string, any>> = Array.isArray(body?.entry) ?
    body.entry :
    [];

  for (const entry of entries) {
    const changes: Array<Record<string, any>> = Array.isArray(entry?.changes) ?
      entry.changes :
      [];

    for (const change of changes) {
      const value = change?.value || {};
      const field = typeof change?.field === "string" ? change.field : "";

      try {
        // Coexistence sync & echo webhooks: log and ignore safely on first pass.
        if (field === "smb_message_echoes" || Array.isArray(value.message_echoes)) {
          const echoes = Array.isArray(value.message_echoes) ?
            value.message_echoes :
            [];
          console.log(
            "[WhatsApp Webhook] smb_message_echoes ignored " +
            `(${echoes.length} item(s), phone_number_id=${value.metadata?.phone_number_id ?? "unknown"})`,
          );
          continue;
        }
        if (field === "smb_app_state_sync" || Array.isArray(value.state_sync)) {
          const items = Array.isArray(value.state_sync) ?
            value.state_sync :
            [];
          console.log(
            "[WhatsApp Webhook] smb_app_state_sync ignored " +
            `(${items.length} item(s), phone_number_id=${value.metadata?.phone_number_id ?? "unknown"})`,
          );
          continue;
        }
        if (field === "history" || Array.isArray(value.history)) {
          const items = Array.isArray(value.history) ? value.history : [];
          console.log(
            "[WhatsApp Webhook] history ignored " +
            `(${items.length} chunk(s), phone_number_id=${value.metadata?.phone_number_id ?? "unknown"})`,
          );
          continue;
        }
        if (Array.isArray(value.statuses) && value.statuses.length) {
          await handleStatuses(value.statuses);
        }
        if (Array.isArray(value.messages) && value.messages.length) {
          await handleInbound(
            value.messages,
            String(value.metadata?.phone_number_id ?? ""),
            deps,
          );
        }
      } catch (err) {
        console.error("[WhatsApp Webhook] change failed", err);
      }
    }
  }
}

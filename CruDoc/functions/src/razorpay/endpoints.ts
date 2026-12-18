import * as crypto from "crypto";
import {CallableRequest, HttpsError, onCall} from "firebase-functions/v2/https";
import * as admin from "firebase-admin";
import {FieldValue, Timestamp} from "firebase-admin/firestore";
import {loadCaller} from "../clinic";
import {rejectSuperAdmin} from "../clinic-app-guard";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {getDb} from "../whatsapp/db";
import {Credentials, razorpay, razorpayError} from "./client";
import {
  clinicDocs, closeIfWaiting, DOC_ID, feeOf, markPaid, Payment, requestRef,
  RequestStatus,
} from "./store";
import {openSecret, sealSecret} from "./vault";

/**
 * Each clinic collects patient payments into its own Razorpay account: the
 * owner saves the account's API keys, and the billing desk raises a UPI QR
 * or a payment link for an invoice. Patient names and phone numbers are
 * never sent to Razorpay.
 */

const OPTIONS = {region: "asia-south1", secrets: [patientKekPepperSecret]};

const KEY_ID = /^rzp_(test|live)_[A-Za-z0-9]{6,40}$/;
const MIN_PAISE = 100;
const MAX_PAISE = 5_00_000 * 100;
const LIFETIME_SECONDS = 30 * 60;
const DESCRIPTION = "Clinic bill payment";

function input(request: CallableRequest): Record<string, unknown> {
  return (request.data || {}) as Record<string, unknown>;
}

function text(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

/** The signed-in clinic-app user and the clinic they are asking about. */
async function identify(request: CallableRequest) {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Sign in first.");
  rejectSuperAdmin(request);
  const clinicId = text(input(request).clinicId);
  if (!DOC_ID.test(clinicId)) {
    throw new HttpsError("invalid-argument", "clinicId is required.");
  }
  const me = (await getDb().collection("users").doc(uid).get()).data() ?? {};
  rejectSuperAdmin(request, me);
  return {uid, clinicId, me};
}

async function requireOwner(request: CallableRequest): Promise<string> {
  const {uid, clinicId, me} = await identify(request);
  const own = text(me.clinicId);
  if (clinicId !== uid || (own && own !== uid)) {
    throw new HttpsError(
      "permission-denied", "Only the clinic owner can set up online payments.",
    );
  }
  return clinicId;
}

/** Whoever may take payments in the app: the billing permission. */
async function requireBilling(request: CallableRequest) {
  const {uid, clinicId} = await identify(request);
  const caller = await loadCaller(request, clinicId);
  if (!caller.perms.includes("billing")) {
    throw new HttpsError(
      "permission-denied", "You don't have permission to collect payments.",
    );
  }
  return {uid, clinicId};
}

async function savedCredentials(
  clinicId: string,
): Promise<Credentials | null> {
  const data = (await clinicDocs(clinicId).secret.get()).data();
  const keySecret = data ? openSecret(clinicId, data.sealedKeySecret) : null;
  return data && keySecret ? {keyId: String(data.keyId), keySecret} : null;
}

async function credentials(clinicId: string): Promise<Credentials> {
  const creds = await savedCredentials(clinicId);
  if (!creds) {
    throw new HttpsError("failed-precondition", "Connect Razorpay first.");
  }
  return creds;
}

function webhookUrl(clinicId: string): string {
  const project = process.env.GCLOUD_PROJECT ||
    process.env.GCP_PROJECT ||
    admin.app().options.projectId;
  return `https://asia-south1-${project}.cloudfunctions.net/` +
    `razorpayWebhook?clinic=${clinicId}`;
}

export const razorpayConnect = onCall(OPTIONS, async (request) => {
  const clinicId = await requireOwner(request);
  const keyId = text(input(request).keyId);
  const keySecret = text(input(request).keySecret);
  const match = KEY_ID.exec(keyId);
  if (!match || !/^\S{8,128}$/.test(keySecret)) {
    throw new HttpsError(
      "invalid-argument", "Enter the Key ID and Key Secret from Razorpay.",
    );
  }

  const check = await razorpay(
    {keyId, keySecret}, "GET", "/v1/payments?count=1",
  );
  if (check.status === 401) {
    throw new HttpsError(
      "invalid-argument",
      "Razorpay didn't accept these keys. Check the Key ID and Key Secret.",
    );
  }
  if (!check.ok) throw razorpayError(check);

  const mode = match[1] as "test" | "live";
  const webhookSecret = crypto.randomBytes(24).toString("hex");
  const docs = clinicDocs(clinicId);
  // The old keys are the only way to settle what they raised. Best effort:
  // it never stops the new ones being saved.
  const old = await savedCredentials(clinicId);
  if (old && old.keyId !== keyId) {
    await settleWaiting(clinicId, old).catch((err) => {
      console.error("[Razorpay] old requests left open", err.message);
    });
  }
  await docs.secret.set({
    keyId,
    sealedKeySecret: sealSecret(clinicId, keySecret),
    sealedWebhookSecret: sealSecret(clinicId, webhookSecret),
  });
  await docs.status.set({
    connected: true,
    mode,
    keyIdMasked: `rzp_${mode}_****${keyId.slice(-4)}`,
    connectedAt: FieldValue.serverTimestamp(),
  });
  return {webhookUrl: webhookUrl(clinicId), webhookSecret, mode};
});

export const razorpayDisconnect = onCall(OPTIONS, async (request) => {
  const clinicId = await requireOwner(request);
  const docs = clinicDocs(clinicId);
  // Without the keys nobody can tell whether an open QR was paid.
  const creds = await savedCredentials(clinicId);
  if (creds) {
    try {
      await settleWaiting(clinicId, creds);
    } catch (err) {
      console.error("[Razorpay] disconnect stopped", err);
      throw new HttpsError(
        "failed-precondition",
        "Couldn't close an open payment, so Razorpay is still connected. " +
          "Try again.",
      );
    }
  }
  await docs.secret.delete();
  await docs.status.set({connected: false}, {merge: true});
  return {ok: true};
});

export const razorpayCreateRequest = onCall(OPTIONS, async (request) => {
  const {uid, clinicId} = await requireBilling(request);
  const invoiceId = text(input(request).invoiceId);
  const amountPaise = input(request).amountPaise;
  const note = text(input(request).note).slice(0, 200);
  if (!invoiceId || invoiceId.length > 128) {
    throw new HttpsError("invalid-argument", "invoiceId is required.");
  }
  if (typeof amountPaise !== "number" || !Number.isInteger(amountPaise) ||
      amountPaise < MIN_PAISE || amountPaise > MAX_PAISE) {
    throw new HttpsError(
      "invalid-argument", "Enter an amount from ₹1 to ₹5,00,000.",
    );
  }

  const creds = await credentials(clinicId);
  const requests = clinicDocs(clinicId).requests;
  const earlier = await requests.where("invoiceId", "==", invoiceId).get();
  const open = earlier.docs.find((doc) => {
    const d = doc.data();
    return d.status === "waiting" && d.amountPaise === amountPaise &&
      d.expiresAt.toMillis() > Date.now();
  });
  if (open) {
    const d = open.data();
    return {
      requestId: open.id, kind: d.kind, url: d.url,
      expiresAt: d.expiresAt.toMillis(),
    };
  }

  const ref = requests.doc();
  const expiry = Math.floor(Date.now() / 1000) + LIFETIME_SECONDS;
  const notes = {clinicId, requestId: ref.id};
  let kind: "qr" | "link" = "qr";
  let res = await razorpay(creds, "POST", "/v1/payments/qr_codes", {
    type: "upi_qr",
    usage: "single_use",
    fixed_amount: true,
    payment_amount: amountPaise,
    close_by: expiry,
    name: "Clinic payment",
    description: DESCRIPTION,
    notes,
  }, `${ref.id}-qr`);
  // UPI QR has to be switched on for the account; payment links always work.
  if (res.status >= 400 && res.status < 500) {
    kind = "link";
    res = await razorpay(creds, "POST", "/v1/payment_links/", {
      amount: amountPaise,
      currency: "INR",
      description: DESCRIPTION,
      reference_id: ref.id,
      expire_by: expiry,
      notes,
    }, `${ref.id}-link`);
  }
  if (!res.ok) throw razorpayError(res);
  const rzpId = text(res.body.id);
  const url = text(kind === "qr" ? res.body.image_url : res.body.short_url);
  if (!rzpId || !url.startsWith("https://")) {
    throw new HttpsError("internal", "Razorpay sent an unexpected reply.");
  }

  await ref.set({
    invoiceId,
    amountPaise,
    note,
    kind,
    rzpId,
    url,
    status: "waiting",
    createdBy: uid,
    createdAt: FieldValue.serverTimestamp(),
    expiresAt: Timestamp.fromMillis(expiry * 1000),
  });
  return {requestId: ref.id, kind, url, expiresAt: expiry * 1000};
});

/** Asks Razorpay whether the money for a request has arrived. */
async function findPayment(
  creds: Credentials,
  data: FirebaseFirestore.DocumentData,
): Promise<Payment | null> {
  const id = encodeURIComponent(data.rzpId);
  if (data.kind === "qr") {
    const res = await razorpay(
      creds, "GET", `/v1/payments/qr_codes/${id}/payments`,
    );
    if (!res.ok) throw razorpayError(res);
    const paid = (res.body.items ?? []).find((p: Record<string, unknown>) =>
      p.status === "captured" && p.amount === data.amountPaise);
    return paid ?
      {paymentId: paid.id, method: paid.method, feePaise: feeOf(paid)} : null;
  }
  const res = await razorpay(creds, "GET", `/v1/payment_links/${id}`);
  if (!res.ok) throw razorpayError(res);
  if (res.body.status !== "paid" ||
      res.body.amount_paid !== data.amountPaise) {
    return null;
  }
  const payments = res.body.payments ?? [];
  const paid = payments.find((p: Record<string, unknown>) =>
    p.status === "captured") ?? payments[0];
  return {
    paymentId: paid?.payment_id,
    method: paid?.method,
    feePaise: await linkFee(creds, paid?.payment_id),
  };
}

/**
 * A link's reply doesn't carry the fee, so ask about the payment. The money is
 * recorded even when this fails.
 */
async function linkFee(
  creds: Credentials,
  paymentId: unknown,
): Promise<number | undefined> {
  if (typeof paymentId !== "string") return undefined;
  try {
    const res = await razorpay(
      creds, "GET", `/v1/payments/${encodeURIComponent(paymentId)}`,
    );
    return res.ok ? feeOf(res.body) : undefined;
  } catch (_) {
    return undefined;
  }
}

/** Takes the money if it has arrived, else closes a waiting QR or link. */
async function closeRequest(
  clinicId: string,
  requestId: string,
  data: FirebaseFirestore.DocumentData,
  creds: Credentials,
): Promise<RequestStatus> {
  const settle = async () => {
    const payment = await findPayment(creds, data);
    if (payment) await markPaid(clinicId, requestId, payment);
    return payment !== null;
  };
  if (await settle()) return "paid";
  if (data.status !== "waiting") return data.status;

  const id = encodeURIComponent(data.rzpId);
  const res = await razorpay(
    creds,
    "POST",
    data.kind === "qr" ?
      `/v1/payments/qr_codes/${id}/close` :
      `/v1/payment_links/${id}/cancel`,
  );
  if (!res.ok) {
    // It may have been paid in between.
    if (await settle()) return "paid";
    // 400 means it is already closed at Razorpay; anything else, try again.
    if (res.status !== 400) throw razorpayError(res);
  }
  return closeIfWaiting(clinicId, requestId, "cancelled");
}

/**
 * Settles every waiting request before its keys go: paid ones are marked,
 * open ones closed, old ones expired. Throws when it is worth trying again.
 * A refusal that won't change (rejected keys, an id this account doesn't
 * know) leaves that request as it is.
 */
async function settleWaiting(
  clinicId: string,
  creds: Credentials,
): Promise<void> {
  const waiting = (await clinicDocs(clinicId).requests
    .where("status", "==", "waiting").get()).docs;
  for (let i = 0; i < waiting.length; i += 5) {
    const done = await Promise.allSettled(
      waiting.slice(i, i + 5).map(async (doc) => {
        const data = doc.data();
        if (data.expiresAt.toMillis() > Date.now()) {
          await closeRequest(clinicId, doc.id, data, creds);
          return;
        }
        const payment = await findPayment(creds, data);
        if (payment) await markPaid(clinicId, doc.id, payment);
        else await closeIfWaiting(clinicId, doc.id, "expired");
      }),
    );
    for (const result of done) {
      if (result.status === "fulfilled") continue;
      const err = result.reason;
      if (!(err instanceof HttpsError) || err.code === "unavailable") throw err;
    }
  }
}

async function loadRequest(request: CallableRequest) {
  const {clinicId} = await requireBilling(request);
  const requestId = text(input(request).requestId);
  if (!DOC_ID.test(requestId)) {
    throw new HttpsError("invalid-argument", "requestId is required.");
  }
  const data = (await requestRef(clinicId, requestId).get()).data();
  if (!data) {
    throw new HttpsError("not-found", "Payment request not found.");
  }
  return {clinicId, requestId, data};
}

/** For when the webhook can't reach us: the app asks, we look. */
export const razorpayCheckRequest = onCall(OPTIONS, async (request) => {
  const {clinicId, requestId, data} = await loadRequest(request);
  if (data.status === "paid") return {status: "paid"};

  // Cancelled and expired ones too: money may still have arrived.
  const payment = await findPayment(await credentials(clinicId), data);
  if (payment) {
    await markPaid(clinicId, requestId, payment);
    return {status: "paid"};
  }
  if (data.status === "waiting" && data.expiresAt.toMillis() <= Date.now()) {
    return {status: await closeIfWaiting(clinicId, requestId, "expired")};
  }
  return {status: data.status};
});

export const razorpayCancelRequest = onCall(OPTIONS, async (request) => {
  const {clinicId, requestId, data} = await loadRequest(request);
  if (data.status === "paid") return {status: "paid"};

  const creds = await credentials(clinicId);
  return {status: await closeRequest(clinicId, requestId, data, creds)};
});

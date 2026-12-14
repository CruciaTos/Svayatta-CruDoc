import * as crypto from "crypto";
import {onRequest} from "firebase-functions/v2/https";
import {FieldValue} from "firebase-admin/firestore";
import {patientKekPepperSecret} from "../crypto/patientCipher";
import {isFromGateway} from "../gateway";
import {clinicDocs, DOC_ID, feeOf, markPaid} from "./store";
import {openSecret} from "./vault";

/**
 * Razorpay's callback, one URL per clinic, signed with that clinic's webhook
 * secret over the raw body.
 */

function validSignature(
  rawBody: Buffer | undefined,
  header: unknown,
  secret: string,
): boolean {
  if (!rawBody || typeof header !== "string") return false;
  const given = Buffer.from(header, "utf8");
  const expected = Buffer.from(
    crypto.createHmac("sha256", secret).update(rawBody).digest("hex"),
    "utf8",
  );
  return given.length === expected.length &&
    crypto.timingSafeEqual(given, expected);
}

/** Marks the request paid. Events and ids we don't know are ignored. */
async function handleEvent(
  clinicId: string,
  body: Record<string, any>,
): Promise<void> {
  const source = body?.event === "qr_code.credited" ? "qr_code" :
    body?.event === "payment_link.paid" ? "payment_link" : null;
  if (!source) return;
  const rzpId = body.payload?.[source]?.entity?.id;
  const payment = body.payload?.payment?.entity;
  if (typeof rzpId !== "string" || payment?.status !== "captured") return;

  const found = await clinicDocs(clinicId).requests
    .where("rzpId", "==", rzpId).limit(1).get();
  if (found.empty) return;
  const request = found.docs[0];
  if (payment.amount !== request.data().amountPaise) {
    console.error(`[Razorpay] amount mismatch on request ${request.id}`);
    return;
  }
  await markPaid(clinicId, request.id, {
    paymentId: typeof payment.id === "string" ? payment.id : undefined,
    method: payment.method,
    feePaise: feeOf(payment),
  });
}

export const razorpayWebhook = onRequest(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [patientKekPepperSecret],
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).send("Method not allowed");
      return;
    }
    const clinicId = req.query.clinic;
    if (typeof clinicId !== "string" || !DOC_ID.test(clinicId)) {
      res.status(401).send("Unauthorized");
      return;
    }

    try {
      const docs = clinicDocs(clinicId);
      const fromGateway = await isFromGateway(req);
      if (!fromGateway) {
        const secret = openSecret(
          clinicId, (await docs.secret.get()).data()?.sealedWebhookSecret,
        );
        if (!secret || !validSignature(
          req.rawBody, req.headers["x-razorpay-signature"], secret,
        )) {
          res.status(401).send("Unauthorized");
          return;
        }
      }
      await docs.status.set(
        {lastWebhookAt: FieldValue.serverTimestamp()}, {merge: true},
      );
      await handleEvent(clinicId, req.body);
    } catch (err) {
      // Not a 200, so Razorpay sends it again.
      console.error("[Razorpay] webhook failed", err);
      res.status(500).send("Error");
      return;
    }
    res.status(200).send("OK");
  },
);

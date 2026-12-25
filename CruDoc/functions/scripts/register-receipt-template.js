#!/usr/bin/env node
/**
 * Submits payment_receipt_v1 to Meta for approval.
 *
 * Every other CruDoc template is created by hand in WhatsApp Manager (see
 * docs/whatsapp_shared_number.md section 4). This one cannot be: a DOCUMENT
 * header needs a sample PDF uploaded through the resumable upload API first,
 * and the handle that returns is what the template is submitted with. The UI
 * does not give you that handle.
 *
 * Run it once, after Business Verification clears and the WABA is live:
 *
 *   node scripts/register-receipt-template.js \
 *     --waba <WABA_ID> --app <APP_ID> --token <SYSTEM_USER_TOKEN>
 *
 * Add --dry-run to print the payload and upload nothing.
 *
 * The token is the permanent System User token from step 7, with both
 * whatsapp_business_messaging and whatsapp_business_management. The
 * temporary 24-hour token from the API Setup page will appear to work and
 * then fail tomorrow.
 *
 * Approval is Meta's queue, usually minutes to a day. Nothing sends until
 * the template shows Approved in WhatsApp Manager.
 */

const fs = require("fs");
const path = require("path");
const os = require("os");

const {PAYMENT_RECEIPT, buildCreationPayload} =
  require("../lib/whatsapp/templates");

const GRAPH_VERSION = process.env.WHATSAPP_GRAPH_VERSION || "v23.0";

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i > -1 ? process.argv[i + 1] : undefined;
}

function fail(message) {
  console.error(`\n  ${message}\n`);
  process.exit(1);
}

/**
 * The smallest valid PDF that still opens, written by hand.
 *
 * Meta only needs something of the right type to show a reviewer. Shipping a
 * real receipt as the sample would put a patient's name and the money they
 * paid in front of Meta's reviewers, which is not a thing to do by accident.
 */
function sampleReceiptPdf() {
  const stream = "BT /F1 14 Tf 24 70 Td (Receipt - sample for review) Tj ET\n";
  const objects = [
    "<</Type/Catalog/Pages 2 0 R>>",
    "<</Type/Pages/Kids[3 0 R]/Count 1>>",
    "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 120]" +
      "/Resources<</Font<</F1 4 0 R>>>>/Contents 5 0 R>>",
    "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
    `<</Length ${Buffer.byteLength(stream, "latin1")}>>stream\n` +
      `${stream}endstream`,
  ];

  // Offsets are counted as the file is built: an xref that points at the
  // wrong byte makes the PDF unopenable, which is a poor thing to put in
  // front of a reviewer who is deciding whether to approve the template.
  let pdf = "%PDF-1.4\n";
  const offsets = [];
  objects.forEach((obj, i) => {
    offsets.push(Buffer.byteLength(pdf, "latin1"));
    pdf += `${i + 1} 0 obj${obj}endobj\n`;
  });

  const xref = Buffer.byteLength(pdf, "latin1");
  const size = objects.length + 1;
  pdf += `xref\n0 ${size}\n0000000000 65535 f \n`;
  for (const off of offsets) {
    pdf += `${String(off).padStart(10, "0")} 00000 n \n`;
  }
  pdf += `trailer<</Size ${size}/Root 1 0 R>>\nstartxref\n${xref}\n%%EOF\n`;

  return Buffer.from(pdf, "latin1");
}

/**
 * Meta's resumable upload: start a session, send the bytes, get a handle.
 * The handle, not a media id, is what template creation wants.
 */
async function uploadSampleHandle(appId, token, bytes) {
  const startUrl =
    `https://graph.facebook.com/${GRAPH_VERSION}/${appId}/uploads` +
    `?file_name=receipt-sample.pdf&file_length=${bytes.length}` +
    "&file_type=application/pdf";

  const started = await fetch(startUrl, {
    method: "POST",
    headers: {Authorization: `OAuth ${token}`},
  });
  const startData = await started.json();
  if (!started.ok || !startData.id) {
    fail(
      "Could not start the upload: " +
      (startData.error && startData.error.message || started.status),
    );
  }

  const sent = await fetch(
    `https://graph.facebook.com/${GRAPH_VERSION}/${startData.id}`,
    {
      method: "POST",
      headers: {
        "Authorization": `OAuth ${token}`,
        "file_offset": "0",
        "Content-Type": "application/pdf",
      },
      body: bytes,
    },
  );
  const sentData = await sent.json();
  if (!sent.ok || !sentData.h) {
    fail(
      "Could not upload the sample: " +
      (sentData.error && sentData.error.message || sent.status),
    );
  }
  return sentData.h;
}

async function main() {
  const waba = arg("waba") || process.env.WHATSAPP_WABA_ID;
  const appId = arg("app") || process.env.WHATSAPP_APP_ID;
  const token = arg("token") || process.env.WHATSAPP_ACCESS_TOKEN;
  const dryRun = process.argv.includes("--dry-run");

  const payload = buildCreationPayload(PAYMENT_RECEIPT);

  if (dryRun) {
    console.log("\nTemplate that would be submitted:\n");
    console.log(JSON.stringify(payload, null, 2));
    console.log(
      "\nThe header example is a placeholder; a real run replaces it with " +
      "the handle Meta returns for the sample PDF.\n",
    );
    const out = path.join(os.tmpdir(), "payment-receipt-sample.pdf");
    fs.writeFileSync(out, sampleReceiptPdf());
    console.log(`Sample PDF written to ${out}\n`);
    return;
  }

  if (!waba || !appId || !token) {
    fail(
      "Missing --waba, --app or --token. See the header of this file.\n" +
      "  Use --dry-run to see the payload without them.",
    );
  }

  console.log("Uploading the sample PDF...");
  const handle = await uploadSampleHandle(appId, token, sampleReceiptPdf());

  const header = payload.components.find((c) => c.type === "HEADER");
  if (!header) fail("The receipt template has lost its document header.");
  header.example = {header_handle: [handle]};

  console.log(`Submitting ${payload.name}...`);
  const res = await fetch(
    `https://graph.facebook.com/${GRAPH_VERSION}/${waba}/message_templates`,
    {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${token}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    },
  );
  const data = await res.json();

  if (!res.ok) {
    fail(
      "Meta refused it: " +
      (data.error && data.error.message || `HTTP ${res.status}`),
    );
  }

  console.log(
    `\n  Submitted. id=${data.id} status=${data.status || "PENDING"}\n` +
    "  It sends only once WhatsApp Manager shows it Approved.\n",
  );
}

main().catch((err) => fail(err.message));

import {onCall, HttpsError} from "firebase-functions/v2/https";
import {onDocumentWritten} from "firebase-functions/v2/firestore";
import {defineSecret} from "firebase-functions/params";
import * as admin from "firebase-admin";
import {FieldValue} from "firebase-admin/firestore";
import {VoiceLineError, VoiceLines} from "./voice-lines";

/**
 * Super Admin's "AI phone lines" page: the Sarvam receptionist without the
 * Sarvam website. See voice-lines.ts for what each action does.
 *
 * Secrets (Secret Manager, same project):
 *   SARVAM_AGENTS_API_KEY  a Sarvam Voice Agents *workspace* API key. Not
 *                          SARVAM_API_KEY: that is the Sarvam platform key
 *                          the main functions use for scans, and the Voice
 *                          Agents API answers 401 to it.
 *   SARVAM_WEBHOOK_SECRET  the token voiceApi's call-ended endpoint checks
 *                          (already set for the main functions codebase)
 */
export const sarvamApiKey = defineSecret("SARVAM_AGENTS_API_KEY");
export const sarvamWebhookSecret = defineSecret("SARVAM_WEBHOOK_SECRET");

type Json = Record<string, unknown>;

function secret(param: ReturnType<typeof defineSecret>, env: string): string {
  try {
    const v = param.value();
    if (v && v.trim()) return v.trim();
  } catch (_) {
    // emulator / local
  }
  return (process.env[env] || "").trim();
}

function webhookUrl(): string {
  const token = secret(sarvamWebhookSecret, "SARVAM_WEBHOOK_SECRET");
  const project = process.env.GCLOUD_PROJECT || process.env.GCP_PROJECT || "";
  if (!token || !project) return "";
  return `https://asia-south1-${project}.cloudfunctions.net/voiceApi/call-ended?token=${encodeURIComponent(token)}`;
}

/** Actions that change something, and so get an audit_logs entry. */
const WRITES = new Set([
  "saveSettings", "addNumbers", "removeNumber", "createLine", "updateLine",
  "setPaused", "releaseLine", "rolloutVersion", "linkDeployment", "retryRequest",
]);

function voiceLines(): VoiceLines {
  return new VoiceLines({
    db: admin.firestore(),
    sarvamApiKey: secret(sarvamApiKey, "SARVAM_AGENTS_API_KEY"),
    webhookUrl: webhookUrl(),
    now: () => FieldValue.serverTimestamp(),
  });
}

/**
 * actions:
 *  - overview                                  settings, pool, lines, premium doctor ids
 *  - saveSettings   {orgId?, workspaceId?, connectionId?, appId?, appVersion?, numberFeeInr?}
 *  - testConnection                            lists Sarvam deployments, suggests connectionId
 *  - addNumbers     {numbers: string[]}        numbers bought on Sarvam
 *  - removeNumber   {number}
 *  - createLine     {aiNumber? (next free pool number if omitted), doctorIds[], clinicId?, publishedNumber, forwardingNumbers?[], transferNumber?,
 *                    includedCalls?, label?}
 *  - updateLine     {aiNumber, doctorIds?, publishedNumber?, forwardingNumbers?[], transferNumber?, includedCalls?, label?}
 *  - setPaused      {aiNumber, paused}
 *  - releaseLine    {aiNumber}                 deletes the Sarvam deployment, number back to pool
 *  - linkDeployment {aiNumber, deploymentId}   adopt a line set up by hand
 *  - rolloutVersion {appVersion}               move every line to a new agent version
 *  - syncLines                                 re-read every deployment from Sarvam
 *  - retryRequest   {id}                       a failed or waiting app request, again
 */
export const manageVoiceLines = onCall(
  {region: "asia-south1", maxInstances: 5, secrets: [sarvamApiKey, sarvamWebhookSecret]},
  async (request) => {
    if (!request.auth || request.auth.token.role !== "superAdmin") {
      throw new HttpsError("permission-denied", "Only Super Admin can manage AI phone lines");
    }
    const data = (request.data || {}) as Json;
    const action = typeof data.action === "string" ? data.action : "";
    const lines = voiceLines();

    let result: Json;
    try {
      switch (action) {
      case "overview": result = await lines.overview(); break;
      case "saveSettings": result = {settings: await lines.saveSettings(data)}; break;
      case "testConnection": result = await lines.testConnection(); break;
      case "addNumbers": result = await lines.addNumbers(data.numbers); break;
      case "removeNumber": result = await lines.removeNumber(data.number); break;
      case "createLine": result = await lines.createLine(data); break;
      case "updateLine": result = await lines.updateLine(data); break;
      case "setPaused": result = await lines.setPaused(data); break;
      case "releaseLine": result = await lines.releaseLine(data); break;
      case "linkDeployment": result = await lines.linkDeployment(data); break;
      case "rolloutVersion": result = await lines.rolloutVersion(data); break;
      case "syncLines": result = await lines.syncLines(); break;
      case "retryRequest": result = await lines.retryRequest(data); break;
      default: throw new HttpsError("invalid-argument", `Unknown action: ${action}`);
      }
    } catch (error) {
      if (error instanceof VoiceLineError) throw new HttpsError(error.code, error.message);
      throw error;
    }

    if (WRITES.has(action)) {
      try {
        const details: Json = {...data};
        await admin.firestore().collection("audit_logs").add({
          adminEmail: request.auth.token.email || "unknown",
          adminName: request.auth.token.name || "Admin",
          actionType: `voiceLines.${action}`,
          details,
          timestamp: FieldValue.serverTimestamp(),
          status: "success",
        });
      } catch (error) {
        console.error("Failed to write audit log:", error);
      }
    }
    return result;
  },
);

/**
 * A clinic paid for its AI number in the app (planPayments writes
 * voice_requests/{orderId} with status "paid"), or Super Admin retried one,
 * or numbers arrived for one that was waiting: give it a line now. Nobody
 * has to open Super Admin or the Sarvam website for this.
 */
export const provisionVoiceRequest = onDocumentWritten(
  {
    document: "voice_requests/{id}",
    region: "asia-south1",
    maxInstances: 5,
    secrets: [sarvamApiKey, sarvamWebhookSecret],
  },
  async (event) => {
    const after = event.data?.after?.data();
    if (!after || after.status !== "paid") return;
    const result = await voiceLines().provisionRequest(event.params.id);
    console.log(`[provisionVoiceRequest] ${event.params.id}:`, JSON.stringify(result));
  },
);

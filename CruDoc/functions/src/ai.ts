import {onCall, HttpsError} from "firebase-functions/v2/https";
import {defineSecret} from "firebase-functions/params";
import {requirePlanModule} from "./clinic-app-guard";
import {callGateway, gatewayEnabled} from "./gateway";

export const geminiApiKeySecret = defineSecret("GEMINI_API_KEY");

function getGeminiApiKey(): string {
  try {
    const val = geminiApiKeySecret.value();
    if (val && val.trim().length > 0) return val.trim();
  } catch (_) {
    // Falls back to process.env in local/emulator environments
  }
  const envVal = process.env.GEMINI_API_KEY || "";
  return envVal.trim();
}

// gemini-2.0-flash was shut down on 1 Jun 2026; the app uses the same model
// (GeminiJsonClient.fallbackModel).
const GEMINI_MODEL = "gemini-3.5-flash";
const GEMINI_BASE_URL = "https://generativelanguage.googleapis.com/v1beta/models";

/**
 * Replaces the patient's name (whole, and each part of 3+ letters) in [text]
 * with "the patient", case-insensitively. Used on the direct Gemini path; the
 * gateway masks names itself.
 */
function maskPatientName(text: string, name: string): string {
  const parts = [name, ...name.split(/\s+/)].filter((p) => p.length >= 3);
  let out = text;
  for (const part of parts) {
    out = out.replace(
      new RegExp(part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "gi"),
      "the patient",
    );
  }
  return out;
}

/**
 * Doctor-authenticated audio transcription callable function.
 * Transcribes audio recordings using Gemini multimodal capability.
 */
export const transcribeVoiceAudio = onCall(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [geminiApiKeySecret],
  },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        "unauthenticated",
        "Authentication required to transcribe audio."
      );
    }
    // Paid AI: only for plans with the AI Scribe module.
    await requirePlanModule(request.auth.uid, "ai_assistant", "AI Scribe");

    const {audioBase64, mimeType = "audio/mp4", patientName} = request.data || {};
    if (!audioBase64 || typeof audioBase64 !== "string") {
      throw new HttpsError("invalid-argument", "audioBase64 is required.");
    }

    const prompt =
      "Transcribe the spoken audio query verbatim. " +
      "The speaker is a doctor asking a question or giving a command. " +
      "Return ONLY the direct transcribed text. " +
      "Do NOT include formatting tags, quotes, explanations, or timestamps.";

    const contents = [
      {
        role: "user",
        parts: [
          {text: prompt},
          {
            inline_data: {
              mime_type: mimeType,
              data: audioBase64,
            },
          },
        ],
      },
    ];
    const generationConfig = {
      temperature: 0.1,
      maxOutputTokens: 256,
    };
    const maskName = typeof patientName === "string" ? patientName.trim() : "";

    try {
      let data: any;
      if (gatewayEnabled()) {
        data = await callGateway<any>("/v1/gemini/generate", {
          model: GEMINI_MODEL,
          contents,
          generationConfig,
          ...(maskName ? {mask: {names: [maskName]}} : {}),
        });
      } else {
        const apiKey = getGeminiApiKey();
        if (!apiKey) {
          console.error("[transcribeVoiceAudio] GEMINI_API_KEY not configured");
          throw new HttpsError("failed-precondition", "Transcription service is currently unconfigured.");
        }

        const url = `${GEMINI_BASE_URL}/${GEMINI_MODEL}:generateContent`;
        // Audio cannot be masked: a spoken name goes to Gemini as is.
        const response = await fetch(url, {
          method: "POST",
          headers: {"Content-Type": "application/json", "x-goog-api-key": apiKey},
          body: JSON.stringify({
            contents,
            generationConfig,
          }),
        });

        if (!response.ok) {
          const errorText = await response.text();
          console.error(`[transcribeVoiceAudio] Gemini error ${response.status}:`, errorText);
          throw new HttpsError("internal", "Failed to transcribe audio.");
        }

        data = await response.json();
      }

      const text = data.candidates?.[0]?.content?.parts?.[0]?.text || "";
      return {text: text.trim().replace(/^["']|["']$/g, "")};
    } catch (err: any) {
      if (err instanceof HttpsError) throw err;
      console.error("[transcribeVoiceAudio] Error:", err);
      throw new HttpsError("internal", "Audio transcription failed.");
    }
  }
);

/**
 * Doctor-authenticated Homeopathy Case Sheet extraction callable function.
 */
export const extractHomeopathyCaseSheet = onCall(
  {
    region: "asia-south1",
    maxInstances: 10,
    secrets: [geminiApiKeySecret],
  },
  async (request) => {
    if (!request.auth || !request.auth.uid) {
      throw new HttpsError(
        "unauthenticated",
        "Authentication required to extract homeopathy case sheet."
      );
    }
    await requirePlanModule(request.auth.uid, "ai_assistant", "AI Scribe");

    const {transcript, patientName} = request.data || {};
    if (!transcript || typeof transcript !== "string" || transcript.trim().length === 0) {
      throw new HttpsError("invalid-argument", "transcript is required.");
    }

    const systemPrompt = `
You are an expert Homeopathic Clinical Scribe assistant.
Analyze a doctor's spoken case notes or patient consultation transcript, and extract the clinical details into structured JSON matching a Homeopathy Case Sheet.
CRITICAL: Return ONLY valid raw JSON with NO markdown formatting, NO backticks, and NO extra explanations.
`;

    const contents = [
      {
        role: "user",
        parts: [{text: transcript}],
      },
    ];
    const generationConfig = {
      temperature: 0.2,
      maxOutputTokens: 2048,
    };
    const maskName = typeof patientName === "string" ? patientName.trim() : "";

    try {
      let data: any;
      if (gatewayEnabled()) {
        data = await callGateway<any>("/v1/gemini/generate", {
          model: GEMINI_MODEL,
          systemInstruction: {
            parts: [{text: systemPrompt}],
          },
          contents,
          generationConfig,
          ...(maskName ? {mask: {names: [maskName]}} : {}),
        });
      } else {
        const apiKey = getGeminiApiKey();
        if (!apiKey) {
          console.error("[extractHomeopathyCaseSheet] GEMINI_API_KEY not configured");
          throw new HttpsError("failed-precondition", "AI Scribe service is currently unconfigured.");
        }

        const url = `${GEMINI_BASE_URL}/${GEMINI_MODEL}:generateContent`;
        const response = await fetch(url, {
          method: "POST",
          headers: {"Content-Type": "application/json", "x-goog-api-key": apiKey},
          body: JSON.stringify({
            system_instruction: {
              parts: [{text: systemPrompt}],
            },
            contents: maskName ?
              [{role: "user", parts: [{text: maskPatientName(transcript, maskName)}]}] :
              contents,
            generationConfig,
          }),
        });

        if (!response.ok) {
          const errorText = await response.text();
          console.error(`[extractHomeopathyCaseSheet] Gemini error ${response.status}:`, errorText);
          throw new HttpsError("internal", "Failed to extract case sheet.");
        }

        data = await response.json();
      }

      const rawText = data.candidates?.[0]?.content?.parts?.[0]?.text || "";
      const cleaned = rawText.replace(/```json/g, "").replace(/```/g, "").trim();

      try {
        const parsed = JSON.parse(cleaned);
        return {caseSheet: parsed};
      } catch (_) {
        return {rawResponse: cleaned};
      }
    } catch (err: any) {
      if (err instanceof HttpsError) throw err;
      console.error("[extractHomeopathyCaseSheet] Error:", err);
      throw new HttpsError("internal", "Failed to process case sheet extraction.");
    }
  }
);

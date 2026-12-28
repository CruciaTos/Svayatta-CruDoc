/**
 * What goes to Sarvam alongside the audio, ported unchanged from
 * tool/voice_server/server.py so the gateway transcribes exactly like the
 * PC voice server: patient names and clinic words as `keyterms`, and a
 * short prompt for the realtime stream.
 */

export const COMMAND_TERMS = [
  "add patient", "appointment", "reschedule", "start consultation",
  "call next patient", "mark done", "date of birth", "allergic to",
  "inventory", "record payment", "expense", "invoice", "tablets",
  "capsules", "expiry", "batch number",
];

export const DICTATION_TERMS = [
  "pain score", "range of motion", "physiotherapy", "diagnosis",
  "follow-up", "remedy", "potency", "exercises",
];

const unique = (items: string[]) => [...new Set(items)];

/** Patient names first, but never so many that the command words drop off; at most 50. */
export function keyterms(hints: string, mode: string): string[] {
  const terms = mode === "dictation" ? DICTATION_TERMS : COMMAND_TERMS;
  const names = unique(
    hints.split(",").map((n) => n.trim().slice(0, 64)).filter(Boolean),
  ).slice(0, 50 - terms.length);
  return unique([...names, ...terms]).slice(0, 50);
}

export function prompt(hints: string, mode: string, context: string): string {
  const names = hints ? ` Patients: ${hints}.` : "";
  if (mode === "dictation") {
    return (
      "A doctor's consultation with a patient: complaints, pain score, " +
      "duration, history, examination, range of motion, diagnosis, " +
      "advice, exercises, remedy, potency, follow-up." +
      names +
      (context ? ` ${context.slice(-300)}` : "")
    );
  }
  return (
    "Doctor's voice commands in a clinic app: add patient, book an " +
    "appointment, reschedule, move, open, go to schedule, confirm, " +
    "cancel, start session, start consultation, call next patient, " +
    "mark done, paid, record payment, record expense, new invoice, " +
    "add item to inventory, tablets, capsules, expiry, batch. Date of " +
    "birth, mobile, email, allergic to." +
    names
  );
}

/** Below this loudness the clip is silence and isn't sent (or billed). */
export const SILENCE_RMS = 0.004;

/** Root-mean-square loudness of 16-bit little-endian PCM, 0..1. */
export function rms(pcm: Buffer): number {
  const samples = Math.floor(pcm.length / 2);
  if (samples === 0) return 0;
  let sum = 0;
  for (let i = 0; i < samples; i++) {
    const s = pcm.readInt16LE(i * 2) / 32768;
    sum += s * s;
  }
  return Math.sqrt(sum / samples);
}

/** Wraps 16 kHz mono PCM16 in a WAV header. */
export function wav(pcm: Buffer): Buffer {
  const header = Buffer.alloc(44);
  header.write("RIFF", 0);
  header.writeUInt32LE(36 + pcm.length, 4);
  header.write("WAVE", 8);
  header.write("fmt ", 12);
  header.writeUInt32LE(16, 16);
  header.writeUInt16LE(1, 20); // PCM
  header.writeUInt16LE(1, 22); // mono
  header.writeUInt32LE(16_000, 24);
  header.writeUInt32LE(32_000, 28); // byte rate
  header.writeUInt16LE(2, 32); // block align
  header.writeUInt16LE(16, 34); // bits per sample
  header.write("data", 36);
  header.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([header, pcm]);
}

/**
 * The language to listen for and how Sarvam writes it. [style] is the
 * doctor's choice, in whatever language was spoken: "translit" (the same
 * words in English letters) or "translate" (English). Without one, a command
 * is code-mixed and dictation keeps its own language.
 */
export function speech(
  cfg: {model: string; language: string; commandLanguage: string},
  mode: string,
  style: string,
): {language: string; output: string} {
  const v4 = cfg.model.startsWith("saaras:v4");
  if (v4 && (style === "translit" || style === "translate")) {
    return {language: "unknown", output: style};
  }
  if (mode === "dictation") return {language: cfg.language, output: ""};
  return {language: cfg.commandLanguage, output: v4 ? "codemix" : ""};
}

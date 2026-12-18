/**
 * Masks personal identifiers before text goes to an outside AI vendor and
 * puts them back in the vendor's reply.
 *
 * Masked: person names (the caller supplies the list), phone numbers, emails,
 * Aadhaar, ABHA number and address, PAN. Never masked: clinical content
 * (symptoms, drugs, findings, tooth numbers, amounts).
 *
 * Replacements look like ⟦P1⟧, ⟦PHONE1⟧. The vault that maps them back lives
 * only for one request, in memory: it is never logged, audited or stored.
 *
 * Masking never touches who the caller is. Identity and clinic come from
 * headers and are checked in admit() before the body is read; this module
 * only ever sees the text parts of a body.
 */
import type {CallerKind} from "./policy";

// Order matters: ABHA (14 digits) before Aadhaar (12 digits), both before phone (10 digits).
const RE_ABHA_NUM = /(?<!\d)\d{2}[\s-]?\d{4}[\s-]?\d{4}[\s-]?\d{4}(?!\d)/g;
const RE_AADHAAR = /(?<!\d)\d{4}[\s-]?\d{4}[\s-]?\d{4}(?!\d)/g;
const RE_ABHA_ADDR = /(?<![A-Za-z0-9._-])[A-Za-z0-9._-]+@(?:abdm|sbx)(?![A-Za-z0-9.])/gi;
const RE_EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/g;
const RE_PHONE = /(?<![\d+])(?:\+?91[\s-]?|0)?[6-9]\d{4}[\s-]?\d{5}(?!\d)/g;
const RE_PAN = /(?<![A-Z0-9])[A-Z]{5}\d{4}[A-Z](?![A-Z0-9])/g;

const MARKER_RE = /⟦(?:P|PHONE|EMAIL|AADHAAR|ABHA|ABHA_ADDR|PAN)\d+⟧/g;

const COMMON_WORDS = new Set([
  "the", "and", "for", "with", "you", "are", "can", "all", "any", "new",
  "see", "may", "will", "book", "show", "list", "find", "today", "tomorrow",
  "doctor", "patient", "clinic", "please", "next", "last", "first", "time",
  "date", "free", "slot", "dr", "mr", "mrs", "ms", "shri", "smt",
]);

const MAX_NAMES = 200;
const MAX_NAME_LENGTH = 120;

export type MaskKind = "P" | "PHONE" | "EMAIL" | "AADHAAR" | "ABHA" | "ABHA_ADDR" | "PAN";

/** The optional `mask` field a caller puts in the body. The gateway strips it. */
export interface MaskInput {
  names?: string[];
  off?: boolean;
}

/** Per-request in-memory vault. Never logged or persisted. */
export class MaskVault {
  private readonly markerToValue = new Map<string, string>();
  private readonly valueToMarker = new Map<string, string>();
  private readonly counters: Record<MaskKind, number> = {
    P: 0, PHONE: 0, EMAIL: 0, AADHAAR: 0, ABHA: 0, ABHA_ADDR: 0, PAN: 0,
  };
  private readonly nameForms: string[];

  constructor(names: string[] = []) {
    const forms = new Set<string>();
    for (const raw of names.slice(0, MAX_NAMES)) {
      if (typeof raw !== "string") continue;
      const full = raw.trim().replace(/\s+/g, " ").slice(0, MAX_NAME_LENGTH);
      if (full.length < 2) continue;
      forms.add(full);
      // "Ramesh Kumar" also masks "Ramesh" and "Kumar" on their own.
      for (const token of full.split(" ")) {
        if (token.length >= 3 && !COMMON_WORDS.has(token.toLowerCase())) forms.add(token);
      }
    }
    // Longest first so full names match before their parts.
    this.nameForms = Array.from(forms).sort((a, b) => b.length - a.length);
  }

  /** How many distinct values were masked so far (a count only, never the values). */
  get size(): number {
    return this.markerToValue.size;
  }

  private getOrCreate(kind: MaskKind, rawValue: string): string {
    const key = `${kind}:${rawValue.toLowerCase()}`;
    const existing = this.valueToMarker.get(key);
    if (existing) return existing;
    this.counters[kind] += 1;
    const marker = `⟦${kind}${this.counters[kind]}⟧`;
    this.valueToMarker.set(key, marker);
    this.markerToValue.set(marker, rawValue);
    return marker;
  }

  /** Masks identifiers and the configured names. */
  mask(text: string): string {
    if (!text) return text;
    // A marker the caller typed could collide with one of ours: defuse it.
    const clean = text.replace(/⟦/g, "[").replace(/⟧/g, "]");
    return this.maskPlain(clean);
  }

  /** Puts every marker this vault made back. Unknown markers stay as they are. */
  unmask(text: string): string {
    if (!text || this.markerToValue.size === 0) return text;
    return text.replace(MARKER_RE, (m) => this.markerToValue.get(m) ?? m);
  }

  private maskPlain(text: string): string {
    let out = text;
    out = this.subOutside(out, RE_ABHA_NUM, (m) => this.getOrCreate("ABHA", m));
    out = this.subOutside(out, RE_AADHAAR, (m) => this.getOrCreate("AADHAAR", m));
    out = this.subOutside(out, RE_ABHA_ADDR, (m) => this.getOrCreate("ABHA_ADDR", m));
    out = this.subOutside(out, RE_EMAIL, (m) => this.getOrCreate("EMAIL", m));
    out = this.subOutside(out, RE_PHONE, (m) => this.getOrCreate("PHONE", m));
    out = this.subOutside(out, RE_PAN, (m) => this.getOrCreate("PAN", m));
    for (const form of this.nameForms) {
      const re = new RegExp(`(?<![\\p{L}\\p{N}_])${escapeRegex(form)}(?![\\p{L}\\p{N}_])`, "giu");
      out = this.subOutside(out, re, (m) => this.getOrCreate("P", m));
    }
    return out;
  }

  /** Applies `pattern` only to the stretches of text that aren't already markers. */
  private subOutside(text: string, pattern: RegExp, replacer: (match: string) => string): string {
    const out: string[] = [];
    let pos = 0;
    const markers = new RegExp(MARKER_RE.source, "g");
    let m: RegExpExecArray | null;
    while ((m = markers.exec(text)) !== null) {
      if (m.index > pos) out.push(text.slice(pos, m.index).replace(pattern, replacer));
      out.push(m[0]);
      pos = m.index + m[0].length;
    }
    if (pos < text.length) out.push(text.slice(pos).replace(pattern, replacer));
    return out.join("");
  }
}

/**
 * Unmasks a stream: holds back a trailing partial marker (`⟦` without `⟧`)
 * and joins it to the next chunk, so a marker split across chunks restores.
 */
export class StreamUnmasker {
  private carry = "";

  constructor(private readonly vault: MaskVault) {}

  push(chunk: string): string {
    if (!chunk && !this.carry) return "";
    const buf = this.carry + chunk;
    this.carry = "";
    const lastOpen = buf.lastIndexOf("⟦");
    if (lastOpen !== -1 && buf.indexOf("⟧", lastOpen) === -1) {
      const tail = buf.slice(lastOpen);
      if (tail.length <= 24 && /^⟦[A-Z0-9_]*$/.test(tail)) {
        this.carry = tail;
        return this.vault.unmask(buf.slice(0, lastOpen));
      }
    }
    return this.vault.unmask(buf);
  }

  flush(): string {
    if (!this.carry) return "";
    const rest = this.vault.unmask(this.carry);
    this.carry = "";
    return rest;
  }
}

/**
 * Whether to mask this request, and which names to hide.
 *
 *  - Off everywhere when the global switch is off.
 *  - `mask.off: true` is honoured only for service callers.
 *  - `maskOption` is the body's `mask` field; pass undefined where the caller can't send one.
 */
export function shouldMask(
  globalMaskingEnabled: boolean,
  callerKind: CallerKind | undefined,
  maskOption: unknown,
): {enabled: boolean; names: string[]} {
  if (!globalMaskingEnabled) return {enabled: false, names: []};
  const m = maskOption && typeof maskOption === "object" && !Array.isArray(maskOption) ?
    (maskOption as MaskInput) : undefined;
  if (callerKind === "service" && m?.off === true) return {enabled: false, names: []};
  const names = Array.isArray(m?.names) ? m.names.filter((x): x is string => typeof x === "string") : [];
  return {enabled: true, names};
}

/** Masks the text parts of `contents` and `systemInstruction`; nothing else is read or changed. */
export function maskGeminiBody(body: Record<string, unknown>, vault: MaskVault): Record<string, unknown> {
  const out: Record<string, unknown> = {...body};
  if (Array.isArray(out.contents)) out.contents = out.contents.map((c) => maskContent(c, vault));
  if (out.systemInstruction !== undefined) out.systemInstruction = maskContent(out.systemInstruction, vault);
  return out;
}

function maskContent(node: unknown, vault: MaskVault): unknown {
  if (typeof node === "string") return vault.mask(node);
  if (!node || typeof node !== "object" || Array.isArray(node)) return node;
  const obj = node as Record<string, unknown>;
  const out: Record<string, unknown> = {...obj};
  if (Array.isArray(obj.parts)) {
    out.parts = obj.parts.map((p) => {
      if (!p || typeof p !== "object" || typeof (p as {text?: unknown}).text !== "string") return p;
      const part = p as Record<string, unknown>;
      return {...part, text: vault.mask(part.text as string)};
    });
  }
  return out;
}

/** Restores identifiers in every string of the candidates' parts (text and function-call arguments). */
export function unmaskGeminiReply(reply: unknown, vault: MaskVault): unknown {
  if (!reply || typeof reply !== "object" || Array.isArray(reply)) return reply;
  const obj = reply as Record<string, unknown>;
  if (!Array.isArray(obj.candidates)) return reply;
  return {
    ...obj,
    candidates: obj.candidates.map((cand) => {
      if (!cand || typeof cand !== "object") return cand;
      const c = cand as Record<string, unknown>;
      const content = c.content as Record<string, unknown> | undefined;
      if (!content || typeof content !== "object" || !Array.isArray(content.parts)) return cand;
      return {...c, content: {...content, parts: content.parts.map((p) => deepUnmask(p, vault))}};
    }),
  };
}

function deepUnmask(v: unknown, vault: MaskVault): unknown {
  if (typeof v === "string") return vault.unmask(v);
  if (Array.isArray(v)) return v.map((x) => deepUnmask(x, vault));
  if (v && typeof v === "object") {
    return Object.fromEntries(Object.entries(v as Record<string, unknown>).map(([k, x]) => [k, deepUnmask(x, vault)]));
  }
  return v;
}

/**
 * For the Sarvam translate relay (ready to wire in routes/relay.ts): masks
 * `input` in a JSON body. Returns the new body, or null if the body isn't a
 * JSON object with a text `input` (then it goes on unchanged). `mask` is removed.
 */
export function maskTranslateBody(raw: Buffer, vault: MaskVault): Buffer | null {
  try {
    const body = JSON.parse(raw.toString("utf8")) as Record<string, unknown>;
    if (!body || typeof body !== "object" || typeof body.input !== "string") return null;
    const {mask: _mask, ...rest} = body;
    return Buffer.from(JSON.stringify({...rest, input: vault.mask(body.input)}));
  } catch {
    return null;
  }
}

/** Reads the `mask` option from a JSON relay body without changing it. */
export function maskOptionOf(raw: Buffer): unknown {
  try {
    return (JSON.parse(raw.toString("utf8")) as {mask?: unknown}).mask;
  } catch {
    return undefined;
  }
}

/** Restores identifiers in a Sarvam translate reply. */
export function unmaskTranslateReply(raw: Buffer, vault: MaskVault): Buffer {
  try {
    const body = JSON.parse(raw.toString("utf8")) as Record<string, unknown>;
    if (!body || typeof body.translated_text !== "string") return raw;
    return Buffer.from(JSON.stringify({...body, translated_text: vault.unmask(body.translated_text)}));
  } catch {
    return raw;
  }
}

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

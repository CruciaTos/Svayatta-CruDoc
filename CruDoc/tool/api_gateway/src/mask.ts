import type { CallerKind } from "./auth";

// Order matters: ABHA (14 digits) before Aadhaar (12 digits), and both before phone (10 digits).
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

export type MaskKind =
  | "P"
  | "PHONE"
  | "EMAIL"
  | "AADHAAR"
  | "ABHA"
  | "ABHA_ADDR"
  | "PAN";

export interface MaskInput {
  names?: string[];
  off?: boolean;
}

/**
 * Per-request in-memory PII vault. Never logged or persisted.
 */
export class MaskVault {
  private readonly markerToValue = new Map<string, string>();
  private readonly valueToMarker = new Map<string, string>();
  private readonly counters: Record<MaskKind, number> = {
    P: 0,
    PHONE: 0,
    EMAIL: 0,
    AADHAAR: 0,
    ABHA: 0,
    ABHA_ADDR: 0,
    PAN: 0,
  };
  private readonly nameForms: string[];

  constructor(names: string[] = []) {
    const forms = new Set<string>();
    for (const raw of names) {
      if (typeof raw !== "string") continue;
      const full = raw.trim().replace(/\s+/g, " ");
      if (!full) continue;
      if (full.length >= 2) forms.add(full);
      const firstToken = full.split(/\s+/)[0] || "";
      if (firstToken.length >= 2 && !COMMON_WORDS.has(firstToken.toLowerCase())) {
        forms.add(firstToken);
      }
    }
    // Longest first so full names always match before first-name tokens.
    this.nameForms = Array.from(forms).sort((a, b) => b.length - a.length);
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

  /** Masks all sensitive identifiers and configured names outside existing markers. */
  mask(text: string): string {
    if (!text) return text;
    return this.mapOutsideMarkers(text, (plain) => this.maskPlain(plain));
  }

  /** Restores all known markers in `text` back to their original values. */
  unmask(text: string): string {
    if (!text || this.markerToValue.size === 0) return text;
    return text.replace(MARKER_RE, (m) => this.markerToValue.get(m) ?? m);
  }

  private maskPlain(text: string): string {
    if (!text) return text;
    let out = text;

    out = this.subOutside(out, RE_ABHA_NUM, (m) => this.getOrCreate("ABHA", m));
    out = this.subOutside(out, RE_AADHAAR, (m) => this.getOrCreate("AADHAAR", m));
    out = this.subOutside(out, RE_ABHA_ADDR, (m) => this.getOrCreate("ABHA_ADDR", m));
    out = this.subOutside(out, RE_EMAIL, (m) => this.getOrCreate("EMAIL", m));
    out = this.subOutside(out, RE_PHONE, (m) => this.getOrCreate("PHONE", m));
    out = this.subOutside(out, RE_PAN, (m) => this.getOrCreate("PAN", m));

    for (const form of this.nameForms) {
      const escaped = escapeRegex(form);
      const re = new RegExp(`(?<![A-Za-z0-9_⟦:])${escaped}(?![A-Za-z0-9_⟧])`, "gi");
      out = this.subOutside(out, re, (m) => this.getOrCreate("P", m));
    }

    return out;
  }

  private subOutside(
    text: string,
    pattern: RegExp,
    replacer: (match: string) => string,
  ): string {
    return this.mapOutsideMarkers(text, (plain) =>
      plain.replace(pattern, (m) => replacer(m)),
    );
  }

  private mapOutsideMarkers(text: string, fn: (plain: string) => string): string {
    const out: string[] = [];
    let pos = 0;
    MARKER_RE.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = MARKER_RE.exec(text)) !== null) {
      if (m.index > pos) {
        out.push(fn(text.slice(pos, m.index)));
      }
      out.push(m[0]);
      pos = m.index + m[0].length;
    }
    if (pos < text.length) {
      out.push(fn(text.slice(pos)));
    }
    return out.join("");
  }
}

/**
 * Streaming unmasker: holds back a trailing partial marker (`⟦` without `⟧`)
 * and joins it to the next chunk so markers split across chunks unmask cleanly.
 */
export class StreamUnmasker {
  private carry = "";

  constructor(private readonly vault: MaskVault) {}

  push(chunk: string): string {
    if (!chunk && !this.carry) return "";
    const buf = this.carry + chunk;
    this.carry = "";

    const lastOpen = buf.lastIndexOf("⟦");
    if (lastOpen !== -1) {
      const closeAfter = buf.indexOf("⟧", lastOpen);
      if (closeAfter === -1) {
        const tail = buf.slice(lastOpen);
        // Hold back trailing partial marker (`⟦` without `⟧`).
        if (tail.length <= 24 && /^⟦[A-Z0-9_]*$/.test(tail)) {
          this.carry = tail;
          return this.vault.unmask(buf.slice(0, lastOpen));
        }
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

export function shouldMask(
  globalMaskingEnabled: boolean,
  callerKind: CallerKind,
  maskOption: unknown,
): { enabled: boolean; names: string[] } {
  if (!globalMaskingEnabled) return { enabled: false, names: [] };
  const m =
    maskOption && typeof maskOption === "object" && !Array.isArray(maskOption)
      ? (maskOption as MaskInput)
      : undefined;
  // `mask.off: true` is honoured only for `backend` callers.
  if (callerKind === "backend" && m?.off === true) {
    return { enabled: false, names: [] };
  }
  const names = Array.isArray(m?.names)
    ? m.names.filter((x): x is string => typeof x === "string")
    : [];
  return { enabled: true, names };
}

/** Masks text parts in Gemini `contents` and `systemInstruction`/`system_instruction` in place on a cloned object. */
export function maskGeminiBody(
  body: Record<string, unknown>,
  vault: MaskVault,
): Record<string, unknown> {
  const clone: Record<string, unknown> = { ...body };
  delete clone.mask;

  if (Array.isArray(clone.contents)) {
    clone.contents = clone.contents.map((item) => maskGeminiContent(item, vault));
  }
  if (clone.systemInstruction !== undefined) {
    clone.systemInstruction = maskGeminiContent(clone.systemInstruction, vault);
  }
  if (clone.system_instruction !== undefined) {
    clone.system_instruction = maskGeminiContent(clone.system_instruction, vault);
  }
  return clone;
}

function maskGeminiContent(node: unknown, vault: MaskVault): unknown {
  if (typeof node === "string") return vault.mask(node);
  if (Array.isArray(node)) return node.map((x) => maskGeminiContent(x, vault));
  if (!node || typeof node !== "object") return node;
  const obj = node as Record<string, unknown>;
  const out: Record<string, unknown> = { ...obj };
  if (typeof obj.text === "string") {
    out.text = vault.mask(obj.text);
  }
  if (Array.isArray(obj.parts)) {
    out.parts = obj.parts.map((p) => maskGeminiContent(p, vault));
  }
  return out;
}

/** Unmasks text parts in a Gemini generateContent JSON reply. */
export function unmaskGeminiReply(reply: unknown, vault: MaskVault): unknown {
  if (!reply || typeof reply !== "object") return reply;
  if (Array.isArray(reply)) return reply.map((r) => unmaskGeminiReply(r, vault));
  const obj = reply as Record<string, unknown>;
  const out: Record<string, unknown> = { ...obj };
  if (Array.isArray(obj.candidates)) {
    out.candidates = obj.candidates.map((cand) => {
      if (!cand || typeof cand !== "object") return cand;
      const c = cand as Record<string, unknown>;
      if (!c.content || typeof c.content !== "object") return cand;
      const content = c.content as Record<string, unknown>;
      if (!Array.isArray(content.parts)) return cand;
      return {
        ...c,
        content: {
          ...content,
          parts: content.parts.map((p) => {
            if (p && typeof p === "object" && typeof (p as { text?: unknown }).text === "string") {
              const part = p as Record<string, unknown>;
              return { ...part, text: vault.unmask(part.text as string) };
            }
            return p;
          }),
        },
      };
    });
  }
  return out;
}

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

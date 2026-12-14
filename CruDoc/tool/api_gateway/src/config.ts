import type { Firestore } from "firebase-admin/firestore";
import { GatewayError } from "./errors";

export const VENDORS = [
  "gemini",
  "sarvam",
  "whatsapp",
  "gmail",
  "google",
  "places",
  "abdm",
  "voicebot",
  "youpi",
  "razorpay",
  "digilocker",
  "github",
] as const;

export type Vendor = (typeof VENDORS)[number];

export interface RateLimitConfig {
  perUserPerMin: number;
  perClinicPerMin: number;
  globalPerMin: number;
}

export interface GlobalGatewayConfig {
  enforceAppCheck: boolean;
  maskingEnabled: boolean;
}

export interface VendorGatewayConfig {
  enabled: boolean;
  disabledOps: string[];
  rateLimits: RateLimitConfig;
  timeoutMs: number;
  maxBodyBytes: number;
}

export const DEFAULT_GLOBAL_CONFIG: GlobalGatewayConfig = {
  enforceAppCheck: false,
  maskingEnabled: true,
};

const DEFAULT_RATE_LIMITS: RateLimitConfig = {
  perUserPerMin: 120,
  perClinicPerMin: 600,
  globalPerMin: 5000,
};

export function defaultVendorConfig(vendor: Vendor): VendorGatewayConfig {
  const timeoutMs =
    vendor === "gemini" ? 60_000 : vendor === "sarvam" ? 30_000 : 15_000;
  const maxBodyBytes =
    vendor === "gemini"
      ? 20 * 1024 * 1024
      : vendor === "sarvam"
        ? 12 * 1024 * 1024
        : 2 * 1024 * 1024;
  return {
    enabled: true,
    disabledOps: [],
    rateLimits: { ...DEFAULT_RATE_LIMITS },
    timeoutMs,
    maxBodyBytes,
  };
}

const CACHE_TTL_MS = 15_000;

export type SecretsUpdatedCallback = () => void | Promise<void>;

export class ConfigStore {
  private globalConfig: GlobalGatewayConfig = { ...DEFAULT_GLOBAL_CONFIG };
  private vendorConfigs = new Map<Vendor, VendorGatewayConfig>();
  private unsubscribe: (() => void) | null = null;
  private lastRefreshMs = 0;
  private lastSecretsUpdatedAt: string | null | undefined = undefined;
  private secretsUpdatedCallbacks = new Set<SecretsUpdatedCallback>();

  constructor(private readonly db: Firestore | null = null) {}

  onSecretsUpdated(cb: SecretsUpdatedCallback): () => void {
    this.secretsUpdatedCallbacks.add(cb);
    return () => {
      this.secretsUpdatedCallbacks.delete(cb);
    };
  }

  /** Starts the Firestore `gatewayConfig` snapshot listener (15 s cache fallback). */
  start(): void {
    if (!this.db || this.unsubscribe) return;
    this.unsubscribe = this.db.collection("gatewayConfig").onSnapshot(
      (snap) => {
        this.applySnapshotDocs(snap.docs);
        this.lastRefreshMs = Date.now();
      },
      (err) => {
        console.warn("[config] gatewayConfig listener error:", err.message);
      },
    );
  }

  stop(): void {
    if (this.unsubscribe) {
      this.unsubscribe();
      this.unsubscribe = null;
    }
  }

  /** Refreshes from Firestore if the 15 s cache window elapsed without a listener update. */
  async refreshIfStale(): Promise<void> {
    if (!this.db) return;
    if (Date.now() - this.lastRefreshMs < CACHE_TTL_MS) return;
    try {
      const snap = await this.db.collection("gatewayConfig").get();
      this.applySnapshotDocs(snap.docs);
      this.lastRefreshMs = Date.now();
    } catch (err) {
      console.warn("[config] gatewayConfig refresh failed:", (err as Error).message);
    }
  }

  getGlobal(): GlobalGatewayConfig {
    return this.globalConfig;
  }

  getVendor(vendor: Vendor): VendorGatewayConfig {
    return this.vendorConfigs.get(vendor) ?? defaultVendorConfig(vendor);
  }

  setGlobalForTest(cfg: Partial<GlobalGatewayConfig>): void {
    this.globalConfig = { ...this.globalConfig, ...cfg };
  }

  setVendorForTest(vendor: Vendor, cfg: Partial<VendorGatewayConfig>): void {
    const base = this.getVendor(vendor);
    this.vendorConfigs.set(vendor, {
      ...base,
      ...cfg,
      rateLimits: { ...base.rateLimits, ...(cfg.rateLimits ?? {}) },
      disabledOps: cfg.disabledOps ? [...cfg.disabledOps] : [...base.disabledOps],
    });
  }

  assertEnabled(vendor: Vendor, op: string): VendorGatewayConfig {
    const cfg = this.getVendor(vendor);
    if (!cfg.enabled) {
      throw new GatewayError("disabled", `Vendor ${vendor} is disabled.`, false);
    }
    if (cfg.disabledOps.includes(op)) {
      throw new GatewayError("disabled", `Operation ${vendor}.${op} is disabled.`, false);
    }
    return cfg;
  }

  private applySnapshotDocs(
    docs: Array<{ id: string; exists?: boolean; data(): Record<string, unknown> }>,
  ): void {
    const seenVendors = new Set<Vendor>();
    let seenGlobal = false;

    for (const doc of docs) {
      if (doc.exists === false) continue;
      const data = doc.data() || {};
      if (doc.id === "global") {
        seenGlobal = true;
        this.globalConfig = {
          enforceAppCheck: data.enforceAppCheck === true,
          maskingEnabled: data.maskingEnabled !== false,
        };
        const nextSecretsUpdatedAt = serializeTimestamp(data.secretsUpdatedAt);
        const changed =
          this.lastSecretsUpdatedAt !== undefined &&
          nextSecretsUpdatedAt !== this.lastSecretsUpdatedAt;
        this.lastSecretsUpdatedAt = nextSecretsUpdatedAt;
        if (changed) {
          this.notifySecretsUpdated();
        }
        continue;
      }
      if ((VENDORS as readonly string[]).includes(doc.id)) {
        const vendor = doc.id as Vendor;
        seenVendors.add(vendor);
        const def = defaultVendorConfig(vendor);
        const rl = (data.rateLimits && typeof data.rateLimits === "object"
          ? data.rateLimits
          : {}) as Record<string, unknown>;
        this.vendorConfigs.set(vendor, {
          enabled: data.enabled !== false,
          disabledOps: Array.isArray(data.disabledOps)
            ? data.disabledOps.filter((x): x is string => typeof x === "string")
            : [],
          rateLimits: {
            perUserPerMin: positiveIntOr(rl.perUserPerMin, def.rateLimits.perUserPerMin),
            perClinicPerMin: positiveIntOr(rl.perClinicPerMin, def.rateLimits.perClinicPerMin),
            globalPerMin: positiveIntOr(rl.globalPerMin, def.rateLimits.globalPerMin),
          },
          timeoutMs: positiveIntOr(data.timeoutMs, def.timeoutMs),
          maxBodyBytes: positiveIntOr(data.maxBodyBytes, def.maxBodyBytes),
        });
      }
    }

    if (!seenGlobal) {
      this.globalConfig = { ...DEFAULT_GLOBAL_CONFIG };
      this.lastSecretsUpdatedAt = null;
    }
    for (const v of VENDORS) {
      if (!seenVendors.has(v)) {
        this.vendorConfigs.delete(v);
      }
    }
  }

  private notifySecretsUpdated(): void {
    for (const cb of this.secretsUpdatedCallbacks) {
      try {
        const res = cb();
        if (res && typeof (res as Promise<void>).catch === "function") {
          void (res as Promise<void>).catch((err) => {
            console.warn("[config] secretsUpdated callback failed:", (err as Error).message);
          });
        }
      } catch (err) {
        console.warn("[config] secretsUpdated callback failed:", (err as Error).message);
      }
    }
  }
}

function serializeTimestamp(raw: unknown): string | null {
  if (raw === undefined || raw === null) return null;
  if (typeof raw === "number" || typeof raw === "string") return String(raw);
  if (raw instanceof Date) return String(raw.getTime());
  if (typeof raw === "object") {
    const obj = raw as { toMillis?: () => number; seconds?: number; nanoseconds?: number };
    if (typeof obj.toMillis === "function") {
      return String(obj.toMillis());
    }
    if (typeof obj.seconds === "number") {
      return `${obj.seconds}:${obj.nanoseconds ?? 0}`;
    }
  }
  return String(raw);
}

function positiveIntOr(raw: unknown, fallback: number): number {
  if (typeof raw === "number" && Number.isFinite(raw) && raw >= 0) {
    return Math.floor(raw);
  }
  return fallback;
}

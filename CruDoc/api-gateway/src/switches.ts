/**
 * Kill switches, set in Super Admin and stored in Firestore:
 *
 *   gateway_config/switches = {
 *     vendors: {
 *       sarvam: {enabled: true, ops: {stt: true, "stt-stream": false}},
 *       gemini: {enabled: false}
 *     },
 *     maskingEnabled: true,      // false turns patient-identifier masking off for everyone
 *     updatedAt, updatedBy
 *   }
 *
 * Super Admin's own settings are read too: the whole `gatewayConfig`
 * collection (setAdminConfig), as functions-admin/src/gateway-config.ts writes it:
 *
 *   gatewayConfig/global   = {maskingEnabled, enforceAppCheck}
 *   gatewayConfig/<vendor> = {enabled, disabledOps: ["op", ...], rateLimits, timeoutMs, maxBodyBytes}
 *
 * They are folded into the same state: a vendor with enabled:false is off, each
 * disabledOps entry is that operation switched off. The two sources never
 * switch each other back on: an operation is off if EITHER says off, masking
 * is off if either says false, and App Check is enforced if Super Admin says
 * so (it can only tighten APP_CHECK_MODE, never loosen it). rateLimits,
 * timeoutMs and maxBodyBytes are not read (limits live in src/policy.ts).
 *
 * Anything not mentioned is on. The gateway listens to the document, so a
 * switch takes effect within seconds on every instance. If the listener
 * breaks, the last state it saw stays in force.
 */
export interface VendorSwitch {
  enabled?: boolean;
  ops?: Record<string, boolean>;
}

export interface SwitchState {
  vendors?: Record<string, VendorSwitch>;
  /** Default true; only an explicit false turns masking off. */
  maskingEnabled?: boolean;
}

export class Switches {
  private state: SwitchState = {};
  private globalMasking: boolean | undefined;
  private globalAppCheck: boolean | undefined;
  /** Super Admin's vendor documents, translated into the same shape. */
  private admin: SwitchState = {};

  set(state: SwitchState | undefined): void {
    this.state = state ?? {};
  }

  /** From gatewayConfig/global (Super Admin's protections page). */
  setGlobal(state: {maskingEnabled?: unknown} | undefined): void {
    this.globalMasking = typeof state?.maskingEnabled === "boolean" ? state.maskingEnabled : undefined;
  }

  /**
   * The whole gatewayConfig collection as [docId, data] pairs. Replaces the
   * previous copy, so a deleted document stops applying.
   */
  setAdminConfig(docs: Iterable<[string, Record<string, unknown> | undefined]>): void {
    const vendors: Record<string, VendorSwitch> = {};
    let global: Record<string, unknown> | undefined;
    for (const [id, data] of docs) {
      if (!data) continue;
      if (id === "global") {
        global = data;
        continue;
      }
      const v: VendorSwitch = {};
      if (data.enabled === false) v.enabled = false;
      if (Array.isArray(data.disabledOps)) {
        const ops: Record<string, boolean> = {};
        for (const op of data.disabledOps) {
          if (typeof op === "string" && op.trim()) ops[op.trim()] = false;
        }
        if (Object.keys(ops).length) v.ops = ops;
      }
      if (v.enabled === false || v.ops) vendors[id] = v;
    }
    this.admin = {vendors};
    this.setGlobal(global);
    this.globalAppCheck = typeof global?.enforceAppCheck === "boolean" ? global.enforceAppCheck : undefined;
  }

  /** Whether Super Admin has switched App Check enforcement on (gatewayConfig/global). */
  appCheckEnforced(): boolean {
    return this.globalAppCheck === true;
  }

  /** Whether patient identifiers are masked before text goes to AI vendors. On unless switched off. */
  maskingOn(): boolean {
    return this.state.maskingEnabled !== false && this.globalMasking !== false;
  }

  isOn(vendor: string, op: string): boolean {
    return vendorOpOn(this.state, vendor, op) && vendorOpOn(this.admin, vendor, op);
  }
}

function vendorOpOn(state: SwitchState, vendor: string, op: string): boolean {
  const v = state.vendors?.[vendor];
  if (!v) return true;
  if (v.enabled === false) return false;
  return v.ops?.[op] !== false;
}

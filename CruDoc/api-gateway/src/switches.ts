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
 * Super Admin's own global setting, gatewayConfig/global {maskingEnabled}, is
 * read too (setGlobal): masking is off if either document says false.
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

  set(state: SwitchState | undefined): void {
    this.state = state ?? {};
  }

  /** From gatewayConfig/global (Super Admin's protections page). */
  setGlobal(state: {maskingEnabled?: unknown} | undefined): void {
    this.globalMasking = typeof state?.maskingEnabled === "boolean" ? state.maskingEnabled : undefined;
  }

  /** Whether patient identifiers are masked before text goes to AI vendors. On unless switched off. */
  maskingOn(): boolean {
    return this.state.maskingEnabled !== false && this.globalMasking !== false;
  }

  isOn(vendor: string, op: string): boolean {
    const v = this.state.vendors?.[vendor];
    if (!v) return true;
    if (v.enabled === false) return false;
    return v.ops?.[op] !== false;
  }
}

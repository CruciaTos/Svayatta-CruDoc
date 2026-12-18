/**
 * Kill switches, set in Super Admin and stored in Firestore:
 *
 *   gateway_config/switches = {
 *     vendors: {
 *       sarvam: {enabled: true, ops: {stt: true, "stt-stream": false}},
 *       gemini: {enabled: false}
 *     },
 *     updatedAt, updatedBy
 *   }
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
}

export class Switches {
  private state: SwitchState = {};

  set(state: SwitchState | undefined): void {
    this.state = state ?? {};
  }

  isOn(vendor: string, op: string): boolean {
    const v = this.state.vendors?.[vendor];
    if (!v) return true;
    if (v.enabled === false) return false;
    return v.ops?.[op] !== false;
  }
}

// Crowded teeth for explaining braces and aligners when nothing is known about how this patient's
// teeth stand (no scan, photos or marked positions). Shown only while the explainer plays, always
// labelled as an example, and never written to the patient's state.
const T = (md, bl, v, tip, torque, spin) => ({ shift: { md, bl, v }, rotate: { tip, torque, spin } });
export const ORTHO_EXAMPLE = {
  13: T(0.9, 1.0, -0.8, 5, 0, -7), 12: T(0.5, -1.6, -0.3, -4, -4, -13), 11: T(0, 0.6, 0, 0, 3, -9),
  21: T(0, 0.2, 0, 2, 0, 9), 22: T(0.4, -1.2, -0.4, 5, 0, 15), 23: T(0.8, 0.9, -0.6, 5, 0, 8),
  14: T(0.4, -0.4, 0, 0, 0, 7), 24: T(0.4, -0.3, 0, 0, 0, -8),
  43: T(0.6, 1.1, -0.6, 6, 0, 9), 42: T(0.3, -1.3, 0.2, -4, 0, -15), 41: T(0.2, 0.7, 0, 3, 0, 13),
  31: T(0.1, -0.7, 0.3, -2, 0, -13), 32: T(0.4, 0.8, -0.2, 5, 0, -12), 33: T(0.5, 0.2, -0.7, 5, 0, -8),
  44: T(0.3, -0.5, 0, 0, 0, -8), 34: T(0.3, -0.4, 0, 0, 0, 8),
};

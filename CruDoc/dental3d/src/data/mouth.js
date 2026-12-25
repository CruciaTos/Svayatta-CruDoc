// The parts of the mouth besides the teeth and gums: what they are called, what can be wrong there, how to look at them.
// `view`: camera (see camera.js) and how the tongue is held. `issues`: ids from MOUTH_ISSUES, the usual ones first.
export const MOUTH_ISSUES = {
  ulcer: 'Ulcer', whitePatch: 'White patch', redPatch: 'Red patch', lump: 'Lump', lace: 'White lines (lichen planus)', thrush: 'Thrush', burn: 'Burn',
  darkPatch: 'Dark patch', swelling: 'Swelling', tight: 'Pale and tight (OSMF)', coated: 'Coated', geographic: 'Geographic tongue', cracked: 'Deep cracks',
  tongueTie: 'Tongue tie', lipTie: 'Lip tie', coldSore: 'Cold sore', cornerCracks: 'Cracked corners', dentureSore: 'Denture sore', smoker: 'Smoker’s palate', boneBump: 'Bony bump (torus)',
  ductStone: 'Stone in saliva gland', bigTonsil: 'Swollen tonsils', clicking: 'Clicking', jointPain: 'Painful', limited: 'Opens too little', locked: 'Locked', slipped: 'Disc slipped forward',
};
const PATCHES = ['ulcer', 'whitePatch', 'redPatch', 'lump'];
const JOINT = ['clicking', 'jointPain', 'limited', 'locked', 'slipped'];
// Seen by a dentist as a warning sign when it does not heal.
export const WATCH = ['ulcer', 'whitePatch', 'redPatch', 'lump', 'lace', 'tight'];

export const MOUTH_PARTS = [
  { id: 'tongueTop', name: 'Top of the tongue', where: 'Top', group: 'Tongue and floor', issues: ['coated', ...PATCHES, 'geographic', 'cracked', 'thrush', 'burn'], view: { dir: [0, 0.42, 1], target: [0, -24, 8], halfW: 27, halfH: 30, jaw: 1, pose: { out: 0.72 } } },
  { id: 'tongueSideR', name: 'Tongue, right side', where: 'Right side', group: 'Tongue and floor', issues: PATCHES, view: { dir: [-0.62, 0.2, 1], target: [2, -27, 4], halfW: 26, halfH: 27, jaw: 1, pose: { out: 0.6, side: 0.85 } } },
  { id: 'tongueSideL', name: 'Tongue, left side', where: 'Left side', group: 'Tongue and floor', issues: PATCHES, view: { dir: [0.62, 0.2, 1], target: [-2, -27, 4], halfW: 26, halfH: 27, jaw: 1, pose: { out: 0.6, side: -0.85 } } },
  { id: 'tongueUnder', name: 'Under the tongue', where: 'Underside', group: 'Tongue and floor', issues: ['tongueTie', ...PATCHES], view: { dir: [0, 0.16, 1], target: [0, -20, 0], halfW: 25, halfH: 27, jaw: 1, pose: { up: 1 } } },
  { id: 'floor', name: 'Floor of the mouth', where: '', group: 'Tongue and floor', issues: ['ductStone', 'swelling', ...PATCHES, 'boneBump'], view: { dir: [0, 0.4, 1], target: [0, -37, 2], halfW: 22, halfH: 20, jaw: 1, pose: { up: 1 } } },
  { id: 'lipUpper', name: 'Upper lip', where: '', group: 'Lips and cheeks', issues: ['coldSore', 'ulcer', 'lump', 'lipTie', 'swelling', 'whitePatch'], view: { dir: [0, -0.1, 1], target: [0, 8, 18], halfW: 30, halfH: 25, jaw: 0.55, pose: {} } },
  { id: 'lipLower', name: 'Lower lip', where: '', group: 'Lips and cheeks', issues: ['coldSore', 'lump', 'ulcer', 'cornerCracks', 'swelling', 'whitePatch', 'darkPatch'], view: { dir: [0, 0.22, 1], target: [0, -34, 6], halfW: 30, halfH: 25, jaw: 1, pose: {} } },
  { id: 'cheekR', name: 'Right cheek', where: 'Inside', group: 'Lips and cheeks', issues: ['whitePatch', 'tight', 'ulcer', 'lace', 'redPatch', 'lump', 'burn'], view: { dir: [0.82, 0.02, 1], target: [-25, -12, -8], halfW: 22, halfH: 26, jaw: 1, pose: { side: 0.5 } } },
  { id: 'cheekL', name: 'Left cheek', where: 'Inside', group: 'Lips and cheeks', issues: ['whitePatch', 'tight', 'ulcer', 'lace', 'redPatch', 'lump', 'burn'], view: { dir: [-0.82, 0.02, 1], target: [25, -12, -8], halfW: 22, halfH: 26, jaw: 1, pose: { side: -0.5 } } },
  { id: 'palateHard', name: 'Roof of the mouth', where: 'Hard palate', group: 'Roof and throat', issues: ['dentureSore', 'smoker', 'burn', 'boneBump', ...PATCHES, 'thrush'], view: { dir: [0, -0.94, 0.72], target: [0, 8, 0], halfW: 30, halfH: 30, jaw: 1, pose: {} } },
  { id: 'palateSoft', name: 'Soft palate', where: 'With the uvula', group: 'Roof and throat', issues: ['redPatch', 'tight', 'ulcer', 'whitePatch', 'thrush', 'lump'], view: { dir: [0, -0.24, 1], target: [0, -3, -34], halfW: 22, halfH: 22, jaw: 1, pose: {} } },
  { id: 'throat', name: 'Tonsils', where: 'Both sides of the throat', group: 'Roof and throat', issues: ['bigTonsil', 'redPatch', 'whitePatch', 'ulcer', 'lump'], view: { dir: [0, 0.02, 1], target: [0, -8, -40], halfW: 21, halfH: 21, jaw: 1, pose: {} } },
  { id: 'jointR', name: 'Right jaw joint', where: 'In front of the ear', group: 'Jaw joints', issues: JOINT, view: { dir: [-1, 0.06, 0.16], target: [-38, 12, -46], halfW: 34, halfH: 38, jaw: null, pose: {}, joint: true } },
  { id: 'jointL', name: 'Left jaw joint', where: 'In front of the ear', group: 'Jaw joints', issues: JOINT, view: { dir: [1, 0.06, 0.16], target: [38, 12, -46], halfW: 34, halfH: 38, jaw: null, pose: {}, joint: true } },
];
export const mouthPart = (id) => MOUTH_PARTS.find((p) => p.id === id);
export const isJoint = (id) => id === 'jointR' || id === 'jointL';

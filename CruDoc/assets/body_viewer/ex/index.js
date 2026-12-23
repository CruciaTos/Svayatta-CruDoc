/* collects every exercise file */
import a from './sample.js';
const mods=[a];
for(const f of['neck_shoulder','elbow_back','low_hip','knee_ankle','core_breath','extra'])try{mods.push((await import('./'+f+'.js')).default)}catch(e){if(!/fetch|404|dynamically/i.test(e.message))console.error('exercise file '+f+': '+e.message)}
export const EX=Object.assign({},...mods);

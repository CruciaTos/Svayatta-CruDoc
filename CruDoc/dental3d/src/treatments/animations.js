import * as THREE from 'three';
import { MATERIALS, SHADES } from '../data/treatments.js';
import { setTint } from '../engine/toothMaterial.js';
import { focusTooth, GUM_STAGES } from './gumCare.js';
import { mouthFrame, isMouthCare } from './mouthCare.js';
import { archOfFdi, inAppliance, orthoCovers } from './effective.js';

export const FLAP = 7.5; // mm the gum is folded back
const stageBetween = (a, b, k) => Object.fromEntries(Object.keys(GUM_STAGES[b]).map((key) => [key, THREE.MathUtils.lerp(GUM_STAGES[a][key], GUM_STAGES[b][key], k)]));
// How long each step moves, in ms. The player adds time to read (tests/studio.mjs compares these with the real thing).
export const LENGTH = {
  m_see: 600, m_numb: 3200, m_gel: 3600, m_soreHeals: 3200, m_punch: 3600, m_stitch: 2400, m_cutOut: 4800, m_close: 2600, m_healed: 3000, m_coat: 600, m_scrape: 6000, m_cleaned: 600,
  m_tied: 2600, m_release: 3800, m_free: 4200, m_lipTied: 1800, m_lipRelease: 3800, m_lipFree: 2600, m_stone: 600, m_openDuct: 3600, m_stoneOut: 3000, m_ductHeals: 2800,
  m_tight: 2600, m_stretch: 9000, m_wider: 4200, m_clench: 5200, m_guardOn: 3800, m_rest: 4200,
  show_caries: 900, show_grooves: 800, show_defect: 800, drill_cavity: 2200, fill_material: 2200, apply_sealant: 2200, build_up: 2200, polish: 1400,
  xray_show_pulp: 900, access_opening: 1600, clean_canals: 2400, fill_canals: 2400, close_access: 1600,
  prep_crown: 2200, prep_veneer: 2200, scan_flash: 1600, seat_crown: 1800, seat_veneer: 1800, seat_bridge: 1800, loosen_tooth: 1800, lift_tooth: 1800,
  place_fixture: 1800, osseointegrate: 2200, place_abutment: 1100, probe_pocket: 2200, clean_above: 9000, clean_below: 9000, flap_clean: 9000, smooth_root: 9000,
  gums_heal: 3000, flap_open: 2600, flap_close: 4000, take_graft: 2600, place_graft: 3200, graft_heals: 3200,
  gum_plaque: 3000, gum_swollen: 3000, gum_pocket: 3000, gum_bone: 3000, gum_loose: 3600, whiten: 2600,
  prep_teeth: 3200, bond_brackets: 6900, place_wire: 2600, add_ties: 4200, align_teeth: 4200, remove_braces: 3600, place_retainer: 2000,
  place_buttons: 2600, scan_arch: 2200, place_aligner: 2000, aligner_moves: 6570, remove_aligner: 3000,
};
export const TRAYS = 4; // trays shown one after the other (a real set has many more)

// One function per step `visual`. Steps are cumulative: the player resets to the patient's
// state, then replays steps 0..n-1 with `instant: true` (no camera move, jump to the end)
// and animates step n. Every change pushes an undo onto one list that `reset()` runs in
// reverse, so stepping back or closing restores the exact starting look. Nothing here
// loops: a ticker returns false when it is done and the stage stops rendering.
//
// Time comes from `clock` ({ t in ms, held }), which the player drives: it can pause, run faster and jump.
export function createAnimationRunner({ stage, registry, store, gums, cameraRig, appearance, visuals, clock }) {
  const activeCancels = new Set();
  const undo = [];
  let baselineMode = 'pbr';
  let chain = null; // when a movement ends in the middle of a jump, the next one starts from there
  let ended = false; // a movement of this step is over, so its clock cannot simply go back

  // Stops the running animation but leaves its changes in place.
  function stopMotion() {
    for (const cancel of activeCancels) cancel();
    activeCancels.clear();
  }

  // Back to the state before the first step.
  function reset() {
    stopMotion();
    for (let i = undo.length - 1; i >= 0; i--) {
      try { undo[i](); } catch (err) { console.error('Animation cleanup error:', err); }
    }
    undo.length = 0;
    stage.invalidate();
  }

  const preview = () => store.get().preview || {};
  const setPreview = (patch) => {
    const cur = store.get().preview;
    if (cur) store.set({ preview: { ...cur, ...patch } });
  };

  // Pulps share a few materials; give the animated tooth's pulp its own colour.
  function ownPulp(fdi) {
    const obj = registry.pulps.get(+fdi);
    const mesh = obj?.userData?.meshes?.[0];
    if (!mesh) return null;
    const mat = mesh.material.clone();
    obj.userData.matOverride = mat;
    appearance.refresh();
    undo.push(() => { delete obj.userData.matOverride; mat.dispose(); appearance.refresh(); });
    return mat;
  }

  const partOf = (toothObj, role) => toothObj?.children.find((c) => c.userData.role === role);

  // Shows exactly these implant parts and hides the rest: earlier steps are replayed before the
  // current one, so every step says what is there, not only what is still missing.
  function showParts(toothObj, ...roles) {
    for (const o of toothObj.children) {
      if (!['fixture', 'abutment', 'cap'].includes(o.userData.role)) continue;
      const was = o.visible;
      o.visible = roles.includes(o.userData.role);
      undo.push(() => { o.visible = was; });
    }
  }

  // An implant sits inside the jaw: the gum and bone turn to glass so it can be seen.
  function seeInside() {
    const { gumStyle, layers } = store.get();
    if (gumStyle === 'glass' && layers.gums && layers.bone) return;
    const prev = { ...layers };
    store.set({ gumStyle: 'glass', layers: { gums: true, bone: true } });
    undo.push(() => store.set({ gumStyle, layers: prev }));
  }

  // `still`: the same step again from another moment, so the camera stays where it is.
  function runVisual({ visual, treatment, targetFdi, instant = false, still = false }) {
    stopMotion();
    ended = false;

    const toothObj = targetFdi ? registry.teeth.get(+targetFdi) : null;
    const baseMesh = toothObj?.userData?.meshes?.[0];
    const mat = baseMesh?.userData?.natural;
    const cleanups = undo;
    const fly = (id, size) => { if (!instant && !still && id) cameraRig.flyTo(id, 600, size); };
    const front = () => { if (!instant && !still) cameraRig.preset('front', 600); };
    const open = () => { if (!instant && !still) cameraRig.preset('open', 600); };
    const teethOf = () => (treatment?.teeth?.length ? treatment.teeth.map(Number) : [+targetFdi]);

    // Runs onTick(k) over `duration` ms; with `instant` jumps straight to the end.
    const startTicker = (duration, onTick, onComplete) => {
      if (instant) {
        onTick(1, 1);
        if (onComplete) onComplete();
        return;
      }
      const startTime = chain ?? clock.t;
      let remove = null;
      let done = false;
      const tick = () => {
        if (done) return false;
        const raw = Math.min(1, (clock.t - startTime) / duration);
        const k = raw * raw * (3 - 2 * raw); // smoothstep
        onTick(k, raw);
        if (raw >= 1) {
          done = ended = true;
          remove();
          activeCancels.delete(remove);
          chain = startTime + duration;
          if (onComplete) onComplete();
          chain = null;
          return false;
        }
        return !clock.held;
      };
      remove = stage.addTicker(tick);
      activeCancels.add(remove);
      stage.invalidate();
    };

    if (isMouthCare(treatment)) { // each step is a whole picture of its own
      if (instant) return;
      const show = (raw, quick) => { const m = mouthFrame(visual, raw, treatment, store.get().mouth.findings); setPreview({ mouth: m, quick }); if (m.jaw != null) store.set({ jawOpen: m.jaw }); };
      startTicker(LENGTH[visual], (_, raw) => show(raw, true), () => show(1, false));
      return;
    }
    switch (visual) {
      // 1. CARIES & GROOVES
      case 'show_caries': {
        if (toothObj) {
          fly(toothObj?.name);
          if (mat) {
            const origTint = mat.userData.u?.uTint?.value?.clone();
            startTicker(900, (k) => {
              const pulse = Math.sin(k * Math.PI) * 0.45;
              setTint(mat, '#EF4444', pulse);
            }, () => {
              if (origTint) mat.userData.u.uTint.value.copy(origTint);
            });
            cleanups.push(() => {
              if (origTint && mat.userData.u) mat.userData.u.uTint.value.copy(origTint);
            });
          }
        }
        break;
      }

      case 'show_grooves': {
        if (toothObj) {
          fly(toothObj?.name);
          if (mat) {
            const origTint = mat.userData.u?.uTint?.value?.clone();
            startTicker(800, (k) => {
              const pulse = Math.sin(k * Math.PI) * 0.35;
              setTint(mat, '#3B82F6', pulse);
            }, () => {
              if (origTint) mat.userData.u.uTint.value.copy(origTint);
            });
            cleanups.push(() => {
              if (origTint && mat.userData.u) mat.userData.u.uTint.value.copy(origTint);
            });
          }
        }
        break;
      }

      case 'show_defect': {
        if (toothObj) {
          fly(toothObj?.name);
          if (mat) {
            const origTint = mat.userData.u?.uTint?.value?.clone();
            startTicker(800, (k) => {
              const pulse = Math.sin(k * Math.PI) * 0.4;
              setTint(mat, '#F59E0B', pulse);
            }, () => {
              if (origTint) mat.userData.u.uTint.value.copy(origTint);
            });
            cleanups.push(() => {
              if (origTint && mat.userData.u) mat.userData.u.uTint.value.copy(origTint);
            });
          }
        }
        break;
      }

      case 'show_gap': {
        if (toothObj) {
          fly(toothObj?.name);
        } else {
          front();
        }
        break;
      }

      case 'show_shade': {
        front();
        break;
      }

      case 'show_alignment': {
        if (treatment?.type === 'aligners') open(); else front();
        break;
      }

      case 'drill_cavity': {
        if (mat?.userData?.u) {
          fly(toothObj?.name);
          const origCaries = [...mat.userData.u.uSurfCaries.value];
          const origFill = mat.userData.u.uSurfFill.value.map((v) => v.clone());
          startTicker(2200, (k) => {
            for (let i = 0; i < 5; i++) {
              mat.userData.u.uSurfCaries.value[i] = origCaries[i] * (1 - k);
              // Dark excavated hollow
              if (origCaries[i] > 0.1) {
                mat.userData.u.uSurfFill.value[i].set(0.08, 0.05, 0.03, k);
              }
            }
          });
          cleanups.push(() => {
            if (mat.userData.u) {
              for (let i = 0; i < 5; i++) {
                mat.userData.u.uSurfCaries.value[i] = origCaries[i];
                mat.userData.u.uSurfFill.value[i].copy(origFill[i]);
              }
            }
          });
        }
        break;
      }

      case 'fill_material':
      case 'apply_sealant':
      case 'build_up': {
        if (mat?.userData?.u) {
          fly(toothObj?.name);
          const matKey = treatment.material || 'composite';
          const isAmalgam = matKey === 'amalgam';
          const fillCol = isAmalgam ? new THREE.Color(MATERIALS.amalgam.color) : new THREE.Color('#F2EFE8');
          const metal = isAmalgam ? 0.85 : 0;
          const origFill = mat.userData.u.uSurfFill.value.map((v) => v.clone());
          const origMetal = [...mat.userData.u.uSurfMetal.value];
          // the broken edge grows back
          const chip = mat.userData.u.uChip, broken = chip.value;
          if (visual === 'build_up' && broken > 0) {
            startTicker(2200, (k) => { chip.value = broken * (1 - k); });
            cleanups.push(() => { chip.value = broken; });
            break;
          }

          startTicker(2200, (k) => {
            // Apply fill to surfaces (or occlusal if not specified)
            const surfs = treatment.surfaces || ['O'];
            const sMap = { M: 0, O: 1, D: 2, B: 3, L: 4 };
            for (const s of surfs) {
              const idx = sMap[s] ?? 1;
              mat.userData.u.uSurfFill.value[idx].set(fillCol.r, fillCol.g, fillCol.b, k);
              mat.userData.u.uSurfMetal.value[idx] = metal * k;
            }
          });
          cleanups.push(() => {
            if (mat.userData.u) {
              for (let i = 0; i < 5; i++) {
                mat.userData.u.uSurfFill.value[i].copy(origFill[i]);
                mat.userData.u.uSurfMetal.value[i] = origMetal[i];
              }
            }
          });
        }
        break;
      }

      case 'polish': {
        if (mat) {
          const origRough = mat.roughness;
          const origClearcoatRough = mat.clearcoatRoughness;
          startTicker(1400, (k) => {
            const dip = Math.sin(k * Math.PI);
            mat.roughness = THREE.MathUtils.lerp(origRough, 0.02, dip);
            mat.clearcoatRoughness = THREE.MathUtils.lerp(origClearcoatRough, 0.02, dip);
          }, () => {
            mat.roughness = origRough;
            mat.clearcoatRoughness = origClearcoatRough;
          });
          cleanups.push(() => {
            mat.roughness = origRough;
            mat.clearcoatRoughness = origClearcoatRough;
          });
        }
        break;
      }

      // 2. ROOT CANAL TREATMENT (RCT)
      case 'xray_show_pulp': {
        const prevMode = store.get().mode;
        store.set({ mode: 'xray' });
        cleanups.push(() => { store.set({ mode: prevMode }); });
        fly(toothObj?.name);
        const pulpMat = ownPulp(targetFdi);
        if (pulpMat) {
          const origColor = pulpMat.color.clone();
          startTicker(900, (k) => {
            const pulse = Math.sin(k * Math.PI);
            pulpMat.color.setRGB(1.0, 0.23 + 0.5 * (1 - pulse), 0.19);
          }, () => { pulpMat.color.copy(origColor); });
        }
        break;
      }

      case 'access_opening': {
        if (mat?.userData?.u) {
          fly(toothObj.name);
          const origFill = mat.userData.u.uSurfFill.value[1].clone();
          startTicker(1600, (k) => {
            // Small dark circle on O
            mat.userData.u.uSurfFill.value[1].set(0.05, 0.03, 0.02, k);
          });
          cleanups.push(() => mat.userData.u.uSurfFill.value[1].copy(origFill));
        }
        break;
      }

      case 'clean_canals':
      case 'fill_canals': {
        const prevMode = store.get().mode;
        if (prevMode !== 'xray') {
          store.set({ mode: 'xray' });
          cleanups.push(() => { store.set({ mode: prevMode }); });
        }
        const pulpMat = ownPulp(targetFdi);
        if (pulpMat) {
          const from = visual === 'clean_canals' ? pulpMat.color.clone() : new THREE.Color('#FCE7F3');
          const to = visual === 'clean_canals' ? new THREE.Color('#FCE7F3') : new THREE.Color(MATERIALS.guttaPercha.color);
          startTicker(2400, (k) => { pulpMat.color.lerpColors(from, to, k); });
        }
        break;
      }

      case 'close_access': {
        if (mat?.userData?.u) {
          // Back to the plain tooth so the closed opening can be seen.
          const prevMode = store.get().mode;
          if (prevMode !== baselineMode) {
            store.set({ mode: baselineMode });
            cleanups.push(() => { store.set({ mode: prevMode }); });
          }
          const origFill = mat.userData.u.uSurfFill.value[1].clone();
          startTicker(1600, (k) => {
            mat.userData.u.uSurfFill.value[1].set(0.95, 0.93, 0.90, k);
          });
          cleanups.push(() => mat.userData.u.uSurfFill.value[1].copy(origFill));
        }
        break;
      }

      // 3. CROWN & VENEER
      case 'prep_crown':
      case 'prep_veneer': {
        const amount = visual === 'prep_veneer' ? 0.7 : 1;
        const all = teethOf();
        const list = treatment?.type === 'bridge' && all.length >= 2 ? [all[0], all[all.length - 1]] : [+targetFdi];
        fly(toothObj?.name);
        const meshes = [];
        for (const f of list) {
          const m = registry.teeth.get(f)?.userData?.meshes?.[0]?.userData?.natural;
          if (!m?.userData?.u) continue;
          const origPrep = m.userData.u.uPrep.value;
          meshes.push(m);
          cleanups.push(() => { m.userData.u.uPrep.value = origPrep; });
        }
        startTicker(2200, (k) => {
          for (const m of meshes) m.userData.u.uPrep.value = k * amount;
        });
        break;
      }

      case 'scan_flash': {
        if (mat) {
          fly(toothObj.name);
          const origTint = mat.userData.u?.uTint?.value?.clone();
          startTicker(1600, (k) => {
            const flash = Math.sin(k * Math.PI) * 0.85;
            setTint(mat, '#FFFFFF', flash);
          }, () => {
            if (origTint) mat.userData.u.uTint.value.copy(origTint);
          });
          cleanups.push(() => {
            if (origTint && mat.userData.u) mat.userData.u.uTint.value.copy(origTint);
          });
        }
        break;
      }

      case 'seat_crown':
      case 'seat_veneer':
      case 'seat_bridge': {
        // The player puts the finished work in place first (preview); here the caps slide on.
        if (treatment?.type === 'implant') { seeInside(); showParts(toothObj, 'fixture', 'abutment', 'cap'); }
        fly(toothObj?.name);
        const caps = [];
        for (const f of (visual === 'seat_bridge' ? teethOf() : [+targetFdi])) {
          const obj = registry.teeth.get(f);
          const cap = partOf(obj, 'cap');
          if (!cap) continue;
          const origY = cap.position.y;
          cap.position.y = origY + 9.0;
          caps.push({ cap, origY });
          cleanups.push(() => { cap.position.y = origY; });
        }
        startTicker(1800, (k) => {
          for (const { cap, origY } of caps) cap.position.y = THREE.MathUtils.lerp(origY + 9.0, origY, k);
        }, () => {
          for (const { cap, origY } of caps) cap.position.y = origY;
        });
        break;
      }

      // 4. EXTRACTION
      case 'loosen_tooth': {
        if (toothObj) {
          fly(toothObj.name);
          const origRot = toothObj.quaternion.clone();
          const axis = new THREE.Vector3(0, 0, 1);
          const qWobble = new THREE.Quaternion();
          startTicker(1800, (k) => {
            const angle = Math.sin(k * Math.PI * 4) * 0.06 * (1 - k);
            qWobble.setFromAxisAngle(axis, angle);
            toothObj.quaternion.copy(origRot).multiply(qWobble);
          }, () => { toothObj.quaternion.copy(origRot); });
          cleanups.push(() => { toothObj.quaternion.copy(origRot); });
        }
        break;
      }

      case 'lift_tooth': {
        if (toothObj) {
          fly(toothObj.name);
          const coronal = new THREE.Vector3(...toothObj.userData.part.frame.coronal);
          const origPos = toothObj.position.clone();
          const origVis = toothObj.visible;
          const origOpac = mat?.opacity ?? 1;
          const origTransp = mat?.transparent ?? false;
          if (mat) { mat.transparent = true; mat.needsUpdate = true; }
          startTicker(1800, (k) => {
            toothObj.position.copy(origPos).addScaledVector(coronal, 14.0 * k);
            if (mat) mat.opacity = 1.0 - k;
          });
          cleanups.push(() => {
            toothObj.position.copy(origPos);
            toothObj.visible = origVis;
            if (mat) {
              mat.opacity = origOpac;
              mat.transparent = origTransp;
              mat.needsUpdate = true;
            }
          });
        }
        break;
      }

      // The socket closing is the preview state itself (the tooth is gone, the gum rebuilds).
      case 'heal_socket': {
        fly(toothObj?.name);
        break;
      }

      // 5. IMPLANT
      case 'place_fixture': {
        const fixture = partOf(toothObj, 'fixture');
        if (!fixture) break;
        seeInside();
        fly(toothObj.name);
        showParts(toothObj, 'fixture');
        const endY = fixture.position.y;
        startTicker(1800, (k) => {
          fixture.position.y = endY + 15 * (1 - k);
          fixture.rotation.y = (1 - k) * Math.PI * 10;
        });
        cleanups.push(() => { fixture.position.y = endY; fixture.rotation.y = 0; });
        break;
      }

      case 'osseointegrate': {
        const fixture = partOf(toothObj, 'fixture');
        if (!fixture) break;
        seeInside();
        fly(toothObj.name);
        showParts(toothObj, 'fixture');
        // New bone closes in on the screw, all around it.
        const bone = new THREE.Mesh(fixture.geometry, new THREE.MeshStandardMaterial({ color: '#E9D3A4', roughness: 0.9, transparent: true, depthWrite: false }));
        bone.userData.isTreatmentVisual = true;
        bone.userData.sharedGeom = true;
        bone.position.copy(fixture.position);
        toothObj.add(bone);
        startTicker(2200, (k) => {
          const wide = 2.5 - 1.25 * k;
          bone.scale.set(wide, 1.02, wide);
          bone.material.opacity = 0.5 * Math.min(1, k * 2);
        });
        cleanups.push(() => { bone.removeFromParent(); bone.material.dispose(); });
        break;
      }

      case 'place_abutment': {
        const abutment = partOf(toothObj, 'abutment');
        if (!abutment) break;
        seeInside();
        fly(toothObj.name);
        showParts(toothObj, 'fixture', 'abutment');
        const endY = abutment.position.y;
        startTicker(1100, (k) => { abutment.position.y = endY + 9 * (1 - k); });
        cleanups.push(() => { abutment.position.y = endY; });
        break;
      }

      // 6. GUMS. As with braces, the whole step is in `preview` (see gumCare.js and gumVisuals.js).
      case 'show_gums':
      case 'gum_healthy': {
        if (!instant) front();
        break;
      }

      case 'probe_pocket': {
        if (instant) break;
        seeInside();
        const at = focusTooth(store.get(), treatment);
        // the probe of a lower tooth stands where the upper teeth are: the mouth has to be open
        if (archOfFdi(at) === 'lower') { const { jawOpen } = store.get(); cleanups.push(() => store.set({ jawOpen })); store.set({ jawOpen: 0.8 }); }
        fly(`tooth_${at}`);
        startTicker(2200, (k) => setPreview({ probe: k, quick: true }), () => setPreview({ probe: 1, quick: false }));
        break;
      }

      case 'clean_above': case 'clean_below': case 'flap_clean': case 'smooth_root': {
        if (instant) break;
        if (visual === 'clean_below' || visual === 'smooth_root') seeInside();
        front();
        const cleans = visual !== 'smooth_root';
        startTicker(9000, (_, raw) => setPreview({ tool: raw, ...(cleans ? { clean: raw } : {}), quick: true }),
          () => setPreview({ tool: null, clean: 1, quick: false }));
        break;
      }

      case 'gums_heal': {
        if (instant) break;
        front();
        startTicker(3000, (k) => setPreview({ heal: k, ...(treatment.type === 'flapSurgery' ? { stitch: Math.max(0, 1 - 2.5 * k) } : {}), gumMoves: true, quick: true }),
          () => setPreview({ heal: 1, stitch: 0, gumMoves: false, quick: false }));
        break;
      }

      case 'flap_open': {
        if (instant) break;
        front();
        startTicker(2600, (k) => setPreview({ open: FLAP * k, gumMoves: true, quick: true }), () => setPreview({ open: FLAP, gumMoves: false, quick: false }));
        break;
      }

      case 'flap_close': {
        if (instant) break;
        front();
        startTicker(2200, (k) => setPreview({ open: FLAP * (1 - k), gumMoves: true, quick: true }), () => {
          setPreview({ open: 0, gumMoves: false, quick: false });
          startTicker(1800, (k) => setPreview({ stitch: k, quick: true }), () => setPreview({ stitch: 1, quick: false }));
        });
        break;
      }

      case 'show_root': {
        fly(`tooth_${focusTooth(store.get(), treatment)}`, 0.6);
        break;
      }

      case 'take_graft': {
        if (instant) break;
        const { jawOpen, layers } = store.get();
        cleanups.push(() => store.set({ jawOpen, layers: { lower: layers.lower } }));
        store.set({ layers: { lower: false } });
        cameraRig.preset('palate', 700);
        startTicker(2600, (k, raw) => setPreview({ take: Math.max(0, (raw - 0.35) / 0.65) ** 2, quick: true }), () => setPreview({ take: 1, quick: false }));
        break;
      }

      case 'place_graft': {
        if (instant) break;
        fly(`tooth_${focusTooth(store.get(), treatment)}`, 0.6);
        startTicker(1800, (k) => setPreview({ graft: k, quick: true }),
          () => startTicker(1400, (k) => setPreview({ stitch: k, quick: true }), () => setPreview({ graft: 1, stitch: 1, quick: false })));
        break;
      }

      case 'graft_heals': {
        if (instant) break;
        fly(`tooth_${focusTooth(store.get(), treatment)}`, 0.6);
        startTicker(3200, (k) => setPreview({ heal: k, stitch: Math.max(0, 1 - 2.5 * k), gumMoves: true, quick: true }),
          () => setPreview({ heal: 1, stitch: 0, graft: null, gumMoves: false, quick: false }));
        break;
      }

      // The gum disease guide: one stage grows into the next.
      case 'gum_plaque': case 'gum_swollen': case 'gum_pocket': case 'gum_bone': {
        const n = ['gum_healthy', 'gum_plaque', 'gum_swollen', 'gum_pocket', 'gum_bone'].indexOf(visual);
        if (instant) break;
        if (n >= 3) seeInside();
        front();
        startTicker(3000, (k) => setPreview({ sick: stageBetween(n - 1, n, k), gumMoves: true, quick: true }), () => setPreview({ sick: GUM_STAGES[n], gumMoves: false, quick: false }));
        break;
      }

      case 'gum_loose': {
        if (instant) break;
        seeInside();
        front();
        startTicker(3600, (_, raw) => setPreview({ wobble: 5 * Math.sin(raw * Math.PI * 8) * (1 - raw * 0.4), quick: true }), () => setPreview({ wobble: 6, quick: false }));
        break;
      }

      case 'whiten': {
        front();
        const orig = new Map();
        const target = new THREE.Color(SHADES.BL1);
        for (const [f, o] of registry.teeth) {
          const m = o.userData.meshes[0]?.userData?.natural;
          if (m?.userData?.u?.uShade) orig.set(f, m.userData.u.uShade.value.clone());
        }
        const shade = (f) => registry.teeth.get(f)?.userData.meshes[0]?.userData?.natural?.userData?.u?.uShade;
        startTicker(2600, (k) => { for (const [f, col] of orig) shade(f)?.value.lerpColors(col, target, k); });
        cleanups.push(() => { for (const [f, col] of orig) shade(f)?.value.copy(col); });
        break;
      }

      // 7. BRACES AND ALIGNERS. The whole step is in `preview` (see effective.js), and the player
      // starts each step from its own preview, so there is nothing to replay or undo.
      // `quick` frames move teeth, wire and tray without rebuilding them.
      case 'show_alignment': {
        front();
        break;
      }

      // Gel goes on every tooth and stays in view; the next step starts by washing it off.
      case 'prep_teeth': {
        if (instant) break;
        front();
        startTicker(3200, (_, raw) => setPreview({ gel: raw, quick: true }), () => setPreview({ gel: 1, quick: false }));
        break;
      }

      // One bracket after the other; the blue light hardens the glue as soon as each one sits.
      case 'bond_brackets': {
        if (instant) break;
        front();
        const lit = [...registry.teeth].filter(([f]) => inAppliance(f) && orthoCovers(treatment, archOfFdi(f))).map(([f, o]) => ({ m: o.userData.meshes[0].userData.natural, n: f % 10 })).filter((o) => o.m?.userData.u);
        const glow = (put) => { for (const o of lit) setTint(o.m, '#3BA2FF', 0.75 * Math.sin(Math.PI * THREE.MathUtils.clamp((put * 9 - o.n - 0.95) / 0.95, 0, 1))); };
        const dim = () => { glow(0); appearance.refresh(); }; // back to the colour of the mode
        startTicker(900, (k) => setPreview({ gel: 1, rinse: k, quick: true }), () => {
          startTicker(6000, (_, raw) => { setPreview({ gel: 0, rinse: 0, put: raw, quick: true }); glow(raw); }, () => { setPreview({ put: 1, quick: false }); dim(); });
        });
        cleanups.push(dim);
        break;
      }

      case 'place_wire': {
        if (instant) break;
        front();
        startTicker(2600, (k) => setPreview({ wire: k, quick: true }), () => setPreview({ wire: 1, quick: false }));
        break;
      }

      case 'add_ties': {
        if (instant) break;
        front();
        startTicker(4200, (_, raw) => setPreview({ tie: raw, quick: true }), () => setPreview({ tie: 1, quick: false }));
        break;
      }

      case 'remove_braces': {
        if (instant) break;
        front();
        startTicker(3600, (_, raw) => setPreview({ tie: Math.max(0, 1 - raw * 3), wire: THREE.MathUtils.clamp(2 - raw * 3, 0, 1), put: raw > 2 / 3 ? Math.min(0.99, 3 - raw * 3) : 1, quick: true }),
          () => setPreview({ tie: 0, wire: 0, put: 0, quick: false }));
        break;
      }

      case 'place_retainer': {
        if (instant) break;
        open();
        startTicker(2000, (k) => setPreview({ lift: 1 - k, quick: true }), () => setPreview({ lift: 0, quick: false }));
        break;
      }

      case 'place_buttons': {
        if (instant) break;
        front();
        startTicker(2600, (_, raw) => setPreview({ buttons: raw, quick: true }), () => setPreview({ buttons: 1, quick: false }));
        break;
      }

      case 'align_teeth': {
        if (instant) break;
        front();
        startTicker(4200, (k) => setPreview({ progress: k, quick: true }), () => setPreview({ progress: 1, quick: false }));
        break;
      }

      // A band of light passes over the teeth from one side to the other, as the scanner does.
      case 'scan_arch': {
        if (instant) break;
        open();
        const lit = [...registry.teeth.values()].filter((o) => !treatment.arches?.length || treatment.arches.includes(o.userData.part.arch))
          .map((o) => ({ u: o.userData.meshes[0].userData.natural, x: o.userData.part.position[0] })).filter((o) => o.u?.userData.u);
        // what the light has passed keeps a faint colour: scanned
        const paint = (at) => { for (const o of lit) setTint(o.u, '#7DD3FC', Math.max(o.x < at ? 0.3 : 0, (1 - Math.abs(o.x - at) / 9) * 0.75)); };
        startTicker(2200, (_, raw) => paint(-45 + 90 * raw));
        cleanups.push(() => appearance.refresh());
        break;
      }

      case 'place_aligner': {
        if (instant) break;
        open();
        startTicker(2000, (k) => setPreview({ lift: 1 - k, quick: true }), () => setPreview({ lift: 0, quick: false }));
        break;
      }

      case 'aligner_moves': {
        if (instant) break;
        open();
        // Tray n is made for the next small move: the teeth go to it, it comes off, tray n + 1 goes on.
        const MOVE = 1, SWAP = 1.1, turn = MOVE + SWAP, total = TRAYS * turn - SWAP;
        const ease = (x) => x * x * (3 - 2 * x);
        startTicker(total * 900, (_, raw) => {
          const at = raw * total, n = Math.min(TRAYS - 1, Math.floor(at / turn)), x = at - n * turn;
          const swap = Math.max(0, (x - MOVE) / SWAP);
          setPreview({
            progress: (n + ease(Math.min(1, x / MOVE))) / TRAYS,
            tray: Math.min(1, (n + (swap > 0.5 ? 2 : 1)) / TRAYS),
            lift: ease(swap < 0.5 ? swap * 2 : 2 - swap * 2),
            quick: true,
          });
        }, () => setPreview({ progress: 1, tray: 1, lift: 0, quick: false }));
        break;
      }

      case 'remove_aligner': {
        if (instant) break;
        open();
        startTicker(1600, (k) => setPreview({ lift: k, quick: true }), () => {
          setPreview({ tray: null, lift: 0, quick: false });
          if (preview().buttons !== 0) startTicker(1400, (_, raw) => setPreview({ buttons: 1 - raw, quick: true }), () => setPreview({ buttons: 0, quick: false }));
        });
        break;
      }

      default: {
        if (toothObj) fly(toothObj?.name);
        break;
      }
    }
  }

  return { runVisual, reset, stopMotion, setBaselineMode(m) { baselineMode = m; }, get ended() { return ended; }, get busy() { return activeCancels.size > 0; } };
}


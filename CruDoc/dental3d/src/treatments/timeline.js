// Moves the mouth from one visit to another: teeth, colours, wires and gums go along.
import * as THREE from 'three';
import { SHADES } from '../data/treatments.js';
import { effectiveTooth } from '../treatments/effective.js';
import { poseOf } from '../engine/shape.js';

export function createTimeline({ store, actions, registry, stage, gums, explode, visuals, applyShape }) {
  const timeline = {
    isAnimating: false,
    animateToVisit,
    snapToVisit,
  };

  let activeTicker = null;

  function snapToVisit(targetVisit) {
    if (activeTicker) {
      stage.removeTicker(activeTicker);
      activeTicker = null;
    }
    timeline.isAnimating = false;
    actions.applyStateSnapshot({ currentVisit: targetVisit });
  }

  // 500 ms smooth transition between visits
  function animateToVisit(targetVisit) {
    const s = store.get();
    if (s.currentVisit === targetVisit && !activeTicker) return;

    // Snapshot start values
    const startData = new Map();
    for (const [fdi, obj] of registry.teeth) {
      const mat = obj.userData.meshes[0]?.userData?.natural;
      startData.set(fdi, {
        p: obj.userData.rest.p.clone(),
        q: obj.userData.rest.q.clone(),
        shade: mat?.userData?.u?.uShade?.value?.clone() || null,
      });
    }

    timeline.isAnimating = true;
    // Set target state in store so effectiveTooth calculates target
    actions.applyStateSnapshot({ currentVisit: targetVisit });
    const nextState = store.get();
    const profile = nextState.profile || { baseShade: 'A2' };

    // Calculate target transforms and shades
    const targetData = new Map();
    for (const [fdi, obj] of registry.teeth) {
      const part = obj.userData.part;
      const t = effectiveTooth(nextState, fdi);
      if (!t) continue;

      const { p, q } = poseOf(part, t, profile);

      const shadeKey = t.shade ?? profile.baseShade ?? 'A2';
      const hex = SHADES[shadeKey] || (/^#[0-9a-f]{6}$/i.test(shadeKey) ? shadeKey : SHADES.A2);
      const shadeCol = new THREE.Color(hex);

      targetData.set(fdi, {
        p,
        q,
        shade: shadeCol,
        scale: t.scale || { w: 1, h: 1 },
      });
    }

    if (activeTicker) {
      stage.removeTicker(activeTicker);
      activeTicker = null;
    }

    const startTime = performance.now();
    const duration = 500;

    const tick = () => {
      const elapsed = performance.now() - startTime;
      const rawProgress = Math.min(1, elapsed / duration);
      // Smoothstep easing
      const k = rawProgress * rawProgress * (3 - 2 * rawProgress);

      for (const [fdi, obj] of registry.teeth) {
        const start = startData.get(fdi);
        const target = targetData.get(fdi);
        if (!start || !target) continue;

        obj.userData.rest.p.lerpVectors(start.p, target.p, k);
        obj.userData.rest.q.slerpQuaternions(start.q, target.q, k);
        obj.position.copy(obj.userData.rest.p);
        obj.quaternion.copy(obj.userData.rest.q);

        const mat = obj.userData.meshes[0]?.userData?.natural;
        if (mat?.userData?.u?.uShade && start.shade && target.shade) {
          mat.userData.u.uShade.value.lerpColors(start.shade, target.shade, k);
        }
      }

      explode.apply();
      visuals?.follow(); // wire and trays go along
      stage.invalidate();

      if (rawProgress >= 1) {
        stage.removeTicker(tick);
        activeTicker = null;
        timeline.isAnimating = false;

        for (const [fdi, obj] of registry.teeth) {
          const target = targetData.get(fdi);
          if (target) {
            obj.userData.rest.p.copy(target.p);
            obj.userData.rest.q.copy(target.q);
            obj.position.copy(target.p);
            obj.quaternion.copy(target.q);
            obj.scale.set(target.scale.w ?? 1, target.scale.h ?? 1, target.scale.w ?? 1);
          }
        }
        if (applyShape) applyShape(registry, store, explode, gums);
        else gums.rebuildAll();
        visuals?.rebuild();
        explode.apply();
        stage.invalidate();
        return false;
      }
      return true;
    };

    activeTicker = tick;
    stage.addTicker(tick);
  }

  return timeline;
}

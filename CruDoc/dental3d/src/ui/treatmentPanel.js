import { h } from './dom.js';
import { CONDITIONS, TREATMENTS, MATERIALS, STATUS_COLORS, SURFACES } from '../data/treatments.js';
import { archOfFdi, effectiveTooth } from '../treatments/effective.js';

// Work on a whole jaw: offered on any tooth, and in the "Whole mouth" list when no tooth is picked.
const JAW_TREATMENTS = ['braces', 'aligners', 'scaling', 'deepClean', 'flapSurgery'];
const JAWS = [['both', 'Both jaws', ['upper', 'lower']], ['upper', 'Upper jaw', ['upper']], ['lower', 'Lower jaw', ['lower']]];

export function createTreatmentPanel({ store, actions, registry, player }) {
  const el = h('div', { id: 'treatment-panel', class: 'treatment-panel' });
  let isAdding = false;
  let lastId = null;

  function sync(s) {
    const id = s.selectedId;
    const part = id ? registry.parts.get(id) : null;
    if (id !== lastId) { isAdding = false; lastId = id; }
    if (part && (part.kind !== 'tooth' || !part.fdi)) {
      el.replaceChildren();
      el.hidden = true;
      return;
    }
    el.hidden = false;
    el.replaceChildren();

    const fdi = part?.fdi ?? null; // null: nothing picked, so the whole mouth
    const arch = fdi ? archOfFdi(fdi) : null;
    const toothEff = fdi ? effectiveTooth(s, fdi) || s.teeth[fdi] || {} : {};

    // 1. Conditions on this tooth
    const activeConditions = [];

    // Explicit conditions from tooth state
    if (Array.isArray(toothEff.conditions)) {
      for (const c of toothEff.conditions) {
        if (!c) continue;
        const info = CONDITIONS.find((x) => x.id === c.type) || { label: c.type, patientText: '' };
        let title = info.label;
        if (c.type === 'caries') {
          const surfs = (Array.isArray(c.surfaces) && c.surfaces.length) ? c.surfaces : ['O'];
          const surfLabels = surfs.map((srf) => {
            if (srf === 'O') return 'biting surface';
            if (srf === 'M') return 'front side';
            if (srf === 'D') return 'back side';
            if (srf === 'B') return 'cheek side';
            if (srf === 'L') return 'tongue side';
            return srf;
          });
          title = `Decay on ${surfLabels.join(', ')} (${surfs.join('')})`;
        }
        activeConditions.push({
          title,
          desc: info.patientText || '',
        });
      }
    }

    // Numeric conditions
    if (toothEff.pocket >= 4) {
      activeConditions.push({
        title: `Gum pocket ${toothEff.pocket} mm`,
        desc: 'The gum has let go of the tooth and left a deep space. Up to 3 mm is healthy.',
      });
    }
    if (toothEff.bleeding > 0) {
      activeConditions.push({
        title: 'Bleeding gum',
        desc: 'The gum bleeds when it is touched. It is irritated by germs.',
      });
    }
    if (toothEff.pus) {
      activeConditions.push({
        title: 'Pus from the gum',
        desc: 'There is an infection in the space beside the tooth.',
      });
    }
    if (toothEff.loose > 0) {
      activeConditions.push({
        title: toothEff.loose >= 3 ? 'Very loose tooth' : toothEff.loose >= 2 ? 'Loose tooth' : 'Slightly loose tooth',
        desc: 'The bone and gum hold this tooth less firmly.',
      });
    }
    if (toothEff.furcation > 0) {
      activeConditions.push({
        title: 'Bone loss between the roots',
        desc: 'The place where the roots divide is no longer filled with bone, so germs collect there.',
      });
    }
    if (toothEff.recession > 0) {
      activeConditions.push({
        title: `${toothEff.recession} mm gum recession`,
        desc: 'The gum has pulled back, exposing part of the root.',
      });
    }
    if (toothEff.calculus > 0) {
      activeConditions.push({
        title: 'Tartar near the gum line',
        desc: 'Hardened deposits have built up and irritate the gum.',
      });
    }
    if (toothEff.inflammation > 0 && !(toothEff.bleeding > 0)) {
      activeConditions.push({
        title: 'Swollen gum',
        desc: 'The gum around this tooth is red and inflamed.',
      });
    }
    if (toothEff.boneLoss > 0) {
      activeConditions.push({
        title: `${toothEff.boneLoss} mm bone loss`,
        desc: 'Bone supporting the tooth has receded under the gum.',
      });
    }
    if (toothEff.wear > 0) {
      activeConditions.push({
        title: `${toothEff.wear} mm worn biting edge`,
        desc: 'The biting edge has worn down from grinding or chewing.',
      });
    }
    if (toothEff.chip > 0) {
      activeConditions.push({
        title: 'Chipped tooth edge',
        desc: 'A piece of the enamel has chipped off.',
      });
    }

    if (activeConditions.length > 0) {
      el.append(h('div', { class: 'treat-section-title' }, 'Conditions'));
      for (const cond of activeConditions) {
        const card = h('div', { class: 'treat-card' },
          h('div', { class: 'treat-card-title' }, cond.title),
          cond.desc ? h('div', { class: 'treat-card-desc' }, cond.desc) : null
        );
        el.append(card);
      }
    }

    // 2. Treatments on this tooth
    const allTreatments = Array.isArray(s.treatments) ? s.treatments : [];
    const toothTreatments = allTreatments.filter((tr) => {
      if (!tr) return false;
      if (!fdi) return Array.isArray(tr.arches) && tr.arches.length > 0;
      if (Array.isArray(tr.teeth) && tr.teeth.map(Number).includes(fdi)) return true;
      if (Array.isArray(tr.arches) && tr.arches.includes(arch)) return true;
      return false;
    });

    if (toothTreatments.length > 0) {
      el.append(h('div', { class: 'treat-section-title' }, fdi ? 'Treatments' : 'Whole mouth'));
      for (const tr of toothTreatments) {
        const info = TREATMENTS.find((x) => x.id === tr.type) || { label: tr.type };
        const mat = tr.material ? (MATERIALS[tr.material]?.label || tr.material) : '';
        const surfs = tr.surfaces?.length ? ` (${tr.surfaces.join('')})` : '';
        const jaw = tr.arches?.length ? JAWS.find((j) => j[2].length === tr.arches.length && j[2].every((a) => tr.arches.includes(a)))?.[1] : '';
        const visitTxt = tr.visit ? `Visit ${tr.visit}` : 'Visit 1';

        const statusColor = STATUS_COLORS[tr.status || 'planned'] || '#CBD5E1';
        const statusBtn = h('button', {
          type: 'button',
          class: 'chip',
          title: 'Cycle status',
          onclick: () => {
            const nextStatus = tr.status === 'planned' ? 'inProgress' : tr.status === 'inProgress' ? 'completed' : 'planned';
            const updated = allTreatments.map((x) => (x.id === tr.id ? { ...x, status: nextStatus } : x));
            actions.applyStateSnapshot({ treatments: updated });
          },
        }, h('span', { class: 'dot', style: `background:${statusColor}` }), tr.status || 'planned');

        const showBtn = h('button', {
          type: 'button',
          class: 'pill-btn treat-show-btn',
          title: 'Step-by-step explainer',
          onclick: () => {
            if (player) player.play(tr.id);
            else actions.playExplainer?.(tr.id);
          },
        }, 'Show me how');

        const rmBtn = tr.origin === 'viewer' ? h('button', {
          type: 'button',
          class: 'treat-rm-btn',
          title: 'Remove treatment',
          onclick: () => {
            const remaining = allTreatments.filter((x) => x.id !== tr.id);
            actions.applyStateSnapshot({ treatments: remaining });
          },
        }, 'Remove') : null;

        const card = h('div', { class: 'treat-card' },
          h('div', { class: 'treat-card-hdr' },
            h('span', { class: 'treat-card-title' }, `${info.label}${surfs}`),
            statusBtn
          ),
          h('div', { class: 'treat-meta-row' },
            h('span', { class: 'treat-meta' }, [jaw, mat, visitTxt].filter(Boolean).join(' · ')),
            h('div', { class: 'treat-actions-row' }, showBtn, rmBtn)
          )
        );
        el.append(card);
      }
    }

    // 3. Add treatment button & form
    const interactiveActions = [...(part ? [...(part.interactiveActions || ['filling', 'crown', 'rct', 'extraction', 'implant']), 'gumGraft'] : []), ...JAW_TREATMENTS];
    if (!isAdding) {
      const addBtn = h('button', {
        type: 'button',
        class: 'pill-btn wide treat-add-btn',
        onclick: () => { isAdding = true; sync(store.get()); },
      }, fdi ? '+ Add treatment' : '+ Add braces, aligners or gum care');
      el.append(addBtn);
      if (!fdi || toothEff.inflammation > 0 || toothEff.pocket >= 4 || toothEff.boneLoss > 0) {
        el.append(h('button', { type: 'button', class: 'pill-btn wide', onclick: () => player.play('learn:gumDisease') }, 'How gum disease grows'));
      }
    } else {
      let selectedType = interactiveActions[0] || 'filling';
      const selectedSurfs = new Set(['O']);
      let selectedMaterial = '';
      let selectedVisit = 1;
      let selectedJaw = 'both';

      const typeSelect = h('select', {
        'aria-label': 'Treatment type',
        onchange: () => {
          selectedType = typeSelect.value;
          renderFormDetails();
        },
      }, interactiveActions.map((act) => {
        const tInfo = TREATMENTS.find((x) => x.id === act);
        return h('option', { value: act }, tInfo?.label || act);
      }));

      const formDetails = h('div', { class: 'treat-form-details' });

      function renderFormDetails() {
        formDetails.replaceChildren();
        const tInfo = TREATMENTS.find((x) => x.id === selectedType);

        if (JAW_TREATMENTS.includes(selectedType)) {
          const jawSelect = h('select', { 'aria-label': 'Jaw', onchange: () => { selectedJaw = jawSelect.value; } },
            JAWS.map(([k, label]) => h('option', { value: k }, label)));
          jawSelect.value = selectedJaw;
          formDetails.append(h('div', { class: 'match-lbl' }, 'Jaw'), jawSelect);
        }

        // Surfaces for fillings
        if (tInfo?.needsSurfaces || selectedType === 'filling') {
          const chips = SURFACES.map((srf) => {
            const sc = h('button', {
              type: 'button',
              class: 'surf-chip' + (selectedSurfs.has(srf) ? ' on' : ''),
              onclick: () => {
                if (selectedSurfs.has(srf)) selectedSurfs.delete(srf);
                else selectedSurfs.add(srf);
                sc.classList.toggle('on', selectedSurfs.has(srf));
              },
            }, srf);
            return sc;
          });
          formDetails.append(
            h('div', { class: 'match-lbl' }, 'Surfaces'),
            h('div', { class: 'surf-chips' }, chips)
          );
        }

        // Materials
        if (tInfo?.materials && tInfo.materials.length) {
          selectedMaterial = tInfo.materials[0];
          const matSelect = h('select', {
            'aria-label': 'Material',
            onchange: () => { selectedMaterial = matSelect.value; },
          }, tInfo.materials.map((m) => {
            const mInfo = MATERIALS[m];
            return h('option', { value: m }, mInfo?.label || m);
          }));
          formDetails.append(
            h('div', { class: 'match-lbl' }, JAW_TREATMENTS.includes(selectedType) ? 'Type' : 'Material'),
            matSelect
          );
        } else {
          selectedMaterial = '';
        }

        // Visit
        const visits = (s.visits || []).filter((v) => !v?.auto);
        selectedVisit = 1;
        const visitCount = Math.max(1, visits.length);
        const visitOptions = Array.from({ length: visitCount }, (_, i) => i + 1).map((vNum) => {
          const vObj = visits[vNum - 1];
          const vLabel = typeof vObj === 'string' ? vObj : (vObj?.label || `Visit ${vNum}`);
          return h('option', { value: vNum }, vLabel);
        });
        const visitSelect = h('select', {
          'aria-label': 'Visit',
          onchange: () => { selectedVisit = +visitSelect.value; },
        }, visitOptions);
        formDetails.append(
          h('div', { class: 'match-lbl' }, 'Visit'),
          visitSelect
        );
      }

      renderFormDetails();

      const saveBtn = h('button', {
        type: 'button',
        class: 'pill-btn on',
        onclick: () => {
          const newTr = {
            id: `viewer_${Date.now()}_${Math.random().toString(36).slice(2, 6)}`,
            type: selectedType,
            ...(JAW_TREATMENTS.includes(selectedType) ? { teeth: [], arches: JAWS.find((j) => j[0] === selectedJaw)[2] } : { teeth: [fdi] }),
            status: 'planned',
            visit: selectedVisit,
            origin: 'viewer',
          };
          if (selectedType === 'filling' || TREATMENTS.find((x) => x.id === selectedType)?.needsSurfaces) {
            newTr.surfaces = Array.from(selectedSurfs);
          }
          if (selectedMaterial) {
            newTr.material = selectedMaterial;
          }
          isAdding = false;
          actions.applyStateSnapshot({ treatments: [...allTreatments, newTr] });
        },
      }, 'Save');

      const cancelBtn = h('button', {
        type: 'button',
        class: 'pill-btn',
        onclick: () => { isAdding = false; sync(store.get()); },
      }, 'Cancel');

      const form = h('div', { class: 'treat-form' },
        h('div', { class: 'match-lbl' }, 'Treatment type'),
        typeSelect,
        formDetails,
        h('div', { class: 'seg match-seg' }, saveBtn, cancelBtn)
      );
      el.append(form);
    }
  }

  return { el, sync };
}

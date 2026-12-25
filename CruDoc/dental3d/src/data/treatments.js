// Treatment and condition catalogue. Text is written for the patient:
// short, plain words. Each step is one beat of the explainer animation.
// `visual` names the animation the viewer plays for that step
// (implemented in src/treatments/).

export const SURFACES = ['M', 'O', 'D', 'B', 'L']; // mesial, occlusal/incisal, distal, buccal/labial, lingual/palatal

export const SHADES = {
  // VITA-style shade -> sRGB hex of the enamel body colour
  BL1: '#F6F4EC', BL3: '#F2EEE2', A1: '#EFE7D3', A2: '#E9DEC4', A3: '#E2D2B0', A35: '#DAC69E',
  A4: '#CFB688', B2: '#E8DFC0', C2: '#D6CDB4', C3: '#C9BE9F', D3: '#D2C4A8',
  STAIN_YELLOW: '#D9B25A', STAIN_BROWN: '#9C6B3A', NONVITAL_GREY: '#A39C8C',
};

export const MATERIALS = {
  composite: { label: 'Tooth-coloured (composite)', color: null /* matches tooth shade */, roughness: 0.35, metalness: 0 },
  amalgam: { label: 'Silver (amalgam)', color: '#8E9196', roughness: 0.45, metalness: 0.85 },
  gic: { label: 'Glass ionomer', color: '#E6E0CC', roughness: 0.6, metalness: 0 },
  zirconia: { label: 'Zirconia', color: '#F1EDE2', roughness: 0.18, metalness: 0 },
  emax: { label: 'Ceramic (E-max)', color: '#EFE8D6', roughness: 0.12, metalness: 0, transmission: 0.15 },
  pfm: { label: 'Porcelain on metal (PFM)', color: '#ECE5D2', roughness: 0.22, metalness: 0, metalCollar: '#7D8085' },
  metal: { label: 'Metal', color: '#A9ADB3', roughness: 0.28, metalness: 1 },
  gold: { label: 'Gold', color: '#D4AF37', roughness: 0.25, metalness: 1 },
  titanium: { label: 'Titanium', color: '#9EA3A8', roughness: 0.38, metalness: 1 },
  guttaPercha: { label: 'Root filling', color: '#F08A5D', roughness: 0.6, metalness: 0 },
  bracesMetal: { label: 'Metal' },
  bracesCeramic: { label: 'Ceramic (tooth-coloured)' },
  bracesColour: { label: 'Metal with coloured ties' },
  alignClear: { label: 'Clear trays' },
  alignButtons: { label: 'Clear trays with small buttons' },
};

// Elastic ties, as the patient picks them from the rack. `mix` gives neighbours different colours.
export const TIES = {
  mix: { label: 'Mixed', color: null }, blue: { label: 'Blue', color: '#2563EB' }, green: { label: 'Green', color: '#16A34A' },
  red: { label: 'Red', color: '#DC2626' }, pink: { label: 'Pink', color: '#EC4899' }, purple: { label: 'Purple', color: '#7C3AED' },
  orange: { label: 'Orange', color: '#F97316' }, teal: { label: 'Turquoise', color: '#06B6D4' }, yellow: { label: 'Yellow', color: '#FACC15' },
};

export const CONDITIONS = [
  { id: 'caries', label: 'Decay (cavity)', perSurface: true, patientText: 'Bacteria have made a hole in the tooth. It grows deeper if left alone.' },
  { id: 'fracture', label: 'Chipped / broken', patientText: 'A piece of the tooth has broken off.' },
  { id: 'discolored', label: 'Discoloured', patientText: 'The tooth has turned darker than the others.' },
  { id: 'missing', label: 'Missing', patientText: 'This tooth is not there. Nearby teeth can drift into the gap.' },
  { id: 'impacted', label: 'Impacted', patientText: 'This tooth is stuck under the gum and cannot come out fully.' },
  { id: 'calculus', label: 'Tartar', patientText: 'Hard deposits have built up near the gum. They irritate the gum.' },
  { id: 'recession', label: 'Gum recession', patientText: 'The gum has moved down and part of the root is showing.' },
  { id: 'inflammation', label: 'Swollen gum', patientText: 'The gum is red and swollen and may bleed.' },
  { id: 'abscess', label: 'Infection at root tip', patientText: 'Infection has reached the tip of the root inside the bone.' },
  { id: 'attrition', label: 'Worn down', patientText: 'The biting edge has worn away over the years.' },
];

export const TREATMENTS = [
  {
    id: 'filling', label: 'Filling', scope: 'tooth', needsSurfaces: true, materials: ['composite', 'amalgam', 'gic'],
    summary: 'We clean out the decay and fill the hole.',
    steps: [
      { title: 'The cavity', text: 'This dark area is decay.', visual: 'show_caries' },
      { title: 'Clean', text: 'We remove the decayed part. The area is numb, so it does not hurt.', visual: 'drill_cavity' },
      { title: 'Fill', text: 'We place the filling material in layers.', visual: 'fill_material' },
      { title: 'Shape and polish', text: 'We shape it to your bite and polish it smooth.', visual: 'polish' },
    ],
  },
  {
    id: 'sealant', label: 'Sealant', scope: 'tooth', materials: ['composite'],
    summary: 'A thin coat that seals the deep grooves so decay cannot start.',
    steps: [
      { title: 'Deep grooves', text: 'Food and germs hide in these grooves.', visual: 'show_grooves' },
      { title: 'Seal', text: 'We paint a thin coat that flows into the grooves and set it with light.', visual: 'apply_sealant' },
    ],
  },
  {
    id: 'bonding', label: 'Bonding / build-up', scope: 'tooth', materials: ['composite'],
    summary: 'We rebuild a chipped edge or close a small gap with tooth-coloured material.',
    steps: [
      { title: 'The problem', text: 'A chipped edge or a gap.', visual: 'show_defect' },
      { title: 'Build up', text: 'We add tooth-coloured material and shape it by hand.', visual: 'build_up' },
      { title: 'Polish', text: 'We polish it to match your other teeth.', visual: 'polish' },
    ],
  },
  {
    id: 'rct', label: 'Root canal', scope: 'tooth', materials: ['guttaPercha'], options: ['post'],
    summary: 'We remove the infected nerve, clean the canals and seal them. The tooth stays.',
    steps: [
      { title: 'Inside the tooth', text: 'The nerve inside is infected. That is the cause of the pain.', visual: 'xray_show_pulp' },
      { title: 'Open', text: 'We make a small opening on top to reach the nerve.', visual: 'access_opening' },
      { title: 'Clean the canals', text: 'We remove the infected nerve and clean each canal.', visual: 'clean_canals' },
      { title: 'Fill the canals', text: 'We fill the canals so germs cannot come back.', visual: 'fill_canals' },
      { title: 'Close', text: 'We close the opening. A cap is usually needed afterwards to protect the tooth.', visual: 'close_access' },
    ],
  },
  {
    id: 'crown', label: 'Cap (crown)', scope: 'tooth', materials: ['zirconia', 'emax', 'pfm', 'metal', 'gold'],
    summary: 'A cap covers the whole tooth to protect it and restore its shape.',
    steps: [
      { title: 'Shape the tooth', text: 'We trim the tooth a little all around to make room for the cap.', visual: 'prep_crown' },
      { title: 'Measure', text: 'We take a scan or mould so the lab can make your cap.', visual: 'scan_flash' },
      { title: 'Fit the cap', text: 'The cap slides over the tooth and is cemented in place.', visual: 'seat_crown' },
    ],
  },
  {
    id: 'veneer', label: 'Veneer', scope: 'tooth', materials: ['emax', 'composite'],
    summary: 'A thin shell on the front of the tooth to improve colour and shape.',
    steps: [
      { title: 'Light trim', text: 'We remove a very thin layer from the front.', visual: 'prep_veneer' },
      { title: 'Bond the veneer', text: 'A thin shell is bonded to the front of the tooth.', visual: 'seat_veneer' },
    ],
  },
  {
    id: 'extraction', label: 'Removal (extraction)', scope: 'tooth',
    summary: 'We remove the tooth. The gum heals over in a few weeks.',
    steps: [
      { title: 'Loosen', text: 'The area is numb. We gently loosen the tooth.', visual: 'loosen_tooth' },
      { title: 'Remove', text: 'The tooth is lifted out.', visual: 'lift_tooth' },
      { title: 'Heal', text: 'The gum closes over the space as it heals.', visual: 'heal_socket' },
    ],
  },
  {
    id: 'implant', label: 'Implant', scope: 'tooth', materials: ['zirconia', 'pfm', 'emax'],
    summary: 'A titanium screw replaces the root. A cap is fixed on top.',
    steps: [
      { title: 'The gap', text: 'There is no tooth or root here.', visual: 'show_gap' },
      { title: 'Place the implant', text: 'A small titanium screw is placed in the bone.', visual: 'place_fixture' },
      { title: 'Heal', text: 'Over a few months the bone grips the implant firmly.', visual: 'osseointegrate' },
      { title: 'Connector', text: 'A small connector is fixed on the implant.', visual: 'place_abutment' },
      { title: 'New tooth', text: 'The cap is fixed on top. It looks and works like a tooth.', visual: 'seat_crown' },
    ],
  },
  {
    id: 'bridge', label: 'Bridge', scope: 'span', materials: ['zirconia', 'pfm', 'metal'],
    summary: 'The teeth next to the gap hold a false tooth between them.',
    steps: [
      { title: 'The gap', text: 'The missing tooth leaves a gap.', visual: 'show_gap' },
      { title: 'Shape the supports', text: 'We trim the teeth on each side of the gap.', visual: 'prep_crown' },
      { title: 'Fit the bridge', text: 'One piece: caps on the supports with a false tooth joined in the middle.', visual: 'seat_bridge' },
    ],
  },
  {
    id: 'scaling', label: 'Cleaning (scaling)', scope: 'arch',
    summary: 'We remove tartar and stains so the gums can heal.',
    steps: [
      { title: 'Tartar', text: 'Hard deposits sit at the gum line. The gum turns red and bleeds easily.', visual: 'show_gums' },
      { title: 'Clean', text: 'A fine vibrating tip breaks the tartar off, tooth by tooth. Water washes it away.', visual: 'clean_above' },
      { title: 'Healthy gums', text: 'In a week or two the gum is pink and firm again.', visual: 'gums_heal' },
    ],
  },
  {
    id: 'deepClean', label: 'Deep cleaning', scope: 'arch',
    summary: 'We clean the roots under the gum, so the gum can hold on to the tooth again.',
    steps: [
      { title: 'Sore gums', text: 'Tartar and germs sit under the gum. The gum is red, swollen and bleeds.', visual: 'show_gums' },
      { title: 'Measure', text: 'We measure the space between gum and tooth. Up to 3 mm is healthy.', visual: 'probe_pocket' },
      { title: 'Clean under the gum', text: 'The area is numb. A fine tip removes the tartar from the root.', visual: 'clean_below' },
      { title: 'Smooth the root', text: 'We make the root smooth, so germs cannot stick to it easily.', visual: 'smooth_root' },
      { title: 'The gum heals', text: 'The swelling goes down and the space gets smaller. We measure again after some weeks.', visual: 'gums_heal' },
    ],
  },
  {
    id: 'gumGraft', label: 'Gum graft', scope: 'tooth',
    summary: 'A thin piece of gum covers the root that is showing.',
    steps: [
      { title: 'Root showing', text: 'The gum has moved back. The root can feel cold and sweet things, and it wears faster.', visual: 'show_root' },
      { title: 'Take a thin layer', text: 'The area is numb. We take a thin layer of gum, usually from the roof of the mouth.', visual: 'take_graft' },
      { title: 'Cover the root', text: 'The layer is placed over the root and held with tiny stitches.', visual: 'place_graft' },
      { title: 'It heals', text: 'Over some weeks it grows together with the gum around it.', visual: 'graft_heals' },
    ],
  },
  {
    id: 'flapSurgery', label: 'Gum flap surgery', scope: 'arch',
    summary: 'We open the gum to clean places that deep cleaning cannot reach.',
    steps: [
      { title: 'Deep space', text: 'The space under the gum is too deep to clean from outside.', visual: 'probe_pocket' },
      { title: 'Open the gum', text: 'The area is numb. We fold the gum back, so the root and bone can be seen.', visual: 'flap_open' },
      { title: 'Clean', text: 'We remove the tartar and the infected tissue from the roots.', visual: 'flap_clean' },
      { title: 'Close', text: 'The gum goes back in place and is held with small stitches.', visual: 'flap_close' },
      { title: 'It heals', text: 'The stitches come out after about a week. The gum fits closely around the teeth again.', visual: 'gums_heal' },
    ],
  },
  {
    id: 'whitening', label: 'Whitening', scope: 'arch',
    summary: 'A gel lightens the colour of the teeth.',
    steps: [
      { title: 'Before', text: 'Your current shade.', visual: 'show_shade' },
      { title: 'Whiten', text: 'The gel lightens the teeth by a few shades.', visual: 'whiten' },
    ],
  },
  {
    id: 'braces', label: 'Braces', scope: 'arch', materials: ['bracesMetal', 'bracesCeramic', 'bracesColour'],
    summary: 'Brackets and a wire move the teeth slowly into line.',
    steps: [
      { title: 'Now', text: 'The teeth are out of line.', visual: 'show_alignment' },
      { title: 'Clean and prepare', text: 'We polish and dry the teeth. A blue gel helps the glue hold, then we wash it off.', visual: 'prep_teeth' },
      { title: 'Brackets', text: 'A bracket is glued on each tooth. A blue light sets the glue in seconds. It does not hurt.', visual: 'bond_brackets',
        by: { bracesCeramic: 'A tooth-coloured bracket is glued on each tooth. A blue light sets the glue in seconds. It does not hurt.' } },
      { title: 'Wire', text: 'A thin springy wire goes through all the brackets.', visual: 'place_wire' },
      { title: 'Ties', text: 'A small elastic ring holds the wire in each bracket.', visual: 'add_ties',
        by: { bracesCeramic: 'A small clear ring holds the wire in each bracket.', bracesColour: 'A small coloured ring holds the wire in each bracket. You pick the colours, and can change them at each visit.' } },
      { title: 'Teeth move', text: 'Over months the wire guides each tooth into place. You visit every few weeks so we can adjust it.', visual: 'align_teeth' },
      { title: 'Braces off', text: 'The brackets come off and the teeth are polished.', visual: 'remove_braces' },
      { title: 'Retainer', text: 'A clear retainer keeps the teeth in their new place.', visual: 'place_retainer' },
    ],
  },
  {
    id: 'aligners', label: 'Clear aligners', scope: 'arch', materials: ['alignClear', 'alignButtons'],
    summary: 'A set of clear trays, worn one after the other, moves the teeth into line.',
    steps: [
      { title: 'Now', text: 'The teeth are out of line.', visual: 'show_alignment' },
      { title: 'Scan', text: 'We scan the teeth and plan each small move.', visual: 'scan_arch' },
      { title: 'Small buttons', text: 'Tiny tooth-coloured bumps are glued on some teeth. They help the tray grip.', visual: 'place_buttons', only: 'alignButtons' },
      { title: 'First tray', text: 'A thin clear tray clicks over the teeth. It comes out for meals and brushing.', visual: 'place_aligner' },
      { title: 'Teeth move', text: 'You change to a new tray every week or two. Each one moves the teeth a little more.', visual: 'aligner_moves' },
      { title: 'In line', text: 'The last tray comes off.', visual: 'remove_aligner', by: { alignButtons: 'The last tray comes off and the small buttons are polished away.' } },
      { title: 'Retainer', text: 'A clear retainer keeps the teeth in their new place.', visual: 'place_retainer' },
    ],
  },
  // The tongue, cheeks, lips, palate and jaw joints (treatments/mouthCare.js draws them)
  {
    id: 'ulcerCare', label: 'Ulcer care', scope: 'mouth',
    summary: 'We take away what causes the sore and protect it while it heals.',
    steps: [
      { title: 'The sore', text: 'A small open spot. It hurts when you eat, drink or talk.', visual: 'm_see' },
      { title: 'Protect it', text: 'We look for the cause, such as a sharp tooth, and smooth it. A gel covers the sore and eases the pain.', visual: 'm_gel' },
      { title: 'It heals', text: 'Most ulcers heal in one to two weeks. If it is still there after two weeks, come back so we can check it.', visual: 'm_soreHeals' },
    ],
  },
  {
    id: 'biopsy', label: 'Biopsy (test a small piece)', scope: 'mouth',
    summary: 'We send a tiny piece to the lab to find out exactly what it is.',
    steps: [
      { title: 'The spot', text: 'By looking alone we cannot be sure what this is.', visual: 'm_see' },
      { title: 'Numb the area', text: 'A small injection, so you do not feel pain.', visual: 'm_numb' },
      { title: 'Take a tiny piece', text: 'We take a piece of a few millimetres from the edge.', visual: 'm_punch' },
      { title: 'Close', text: 'One or two small stitches. The lab looks at the piece under a microscope, and we tell you the result.', visual: 'm_stitch' },
    ],
  },
  {
    id: 'lesionRemoval', label: 'Remove a lump or patch', scope: 'mouth',
    summary: 'We take the whole lump or patch out and close the place with stitches.',
    steps: [
      { title: 'The lump or patch', text: 'It is in the way, keeps getting bitten, or should be tested.', visual: 'm_see' },
      { title: 'Numb the area', text: 'A small injection, so you do not feel pain.', visual: 'm_numb' },
      { title: 'Take it out', text: 'We cut around it and lift it out. It goes to the lab to be checked.', visual: 'm_cutOut' },
      { title: 'Close', text: 'Small stitches hold the edges together.', visual: 'm_close' },
      { title: 'It heals', text: 'The stitches come out or dissolve in about a week.', visual: 'm_healed' },
    ],
  },
  {
    id: 'tongueClean', label: 'Tongue cleaning', scope: 'mouth',
    summary: 'We clean the coating off the tongue, a common cause of bad breath.',
    steps: [
      { title: 'The coating', text: 'Food, germs and dead cells collect on the back of the tongue.', visual: 'm_coat' },
      { title: 'Clean', text: 'A tongue cleaner is pulled gently from the back to the tip, a few times.', visual: 'm_scrape' },
      { title: 'Clean tongue', text: 'Do this once a day, when you brush.', visual: 'm_cleaned' },
    ],
  },
  {
    id: 'tongueTie', label: 'Tongue-tie release', scope: 'mouth',
    summary: 'We free the short band under the tongue so it can move.',
    steps: [
      { title: 'A short band', text: 'The band under the tongue holds the tip down. This can make feeding, speech or cleaning the teeth harder.', visual: 'm_tied' },
      { title: 'Free the band', text: 'The area is numb. We open the band with a laser or fine scissors.', visual: 'm_release' },
      { title: 'The tongue moves', text: 'It can lift and reach out. Simple exercises keep it free while it heals.', visual: 'm_free' },
    ],
  },
  {
    id: 'lipTie', label: 'Lip-tie release', scope: 'mouth',
    summary: 'We free the band between the upper lip and the gum.',
    steps: [
      { title: 'A tight band', text: 'The band reaches down between the front teeth. It can pull on the gum or keep a gap open.', visual: 'm_lipTied' },
      { title: 'Free the band', text: 'The area is numb. We open the band with a laser or a small cut.', visual: 'm_lipRelease' },
      { title: 'The lip is free', text: 'It heals in a week or two.', visual: 'm_lipFree' },
    ],
  },
  {
    id: 'stoneRemoval', label: 'Saliva stone removal', scope: 'mouth',
    summary: 'We take out the small stone that blocks the saliva.',
    steps: [
      { title: 'A stone in the way', text: 'It blocks the saliva under the tongue. The area swells and hurts, mostly at meals.', visual: 'm_stone' },
      { title: 'Open over the stone', text: 'The area is numb. We make a small opening right over it.', visual: 'm_openDuct' },
      { title: 'Take it out', text: 'The stone comes out and saliva flows again.', visual: 'm_stoneOut' },
      { title: 'It heals', text: 'Drink plenty of water. The place closes in a week or two.', visual: 'm_ductHeals' },
    ],
  },
  {
    id: 'mouthOpening', label: 'Mouth opening exercises', scope: 'mouth',
    summary: 'Gentle stretching, so the mouth can open wider.',
    steps: [
      { title: 'It opens too little', text: 'The cheek or the joint is stiff, so the mouth cannot open fully.', visual: 'm_tight' },
      { title: 'Stretch a little more', text: 'Open, hold, and rest, several times a day. We measure how far it opens at each visit.', visual: 'm_stretch' },
      { title: 'Wider, step by step', text: 'It takes weeks to months. Stopping tobacco, gutkha and supari matters most.', visual: 'm_wider' },
    ],
  },
  {
    id: 'nightGuard', label: 'Night guard', scope: 'mouth',
    summary: 'A clear guard worn at night takes the load off the jaw joint and teeth.',
    steps: [
      { title: 'Clenching', text: 'Clenching or grinding at night presses on the joint in front of the ear and on the teeth.', visual: 'm_clench' },
      { title: 'Put the guard in', text: 'It is made to fit your teeth and snaps on before you sleep.', visual: 'm_guardOn' },
      { title: 'The joint rests', text: 'The teeth no longer grind on each other, and the joint is pressed less.', visual: 'm_rest' },
    ],
  },
];

// Explained without being a treatment: what gum disease does when it is left alone.
export const GUIDES = [
  {
    id: 'gumDisease', label: 'How gum disease grows', scope: 'arch',
    steps: [
      { title: 'Healthy gum', text: 'Pink and firm. It fits closely around each tooth.', visual: 'gum_healthy' },
      { title: 'Plaque', text: 'A soft film of germs collects at the gum line every day.', visual: 'gum_plaque' },
      { title: 'Swollen gum', text: 'The germs irritate the gum. It turns red, swells and bleeds when you brush. This can still heal fully.', visual: 'gum_swollen' },
      { title: 'Tartar and pockets', text: 'The film hardens into tartar. The gum lets go of the tooth and a deep space forms.', visual: 'gum_pocket' },
      { title: 'Bone is lost', text: 'Under the gum the bone shrinks away. It does not grow back by itself.', visual: 'gum_bone' },
      { title: 'Loose teeth', text: 'With less bone to hold them, teeth can become loose. Treatment can stop this.', visual: 'gum_loose' },
    ],
  },
];

// How the app's status maps to the heat-map colours.
export const STATUS_COLORS = { normal: null, selected: '#3B82F6', flagged: '#EF4444', planned: '#F59E0B', inProgress: '#8B5CF6', completed: '#10B981' };

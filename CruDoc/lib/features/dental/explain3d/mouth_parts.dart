/// The soft tissues and jaw joints the 3D viewer can chart. Ids are the
/// viewer's (`dental3d/src/data/mouth.js`).
const mouthPartNames = {
  'tongueTop': 'Top of the tongue',
  'tongueSideR': 'Tongue, right side',
  'tongueSideL': 'Tongue, left side',
  'tongueUnder': 'Under the tongue',
  'floor': 'Floor of the mouth',
  'lipUpper': 'Upper lip',
  'lipLower': 'Lower lip',
  'cheekR': 'Right cheek',
  'cheekL': 'Left cheek',
  'palateHard': 'Roof of the mouth',
  'palateSoft': 'Soft palate',
  'throat': 'Tonsils',
  'jointR': 'Right jaw joint',
  'jointL': 'Left jaw joint',
};

const mouthIssueNames = {
  'ulcer': 'Ulcer',
  'whitePatch': 'White patch',
  'redPatch': 'Red patch',
  'lump': 'Lump',
  'lace': 'White lines',
  'thrush': 'Thrush',
  'burn': 'Burn',
  'darkPatch': 'Dark patch',
  'swelling': 'Swelling',
  'tight': 'Pale and tight',
  'coated': 'Coated',
  'geographic': 'Geographic tongue',
  'cracked': 'Deep cracks',
  'tongueTie': 'Tongue tie',
  'lipTie': 'Lip tie',
  'coldSore': 'Cold sore',
  'cornerCracks': 'Cracked corners',
  'dentureSore': 'Denture sore',
  'smoker': 'Smoker’s palate',
  'boneBump': 'Bony bump',
  'ductStone': 'Saliva stone',
  'bigTonsil': 'Swollen tonsils',
  'clicking': 'Clicking',
  'jointPain': 'Painful',
  'limited': 'Opens too little',
  'locked': 'Locked',
  'slipped': 'Disc slipped forward',
};

const mouthTreatmentNames = {
  'ulcerCare': 'Ulcer care',
  'biopsy': 'Biopsy',
  'lesionRemoval': 'Lump or patch removal',
  'tongueClean': 'Tongue cleaning',
  'tongueTie': 'Tongue-tie release',
  'lipTie': 'Lip-tie release',
  'stoneRemoval': 'Saliva stone removal',
  'mouthOpening': 'Mouth opening exercises',
  'nightGuard': 'Night guard',
};

/// The work that has only one real place, for a plan item that names none.
const _usualSite = {
  'tongueClean': 'tongueTop',
  'tongueTie': 'tongueUnder',
  'lipTie': 'lipUpper',
  'stoneRemoval': 'floor',
  'nightGuard': 'jointR',
};

/// A plan item's name for [type] at [site]: "Biopsy (left cheek)".
String mouthPlanName(String type, String site) =>
    '${mouthTreatmentNames[type]} (${mouthPartNames[site]!.toLowerCase()})';

/// The work and place a plan item's [name] states; null unless it is exactly
/// one of ours.
({String type, String site})? mouthPlanOf(String name) {
  final n = name.trim().toLowerCase();
  for (final MapEntry(key: type, value: plain) in mouthTreatmentNames.entries) {
    final usual = _usualSite[type];
    if (usual != null && n == plain.toLowerCase()) {
      return (type: type, site: usual);
    }
    for (final site in mouthPartNames.keys) {
      if (n == mouthPlanName(type, site).toLowerCase()) {
        return (type: type, site: site);
      }
    }
  }
  return null;
}

/// The known parts and issues in a mouth exam's `findings`, or the viewer's.
Map<String, List<String>> mouthFindings(Object? stored) => {
  if (stored is Map)
    for (final part in mouthPartNames.keys)
      if (stored[part] case final List issues
          when issues.any(mouthIssueNames.containsKey))
        part: [
          for (final i in issues.whereType<String>().toSet())
            if (mouthIssueNames.containsKey(i)) i,
        ],
};

/// "Top of the tongue: coated. Left cheek: white patch".
String mouthFindingsText(Map<String, List<String>> findings) => [
  for (final MapEntry(key: part, value: issues) in findings.entries)
    '${mouthPartNames[part]}: '
        '${issues.map((i) => mouthIssueNames[i]!.toLowerCase()).join(', ')}',
].join('. ');

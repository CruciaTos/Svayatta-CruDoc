// Everything a dentist can mark on an X-ray, and everything our X-ray AI may
// report. One list for both, so an AI answer and a hand mark read the same in
// the viewer, the report and the chart. No Flutter.

/// What a finding makes of its tooth.
enum RadToothGroup {
  problem('Problems'),
  treated('Past treatment'),
  missing('Missing or not erupted');

  const RadToothGroup(this.label);
  final String label;
}

/// The part of dentistry a finding belongs to, for looking at one at a time.
enum RadArea {
  endo('Endo'),
  restorative('Restorative'),
  perio('Perio'),
  anatomy('Anatomy');

  const RadArea(this.label);
  final String label;
}

/// How deep the dentist says the decay goes. [plain] is for the patient.
enum RadDecayDepth {
  enamel('Enamel', 'The decay is only in the hard outer layer.'),
  dentin('Dentin', 'The decay has reached the layer under the outer shell.'),
  nearPulp('Near the pulp', 'The decay is close to the nerve of the tooth.'),
  root('Root', 'The decay is on the root.');

  const RadDecayDepth(this.label, this.plain);
  final String label, plain;
}

/// How much bone the dentist says is lost.
enum RadBoneGrade {
  mild('Mild', 'A small amount of bone is lost.'),
  moderate('Moderate', 'A medium amount of bone is lost.'),
  severe('Severe', 'A lot of bone is lost.');

  const RadBoneGrade(this.label, this.plain);
  final String label, plain;
}

enum RadBoneShape {
  horizontal('Horizontal', 'The bone has gone down evenly.'),
  vertical('Vertical', 'The bone has gone down more on one side of the tooth.');

  const RadBoneShape(this.label, this.plain);
  final String label, plain;
}

/// The words a report line carries for each detail ("depth: dentin"), and the
/// same for the patient. The patient page finds them again by these words.
String radDepthWords(RadDecayDepth d) => 'depth: ${d.label.toLowerCase()}';
String radGradeWords(RadBoneGrade g) => 'grade: ${g.label.toLowerCase()}';
String radShapeWords(RadBoneShape s) => 'shape: ${s.label.toLowerCase()}';

/// The plain sentences for the details named in [text]. Two findings of one
/// kind may differ: only the furthest depth and grade are said.
List<String> radDetailPlain(String text) {
  final t = text.toLowerCase();
  final depth = RadDecayDepth.values
      .where((d) => d != RadDecayDepth.root && t.contains(radDepthWords(d)))
      .lastOrNull;
  final grade = RadBoneGrade.values
      .where((g) => t.contains(radGradeWords(g)))
      .lastOrNull;
  return [
    ?depth?.plain,
    if (t.contains(radDepthWords(RadDecayDepth.root))) RadDecayDepth.root.plain,
    ?grade?.plain,
    for (final s in RadBoneShape.values)
      if (t.contains(radShapeWords(s))) s.plain,
  ];
}

enum RadAiKind {
  caries('Caries', RadToothGroup.problem, 'A hole in the tooth (decay)'),
  secondaryCaries(
    'Secondary caries',
    RadToothGroup.problem,
    'New decay beside an old filling or crown',
  ),
  boneLoss(
    'Bone loss',
    RadToothGroup.problem,
    'The bone holding this tooth has gone down',
  ),
  furcation(
    'Furcation lesion',
    RadToothGroup.problem,
    'The bone between the roots has gone down',
  ),
  periapical(
    'Periapical lesion',
    RadToothGroup.problem,
    'A change in the bone at the tip of the root',
  ),
  impacted(
    'Impacted tooth',
    RadToothGroup.problem,
    'This tooth is stuck and has not come out',
  ),
  fractured(
    'Fractured tooth',
    RadToothGroup.problem,
    'This tooth is broken or cracked',
  ),
  retainedRoot(
    'Retained root',
    RadToothGroup.problem,
    'A piece of root is left in the bone',
  ),
  resorption(
    'Root resorption',
    RadToothGroup.problem,
    'Part of the root has worn away',
  ),
  widenedPdl(
    'Widened PDL space',
    RadToothGroup.problem,
    'The space around the root looks wider than usual',
  ),
  calculus(
    'Calculus',
    RadToothGroup.problem,
    'Hard deposits (tartar) on the tooth',
  ),
  overhang(
    'Overhanging filling',
    RadToothGroup.problem,
    'The edge of a filling sticks out',
  ),
  openMargin(
    'Open margin',
    RadToothGroup.problem,
    'There is a gap at the edge of a crown or filling',
  ),
  openContact(
    'Open contact',
    RadToothGroup.problem,
    'There is a gap between this tooth and the next',
  ),
  fillingVoids(
    'Gaps in a filling',
    RadToothGroup.problem,
    'There are small empty spaces inside the filling',
  ),
  shortRootFilling(
    'Short root filling',
    RadToothGroup.problem,
    'The root canal filling stops short of the root tip',
  ),
  longRootFilling(
    'Root filling past the apex',
    RadToothGroup.problem,
    'The root canal filling goes past the root tip',
  ),
  missedCanal(
    'Missed canal',
    RadToothGroup.problem,
    'One root canal does not look filled',
  ),
  pulpStone(
    'Pulp stone',
    RadToothGroup.problem,
    'A small hard lump inside the tooth',
  ),
  extraTooth(
    'Extra tooth',
    RadToothGroup.problem,
    'There is one tooth more than usual here',
  ),
  calcifiedCanal(
    'Calcified canal',
    RadToothGroup.problem,
    'The root canal has narrowed with age or after a knock',
  ),
  brokenFile(
    'Broken file in the canal',
    RadToothGroup.problem,
    'A small piece of an instrument is inside the root canal',
  ),
  perforation(
    'Root perforation',
    RadToothGroup.problem,
    'There is a small hole in the side of the root',
  ),
  periImplant(
    'Peri-implant bone loss',
    RadToothGroup.problem,
    'The bone holding the implant has gone down',
  ),
  wornTooth(
    'Worn tooth',
    RadToothGroup.problem,
    'The biting edge of this tooth has worn down',
  ),
  tiltedTooth(
    'Tilted tooth',
    RadToothGroup.problem,
    'This tooth leans to one side',
  ),
  milkTooth(
    'Milk tooth still in place',
    RadToothGroup.problem,
    'A milk tooth is still here',
  ),
  bentRoot('Bent root', RadToothGroup.problem, 'The root has a bend in it'),
  thickRoot(
    'Thickened root',
    RadToothGroup.problem,
    'The root is thicker than usual',
  ),
  fusedTooth(
    'Tooth fused to the bone',
    RadToothGroup.problem,
    'This tooth looks joined to the bone',
  ),
  cystLike(
    'Cyst-like area',
    RadToothGroup.problem,
    'A dark area in the bone that needs a closer look',
  ),
  denseBone(
    'Dense bone area',
    RadToothGroup.problem,
    'A patch of bone that is denser than the rest',
  ),
  thickSinus(
    'Thick sinus lining',
    RadToothGroup.problem,
    'The lining of the sinus above this tooth looks thicker',
  ),
  filling('Restored', RadToothGroup.treated, 'This tooth has a filling'),
  rootCanal(
    'Root canal treated',
    RadToothGroup.treated,
    'This tooth has had a root canal',
  ),
  post(
    'Post and core',
    RadToothGroup.treated,
    'A post in the root holds the tooth up',
  ),
  crown('Crown', RadToothGroup.treated, 'This tooth has a crown (cap)'),
  bridge('Bridge', RadToothGroup.treated, 'Part of a bridge'),
  implant('Implant', RadToothGroup.treated, 'An implant is here'),
  veneer(
    'Veneer',
    RadToothGroup.treated,
    'This tooth has a veneer on the front',
  ),
  inlay(
    'Inlay or onlay',
    RadToothGroup.treated,
    'This tooth has a filling made in a lab',
  ),
  pulpotomy(
    'Pulpotomy',
    RadToothGroup.treated,
    'The upper part of the nerve has been treated',
  ),
  rootEndSurgery(
    'Root-end surgery',
    RadToothGroup.treated,
    'The tip of the root has been treated by surgery',
  ),
  braces(
    'Braces or retainer',
    RadToothGroup.treated,
    'There is a brace or a retainer on this tooth',
  ),
  missing('Missing', RadToothGroup.missing, 'This tooth is missing'),
  unerupted(
    'Not erupted',
    RadToothGroup.missing,
    'This tooth has not come out yet',
  ),

  /// A finding of a kind this version of the app does not know.
  other('Other finding', RadToothGroup.problem, 'Something to look at here');

  const RadAiKind(this.label, this.group, this.plain);

  final String label;
  final RadToothGroup group;

  /// The same thing in words for the patient.
  final String plain;

  /// Worth writing down, but alone it asks for no treatment.
  bool get onlyNoted => const {
    pulpStone,
    calcifiedCanal,
    bentRoot,
    thickRoot,
    denseBone,
  }.contains(this);

  /// The one area this kind is looked at under.
  RadArea get area => switch (this) {
    periapical ||
    widenedPdl ||
    resorption ||
    shortRootFilling ||
    longRootFilling ||
    missedCanal ||
    pulpStone ||
    calcifiedCanal ||
    brokenFile ||
    perforation ||
    pulpotomy ||
    rootEndSurgery ||
    rootCanal => RadArea.endo,
    caries ||
    secondaryCaries ||
    fractured ||
    overhang ||
    openMargin ||
    openContact ||
    fillingVoids ||
    wornTooth ||
    veneer ||
    inlay ||
    filling ||
    post ||
    crown ||
    bridge ||
    implant => RadArea.restorative,
    boneLoss || furcation || calculus || periImplant => RadArea.perio,
    impacted ||
    retainedRoot ||
    extraTooth ||
    tiltedTooth ||
    milkTooth ||
    bentRoot ||
    thickRoot ||
    fusedTooth ||
    cystLike ||
    denseBone ||
    thickSinus ||
    braces ||
    missing ||
    unerupted ||
    other => RadArea.anatomy,
  };

  /// What a dentist can pick, and what an AI may answer.
  static final List<RadAiKind> known = [
    for (final k in values)
      if (k != other) k,
  ];

  static RadAiKind fromName(Object? name) =>
      values.firstWhere((k) => k.name == name, orElse: () => other);

  /// What was looked for, as words in a sentence: "crowns and impacted
  /// teeth". Names this app does not know are left out.
  static String inWords(Iterable<String> names) {
    final words = [
      for (final name in names)
        // The server's wisdom teeth may be stuck or not: not a kind of ours.
        if (name == 'wisdomTooth')
          'wisdom teeth'
        else if (fromName(name) case final k when k != other)
          k._many,
    ];
    if (words.length < 2) return words.join();
    return '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';
  }

  String get _many => switch (this) {
    furcation => 'furcation lesions',
    periapical => 'periapical lesions',
    impacted => 'impacted teeth',
    fractured => 'broken teeth',
    retainedRoot => 'retained roots',
    overhang => 'overhanging fillings',
    openMargin => 'open margins',
    openContact => 'open contacts',
    pulpStone => 'pulp stones',
    extraTooth => 'extra teeth',
    post => 'posts',
    shortRootFilling => 'short root fillings',
    longRootFilling => 'root fillings past the apex',
    missedCanal => 'missed canals',
    filling => 'fillings',
    rootCanal => 'root canals',
    crown => 'crowns',
    bridge => 'bridges',
    implant => 'implants',
    missing => 'missing teeth',
    unerupted => 'teeth not yet erupted',
    _ => label.toLowerCase(),
  };

  /// The kinds named in a line of report text ("Crown, Root canal treated").
  /// Treatment that is only advised or planned ("needs RCT") is left out,
  /// unless [planned].
  static List<RadAiKind> inText(String text, {bool planned = false}) {
    final whole = text.toLowerCase();
    // Neither the bone loss of a tooth nor only "an implant".
    final t = whole.replaceAll('peri-implant bone loss', '');
    final done = planned
        ? t
        : t
              .split(RegExp(r'[;,\n]'))
              .where((part) => !_toDo.hasMatch(part))
              .join('; ');
    // Secondary caries is its own kind: not told to the patient twice.
    final first = t.replaceAll('secondary caries', '');
    // A root filling is not a filling in the tooth.
    final filled = done.replaceAll(RegExp(r'\broot (canal )?filling'), '');
    return [
      for (final k in known)
        if (_words(k).any(
          (w) => _says(switch (k) {
            periImplant => whole,
            caries => first,
            filling => filled,
            _ => k.group == RadToothGroup.treated ? done : t,
          }, w),
        ))
          k,
    ];
  }

  /// Words that say a treatment is still to be done.
  static final _toDo = RegExp(
    r'\b(needs?|needed|advi[sc]ed?|recommend(s|ed)?|suggest(s|ed)?|'
    r'plan(s|ned|ning)?|requires?|required|indicated|consider|pending|to be|'
    r'for|lengthening)\b',
  );

  static List<String> _words(RadAiKind k) => [
    k.label.toLowerCase(),
    ...switch (k) {
      caries => const ['decay', 'carious'],
      furcation => const ['furcation'],
      openMargin => const ['open margins'],
      openContact => const ['open contacts'],
      extraTooth => const ['supernumerary', 'supernumerary tooth'],
      periapical => const ['periapical radiolucency', 'periapical'],
      impacted => const ['impacted'],
      fractured => const ['fracture', 'fractured', 'broken-down'],
      filling => const ['filling', 'restoration'],
      rootCanal => const ['root canal', 'rct'],
      unerupted => const ['unerupted'],
      calcifiedCanal => const ['calcified canals', 'canal obliteration'],
      brokenFile => const ['separated instrument', 'broken file'],
      perforation => const ['perforation'],
      periImplant => const ['peri-implantitis'],
      wornTooth => const ['attrition', 'abrasion', 'tooth wear'],
      tiltedTooth => const ['tilted', 'tipped'],
      milkTooth => const [
        'retained deciduous tooth',
        'retained milk tooth',
        'over-retained',
      ],
      bentRoot => const ['dilaceration', 'dilacerated'],
      thickRoot => const ['hypercementosis'],
      fusedTooth => const ['ankylosis', 'ankylosed'],
      cystLike => const ['cyst', 'cystic'],
      denseBone => const ['condensing osteitis', 'osteosclerosis'],
      thickSinus => const ['sinus thickening', 'mucosal thickening'],
      veneer => const ['veneers'],
      inlay => const ['inlay', 'onlay'],
      rootEndSurgery => const ['apicoectomy', 'apicectomy'],
      braces => const ['braces', 'brackets', 'retainer'],
      _ => const <String>[],
    },
  ];

  /// [word] in [text], but not after "no": "No caries" is not caries.
  static bool _says(String text, String word) =>
      RegExp('\\b${RegExp.escape(word)}\\b')
          .allMatches(text)
          .any(
            (m) => !RegExp(
              r'\b(no|not|without|nil)\s+(\w+\s+){0,2}$',
            ).hasMatch(text.substring(0, m.start)),
          );
}

import 'package:doctor_management_app/features/dental/explain3d/mouth_parts.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';

/// How a tooth looks on the chart, from its latest finding.
enum ToothState { healthy, needsCare, treated, missing, notErupted }

/// Which jaw braces or aligners are on.
enum OrthoJaw {
  upper,
  lower,
  both;

  String get label => switch (this) {
    upper => 'Upper',
    lower => 'Lower',
    both => 'Both',
  };
}

/// What the braces are made of.
enum BracesKind {
  metal,
  ceramic,
  coloured;

  String get label => switch (this) {
    metal => 'Metal',
    ceramic => 'Ceramic',
    coloured => 'Coloured',
  };
}

/// Tooth numbering (FDI), names and findings for the dental screens.
abstract final class DentalChart {
  /// Drawn as the dentist faces the patient: the patient's right is on
  /// the left.
  static const adultUpper = [
    '18',
    '17',
    '16',
    '15',
    '14',
    '13',
    '12',
    '11',
    '21',
    '22',
    '23',
    '24',
    '25',
    '26',
    '27',
    '28',
  ];
  static const adultLower = [
    '48',
    '47',
    '46',
    '45',
    '44',
    '43',
    '42',
    '41',
    '31',
    '32',
    '33',
    '34',
    '35',
    '36',
    '37',
    '38',
  ];
  static const childUpper = [
    '55',
    '54',
    '53',
    '52',
    '51',
    '61',
    '62',
    '63',
    '64',
    '65',
  ];
  static const childLower = [
    '85',
    '84',
    '83',
    '82',
    '81',
    '71',
    '72',
    '73',
    '74',
    '75',
  ];

  static final Set<String> _all = {
    ...adultUpper,
    ...adultLower,
    ...childUpper,
    ...childLower,
  };

  static bool isValid(String tooth) => _all.contains(tooth);

  /// Milk teeth are quadrants 5 to 8.
  static bool isPrimary(String tooth) {
    final q = int.tryParse(tooth.isEmpty ? '' : tooth[0]);
    return q != null && q >= 5 && q <= 8;
  }

  /// "Upper right first molar", "Lower left canine (milk tooth)".
  static String name(String tooth) {
    if (tooth.length != 2) return 'Tooth $tooth';
    final q = int.tryParse(tooth[0]);
    final n = int.tryParse(tooth[1]);
    if (q == null || n == null) return 'Tooth $tooth';
    final primary = q >= 5;
    final quadrant = primary ? q - 4 : q;
    final side = switch (quadrant) {
      1 => 'Upper right',
      2 => 'Upper left',
      3 => 'Lower left',
      4 => 'Lower right',
      _ => null,
    };
    final kind = primary
        ? switch (n) {
            1 => 'central incisor',
            2 => 'lateral incisor',
            3 => 'canine',
            4 => 'first molar',
            5 => 'second molar',
            _ => null,
          }
        : switch (n) {
            1 => 'central incisor',
            2 => 'lateral incisor',
            3 => 'canine',
            4 => 'first premolar',
            5 => 'second premolar',
            6 => 'first molar',
            7 => 'second molar',
            8 => 'wisdom tooth',
            _ => null,
          };
    if (side == null || kind == null) return 'Tooth $tooth';
    return '$side $kind${primary ? ' (milk tooth)' : ''}';
  }

  // ---------------------------------------------------------------- findings

  static ToothCondition? condition(String? stored) {
    final v = stored?.trim().toLowerCase();
    if (v == null || v.isEmpty) return null;
    for (final c in ToothCondition.values) {
      if (c.name.toLowerCase() == v) return c;
    }
    return null;
  }

  static ToothTreatment? treatment(String? stored) {
    final v = stored?.trim().toLowerCase();
    if (v == null || v.isEmpty) return null;
    for (final t in ToothTreatment.values) {
      if (t.name.toLowerCase() == v) return t;
    }
    return null;
  }

  static String conditionLabel(ToothCondition c) => switch (c) {
    ToothCondition.caries => 'Decay',
    ToothCondition.fractured => 'Fractured',
    ToothCondition.missing => 'Missing',
    ToothCondition.unerupted => 'Not erupted',
    ToothCondition.impacted => 'Impacted',
    ToothCondition.restored => 'Restored',
    ToothCondition.rootCanal => 'Root canal treated',
    ToothCondition.boneLoss => 'Bone loss',
    ToothCondition.periapicalLesion => 'Periapical lesion',
  };

  static String treatmentLabel(ToothTreatment t) => switch (t) {
    ToothTreatment.filling => 'Filling',
    ToothTreatment.extraction => 'Extraction',
    ToothTreatment.crown => 'Crown',
    ToothTreatment.bridge => 'Bridge',
    ToothTreatment.implant => 'Implant',
    ToothTreatment.scaling => 'Scaling',
    ToothTreatment.rct => 'Root canal',
    ToothTreatment.braces => 'Braces',
    ToothTreatment.aligners => 'Clear aligners',
  };

  /// One letter per surface, as dentists write them (M, D, O, B, L, I, C).
  static String surfaceLetter(ToothSurface s) => switch (s) {
    ToothSurface.mesial => 'M',
    ToothSurface.distal => 'D',
    ToothSurface.occlusal => 'O',
    ToothSurface.buccal => 'B',
    ToothSurface.lingual => 'L',
    ToothSurface.incisal => 'I',
    ToothSurface.cervical => 'C',
  };

  static String surfaceLabel(ToothSurface s) =>
      '${s.name[0].toUpperCase()}${s.name.substring(1)}';

  /// Surfaces are stored comma-separated ("mesial,occlusal").
  static List<ToothSurface> surfaces(String? stored) {
    if (stored == null || stored.trim().isEmpty) return const [];
    final parts = stored.toLowerCase().split(RegExp(r'[,\s]+'));
    return [
      for (final s in ToothSurface.values)
        if (parts.contains(s.name)) s,
    ];
  }

  static String? storeSurfaces(Iterable<ToothSurface> surfaces) =>
      surfaces.isEmpty ? null : surfaces.map((s) => s.name).join(',');

  static ToothState stateOf(ToothChartEntryModel? e) {
    if (e == null) return ToothState.healthy;
    final t = treatment(e.treatment);
    if (t == ToothTreatment.extraction) return ToothState.missing;
    if (t != null) return ToothState.treated;
    return switch (condition(e.condition)) {
      ToothCondition.caries ||
      ToothCondition.fractured ||
      ToothCondition.impacted ||
      ToothCondition.boneLoss ||
      ToothCondition.periapicalLesion => ToothState.needsCare,
      ToothCondition.missing => ToothState.missing,
      ToothCondition.unerupted => ToothState.notErupted,
      ToothCondition.restored || ToothCondition.rootCanal => ToothState.treated,
      null => ToothState.healthy,
    };
  }

  static String stateLabel(ToothState s) => switch (s) {
    ToothState.healthy => 'Healthy',
    ToothState.needsCare => 'Needs care',
    ToothState.treated => 'Treated',
    ToothState.missing => 'Missing',
    ToothState.notErupted => 'Not erupted',
  };

  /// "Decay · M, O · Filling"; "Healthy" when nothing was found.
  static String findingText(ToothChartEntryModel e) {
    final c = condition(e.condition);
    final t = treatment(e.treatment);
    final s = surfaces(e.surface);
    final parts = [
      if (c != null) conditionLabel(c),
      if (s.isNotEmpty) s.map(surfaceLetter).join(', '),
      if (t != null) '${treatmentLabel(t)} done',
    ];
    return parts.isEmpty ? 'Healthy' : parts.join(' · ');
  }

  /// Newest finding per tooth.
  static Map<String, ToothChartEntryModel> latest(
    List<ToothChartEntryModel> entries,
  ) {
    final sorted = [...entries]
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    final map = <String, ToothChartEntryModel>{};
    for (final e in sorted) {
      if (e.isDeleted) continue;
      map.putIfAbsent(e.toothNumber, () => e);
    }
    return map;
  }

  /// Teeth with a plan item still to do (proposed or accepted).
  static Set<String> planned(List<TreatmentPlanLineItemModel> items) => {
    for (final i in items)
      if (!i.isDeleted &&
          const {
            TreatmentPlanItemStatus.proposed,
            TreatmentPlanItemStatus.accepted,
          }.contains(TreatmentPlanItemStatus.fromString(i.status)))
        ...i.toothNumbers.map((t) => t.trim()),
  };

  /// Reads "16, 17 21" as tooth numbers. [invalid] is the first word that
  /// isn't a tooth.
  static ({List<String> teeth, String? invalid}) parseTeeth(String text) {
    final teeth = <String>[];
    for (final part in text.split(RegExp(r'[,\s]+'))) {
      final t = part.trim();
      if (t.isEmpty) continue;
      if (!isValid(t)) return (teeth: teeth, invalid: t);
      if (!teeth.contains(t)) teeth.add(t);
    }
    return (teeth: teeth, invalid: null);
  }

  /// "Tooth 16" / "Teeth 16, 17"; null when there are none. Shown in
  /// whichever numbering the clinic has chosen.
  static String? teethText(
    Iterable<String> teeth, [
    ToothNumbering numbering = ToothNumbering.fdi,
  ]) {
    final list = teeth
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .map((t) => toothLabel(t, numbering))
        .toList();
    if (list.isEmpty) return null;
    return '${list.length == 1 ? 'Tooth' : 'Teeth'} ${list.join(', ')}';
  }

  /// What a completed procedure leaves on the tooth, for the chart.
  static ToothTreatment? treatmentForProcedure(String code, String name) {
    final c = code.toUpperCase();
    final n = name.toLowerCase();
    if (c.startsWith('RCT') || n.contains('root canal')) {
      return ToothTreatment.rct;
    }
    if (c.startsWith('EXT') || n.contains('extraction')) {
      return ToothTreatment.extraction;
    }
    if (c.startsWith('IMPL') || n.contains('implant')) {
      return ToothTreatment.implant;
    }
    if (c.startsWith('BRIDGE') || n.contains('bridge')) {
      return ToothTreatment.bridge;
    }
    if (c.startsWith('CROWN') || n.contains('crown')) {
      return ToothTreatment.crown;
    }
    if (c.startsWith('FILL') ||
        n.contains('filling') ||
        n.contains('restoration')) {
      return ToothTreatment.filling;
    }
    if (c.startsWith('SCALE') || n.contains('scaling')) {
      return ToothTreatment.scaling;
    }
    // A visit about braces or aligners is not the treatment itself.
    if (_orthoVisit.hasMatch(_withoutExtras(n))) return null;
    if (c.startsWith('ALIGN') ||
        n.contains('aligner') ||
        n.contains('invisalign')) {
      return ToothTreatment.aligners;
    }
    if (c.startsWith('BRACES') ||
        RegExp(r'\bbraces\b').hasMatch(n) ||
        n.contains('fixed orthodontic') ||
        n.contains('fixed appliance') ||
        n.contains('orthodontic treatment')) {
      return ToothTreatment.braces;
    }
    return null;
  }

  static final _ceramic = RegExp(
    r'ceramic|porcelain|sapphire|clear braces|tooth[ -]colou?red',
    caseSensitive: false,
  );
  static final _coloured = RegExp(
    r'colou?red|colou?rful|colou?r[ -]ties',
    caseSensitive: false,
  );
  static final _metal = RegExp(r'metal|steel|stainless', caseSensitive: false);

  /// The kind of braces [name] states; null when it states none.
  static BracesKind? bracesKindIn(String name) {
    // Ceramic first: "tooth-coloured" is not coloured.
    if (_ceramic.hasMatch(name)) return BracesKind.ceramic;
    if (_coloured.hasMatch(name)) return BracesKind.coloured;
    return _metal.hasMatch(name) ? BracesKind.metal : null;
  }

  static final _kindWords = RegExp(
    r'(?:\b(?:with|and)\s+)?\bcolou?r(?:ed|ful)?[ -]ties\b|'
    r'\b(?:tooth[ -]colou?red|ceramic|porcelain|sapphire|colou?red|colou?rful|'
    r'metal|stainless(?:[ -]steel)?|steel|clear(?=\s+braces))\b',
    caseSensitive: false,
  );

  /// [name] with whatever it says about the kind replaced by [kind].
  static String withBracesKind(String name, BracesKind kind) {
    final base = _tidy(name.replaceAll(_kindWords, ''));
    final braces = RegExp(r'\bbraces\b', caseSensitive: false);
    if (braces.hasMatch(base)) {
      return base.replaceFirst(braces, '${kind.label} Braces');
    }
    // "Orthodontic treatment": no word to sit before.
    return base.isEmpty ? '${kind.label} Braces' : '${kind.label} $base';
  }

  /// [name] without what a removed word leaves in or around a bracket.
  static String _tidy(String name) => name
      .replaceAll(RegExp(r'\(\s*[,/&+-]+\s*'), '(')
      .replaceAll(RegExp(r'\s*[,/&+-]+\s*\)'), ')')
      .replaceAll(RegExp(r'\(\s*\)'), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .replaceAll(RegExp(r'^[\s,-]+|[\s,-]+$'), '');

  static final _buttonWords = RegExp(
    r'(?:(?:\b(?:with(?:out)?|and|no|incl(?:uding)?)\b\.?|[+&,/-])\s*)?'
    r'\b(?:buttons?|attachments?)\b(?:\s+included\b)?',
    caseSensitive: false,
  );

  /// The first of "with buttons and retainer": the "with" stays.
  static final _buttonsFirst = RegExp(
    r'(?<=\b(?:with|including|incl\.?)\s)(?:buttons?|attachments?)\s*'
    r'(?:and\b|&|\+|,)\s*(?!(?:buttons?|attachments?)\b)',
    caseSensitive: false,
  );

  /// Whether [name] says the aligners have buttons (attachments).
  static bool alignerButtonsIn(String name) => _buttonWords
      .allMatches(name)
      .any(
        (m) => !RegExp(
          '^(?:without|no) ',
          caseSensitive: false,
        ).hasMatch(m.group(0)!),
      );

  /// [name] saying the aligners have buttons, or saying nothing about them.
  static String withAlignerButtons(String name, bool buttons) {
    if (buttons && alignerButtonsIn(name)) return name;
    final base = _tidy(
      name.replaceAll(_buttonsFirst, '').replaceAll(_buttonWords, ''),
    );
    if (!buttons) return base;
    final list = RegExp(r'\bwith\s+', caseSensitive: false);
    if (list.hasMatch(base)) {
      return base.replaceFirstMapped(list, (m) => '${m[0]}buttons and ');
    }
    final at = base.indexOf('(');
    return at < 0
        ? '$base with buttons'
        : '${base.substring(0, at).trimRight()} with buttons '
              '${base.substring(at)}';
  }

  /// The 3D viewer's gum treatment for a procedure; null for anything else.
  static String? gumTreatmentFor(String code, String name) {
    final c = code.toUpperCase();
    final n = name.toLowerCase();
    // A visit about the surgery is not the surgery.
    if (_gumVisit.hasMatch(n)) return null;
    if (c.startsWith('GUM_GRAFT') || _gumGraft.hasMatch(n)) return 'gumGraft';
    // Before cleaning: "open flap curettage" is flap surgery.
    if (c.startsWith('FLAP') || _flapSurgery.hasMatch(n)) return 'flapSurgery';
    if (c.startsWith('SRP') || _deepClean.hasMatch(n)) return 'deepClean';
    return null;
  }

  /// The 3D viewer's name for the work in a plan item called [name]; null
  /// when it draws none.
  static String? viewerTreatmentFor(String name) =>
      mouthPlanOf(name)?.type ??
      gumTreatmentFor('', name) ??
      lookTreatmentFor(name) ??
      treatmentForProcedure('', name)?.name;

  /// The 3D viewer's veneer, sealant, bonding or whitening for a procedure;
  /// null for anything else. Checked before [treatmentForProcedure].
  static String? lookTreatmentFor(String name) {
    final n = name.toLowerCase();
    if (_gumVisit.hasMatch(n) || _notLook.hasMatch(n)) return null;
    if (_veneer.hasMatch(n)) return 'veneer';
    if (_sealant.hasMatch(n)) return 'sealant';
    if (_whitening.hasMatch(n)) {
      // One dead tooth or the gums, not the teeth of a jaw.
      return _notJawWhitening.hasMatch(n) ? null : 'whitening';
    }
    return _bonding.hasMatch(n) && !_notBonding.hasMatch(n) ? 'bonding' : null;
  }

  static final _notLook = RegExp(
    r'crown|bridge|implant|root canal|\brct\b|extraction|filling|brace|bracket|'
    r'orthodont|aligner|denture|retainer|\bcore\b|remov|repair|re-?cement|'
    r're-?bond|debond',
  );
  static final _veneer = RegExp(r'\bveneers?\b');
  static final _sealant = RegExp(r'\bsealants?\b|fissure seal');
  static final _whitening = RegExp(r'\bwhitening\b|\bbleaching\b');
  static final _notJawWhitening = RegExp(r'internal|non[ -]?vital|gum|gingiv');
  static final _bonding = RegExp(r'\bbonding\b');
  static final _notBonding = RegExp(r'restoration|bonding agent');

  /// The materials the 3D viewer offers for each kind of work.
  static const viewerMaterials = {
    'filling': ['composite', 'amalgam', 'gic'],
    'crown': ['zirconia', 'emax', 'pfm', 'metal', 'gold'],
    'veneer': ['emax', 'composite'],
    'implant': ['zirconia', 'pfm', 'emax'],
    'bridge': ['zirconia', 'pfm', 'metal'],
  };

  // In this order: "porcelain fused to metal" is not a metal crown.
  static final _materialWords = {
    'zirconia': RegExp('zirconia', caseSensitive: false),
    'pfm': RegExp(r'\bpfm\b|porcelain|metal[ -]ceramic', caseSensitive: false),
    'emax': RegExp(r'\be-?max\b|ceramic', caseSensitive: false),
    'gold': RegExp(r'\bgold\b', caseSensitive: false),
    'composite': RegExp('composite', caseSensitive: false),
    'amalgam': RegExp(r'amalgam|\bsilver\b', caseSensitive: false),
    'gic': RegExp(r'\bgic\b|glass[ -]ionomer', caseSensitive: false),
    'metal': RegExp(r'\bmetal\b', caseSensitive: false),
  };

  /// The material [name] states, as the 3D viewer calls it, for a viewer
  /// [type]; null when it states none.
  static String? materialIn(String name, String type) {
    if (type == 'aligners') {
      return alignerButtonsIn(name) ? 'alignButtons' : null;
    }
    if (type == 'braces') {
      return switch (bracesKindIn(name)) {
        BracesKind.metal => 'bracesMetal',
        BracesKind.ceramic => 'bracesCeramic',
        BracesKind.coloured => 'bracesColour',
        null => null,
      };
    }
    final offered = viewerMaterials[type];
    if (offered == null) return null;
    for (final MapEntry(key: material, value: words)
        in _materialWords.entries) {
      if (!words.hasMatch(name)) continue;
      // A porcelain veneer has no metal under it.
      final m = type == 'veneer' && material == 'pfm' ? 'emax' : material;
      return offered.contains(m) ? m : null;
    }
    return null;
  }

  static final _gumVisit = RegExp(
    r'review|check|consult|follow|(?:suture|stitch) removal|remov\w* (?:of )?'
    r'(?:sutures|stitches)',
  );
  static final _gumGraft = RegExp(
    r'(?:gum|gingival|connective[ -]tissue)[ -]graft|root coverage',
  );
  static final _flapSurgery = RegExp(
    r'flap surgery|open[ -]flap|gum surgery|periodontal surgery',
  );
  static final _deepClean = RegExp(
    r'deep[ -]?clean|root[ -]plan(?:e|ing)|\bsrp\b|curettage',
  );

  static final _orthoVisit = RegExp(
    r'\b(adjust(s|ed|ing|ments?)?\b|tighten|activation|remov(e|ed|al|ing)\b|'
    r'debond|rebond|repair|emergency|consult|review|check|retainer|'
    r'refinement|impression|scan(s|ned|ning)?\b|follow|delivery|wire change)',
    caseSensitive: false,
  );

  static final _inclNote = RegExp(r'\([^()]*\bincl[^()]*\)');
  static final _extrasStart = RegExp(r'\bwith\b|\bincl(?:uding)?\b|\+|&');
  static final _orthoWord = RegExp(
    r'braces|aligner|invisalign|orthodontic|fixed appliance',
  );
  static final _jawPair = RegExp(
    r'\b(upper|lower|maxillary|mandibular)\s*(?:&|\+)\s*'
    r'(?=(?:upper|lower|maxillary|mandibular)\b)',
  );

  /// [name] (lower case) without what comes with the braces or aligners:
  /// "braces with retainers" is the treatment, not a retainer visit.
  static String _withoutExtras(String name) {
    final text = name
        .replaceAll(_inclNote, '')
        // "upper & lower" names jaws, it adds nothing.
        .replaceAllMapped(_jawPair, (m) => '${m[1]} and ');
    for (final m in _extrasStart.allMatches(text)) {
      final before = text.substring(0, m.start);
      if (_orthoWord.hasMatch(before)) return before;
    }
    return text;
  }

  /// A bracketed note that only names jaws, like "(Upper & Lower)".
  static final _jawNote = RegExp(
    r'\(\s*(?:(?:upper|lower|maxillary|mandibular|both|full mouth|jaws?|'
    r'arch(?:es)?|and|&|\+|/|,)\s*)+\)',
    caseSensitive: false,
  );

  /// Jaw words outside brackets, like "Upper" in "Upper braces".
  static final _jawWord = RegExp(
    r'\b(?:(?:both|full mouth|upper|lower|maxillary|mandibular)\b'
    r'(?:\s+(?:jaws?|arch(?:es)?)\b)?\s*(?:(?:and\b|&|\+|/|,)\s*)?)+',
    caseSensitive: false,
  );

  /// The jaw [name] states; null when it states none. A bracketed note wins
  /// over other words.
  static OrthoJaw? orthoJawIn(String name) {
    final notes = [
      for (final m in _jawNote.allMatches(name)) m.group(0)!,
    ].join(' ');
    return _jawWords(notes) ?? _jawWords(name);
  }

  static OrthoJaw? _jawWords(String text) {
    final t = text.toLowerCase();
    bool has(String pattern) => RegExp('\\b(?:$pattern)\\b').hasMatch(t);
    final upper = has('upper|maxillary');
    final lower = has('lower|mandibular');
    if ((upper && lower) ||
        has('both (?:jaws|arches)|full mouth') ||
        t.contains('(both)')) {
      return OrthoJaw.both;
    }
    if (upper) return OrthoJaw.upper;
    return lower ? OrthoJaw.lower : null;
  }

  /// The jaws [teeth] are in, numbered in [notation]; null when none is a
  /// tooth number.
  static OrthoJaw? orthoJawOfTeeth(
    Iterable<String> teeth, [
    String notation = 'fdi',
  ]) {
    var upper = false;
    var lower = false;
    for (final raw in teeth) {
      final t = raw.trim().toUpperCase();
      final n = int.tryParse(t);
      if (notation.toLowerCase() == 'universal') {
        // 1-16 and A-J are upper, 17-32 and K-T lower.
        final letter = RegExp(r'^[A-T]$').hasMatch(t);
        if (n != null && n >= 1 && n <= 32) {
          n <= 16 ? upper = true : lower = true;
        } else if (letter) {
          t.compareTo('J') <= 0 ? upper = true : lower = true;
        }
      } else if (isValid(t)) {
        // Quadrants 1, 2, 5 and 6 are upper.
        const {'1', '2', '5', '6'}.contains(t[0]) ? upper = true : lower = true;
      }
    }
    if (upper && lower) return OrthoJaw.both;
    if (upper) return OrthoJaw.upper;
    return lower ? OrthoJaw.lower : null;
  }

  /// [name] with whatever it says about the jaw replaced by [jaw].
  static String withOrthoJaw(String name, OrthoJaw jaw) {
    var base = name
        .replaceAll(_jawNote, '')
        .replaceAll(_jawWord, '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .replaceAll(RegExp(r'^[\s,-]+|[\s,-]+$'), '');
    if (base.isNotEmpty) base = base[0].toUpperCase() + base.substring(1);
    final note = switch (jaw) {
      OrthoJaw.upper => '(Upper)',
      OrthoJaw.lower => '(Lower)',
      OrthoJaw.both => '(Upper & Lower)',
    };
    return base.isEmpty ? note : '$base $note';
  }
}

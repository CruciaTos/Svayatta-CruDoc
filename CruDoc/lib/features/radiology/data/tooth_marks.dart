// What was found on which tooth, from every source on a study: the AI's
// reading, the boxes the dentist drew, and measured bone levels. The viewer,
// the report and the PDF all read it from here.

import 'package:flutter/painting.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/viewer/measure.dart';

/// `RadStudy.extras` key of the boxes drawn by hand: a list of findings,
/// each with its `imageId`.
const kHandMarksKey = 'toothMarks';

/// The surfaces a finding can name, by letter.
const kRadSurfaces = {
  'M': 'mesial',
  'O': 'occlusal',
  'D': 'distal',
  'B': 'buccal',
  'L': 'lingual',
};

/// The status of a finding a later AI reading gave again. The dentist has it
/// already, so it is never shown.
const kRepeatStatus = 'repeat';

/// Below this share of the root a measured bone level is kept as a
/// measurement only, not listed as bone loss.
const kBoneLossFrom = 0.15;

enum RadMarkSource { ai, hand, measured }

class RadToothMark {
  const RadToothMark({
    required this.imageId,
    required this.source,
    required this.finding,
  });

  final String imageId;
  final RadMarkSource source;
  final RadAiFinding finding;

  String get id => finding.id;
  String get tooth => finding.tooth;

  /// A dentist stands behind it. An AI suggestion waits until accepted.
  bool get confirmed => source != RadMarkSource.ai || finding.isAccepted;
  bool get waiting => source == RadMarkSource.ai && finding.isPending;

  /// The depth, grade and shape the dentist picked, as report words.
  List<String> get details => source == RadMarkSource.measured
      ? const []
      : [
          if (finding.kind == RadAiKind.caries ||
              finding.kind == RadAiKind.secondaryCaries)
            for (final d in RadDecayDepth.values)
              if (d.name == finding.decayDepth) radDepthWords(d),
          if (finding.kind == RadAiKind.boneLoss) ...[
            for (final g in RadBoneGrade.values)
              if (g.name == finding.boneGrade) radGradeWords(g),
            for (final s in RadBoneShape.values)
              if (s.name == finding.boneShape) radShapeWords(s),
          ],
        ];

  /// "Caries", "Caries (M, O), depth: dentin", "Bone loss, 32% of the root ·
  /// 4.1 mm".
  String get text => [_named, ...details].join(', ');

  String get _named {
    final f = finding;
    final note = f.label.trim();
    final name = note.isEmpty
        ? f.kind.label
        // A measured level says it all; so may a note ("Distal caries").
        : source == RadMarkSource.measured ||
              f.kind == RadAiKind.other ||
              RadAiKind.inText(note, planned: true).contains(f.kind)
        ? note
        : '${f.kind.label}: $note';
    final said = name.toLowerCase();
    final letters = [
      for (final ch in f.surface.toUpperCase().split(''))
        if (kRadSurfaces.containsKey(ch)) ch,
    ];
    return letters.every((l) => said.contains(kRadSurfaces[l]!))
        ? name
        : '$name (${letters.join(', ')})';
  }
}

List<Map<String, dynamic>> _maps(Object? list) => [
  if (list is List)
    for (final m in list)
      if (m is Map) Map<String, dynamic>.from(m),
];

/// Every finding on [s] that has not been turned down, by tooth (FDI order,
/// those without a tooth last). Suggestions come from the newest AI reading of
/// an image; what the dentist accepted or corrected stays from every reading.
List<RadToothMark> radToothMarks(RadStudy s, {bool withRejected = false}) {
  final out = <RadToothMark>[];
  final read = <String>{};
  for (final run in s.aiReads.reversed) {
    final image = '${run['imageId'] ?? ''}';
    final newest = read.add(image);
    for (final f in _maps(run['findings'])) {
      final finding = RadAiFinding.fromJson(f);
      if (finding.status == kRepeatStatus) continue;
      if (finding.isRejected && !withRejected) continue;
      if (!newest && !finding.isAccepted && !finding.isEdited) continue;
      out.add(
        RadToothMark(
          imageId: image,
          source: RadMarkSource.ai,
          finding: finding,
        ),
      );
    }
  }
  for (final f in _maps(s.extras[kHandMarksKey])) {
    out.add(
      RadToothMark(
        imageId: '${f['imageId'] ?? ''}',
        source: RadMarkSource.hand,
        finding: RadAiFinding.fromJson(f),
      ),
    );
  }
  for (final e in s.annotations.entries) {
    for (final a in e.value) {
      if (a.kind != RadAnnoKind.boneLevel) continue;
      final level = RadMeasure.boneLevel(a.points);
      if (level == null || level.part < kBoneLossFrom) continue;
      final mm = RadMeasure.mmPerPx(s, e.key);
      out.add(
        RadToothMark(
          imageId: e.key,
          source: RadMarkSource.measured,
          finding: RadAiFinding(
            id: a.id,
            kind: RadAiKind.boneLoss,
            label: 'Bone loss, ${RadMeasure.valueText(a, mm)}',
            confidence: 1,
            tooth: a.text,
            boneLossMm: mm == null ? null : level.px * mm,
          ),
        ),
      );
    }
  }
  int order(RadToothMark m) => int.tryParse(m.tooth) ?? 999;
  // Stable for one tooth: in the order found.
  final at = {for (var i = 0; i < out.length; i++) out[i]: i};
  return out..sort((a, b) {
    final t = order(a).compareTo(order(b));
    return t != 0 ? t : at[a]!.compareTo(at[b]!);
  });
}

/// [findings], a new reading of [imageId], with those the dentist has already
/// accepted or corrected marked as repeats, so nothing is asked about twice.
List<RadAiFinding> radMarkRepeats(
  RadStudy s,
  String imageId,
  List<RadAiFinding> findings,
) {
  final had = [
    for (final m in radToothMarks(s))
      if (m.imageId == imageId &&
          m.source == RadMarkSource.ai &&
          (m.confirmed || m.finding.isEdited))
        m.finding,
  ];
  return [
    for (final f in findings)
      had.any((h) => _sameFinding(h, f))
          ? f.copyWith(status: kRepeatStatus)
          : f,
  ];
}

/// Same kind, in the same place: boxes that clearly overlap, or on the same
/// tooth and touching (mesial and distal stay two findings).
bool _sameFinding(RadAiFinding a, RadAiFinding b) {
  if (a.kind != b.kind) return false;
  final sameTooth = a.tooth.isNotEmpty && a.tooth == b.tooth;
  final p = a.box, q = b.box;
  if (p == null || q == null) return sameTooth;
  final both = p.intersect(q);
  if (both.width <= 0 || both.height <= 0) return false;
  final over = both.width * both.height;
  return sameTooth ||
      over >= 0.5 * (p.width * p.height + q.width * q.height - over);
}

/// [s] with a box drawn by hand on [imageId].
RadStudy radWithHandMark(RadStudy s, String imageId, RadAiFinding f) =>
    s.copyWith(
      extras: {
        ...s.extras,
        kHandMarksKey: [
          for (final m in _maps(s.extras[kHandMarksKey]))
            if (m['id'] != f.id) m,
          {...f.toJson(), 'imageId': imageId},
        ],
      },
    );

/// [s] with the finding [id] changed wherever it is kept; a hand mark goes
/// away when [change] gives null.
RadStudy radChangeFinding(
  RadStudy s,
  String id,
  RadAiFinding? Function(RadAiFinding f) change,
) {
  Map<String, dynamic>? next(Map<String, dynamic> m) {
    if (m['id'] != id) return m;
    final f = change(RadAiFinding.fromJson(m));
    if (f == null) return null;
    return {
      ...m,
      // Empty ones are left out of toJson: taking one back must clear it.
      'chartId': '',
      'decayDepth': '',
      'boneGrade': '',
      'boneShape': '',
      ...f.toJson(),
      // A kind from a newer version keeps its own name.
      if (f.kind == RadAiKind.other &&
          m['kind'] != null &&
          RadAiKind.fromName(m['kind']) == RadAiKind.other)
        'kind': m['kind'],
    };
  }

  return s.copyWith(
    aiReads: [
      for (final run in s.aiReads)
        {
          ...run,
          'findings': [for (final m in _maps(run['findings'])) next(m) ?? m],
        },
    ],
    extras: {
      ...s.extras,
      if (s.extras[kHandMarksKey] != null)
        kHandMarksKey: [
          for (final m in _maps(s.extras[kHandMarksKey])) ?next(m),
        ],
    },
  );
}

/// How a kind is written on the tooth chart; both null when the chart has no
/// place for it.
({ToothCondition? condition, ToothTreatment? treatment}) radChartFor(
  RadAiKind k,
) => switch (k) {
  RadAiKind.caries || RadAiKind.secondaryCaries => (
    condition: ToothCondition.caries,
    treatment: null,
  ),
  RadAiKind.boneLoss => (condition: ToothCondition.boneLoss, treatment: null),
  RadAiKind.periapical => (
    condition: ToothCondition.periapicalLesion,
    treatment: null,
  ),
  RadAiKind.impacted => (condition: ToothCondition.impacted, treatment: null),
  RadAiKind.fractured => (condition: ToothCondition.fractured, treatment: null),
  RadAiKind.filling => (condition: ToothCondition.restored, treatment: null),
  RadAiKind.rootCanal => (condition: ToothCondition.rootCanal, treatment: null),
  RadAiKind.missing => (condition: ToothCondition.missing, treatment: null),
  RadAiKind.unerupted => (condition: ToothCondition.unerupted, treatment: null),
  RadAiKind.crown => (condition: null, treatment: ToothTreatment.crown),
  RadAiKind.bridge => (condition: null, treatment: ToothTreatment.bridge),
  RadAiKind.implant => (condition: null, treatment: ToothTreatment.implant),
  _ => (condition: null, treatment: null),
};

bool radCanChart(RadAiFinding f) {
  final c = radChartFor(f.kind);
  return DentalChart.isValid(f.tooth) &&
      (c.condition != null || c.treatment != null);
}

/// How a tooth reads with [kinds] found on it. A problem wins over past
/// treatment, and that over a missing tooth.
ToothState radToothState(Iterable<RadAiKind> kinds) {
  final groups = {
    for (final k in kinds)
      if (!k.onlyNoted) k.group,
  };
  if (groups.contains(RadToothGroup.problem)) return ToothState.needsCare;
  if (groups.contains(RadToothGroup.treated)) return ToothState.treated;
  if (kinds.contains(RadAiKind.missing)) return ToothState.missing;
  if (kinds.contains(RadAiKind.unerupted)) return ToothState.notErupted;
  return ToothState.healthy;
}

final _detail = RegExp(r', (depth|grade|shape): [a-z ]+?(?=[,;\n]| \(|$)');
final _fromXray = RegExp(r' \(from [^)]*\)');

/// Surfaces, where a line came from and a measured level: no words of their own.
final _aside = RegExp(r'\s*\([^)]*\)|, \d+% of the root[^,;\n]*');

/// Whether [text] says something the app has no word for.
bool radUnknownIn(String text) => text
    .replaceAll(_aside, '')
    .replaceAll(_detail, '')
    .split(RegExp(r'[;,\n]'))
    .any((p) => p.trim().isNotEmpty && RadAiKind.inText(p).isEmpty);

/// How a tooth reads from the words written for it. Words we don't know still
/// stand out.
ToothState radStateOfText(String text) {
  final kinds = RadAiKind.inText(text);
  return kinds.isEmpty || radUnknownIn(text)
      ? ToothState.needsCare
      : radToothState(kinds);
}

const _aiNote = ' (AI-assisted, confirmed)';

/// A finding's words as one part of a line: no ';' or line break of its own.
String _words(RadToothMark m) =>
    m.text.replaceAll(';', ',').replaceAll(RegExp(r'[\r\n]+'), ' ');

String _reportWords(RadToothMark m) =>
    m.source == RadMarkSource.ai ? '${_words(m)}$_aiNote' : _words(m);

List<String> _segments(String? line) => [
  for (final s in (line ?? '').split(';'))
    if (s.trim().isNotEmpty) s.trim(),
];

/// The confirmed findings as report text, by tooth, and those with no tooth.
/// Text brought in from another X-ray (see [radIncludeXray]) is left alone and
/// never stands in for a finding of this one.
({Map<String, String> teeth, List<String> general}) radReportText(
  RadStudy s, {
  Map<String, String> into = const {},
  bool Function(RadToothMark m)? skip,
}) {
  final teeth = {...into};
  final general = <String>[];
  final marks = [
    for (final m in radToothMarks(s))
      if (m.confirmed) m,
  ];
  for (final m in marks) {
    if (skip?.call(m) ?? false) continue;
    final text = _reportWords(m);
    final words = _words(m);
    if (!DentalChart.isValid(m.tooth)) {
      if (!general.contains(text)) general.add(text);
      continue;
    }
    final parts = _segments(teeth[m.tooth]);
    final own = parts.where((p) => !_fromXray.hasMatch(p)).toList();
    // The same finding written before its depth or grade was picked (or
    // changed): the line is brought up to date, not written twice.
    final said = {
      for (final o in marks)
        if (o.tooth == m.tooth) _reportWords(o),
    };
    final stale = own.indexWhere(
      (p) =>
          !said.contains(p) &&
          p.replaceAll(_detail, '') == text.replaceAll(_detail, ''),
    );
    // Written already, or typed by the dentist among other words. Another
    // finding's words don't stand in for this one.
    bool has(String p) {
      if (p == text || p == words) return true;
      if (said.contains(p)) return false;
      var rest = ', $p, ';
      for (final o in said) {
        if (o != text && o != words) rest = rest.replaceFirst(', $o, ', ', ');
      }
      return rest.contains(', $words, ') || rest.contains(', $text, ');
    }

    if (stale >= 0) {
      parts[parts.indexOf(own[stale])] = text;
    } else if (own.any(has)) {
      continue;
    } else {
      parts.add(text);
    }
    teeth[m.tooth] = parts.join('; ');
  }
  return (teeth: teeth, general: general);
}

// ───────────────────────── Areas ─────────────────────────

Set<RadArea> radAreasIn(Iterable<RadToothMark> marks) => {
  for (final m in marks) m.finding.kind.area,
};

/// The area being looked at: [picked], but only while there are findings in it
/// and in at least one other. Null shows everything.
RadArea? radActiveArea(Iterable<RadToothMark> marks, RadArea? picked) {
  final areas = radAreasIn(marks);
  return areas.length >= 2 && areas.contains(picked) ? picked : null;
}

List<RadToothMark> radInArea(List<RadToothMark> marks, RadArea? picked) {
  final area = radActiveArea(marks, picked);
  return area == null
      ? marks
      : [
          for (final m in marks)
            if (m.finding.kind.area == area) m,
        ];
}

/// Whether a finding of [after] is new, or has moved area, and would be hidden
/// by looking at [picked] only.
bool radHidesNew(RadStudy before, RadStudy after, RadArea picked) {
  final had = {
    for (final m in radToothMarks(before)) m.id: m.finding.kind.area,
  };
  return radToothMarks(after).any(
    (m) =>
        radShowsMark(m) &&
        m.finding.kind.area != picked &&
        had[m.id] != m.finding.kind.area,
  );
}

// ───────────────────── X-rays of one visit ─────────────────────

bool radIsDentalXray(RadStudy s) =>
    s.extras['fmx'] is Map ||
    const {
      RadModality.opg,
      RadModality.iopa,
      RadModality.bitewing,
      RadModality.occlusal,
    }.contains(s.modality);

/// The patient's other dental X-rays taken the same day as [main], oldest
/// first. A study with no patient is never joined to anything.
List<RadStudy> radSameVisit(RadStudy main, Iterable<RadStudy> all) {
  if (main.patientId.isEmpty || !radIsDentalXray(main)) return const [];
  final day = main.studyDate;
  return [
    for (final s in all)
      if (s.id != main.id &&
          s.patientId == main.patientId &&
          radIsDentalXray(s) &&
          s.studyDate.year == day.year &&
          s.studyDate.month == day.month &&
          s.studyDate.day == day.day)
        s,
  ]..sort(_taken);
}

int _taken(RadStudy a, RadStudy b) {
  var c = a.studyDate.compareTo(b.studyDate);
  if (c == 0) c = a.receivedAt.compareTo(b.receivedAt);
  return c != 0 ? c : a.id.compareTo(b.id);
}

String _xrayKindName(RadStudy s) =>
    s.extras['fmx'] is Map ? 'Full mouth' : s.modality.short;

/// What a finding from [s] is tagged with: "IOPA", or "IOPA 2" when the visit
/// has more than one. Never one already in [taken].
String radXrayLabel(
  RadStudy s,
  Iterable<RadStudy> visit, {
  Set<String> taken = const {},
}) {
  final name = _xrayKindName(s);
  final same =
      visit
          .where((o) => _xrayKindName(o) == name && o.id != s.id)
          .followedBy([s])
          .toList()
        ..sort(_taken);
  var n = same.length == 1 ? 1 : same.indexOf(s) + 1;
  var label = same.length == 1 ? name : '$name $n';
  while (taken.contains(label)) {
    label = '$name ${++n}';
  }
  return label;
}

String radFromTag(String label) => ' (from $label)';

/// [teeth] with the confirmed findings of [other] added, each saying which
/// X-ray it came from, and those with no tooth. Nothing already written is
/// merged or changed, apart from an older wording of this X-ray's own line.
({Map<String, String> teeth, List<String> general}) radIncludeXray(
  RadStudy other,
  String label,
  Map<String, String> teeth, {
  bool Function(RadToothMark m)? skip,
}) {
  final out = {...teeth};
  final general = <String>[];
  final tag = radFromTag(label);
  String tagged(RadToothMark m) => '${_reportWords(m)}$tag';
  final marks = [
    for (final m in radToothMarks(other))
      if (m.confirmed) m,
  ];
  for (final m in marks) {
    if (skip?.call(m) ?? false) continue;
    final text = tagged(m);
    if (!DentalChart.isValid(m.tooth)) {
      if (!general.contains(text)) general.add(text);
      continue;
    }
    final parts = _segments(out[m.tooth]);
    // Also when the dentist added words around it.
    if (parts.any((p) => ', $p'.contains(', $text'))) continue;
    final said = {
      for (final o in marks)
        if (o.tooth == m.tooth) tagged(o),
    };
    final stale = parts.indexWhere(
      (p) =>
          !said.contains(p) &&
          p.endsWith(tag) &&
          p.replaceAll(_detail, '') == text.replaceAll(_detail, ''),
    );
    stale >= 0 ? parts[stale] = text : parts.add(text);
    out[m.tooth] = parts.join('; ');
  }
  return (teeth: out, general: general);
}

/// [part] without what the X-ray tagged [tag] put there: the words remembered
/// as written, else everything up to the tag. Words added to it stay.
String _without(String part, String tag, Iterable<String> wrote) {
  if (!part.contains(tag)) return part;
  var rest = part;
  for (final w
      in wrote.toList()..sort((a, b) => b.length.compareTo(a.length))) {
    rest = rest.replaceFirst(w, '');
  }
  if (rest.contains(tag)) {
    rest = rest.substring(rest.lastIndexOf(tag) + tag.length);
  }
  return rest
      .replaceAll(RegExp(r',(\s*,)+'), ',')
      .replaceAll(RegExp(r'^[\s,.:-]+|[\s,:-]+$'), '');
}

/// [teeth] without what came from the X-ray [label].
Map<String, String> radWithoutXray(
  Map<String, String> teeth,
  String label, {
  Iterable<String> wrote = const [],
}) {
  final tag = radFromTag(label);
  final out = <String, String>{};
  for (final e in teeth.entries) {
    if (!e.value.contains(tag)) {
      out[e.key] = e.value;
      continue;
    }
    final left = [
      for (final p in _segments(e.value)) _without(p, tag, wrote),
    ].where((p) => p.isNotEmpty).join('; ');
    if (left.isNotEmpty) out[e.key] = left;
  }
  return out;
}

/// A report section's words without what came from the X-ray [label].
String radWithoutXrayLines(
  String body,
  String label, {
  Iterable<String> wrote = const [],
}) {
  final tag = radFromTag(label);
  return [
    for (final l in body.split('\n'))
      if (!l.contains(tag))
        l
      else if (_without(l.trim(), tag, wrote) case final rest
          when rest.isNotEmpty)
        rest,
  ].join('\n').trim();
}

// ───────────────────── Lines that follow their finding ─────────────────────

/// The key of [RadReport.written] for [m] on the X-ray tagged [label] ('' for
/// the report's own study).
String _writtenKey(String label, RadToothMark m) =>
    '$label|${m.imageId}|${m.id}';

/// The report's finding lines brought up to date with [xrays]: its own study
/// with the label '', and the included ones with theirs. [bodies] are the
/// section texts and [written] what was put in for each finding before.
///
/// A line is replaced or taken out only while it still reads exactly as it was
/// written. What the dentist typed or changed is left alone. [general] holds
/// the new lines for findings with no tooth.
({
  Map<String, String> teeth,
  List<String> bodies,
  List<String> general,
  Map<String, RadWritten> written,
})
radUpdateReport(
  List<({RadStudy study, String label})> xrays, {
  required Map<String, String> teeth,
  List<String> bodies = const [],
  Map<String, RadWritten> written = const {},
}) {
  final now = <String, RadWritten>{
    for (final x in xrays)
      for (final m in radToothMarks(x.study))
        if (m.confirmed)
          _writtenKey(x.label, m): (
            tooth: DentalChart.isValid(m.tooth) ? m.tooth : '',
            text: x.label.isEmpty
                ? _reportWords(m)
                : '${_reportWords(m)}${radFromTag(x.label)}',
          ),
  };
  final here = {for (final x in xrays) x.label};
  final wanted = now.values.toSet();
  var out = {...teeth};
  final text = [...bodies];
  final kept = {...written};

  // Lines whose finding has changed, moved or gone.
  for (final e in written.entries) {
    // An X-ray that can't be read now keeps its lines.
    if (!here.contains(e.key.split('|').first)) continue;
    final old = e.value, next = now[e.key];
    if (next == old) continue;
    kept.remove(e.key);
    // Another finding says the very same: the line is still right.
    if (wanted.contains(old)) continue;
    final swap = next != null && next.tooth == old.tooth ? next : null;
    if (old.tooth.isEmpty) {
      for (var i = 0; i < text.length; i++) {
        final lines = text[i].split('\n');
        final at = lines.indexWhere((l) => l.trim() == old.text);
        if (at < 0) continue;
        if (swap == null) {
          lines.removeAt(at);
        } else {
          lines[at] = swap.text;
          kept[e.key] = swap;
        }
        text[i] = lines.join('\n').trim();
        break;
      }
    } else {
      final parts = _segments(out[old.tooth]);
      final at = parts.indexOf(old.text);
      if (at < 0) continue;
      if (swap == null || parts.contains(swap.text)) {
        parts.removeAt(at);
      } else {
        parts[at] = swap.text;
        kept[e.key] = swap;
      }
      parts.isEmpty
          ? out.remove(old.tooth)
          : out[old.tooth] = parts.join('; ');
    }
  }

  // Written before and not changed since: left as the dentist has it now, and
  // added again only when nothing of it is there.
  bool left(String key) {
    final w = written[key];
    if (w == null || w != now[key]) return false;
    if (w.tooth.isNotEmpty) return (out[w.tooth] ?? '').isNotEmpty;
    final tagged = _fromXray.hasMatch(w.text);
    return text.any(
      (b) => b
          .split('\n')
          .any((l) => l.contains(w.text) && (tagged || !_fromXray.hasMatch(l))),
    );
  }

  final had = {...out};
  final general = <String>[];
  for (final x in xrays) {
    bool skip(RadToothMark m) => left(_writtenKey(x.label, m));
    final more = x.label.isEmpty
        ? radReportText(x.study, into: out, skip: skip)
        : radIncludeXray(x.study, x.label, out, skip: skip);
    out = more.teeth;
    general.addAll([
      for (final g in more.general)
        if (!general.contains(g) &&
            !text.any((b) => b.split('\n').any((l) => l.trim() == g)))
          g,
    ]);
  }

  // Only what was put in here is remembered, never a line already there.
  for (final e in now.entries) {
    final w = e.value;
    final added = w.tooth.isEmpty
        ? general.contains(w.text)
        : _segments(out[w.tooth]).contains(w.text) &&
              !_segments(had[w.tooth]).contains(w.text);
    if (added || kept.values.contains(w)) kept[e.key] = w;
  }
  return (teeth: out, bodies: text, general: general, written: kept);
}

// ───────────────────── Bone level for the gum chart ─────────────────────

/// For each tooth, the bone levels in mm on the newest X-ray that has one,
/// measured with the bone level tool on a scaled image. An AI's guess of mm is
/// never used. Several on one X-ray are all kept, the largest first. These are
/// not probing depths or attachment loss.
Map<String, ({DateTime date, List<double> mm})> radBoneLevels(
  Iterable<RadStudy> studies,
) {
  final out = <String, ({DateTime date, List<double> mm})>{};
  for (final s in studies.toList()..sort((a, b) => _taken(b, a))) {
    if (s.modality == RadModality.photo) continue;
    final here = <String, List<double>>{};
    for (final e in s.annotations.entries) {
      final scale = RadMeasure.mmPerPx(s, e.key);
      if (scale == null) continue;
      for (final a in e.value) {
        if (a.kind != RadAnnoKind.boneLevel) continue;
        final level = RadMeasure.boneLevel(a.points);
        if (level == null || !DentalChart.isValid(a.text)) continue;
        (here[a.text] ??= []).add(level.px * scale);
      }
    }
    for (final e in here.entries) {
      out.putIfAbsent(
        e.key,
        () => (date: s.studyDate, mm: e.value..sort((a, b) => b.compareTo(a))),
      );
    }
  }
  return out;
}

/// The most bone loss measured on [studies], in % of the root, for staging gum
/// disease: each tooth on the newest X-ray that has it, and of those the worst.
/// No scale is needed. Milk teeth and the teeth [without] are left out.
({int pct, String tooth, DateTime date})? radWorstBoneLoss(
  Iterable<RadStudy> studies, {
  Set<String> without = const {},
}) {
  ({int pct, String tooth, DateTime date})? worst;
  final seen = <String>{...without};
  for (final s in studies.toList()..sort((a, b) => _taken(b, a))) {
    if (s.modality == RadModality.photo) continue;
    final here = <String>{};
    for (final a in s.annotations.values.expand((list) => list)) {
      if (a.kind != RadAnnoKind.boneLevel ||
          !DentalChart.isValid(a.text) ||
          DentalChart.isPrimary(a.text) ||
          seen.contains(a.text)) {
        continue;
      }
      final level = RadMeasure.boneLevel(a.points);
      if (level == null) continue;
      here.add(a.text);
      final pct = (level.part * 100).round();
      if (worst == null || pct > worst.pct) {
        worst = (pct: pct, tooth: a.text, date: s.studyDate);
      }
    }
    seen.addAll(here);
  }
  return worst;
}

/// [box] (parts of the image) with room around it, at least a fifth of the
/// image's short side, kept inside the image. For a close-up picture.
Rect radCloseUp(Rect box, Size image) {
  final short = image.shortestSide;
  final b = Rect.fromLTRB(
    box.left * image.width,
    box.top * image.height,
    box.right * image.width,
    box.bottom * image.height,
  );
  final side = [b.longestSide * 1.8, short / 5].reduce((a, c) => a > c ? a : c);
  final w = side.clamp(1.0, image.width), h = side.clamp(1.0, image.height);
  final l = (b.center.dx - w / 2).clamp(0.0, image.width - w);
  final t = (b.center.dy - h / 2).clamp(0.0, image.height - h);
  return Rect.fromLTWH(l, t, w, h);
}

/// Under this an AI suggestion is left out: it would mostly be noise.
const kShowSuggestionFrom = 0.30;

/// Under this a suggestion is something to look at, not a likely finding.
const kLikelyFrom = 0.50;

bool radShowsMark(RadToothMark m) =>
    !m.waiting || m.finding.confidence >= kShowSuggestionFrom;

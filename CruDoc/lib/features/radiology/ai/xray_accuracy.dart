// How good the X-ray second read is, measured against what dentists marked.
// Used by tool/xray_accuracy.dart; see docs/xray_accuracy.md. No Flutter.

import 'dart:convert';
import 'dart:math' as math;

/// One problem marked on an X-ray, by a dentist or by the AI.
class XrayMark {
  const XrayMark({
    required this.image,
    required this.kind,
    this.tooth = '',
    this.box,
    this.confidence,
  });

  final String image;

  /// 'caries', 'boneLoss', 'periapical' or 'impacted'.
  final String kind;

  /// FDI, or '' when none was given.
  final String tooth;

  /// Left, top, right, bottom as fractions of the image; null when not drawn.
  final (double, double, double, double)? box;

  /// The AI's own guess, 0 to 1.
  final double? confidence;
}

const kXrayKinds = ['caries', 'boneLoss', 'periapical', 'impacted'];

/// The counts for one kind of problem, or for all of them.
class XrayScore {
  const XrayScore({
    required this.images,
    required this.real,
    required this.found,
    required this.extra,
    required this.toothRight,
    required this.toothKnown,
  });

  final int images;

  /// Problems the dentists marked.
  final int real;

  /// Of those, how many the AI marked too.
  final int found;

  /// AI marks that match nothing the dentists marked.
  final int extra;

  /// Of the found ones where both gave a tooth, how many gave the same.
  final int toothRight;
  final int toothKnown;

  double? get foundShare => real == 0 ? null : found / real;
  double get extraPerImage => images == 0 ? 0 : extra / images;
  double? get toothShare => toothKnown == 0 ? null : toothRight / toothKnown;

  /// Where the true share is likely to lie (Wilson, 95%): 200 X-rays say
  /// little about a problem that was on only ten of them.
  (double, double)? get foundRange {
    if (real == 0) return null;
    const z = 1.96;
    final n = real, p = found / real;
    final mid = p + z * z / (2 * n);
    final half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n));
    final d = 1 + z * z / n;
    return (math.max(0, (mid - half) / d), math.min(1, (mid + half) / d));
  }

  /// The plan's minimum before a patient sees any of this: at least 8 in 10
  /// clear problems, and no more than one false alarm for each X-ray.
  bool get meetsMinimum => (foundShare ?? 0) >= 0.8 && extraPerImage <= 1;
}

/// The AI's marks set against the dentists'.
class XrayMatch {
  XrayMatch._(this.pairs, this.missed, this.extra);

  final List<({XrayMark real, XrayMark ai})> pairs;
  final List<XrayMark> missed;
  final List<XrayMark> extra;
}

/// Pairs each AI mark with at most one real one of the same kind on the same
/// image: the boxes overlap, or the tooth is the same.
XrayMatch matchMarks(List<XrayMark> real, List<XrayMark> ai) {
  final options = <(double, int, int)>[];
  for (var i = 0; i < real.length; i++) {
    for (var j = 0; j < ai.length; j++) {
      final r = real[i], a = ai[j];
      if (r.image != a.image || r.kind != a.kind) continue;
      final over = overlap(r.box, a.box);
      final sameTooth = r.tooth.isNotEmpty && r.tooth == a.tooth;
      if (over < 0.2 && !sameTooth) continue;
      options.add((over + (sameTooth ? 1 : 0), i, j));
    }
  }
  options.sort((a, b) => b.$1.compareTo(a.$1));
  final usedReal = <int>{}, usedAi = <int>{};
  final pairs = <({XrayMark real, XrayMark ai})>[];
  for (final (_, i, j) in options) {
    if (usedReal.contains(i) || usedAi.contains(j)) continue;
    usedReal.add(i);
    usedAi.add(j);
    pairs.add((real: real[i], ai: ai[j]));
  }
  return XrayMatch._(
    pairs,
    [
      for (var i = 0; i < real.length; i++)
        if (!usedReal.contains(i)) real[i],
    ],
    [
      for (var j = 0; j < ai.length; j++)
        if (!usedAi.contains(j)) ai[j],
    ],
  );
}

/// The shared area of two boxes over their joint area.
double overlap(
  (double, double, double, double)? a,
  (double, double, double, double)? b,
) {
  if (a == null || b == null) return 0;
  final w = math.min(a.$3, b.$3) - math.max(a.$1, b.$1);
  final h = math.min(a.$4, b.$4) - math.max(a.$2, b.$2);
  if (w <= 0 || h <= 0) return 0;
  double area((double, double, double, double) r) =>
      (r.$3 - r.$1) * (r.$4 - r.$2);
  final shared = w * h;
  return shared / (area(a) + area(b) - shared);
}

/// The score for each kind that was marked by anyone, and for all together.
Map<String, XrayScore> scoreMarks(
  Set<String> images,
  List<XrayMark> real,
  List<XrayMark> ai,
) {
  final m = matchMarks(
    [
      for (final r in real)
        if (images.contains(r.image)) r,
    ],
    [
      for (final a in ai)
        if (images.contains(a.image)) a,
    ],
  );
  XrayScore of(bool Function(XrayMark) of) {
    final pairs = m.pairs.where((p) => of(p.real)).toList();
    final both = pairs
        .where((p) => p.real.tooth.isNotEmpty && p.ai.tooth.isNotEmpty)
        .toList();
    return XrayScore(
      images: images.length,
      real: pairs.length + m.missed.where(of).length,
      found: pairs.length,
      extra: m.extra.where(of).length,
      toothRight: both.where((p) => p.real.tooth == p.ai.tooth).length,
      toothKnown: both.length,
    );
  }

  return {
    for (final k in kXrayKinds) k: of((x) => x.kind == k),
    'all': of((_) => true),
  };
}

/// How often the AI was right when it said it was this sure. "80% sure" is
/// only worth something if about 8 in 10 of those are real.
List<({String band, int marks, int right})> sureness(
  Set<String> images,
  List<XrayMark> real,
  List<XrayMark> ai,
) {
  final m = matchMarks(real, [
    for (final a in ai)
      if (images.contains(a.image)) a,
  ]);
  final right = {for (final p in m.pairs) p.ai};
  final all = [...right, ...m.extra];
  const bands = [0.0, 0.5, 0.6, 0.7, 0.8, 0.9, 1.01];
  return [
    for (var i = 0; i + 1 < bands.length; i++)
      () {
        final here = all.where((a) {
          final c = a.confidence;
          return c != null && c >= bands[i] && c < bands[i + 1];
        }).toList();
        return (
          band: i == 0
              ? 'under 50%'
              : '${(bands[i] * 100).round()} to '
                    '${math.min(100, (bands[i + 1] * 100).round())}%',
          marks: here.length,
          right: here.where(right.contains).length,
        );
      }(),
  ];
}

/// Reads marks from a CSV with a header: image, kind, tooth, x0, y0, x1, y1,
/// confidence. The order does not matter, and all but the first two may be
/// left out. Throws [FormatException] naming the line.
List<XrayMark> readMarks(String csv) {
  final rows = _rows(csv);
  if (rows.isEmpty) return const [];
  final head = [for (final h in rows.first) h.trim().toLowerCase()];
  int col(String name) => head.indexOf(name);
  if (col('image') < 0 || col('kind') < 0) {
    throw const FormatException('The first line needs "image" and "kind".');
  }
  final out = <XrayMark>[];
  for (var i = 1; i < rows.length; i++) {
    String at(String name) {
      final c = col(name);
      return c < 0 || c >= rows[i].length ? '' : rows[i][c].trim();
    }

    Never bad(String why) => throw FormatException('Line ${i + 1}: $why');
    final image = at('image');
    if (image.isEmpty) bad('no image name');
    final kind = kXrayKinds
        .where((k) => k.toLowerCase() == at('kind').toLowerCase())
        .firstOrNull;
    if (kind == null) {
      bad('"${at('kind')}" is not one of ${kXrayKinds.join(', ')}');
    }
    final sides = [
      for (final s in const ['x0', 'y0', 'x1', 'y1']) at(s),
    ];
    (double, double, double, double)? box;
    if (sides.any((s) => s.isNotEmpty)) {
      final n = [for (final s in sides) double.tryParse(s)];
      if (n.any((v) => v == null || v < 0 || v > 1)) {
        bad('x0, y0, x1 and y1 must each be from 0 to 1');
      }
      final [a, b, c, d] = [for (final v in n) v!];
      box = (math.min(a, c), math.min(b, d), math.max(a, c), math.max(b, d));
    }
    out.add(
      XrayMark(
        image: image,
        kind: kind,
        tooth: at('tooth'),
        box: box,
        confidence: double.tryParse(at('confidence')),
      ),
    );
  }
  return out;
}

String writeMarks(List<XrayMark> marks) => [
  'image,kind,tooth,x0,y0,x1,y1,confidence',
  for (final m in marks)
    [
      m.image.contains(RegExp('[",]'))
          ? '"${m.image.replaceAll('"', '""')}"'
          : m.image,
      m.kind,
      m.tooth,
      if (m.box case final b?) ...[
        for (final v in [b.$1, b.$2, b.$3, b.$4]) v.toStringAsFixed(4),
      ] else ...[
        '',
        '',
        '',
        '',
      ],
      m.confidence?.toStringAsFixed(2) ?? '',
    ].join(','),
  '',
].join('\n');

/// Image names from a CSV with an "image" column, healthy mouths included:
/// a file with no mark must still count, or false alarms look rarer.
Set<String> readImages(String csv) {
  final rows = _rows(csv);
  if (rows.isEmpty) return const {};
  final c = [for (final h in rows.first) h.trim().toLowerCase()]
      .indexOf('image');
  if (c < 0) throw const FormatException('The first line needs "image".');
  return {
    for (final r in rows.skip(1))
      if (c < r.length && r[c].trim().isNotEmpty) r[c].trim(),
  };
}

List<List<String>> _rows(String csv) {
  final out = <List<String>>[];
  for (final line in csv.replaceAll('\uFEFF', '').split(RegExp(r'\r?\n'))) {
    if (line.trim().isEmpty) continue;
    final cells = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (ch == ',' && !quoted) {
        cells.add('$cell');
        cell.clear();
      } else {
        cell.write(ch);
      }
    }
    out.add([...cells, '$cell']);
  }
  return out;
}

/// The page to read, in plain words.
String accuracyReport(
  Set<String> images,
  List<XrayMark> real,
  List<XrayMark> ai,
) {
  const names = {
    'caries': 'Decay',
    'boneLoss': 'Bone loss',
    'periapical': 'Root infection',
    'impacted': 'Impacted teeth',
    'all': 'All together',
  };
  String pct(double? v) => v == null ? '-' : '${(v * 100).round()}%';
  final scores = scoreMarks(images, real, ai);
  final healthy = images.difference({for (final r in real) r.image});
  final alarmed = {
    for (final a in ai)
      if (healthy.contains(a.image)) a.image,
  };
  final b = StringBuffer()
    ..writeln('# X-ray second read: how often it is right')
    ..writeln()
    ..writeln('${images.length} X-rays, ${healthy.length} with no problem.')
    ..writeln()
    ..writeln(
      '| Problem | Marked by dentists | Found by the AI | Likely range | '
      'False alarms per X-ray | Tooth number right | Meets the minimum |',
    )
    ..writeln('|---|---|---|---|---|---|---|');
  for (final e in scores.entries) {
    final s = e.value, r = s.foundRange;
    b.writeln(
      '| ${names[e.key]} | ${s.real} | ${s.found} (${pct(s.foundShare)}) | '
      '${r == null ? '-' : '${pct(r.$1)} to ${pct(r.$2)}'} | '
      '${s.extraPerImage.toStringAsFixed(2)} | ${pct(s.toothShare)} | '
      '${s.real < 30
          ? 'Too few to say'
          : s.meetsMinimum
          ? 'Yes'
          : 'No'} |',
    );
  }
  b
    ..writeln()
    ..writeln(
      'Minimum: at least 80% found, and no more than 1 false alarm for each '
      'X-ray. The dentists set the final numbers.',
    )
    ..writeln()
    ..writeln(
      healthy.isEmpty
          ? 'No healthy X-ray was in the set. Add some: without them the '
                'false alarms look rarer than they are.'
          : 'It marked a problem on ${alarmed.length} of the '
                '${healthy.length} healthy X-rays.',
    )
    ..writeln()
    ..writeln('## When it says how sure it is')
    ..writeln()
    ..writeln('| It says | Marks | Really there |')
    ..writeln('|---|---|---|');
  for (final s in sureness(images, real, ai)) {
    if (s.marks == 0) continue;
    b.writeln(
      '| ${s.band} | ${s.marks} | ${s.right} '
      '(${pct(s.right / s.marks)}) |',
    );
  }
  return '$b';
}

/// Where two dentists differ, for a third to settle.
String compareReport(List<XrayMark> a, List<XrayMark> b) {
  final m = matchMarks(a, b);
  final teeth = [
    for (final p in m.pairs)
      if (p.real.tooth != p.ai.tooth) p,
  ];
  String line(XrayMark x) =>
      '- ${x.image}: ${x.kind}${x.tooth.isEmpty ? '' : ', tooth ${x.tooth}'}';
  final out = StringBuffer()
    ..writeln('${m.pairs.length} the same')
    ..writeln()
    ..writeln('Only the first dentist marked (${m.missed.length}):');
  m.missed.map(line).forEach(out.writeln);
  out
    ..writeln()
    ..writeln('Only the second dentist marked (${m.extra.length}):');
  m.extra.map(line).forEach(out.writeln);
  out
    ..writeln()
    ..writeln('Same problem, another tooth number (${teeth.length}):');
  for (final p in teeth) {
    out.writeln(
      '${line(p.real)}, or ${p.ai.tooth.isEmpty ? 'none' : p.ai.tooth}',
    );
  }
  return '$out';
}

/// The marks in the AI's raw answer. Throws when it cannot be read, so that a
/// failed picture is never counted as "found nothing".
List<XrayMark> marksFromReply(String body, String image) {
  final reply = jsonDecode(body);
  final candidates = reply is Map ? reply['candidates'] : null;
  final first = candidates is List && candidates.isNotEmpty
      ? candidates.first
      : null;
  final content = first is Map ? first['content'] : null;
  final parts = content is Map ? content['parts'] : null;
  if (parts is! List) throw const FormatException('The AI gave no answer.');
  final text = [
    for (final p in parts)
      if (p is Map && p['thought'] != true && p['text'] is String)
        p['text'] as String,
  ].join();
  final start = text.indexOf(RegExp(r'[\[{]'));
  final end = text.lastIndexOf(RegExp(r'[\]}]'));
  if (start < 0 || end < start) {
    throw const FormatException('The AI gave no list.');
  }
  final decoded = jsonDecode(text.substring(start, end + 1));
  final list = decoded is Map ? decoded['findings'] : decoded;
  if (list is! List) throw const FormatException('The AI gave no list.');
  return [
    for (final f in list.take(20))
      if (f is Map && kXrayKinds.contains(f['kind']))
        XrayMark(
          image: image,
          kind: f['kind'] as String,
          tooth: '${f['tooth'] ?? ''}'.trim(),
          box: _box(f['box']),
          confidence: f['confidence'] is num
              ? (f['confidence'] as num).toDouble().clamp(0.0, 1.0)
              : null,
        ),
  ];
}

(double, double, double, double)? _box(Object? raw) {
  if (raw is! List || raw.length != 4 || raw.any((v) => v is! num)) return null;
  final [a, b, c, d] = [
    for (final v in raw) (v as num).toDouble().clamp(0.0, 1.0),
  ];
  return (math.min(a, c), math.min(b, d), math.max(a, c), math.max(b, d));
}

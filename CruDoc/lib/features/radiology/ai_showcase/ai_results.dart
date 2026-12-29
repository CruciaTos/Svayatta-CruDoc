// What the AI server will answer for the features that have no model yet.
// Boxes, points and outlines are fractions 0..1 of the picture. A broken item
// is left out; nothing here throws, whatever the answer holds.

import 'dart:ui';

import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/ai/finding_kinds.dart';

List<T> _list<T>(Object? json, T? Function(Map m) item) => [
  if (json case final List list)
    for (final e in list)
      if (e case final Map m) ?item(m),
];

String _model(Object? json) => json is Map ? '${json['model'] ?? ''}' : '';

String? _tooth(Object? v) => v is String && DentalChart.isValid(v) ? v : null;

bool _part(Object? v) => v is num && v >= 0 && v <= 1;

/// Null when not said: unknown is not 0.
double? _confidence(Object? v) => _part(v) ? (v as num).toDouble() : null;

int? _count(Object? v) => v is int && v >= 0 ? v : null;

Rect? _box(Object? v) {
  if (v is! List || v.length != 4 || !v.every(_part)) return null;
  final [x, y, w, h] = [for (final n in v) (n as num).toDouble()];
  return w > 0 && h > 0 ? Rect.fromLTWH(x, y, w, h) : null;
}

/// Empty when fewer than three good points: that is no outline.
List<Offset> _outline(Object? v) {
  final points = [
    if (v case final List list)
      for (final p in list)
        if (p case [final x, final y] when _part(x) && _part(y))
          Offset((x as num).toDouble(), (y as num).toDouble()),
  ];
  return points.length < 3 ? const [] : points;
}

/// POST /v1/teeth
class AiTeethResult {
  const AiTeethResult(this.model, this.teeth);

  factory AiTeethResult.fromJson(Object? json) {
    final seen = <String>{};
    return AiTeethResult(
      _model(json),
      _list(json is Map ? json['teeth'] : null, (m) {
        final tooth = _tooth(m['tooth']);
        final box = _box(m['box']);
        if (tooth == null || box == null || !seen.add(tooth)) return null;
        return AiToothShape(
          tooth: tooth,
          box: box,
          outline: _outline(m['outline']),
          confidence: _confidence(m['confidence']),
        );
      }),
    );
  }

  final String model;
  final List<AiToothShape> teeth;
}

class AiToothShape {
  const AiToothShape({
    required this.tooth,
    required this.box,
    this.outline = const [],
    this.confidence,
  });

  final String tooth; // FDI
  final Rect box;
  final List<Offset> outline;
  final double? confidence;
}

/// POST /v1/films
class AiFilmsResult {
  const AiFilmsResult(this.model, this.films);

  factory AiFilmsResult.fromJson(Object? json) => AiFilmsResult(
    _model(json),
    _list(json is Map ? json['films'] : null, (m) {
      final image = _count(m['image']);
      if (image == null) return null;
      return AiFilm(
        image,
        _list(m['findings'], (f) {
          final tooth = _tooth(f['tooth']);
          final box = _box(f['box']);
          final outline = _outline(f['outline']);
          // With neither there is nowhere to show it.
          if (tooth == null || (box == null && outline.isEmpty)) return null;
          final finding = AiToothFinding._read(f);
          if (finding == null) return null;
          return AiFilmFinding(
            finding: finding,
            tooth: tooth,
            box: box,
            outline: outline,
          );
        }),
      );
    }),
  );

  final String model;
  final List<AiFilm> films;
}

class AiFilm {
  const AiFilm(this.image, this.findings);

  /// Which of the pictures sent, from 0.
  final int image;
  final List<AiFilmFinding> findings;
}

class AiToothFinding {
  const AiToothFinding(this.kind, this.label, this.confidence);

  static AiToothFinding? _read(Map m) {
    final name = m['kind'];
    if (name is! String || name.isEmpty) return null;
    final kind = RadAiKind.fromName(name);
    final label = m['label'];
    return AiToothFinding(
      kind,
      label is String && label.trim().isNotEmpty ? label.trim() : kind.label,
      _confidence(m['confidence']),
    );
  }

  final RadAiKind kind;
  final String label;
  final double? confidence;
}

class AiFilmFinding {
  const AiFilmFinding({
    required this.finding,
    required this.tooth,
    this.box,
    this.outline = const [],
  });

  final AiToothFinding finding;
  final String tooth;
  final Rect? box;
  final List<Offset> outline;
}

/// POST /v1/scan-report
class AiScanReport {
  const AiScanReport(this.model, this.teeth);

  factory AiScanReport.fromJson(Object? json) {
    final teeth = <String, AiScanTooth>{};
    _list(json is Map ? json['teeth'] : null, (m) {
      final tooth = _tooth(m['tooth']);
      if (tooth == null) return null;
      final lesion = m['lesion_mm3'];
      return teeth.putIfAbsent(
        tooth,
        () => AiScanTooth(
          tooth: tooth,
          missing: m['missing'] is bool ? m['missing'] as bool : null,
          roots: _count(m['roots']),
          canals: _count(m['canals']),
          findings: _list(m['findings'], AiToothFinding._read),
          lesionMm3: lesion is num && lesion.isFinite && lesion >= 0
              ? lesion.toDouble()
              : null,
        ),
      );
    });
    return AiScanReport(_model(json), teeth);
  }

  final String model;

  /// By FDI number. A tooth not here was not reported on.
  final Map<String, AiScanTooth> teeth;
}

class AiScanTooth {
  const AiScanTooth({
    required this.tooth,
    this.missing,
    this.roots,
    this.canals,
    this.findings = const [],
    this.lesionMm3,
  });

  final String tooth;

  /// Null when the answer did not say.
  final bool? missing;
  final int? roots, canals;
  final List<AiToothFinding> findings;

  /// Size of a root infection; null when not measured.
  final double? lesionMm3;
}

/// What a dentist should explain to the patient.
enum AiTalkTopic {
  problem('The problem'),
  options('The choices'),
  risks('The risks'),
  cost('The cost'),
  aftercare('Care afterwards');

  const AiTalkTopic(this.label);
  final String label;
}

/// POST /v1/talk
class AiTalkResult {
  const AiTalkResult(this.model, this.points);

  factory AiTalkResult.fromJson(Object? json) {
    final points = <AiTalkTopic, AiTalkPoint>{};
    _list(json is Map ? json['points'] : null, (m) {
      final topic = AiTalkTopic.values
          .where((t) => t.name == m['topic'])
          .firstOrNull;
      final said = m['said'];
      if (topic == null || said is! bool) return null;
      final quote = m['quote'];
      return points.putIfAbsent(
        topic,
        () => AiTalkPoint(said, quote is String ? quote.trim() : ''),
      );
    });
    return AiTalkResult(_model(json), points);
  }

  final String model;

  /// A topic not here was not checked, which is not the same as not said.
  final Map<AiTalkTopic, AiTalkPoint> points;
}

class AiTalkPoint {
  const AiTalkPoint(this.said, this.quote);

  final bool said;
  final String quote;
}

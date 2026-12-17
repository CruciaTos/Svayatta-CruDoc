import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart'
    show DentalPanelDialog;
import 'package:doctor_management_app/features/scribe/domain/session_note_sections.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// General adult ranges used to flag a reading. These are general flags to
/// prompt a second look, not clinical advice or a diagnosis.
abstract final class VitalRanges {
  // Blood pressure, mmHg.
  static const double bpHighSys = 140;
  static const double bpHighDia = 90;
  static const double bpVeryHighSys = 180;
  static const double bpVeryHighDia = 120;
  static const double bpLowSys = 90;
  static const double bpLowDia = 60;

  // Temperature, degrees C.
  static const double tempFever = 38.0;
  static const double tempLow = 35.5;

  // Heart rate, per minute.
  static const double hrFast = 100;
  static const double hrSlow = 60;

  // Oxygen saturation, percent.
  static const double spo2Low = 95;
  static const double spo2VeryLow = 90;
}

/// A short neutral note on a reading, with the way it is off.
class VitalHint {
  const VitalHint(this.text, {required this.up});

  final String text;

  /// Above the usual range (true) or below it (false).
  final bool up;
}

/// One dated reading of a vital, as written in that visit's note.
class VitalReading {
  const VitalReading({required this.date, required this.text, this.label = ''});

  final DateTime date;
  final String text;
  final String label;
}

/// The vitals that have a trend sheet.
bool isTrendVital(String label) =>
    label == 'BP' || label == 'HR' || label == 'Temp' || label == 'SpO₂';

final _number = RegExp(r'\d+(?:\.\d+)?');

/// "138/88" as systolic and diastolic; null when it is not a pressure.
({double sys, double dia})? parseBp(String text) {
  final m = RegExp(r'(\d{2,3})\s*/\s*(\d{2,3})').firstMatch(text);
  if (m == null) return null;
  return (sys: double.parse(m[1]!), dia: double.parse(m[2]!));
}

/// The temperature in degrees C for comparing: "100.4 F" and "38 C" both
/// work; with no unit a number above 45 is read as Fahrenheit.
double? parseTempC(String text) {
  final m = _number.firstMatch(text);
  if (m == null) return null;
  final n = double.parse(m[0]!);
  final lower = text.toLowerCase();
  final f = lower.contains('f') || (!lower.contains('c') && n > 45);
  final c = f ? (n - 32) * 5 / 9 : n;
  return c > 25 && c < 45 ? c : null;
}

/// The first number in [text] ("96/min", "97%"), when it is plausible.
double? _plain(String text, double min, double max) {
  final m = _number.firstMatch(text);
  if (m == null) return null;
  final n = double.parse(m[0]!);
  return n >= min && n <= max ? n : null;
}

/// A reading as one number for the sparkline: systolic for pressure,
/// degrees C for temperature. Null when [text] holds none.
double? vitalNumber(String label, String text) => switch (label) {
  'BP' => parseBp(text)?.sys,
  'Temp' => parseTempC(text),
  'HR' => _plain(text, 20, 300),
  'SpO₂' => _plain(text, 30, 100),
  _ => null,
};

/// A neutral hint for a reading outside the general adult range, else null.
VitalHint? vitalHint(String label, String value) {
  switch (label) {
    case 'BP':
      final bp = parseBp(value);
      if (bp == null) return null;
      if (bp.sys >= VitalRanges.bpVeryHighSys ||
          bp.dia >= VitalRanges.bpVeryHighDia) {
        return const VitalHint('very high, recheck', up: true);
      }
      if (bp.sys >= VitalRanges.bpHighSys || bp.dia >= VitalRanges.bpHighDia) {
        return const VitalHint('above the usual range', up: true);
      }
      if (bp.sys < VitalRanges.bpLowSys || bp.dia < VitalRanges.bpLowDia) {
        return const VitalHint('below the usual range', up: false);
      }
    case 'Temp':
      final t = parseTempC(value);
      if (t == null) return null;
      if (t >= VitalRanges.tempFever) {
        return const VitalHint('fever range', up: true);
      }
      if (t < VitalRanges.tempLow) {
        return const VitalHint('below the usual range', up: false);
      }
    case 'HR':
      final h = vitalNumber('HR', value);
      if (h == null) return null;
      if (h > VitalRanges.hrFast) return const VitalHint('fast', up: true);
      if (h < VitalRanges.hrSlow) return const VitalHint('slow', up: false);
    case 'SpO₂':
      final s = vitalNumber('SpO₂', value);
      if (s == null) return null;
      if (s < VitalRanges.spo2VeryLow) {
        return const VitalHint('low, recheck', up: false);
      }
      if (s < VitalRanges.spo2Low) {
        return const VitalHint('below the usual range', up: false);
      }
  }
  return null;
}

/// The readings of one vital across [visits], newest first. The open visit
/// uses [liveText] (what is typed now) instead of its saved note.
List<VitalReading> vitalHistory({
  required String label,
  required List<Visit> visits,
  required Visit openVisit,
  required String liveText,
}) {
  final all = [
    for (final v in visits)
      if (v.id != openVisit.id) v,
    openVisit,
  ];
  final out = <VitalReading>[];
  for (final v in all) {
    final text = v.id == openVisit.id ? liveText : (v.therapistNotes ?? '');
    if (text.trim().isEmpty) continue;
    for (final vital in SessionNoteSections.parse(text).vitals) {
      if (vital.name.isEmpty ||
          SessionNoteSections.vitalLabel(vital.name) != label) {
        continue;
      }
      out.add(
        VitalReading(date: v.scheduledStart, text: vital.value, label: label),
      );
      break;
    }
  }
  out.sort((a, b) => b.date.compareTo(a.date));
  return out;
}

/// Opens the trend of one vital: a sparkline when there are two readings or
/// more, then each reading with its hint. Nothing opens without a reading.
Future<void> showVitalTrend(
  BuildContext context, {
  required String label,
  required List<VitalReading> readings,
}) {
  if (readings.isEmpty) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (_) => _VitalTrendDialog(label: label, readings: readings),
  );
}

class _VitalTrendDialog extends StatelessWidget {
  const _VitalTrendDialog({required this.label, required this.readings});

  final String label;
  final List<VitalReading> readings;

  static const double _sparkHeight = 56;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Oldest first for the line.
    final series = [
      for (final r in readings.reversed) vitalNumber(label, r.text),
    ];
    final plottable = series.whereType<double>().length >= 2;
    return DentalPanelDialog(
      title: label,
      subtitle: readings.length > 1
          ? '${readings.length} readings'
          : 'One reading',
      width: 420,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(
          CruSpace.s24,
          0,
          CruSpace.s24,
          CruSpace.s20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (readings.length >= 2 && plottable) ...[
              SizedBox(
                height: _sparkHeight,
                child: CustomPaint(
                  painter: _SparklinePainter(
                    values: series,
                    line: c.label3,
                    dot: c.label2,
                  ),
                ),
              ),
              const SizedBox(height: CruSpace.s16),
            ],
            for (final r in readings) _ReadingRow(label: label, reading: r),
          ],
        ),
      ),
    );
  }
}

class _ReadingRow extends StatelessWidget {
  const _ReadingRow({required this.label, required this.reading});

  final String label;
  final VitalReading reading;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final hint = vitalHint(label, reading.text);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: DateFormat('d MMM y').format(reading.date),
                    style: CruType.subhead.tabular.tint(c.label2),
                  ),
                  TextSpan(text: ' · ', style: CruType.subhead.tint(c.label3)),
                  TextSpan(
                    text: reading.text,
                    style: CruType.subhead.tabular.w500.tint(c.label),
                  ),
                ],
              ),
            ),
          ),
          if (hint != null) ...[
            const SizedBox(width: CruSpace.s8),
            VitalHintGlyph(up: hint.up),
            const SizedBox(width: CruSpace.s4),
            Text(hint.text, style: CruType.caption.tint(c.label2)),
          ],
        ],
      ),
    );
  }
}

/// A small arrow for a reading outside the range; grey, never red.
class VitalHintGlyph extends StatelessWidget {
  const VitalHintGlyph({super.key, required this.up});

  final bool up;

  @override
  Widget build(BuildContext context) => CruIcon(
    up ? CruIcons.arrowUp : CruIcons.arrowDown,
    size: 12,
    strokeWidth: 2,
    color: context.cru.label2,
  );
}

/// A grey line through the readings (oldest to newest) with the latest
/// point filled. Readings with no number are skipped.
class _SparklinePainter extends CustomPainter {
  _SparklinePainter({
    required this.values,
    required this.line,
    required this.dot,
  });

  final List<double?> values;
  final Color line;
  final Color dot;

  static const double _stroke = 1.5;
  static const double _dotRadius = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final points = [
      for (var i = 0; i < values.length; i++)
        if (values[i] != null) (i, values[i]!),
    ];
    if (points.length < 2) return;
    final lo = points.map((p) => p.$2).reduce((a, b) => a < b ? a : b);
    final hi = points.map((p) => p.$2).reduce((a, b) => a > b ? a : b);
    final span = hi - lo;
    final left = _dotRadius;
    final width = size.width - _dotRadius * 2;
    final top = _dotRadius;
    final height = size.height - _dotRadius * 2;
    Offset at((int, double) p) => Offset(
      left + width * p.$1 / (values.length - 1),
      span == 0 ? size.height / 2 : top + height * (1 - (p.$2 - lo) / span),
    );

    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      final o = at(p);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(at(points.last), _dotRadius, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_SparklinePainter old) =>
      old.values != values || old.line != line || old.dot != dot;
}

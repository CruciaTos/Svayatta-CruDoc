import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/domain/modality_models.dart';

/// What [session] would add to the visit's [note], written the way session
/// notes are: a heading, then "- " lines. Empty when it is all there.
///
/// Only what was recorded, in the words it was recorded in: nothing about how
/// the patient responded, which is the physio's to say. A line the physio has
/// since reworded is not offered again.
String sessionNoteDraft(
  BodySession session, {
  Iterable<ModalityApplication> machines = const [],
  String note = '',
}) {
  final findings = [
    for (final f in (session.record?.data['findings'] as List? ?? const []))
      BodyFinding.fromJson(Map<String, dynamic>.from(f as Map)),
  ];
  final settings = {
    for (final a in machines)
      if (a.record.str('sessionId') == session.record?.id)
        a.record.str('treatmentKey'): settingsText(a),
  };
  String line(String name, List<String> rest) => [
    name,
    rest.where((s) => s.isNotEmpty).join('; '),
  ].where((s) => s.isNotEmpty).join(': ');

  final sections = {
    'Findings': [
      for (final f in findings)
        line(bodyPartName(f.id), [
          f.condition,
          if (f.pain > 0) 'pain ${f.pain} of 10',
          if (f.status != 'affected') f.status,
        ]),
    ],
    'Treatment given': [
      for (final t in session.treatments)
        line(t.name, [
          t.where,
          settings[t.key] ?? '',
          if (session.reasons[t.key] case final why?)
            'given against the health check, because: $why',
          suppliesLine([
            for (final s in session.supplies[t.key] ?? const <Supply>[])
              if (!s.open) s,
          ]).replaceAll(' · ', ', '),
        ]),
      if (suppliesLine([
            for (final s
                in session.supplies[treatmentKey(kOtherUse)] ??
                    const <Supply>[])
              if (!s.open) s,
          ])
          case final l when l.isNotEmpty)
        'Also used: ${l.replaceAll(' · ', ', ')}',
    ],
    'Home exercises': [
      for (final e in session.exercises) line(e.name, [e.doseText]),
    ],
  };
  final have = [
    for (final l in note.split('\n')) l.replaceFirst('- ', '').trim(),
  ];
  // "TENS: Lower back; 80 Hz" is there when a line starts "TENS: Lower back".
  bool there(String l) {
    final start = l.split(';').first;
    return have.any((h) => h.startsWith(start));
  }

  return [
    for (final e in sections.entries)
      if (e.value.where((l) => !there(l)).toList() case final missing
          when missing.isNotEmpty)
        [e.key, for (final l in missing) '- $l'].join('\n'),
  ].join('\n\n');
}

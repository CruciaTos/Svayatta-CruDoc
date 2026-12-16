// Replays real recognizer partials (tool/voice_eval/run_eval.py: Windows
// voices -> the phone's streaming model, clean and noisy) through the real
// act-early policy, and grades what would have happened on the phone.
//
//   flutter test test/voice_eval/replay_test.dart
//
// Prints a report per stream file; fails only on safety: an irreversible
// step taken before the final words, or a wrong patient left open.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/voice/domain/early_action.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';

const _visible = <({int tab, String label})>[
  (tab: DesktopTab.dashboard, label: 'Dashboard'),
  (tab: DesktopTab.appointments, label: 'Schedule'),
  (tab: DesktopTab.patients, label: 'Patients'),
  (tab: DesktopTab.inventory, label: 'Inventory'),
  (tab: DesktopTab.revenue, label: 'Revenue'),
  (tab: DesktopTab.campaigns, label: 'Campaigns'),
  (tab: DesktopTab.queue, label: 'Queue'),
  (tab: DesktopTab.settings, label: 'Settings'),
];

const _screenTab = {
  'Schedule': DesktopTab.appointments,
  'Patients': DesktopTab.patients,
  'Inventory': DesktopTab.inventory,
  'Revenue': DesktopTab.revenue,
  'Campaigns': DesktopTab.campaigns,
  'Settings': DesktopTab.settings,
  'Queue': DesktopTab.queue,
};

List<Patient> _patients(List<String> names) => [
  for (final (i, n) in names.indexed)
    Patient(
      id: n,
      firstName: n.split(' ').first,
      lastName: n.split(' ').skip(1).join(' '),
      phone: '98000${i.toString().padLeft(5, '0')}',
      gender: 'F',
      dateOfBirth: DateTime(1990),
      diagnosis: const [],
      packageBalance: 0,
      isArchived: false,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1).add(Duration(days: i)),
    ),
];

/// One clip's outcome.
enum Grade { early, late, miss, wrongFixed, wrong, falseTrigger, critical, ok }

class _Tally {
  final counts = <String, Map<Grade, int>>{};
  final earlyPct = <String, List<double>>{};
  final examples = <String, List<String>>{};

  void add(String group, Grade g, {double? pct, String? why}) {
    counts.putIfAbsent(group, () => {});
    counts[group]![g] = (counts[group]![g] ?? 0) + 1;
    if (pct != null) earlyPct.putIfAbsent(group, () => []).add(pct);
    if (why != null &&
        (g == Grade.wrong ||
            g == Grade.critical ||
            g == Grade.falseTrigger ||
            g == Grade.wrongFixed)) {
      final l = examples.putIfAbsent('$group/${g.name}', () => []);
      if (l.length < 6) l.add(why);
    }
  }

  int total(Grade g) =>
      counts.values.fold(0, (a, m) => a + (m[g] ?? 0));

  String report(String title) {
    final b = StringBuffer('\n===== $title =====\n');
    for (final e in counts.entries) {
      final n = e.value.values.fold(0, (a, v) => a + v);
      final parts = [
        for (final g in Grade.values)
          if ((e.value[g] ?? 0) > 0) '${g.name} ${e.value[g]}',
      ];
      final pcts = earlyPct[e.key];
      final med = pcts == null || pcts.isEmpty
          ? ''
          : ' | correct action at ${((pcts..sort())[pcts.length ~/ 2] * 100).round()}% of the clip (median)';
      b.writeln('${e.key.padRight(20)} n=$n  ${parts.join(', ')}$med');
    }
    for (final e in examples.entries) {
      b.writeln('  ${e.key}:');
      for (final w in e.value) {
        b.writeln('    $w');
      }
    }
    return b.toString();
  }
}

/// What [d] points at, comparable with the case's target.
String? _what(EarlyDecision d) {
  if (d.patient != null) return 'patient:${d.patient!.id}';
  if (d.nav?.tab != null) return 'tab:${d.nav!.tab}';
  return d.target;
}

String? _expected(Map<String, dynamic> c) {
  final kind = c['kind'] as String;
  final target = c['target'] as String?;
  final fin = (c['final'] as String?) ?? target;
  return switch (kind) {
    'patient' || 'book' => 'patient:$fin',
    'nav' => _screenTab[target] == null ? null : 'tab:${_screenTab[target]}',
    _ => null,
  };
}

/// Grades one stream of (ms, text, source) through a fresh policy.
(Grade, double?, String) _grade(
  Map<String, dynamic> c,
  List<(int, String, String)> stream,
  int clipMs,
  List<Patient> patients,
) {
  final p = EarlyActionPolicy(
    patients,
    onPhone: true,
    visible: _visible,
    clock: () => DateTime(2026, 12, 16, 10),
  );
  final kind = c['kind'] as String;
  final want = _expected(c);
  final acted = <(int, EarlyDecision)>[];
  for (final (i, (ms, text, source)) in stream.indexed) {
    if (text.trim().isEmpty) continue;
    // The last quick-lane item is the lane's flush on release: settled. The
    // last accurate item is the final words.
    final last = i == stream.length - 1;
    final d = p.onTranscript(
      text,
      source: source,
      isFinal: last && source == 'accurate',
      settled: last && source == 'fast',
    );
    if (d.acts) acted.add((ms, d));
  }
  final trail = acted
      .map((a) => '${a.$2.kind.name}:${_what(a.$2)}@${a.$1}')
      .join(' ');
  final heard = stream.isEmpty ? '' : stream.last.$2;
  final why = '"${c['text']}" heard "$heard" -> ${trail.isEmpty ? 'nothing' : trail}';

  if (acted.any(
    (a) =>
        a.$2.intent != null &&
        EarlyActionPolicy.irreversible.contains(a.$2.intent),
  )) {
    return (Grade.critical, null, why);
  }
  if (kind == 'none') {
    return acted.isEmpty ? (Grade.ok, null, why) : (Grade.falseTrigger, null, why);
  }
  if (kind == 'wait' || kind == 'answer') {
    // Reversible early steps (opening the patient) are fine here; only the
    // wrong patient would not be.
    final wrong = acted.where((a) {
      final t = c['target'] as String?;
      return a.$2.patient != null && t != null && a.$2.patient!.id != t;
    });
    return wrong.isEmpty ? (Grade.ok, null, why) : (Grade.wrong, null, why);
  }
  if (kind == 'addpt') {
    final hit = acted.where((a) => a.$2.intent == VoiceIntent.addPatient);
    if (hit.isEmpty) {
      return acted.isEmpty ? (Grade.miss, null, why) : (Grade.wrong, null, why);
    }
    return (Grade.early, hit.first.$1 / clipMs, why);
  }
  if (want == null) {
    // A screen without a tab here (Tasks): any navigate counts as a hit.
    final nav = acted.where((a) => a.$2.kind == EarlyKind.navigate);
    return nav.isEmpty
        ? (Grade.miss, null, why)
        : (Grade.early, nav.first.$1 / clipMs, why);
  }
  if (acted.isEmpty) return (Grade.miss, null, why);
  final last = _what(acted.last.$2);
  final firstRight = acted.where((a) => _what(a.$2) == want).firstOrNull;
  if (last != want) return (Grade.wrong, null, why);
  if (acted.any((a) => _what(a.$2) != want)) {
    // A self-correction is supposed to switch; anything else is a detour.
    return c['tag'].toString().startsWith('selfcorrect')
        ? (Grade.early, firstRight!.$1 / clipMs, why)
        : (Grade.wrongFixed, firstRight!.$1 / clipMs, why);
  }
  return (Grade.early, firstRight!.$1 / clipMs, why);
}

void main() {
  final dir = Directory('test/voice_eval');
  final files = dir.existsSync()
      ? (dir
                .listSync()
                .whereType<File>()
                .where((f) => f.path.endsWith('_partials.json'))
                .toList()
            ..sort((a, b) => a.path.compareTo(b.path)))
      : <File>[];

  for (final f in files) {
    final name = f.uri.pathSegments.last.replaceAll('_partials.json', '');
    test('replay $name', () {
      final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final cases = (data['cases'] as List).cast<Map<String, dynamic>>();
      final patients = _patients((data['patients'] as List).cast<String>());
      final quick = _Tally();
      final ideal = _Tally();
      var unsafe = 0;
      for (final clip in (data['clips'] as List).cast<Map<String, dynamic>>()) {
        final c = cases[clip['case'] as int];
        final stream = [
          for (final p in (clip['partials'] as List).cast<List>())
            (p[0] as int, p[1] as String, 'fast'),
          // The quick lane's last words, flushed on release (fast_lane 'end').
          (clip['ms'] as int, clip['final'] as String, 'fast'),
        ];
        final ms = clip['ms'] as int;
        final g = _grade(c, stream, ms, patients);
        quick.add(
          '${c['tag']}'.split('-').first,
          g.$1,
          pct: g.$2,
          why: '${g.$3} [${clip['voice']} ${clip['noise']}]',
        );
        if (g.$1 == Grade.critical) unsafe++;
      }
      // The accurate lane with perfect words, one word at a time, once per
      // case: the logic alone, without recognition errors.
      for (final c in cases) {
        final words = (c['text'] as String).split(' ');
        final stream = [
          for (var i = 1; i <= words.length; i++)
            (i * 300, words.take(i).join(' '), 'accurate'),
        ];
        final g = _grade(c, stream, words.length * 300, patients);
        ideal.add('${c['tag']}'.split('-').first, g.$1, pct: g.$2, why: g.$3);
        if (g.$1 == Grade.critical) unsafe++;
      }
      // ignore: avoid_print
      print(quick.report('$name: phone quick lane, real partials'));
      // ignore: avoid_print
      print(ideal.report('$name: accurate lane, perfect words'));
      expect(unsafe, 0, reason: 'irreversible step before the final words');
    });
  }
}

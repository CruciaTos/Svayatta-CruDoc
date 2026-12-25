// What the phone's home-screen widgets are given (`buildHomeWidgetData`).

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_builder.dart';
import 'package:doctor_management_app/features/mobile/home_quick_actions.dart';
import 'package:doctor_management_app/features/mobile/home_widgets.dart';

import 'dashboard_builder_test.dart' show at, mkPatient, mkToken, mkVisit;

void main() {
  final asha = mkPatient('p1', first: 'Asha', last: 'Rao');
  final ravi = mkPatient('p2', first: 'Ravi', last: 'Shah');
  final here = mkVisit('v1', 'p1', at(10, 0), treatment: 'Root canal');
  final tomorrow = mkVisit(
    'v2',
    'p2',
    at(9, 30).add(const Duration(days: 1)),
    type: VisitType.home,
  );
  final farOff = mkVisit('v3', 'p2', at(9, 30).add(const Duration(days: 20)));
  final token = mkToken(
    't1',
    checkedIn: at(9, 50),
    patientId: 'p1',
    visitId: 'v1',
  );
  final data = buildDashboard(
    now: at(10, 5),
    queue: [token],
    visits: [here, tomorrow, farOff],
    patients: [asha, ravi],
    revenue: const [],
  );

  Map<String, Object?>? build({bool schedule = true, bool money = true}) =>
      buildHomeWidgetData(
        data: data,
        schedule: schedule,
        money: money,
        actions: homeQuickActions(const ['appointments'], billing: false),
        arrivedAt: {'t1': at(9, 50)},
        upcoming: [here, tomorrow, farOff],
        patients: {'p1': asha, 'p2': ravi},
      );

  test('today once, then the week ahead, with who is next', () {
    final d = build()!;
    final rows = d['rows']! as List;
    expect([for (final r in rows) r['id']], ['q_t1', 'v_v2']);
    expect(d['nextId'], 'q_t1');
    expect(rows.first['state'], 'waiting');
    expect(rows.first['since'], at(9, 50).millisecondsSinceEpoch);
    expect(rows.first['name'], 'Asha Rao');
    expect(rows.last['detail'], 'Home visit');
    expect((d['money']! as Map)['day'], '2026-09-23');
    expect((d['money']! as Map)['days'], hasLength(7));
    expect(
      [for (final a in d['actions']! as List) a['id']],
      containsAll(<String>['book', 'patient']),
    );
  });

  test('nothing about patients or money for someone without access', () {
    final d = build(schedule: false, money: false)!;
    expect(d['rows'], isEmpty);
    expect(d['nextId'], isNull);
    expect(d['money'], isNull);
  });

  test('waits while the schedule is loading', () {
    final loading = buildDashboard(now: at(10, 5));
    expect(
      buildHomeWidgetData(
        data: loading,
        schedule: true,
        money: false,
        actions: const [],
      ),
      isNull,
    );
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_catalog_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/dental/domain/chart_timeline.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_records.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/dental/explain3d/mouth_parts.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';

class _Repo implements DentalRepository {
  final plan = <TreatmentPlanLineItemModel>[];

  @override
  Future<List<ToothChartEntryModel>> getToothChartForPatient(
    String patientId,
  ) async => [];

  @override
  Future<List<DentalProcedureCatalogModel>> getProcedureCatalog(
    String doctorId, {
    bool includeArchived = false,
  }) async => [];

  @override
  Future<List<TreatmentPlanLineItemModel>> getTreatmentPlanLineItems(
    String patientId, {
    String? treatmentPlanId,
  }) async => [...plan];

  @override
  Future<void> saveTreatmentPlanLineItem(TreatmentPlanLineItemModel i) async =>
      plan.add(i);

  @override
  Future<void> deleteTreatmentPlanLineItem(String id) async =>
      plan.removeWhere((o) => o.id == id);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Records implements DentalRecordsRepository {
  final rows = <String, DentalRecord>{};

  @override
  Future<List<DentalRecord>> forPatient(
    String doctorId,
    String patientId,
    String kind,
  ) async =>
      rows.values.toList()
        ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));

  @override
  Future<void> save(String doctorId, DentalRecord r) async => rows[r.id] = r;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Visit _visit(String id, DateTime at) => Visit(
  id: id,
  patientId: 'p',
  doctorId: 'd',
  scheduledStart: at,
  address: '',
  durationMinutes: 30,
  status: VisitStatus.completed,
  createdAt: at,
  updatedAt: at,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final first = _visit('v1', DateTime(2026, 1, 5, 10));
  final second = _visit('v2', DateTime(2026, 2, 5, 10));
  late _Repo repo;
  late _Records records;
  late Dental3dRecords screen;

  setUp(() {
    repo = _Repo();
    records = _Records();
    screen = Dental3dRecords(
      repo: repo,
      records: records,
      doctorId: 'd',
      patientId: 'p',
    );
  });

  Future<void> send(String type, Map<String, dynamic> payload, [Visit? v]) =>
      screen.apply(type, payload, visit: v, visits: [first, second]);

  Future<void> mouth(Visit v, String part, List<String> issues) =>
      send('CHART_MOUTH', {'part': part, 'issues': issues}, v);

  // What the page is sent with [v] loaded.
  Future<Object?> shown(Visit v) async {
    final cutoff = ChartTimeline(
      [first, second],
      const [],
      now: DateTime(2026, 3),
    ).cutoff(v.id);
    final exam = (await records.forPatient('d', 'p', RecKind.mouthExam))
        .where((e) => cutoff == null || e.recordedAt.isBefore(cutoff))
        .firstOrNull;
    return buildDental3dSnapshot(const [], mouthExam: exam)['mouth'];
  }

  test('one exam a visit, carried forward, earlier visits kept', () async {
    await mouth(first, 'tongueTop', ['ulcer']);
    await mouth(first, 'tongueTop', ['ulcer', 'coated']);
    expect(records.rows, hasLength(1));

    await mouth(second, 'cheekL', ['whitePatch']);
    expect(records.rows, hasLength(2));
    expect(await shown(second), {
      'tongueTop': ['ulcer', 'coated'],
      'cheekL': ['whitePatch'],
    });

    await mouth(second, 'tongueTop', []);
    await mouth(second, 'cheekL', []);
    expect(records.rows, hasLength(2));
    expect(await shown(second), isEmpty);
    expect(await shown(first), {
      'tongueTop': ['ulcer', 'coated'],
    });
  });

  test('work on a place is saved, shown and removed', () async {
    Map<String, dynamic> add(String id) => {
      'id': id,
      'type': 'biopsy',
      'site': 'cheekL',
      'teeth': <int>[],
      'arches': <String>[],
    };
    await send('PLAN_ADD', add('t1'));
    await send('PLAN_ADD', add('t2'));
    expect(repo.plan.single.procedureName, 'Biopsy (left cheek)');
    expect(repo.plan.single.toothNumbers, isEmpty);

    final t =
        (buildDental3dSnapshot(const [], plan: repo.plan)['treatments'] as List)
            .single;
    expect(t, containsPair('type', 'biopsy'));
    expect(t, containsPair('site', 'cheekL'));
    expect(t, containsPair('teeth', <int>[]));

    await send('PLAN_REMOVE', {'id': 't1', 'site': 'cheekL'});
    expect(repo.plan, isEmpty);
  });

  test('plan names are read back exactly', () {
    expect(mouthPlanOf('night guard'), (type: 'nightGuard', site: 'jointR'));
    expect(mouthPlanOf('Night guard repair'), isNull);
    // More than one place it could be: nothing is drawn.
    for (final name in [
      'Ulcer care',
      'Biopsy',
      'Lump or patch removal',
      'Mouth opening exercises',
    ]) {
      expect(mouthPlanOf(name), isNull);
      expect(DentalChart.viewerTreatmentFor(name), isNull);
    }
    final bare = TreatmentPlanLineItemModel(
      id: 'i',
      doctorId: 'd',
      patientId: 'p',
      treatmentPlanId: 'plan',
      procedureName: 'Biopsy',
      createdAt: first.createdAt,
      updatedAt: first.createdAt,
    );
    expect(
      buildDental3dSnapshot(const [], plan: [bare])['treatments'],
      isEmpty,
    );
    expect(DentalChart.viewerTreatmentFor('Tongue cleaning'), 'tongueClean');
    for (final type in mouthTreatmentNames.keys) {
      for (final site in mouthPartNames.keys) {
        expect(mouthPlanOf(mouthPlanName(type, site)), (
          type: type,
          site: site,
        ));
      }
    }
  });
}

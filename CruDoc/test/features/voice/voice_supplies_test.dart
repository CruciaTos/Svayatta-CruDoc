import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/inventory/data/repo/inventory_repository.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/voice/services/speech_engine.dart';
import 'package:doctor_management_app/features/voice/voice_controller.dart';

import '../../patients/patients_fixtures.dart';

class _Repo extends DentalRecordsRepository {
  final rows = <String, DentalRecord>{};
  @override
  Future<List<DentalRecord>> forPatient(String d, String p, String k) async => [
    for (final r in rows.values)
      if (r.patientId == p && r.kind == k) r,
  ];
  @override
  Future<List<DentalRecord>> all(String d, String k) async => [
    for (final r in rows.values)
      if (r.kind == k) r,
  ];
  @override
  Future<void> save(String d, DentalRecord r) async => rows[r.id] = r;
}

class _Stock implements InventoryRepository {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);

  final names = {
    'n25': 'Needles 25 mm',
    'n40': 'Needles 40 mm',
    's': 'Alcohol swabs',
  };
  final left = {'n25': 100, 'n40': 100, 's': 30};
  final _used = <String, int>{};

  @override
  Stream<List<MedicineModel>> watchMedicines() => Stream.value([
    for (final e in names.entries)
      MedicineModel(
        id: e.key,
        name: e.value,
        unit: 'pcs',
        currentStock: left[e.key]!,
        createdAt: patientsNow,
        updatedAt: patientsNow,
      ),
  ]);

  @override
  Future<void> setUsage({
    required String usageId,
    required String medicineId,
    required int quantity,
    required DateTime at,
    String? visitId,
    String? note,
  }) async {
    left[medicineId] = left[medicineId]! - quantity + (_used[usageId] ?? 0);
    _used[usageId] = quantity;
  }
}

class _Visits implements VisitRepository {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Speech to stock, through the voice controller itself.
void main() {
  late _Repo repo;
  late _Stock stock;
  late VoiceController voice;

  Future<void> start(WidgetTester t, {bool clinical = true}) async {
    repo = _Repo();
    stock = _Stock();
    late WidgetRef ref;
    late BuildContext context;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...patientsOverrides(
            patients: fixturePatients,
            visits: const [],
            specialty: DoctorSpecialtyType.physiotherapy,
          ),
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('d', clinical: clinical)),
          ),
          activeClinicProvider.overrideWith((_) => Stream.value(null)),
          visitRepositoryProvider.overrideWithValue(_Visits()),
          upcomingVisitsProvider.overrideWith((_) => Stream.value(const [])),
          dentalRecordsRepoProvider.overrideWithValue(repo),
          dentalDoctorIdProvider.overrideWithValue('d'),
          inventoryRepositoryProvider.overrideWithValue(stock),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (c, r, _) {
                ref = r;
                context = c;
                // The app's own screens keep these loaded.
                r.watch(clinicAccessProvider);
                r.watch(patientsStreamProvider);
                r.watch(upcomingVisitsProvider);
                r.watch(patientSummariesProvider);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 50));
    voice = VoiceController(ref, () => context);
    addTearDown(voice.dispose);
  }

  Future<String> say(WidgetTester t, String words) async {
    final before = {...stock.left};
    voice.beginUtterance();
    await t.pump(const Duration(milliseconds: 100));
    // Heard bit by bit first, by the quick model and by Sarvam.
    final all = words.split(' ');
    for (var i = 1; i < all.length; i++) {
      for (final source in ['fast', 'accurate']) {
        await voice.onTranscript(
          VoiceTranscript(
            all.take(i).join(' '),
            isFinal: false,
            source: source,
          ),
        );
      }
    }
    expect(stock.left, before, reason: 'nothing is taken before the end');
    await voice.onTranscript(
      VoiceTranscript(words, isFinal: true, source: 'accurate'),
    );
    await t.pump(const Duration(milliseconds: 200));
    return voice.understood.value ?? '';
  }

  testWidgets('counts it for the patient, asks which once, and undoes', (
    t,
  ) async {
    await start(t);
    await say(t, '3 needles, 2 wipes used for Soham Boridkar');
    // Two kinds of needle in the stock: asked, nothing taken yet.
    expect(voice.asking.value!.options, hasLength(2));
    expect(stock.left['n25'], 100);
    await voice.pickChoice(1);
    await t.pump(const Duration(milliseconds: 200));
    expect(stock.left, {'n25': 100, 'n40': 97, 's': 28});
    expect(voice.understood.value, 'Soham Boridkar · Needles 3 · Swabs 2');
    final rec = repo.rows.values.singleWhere(
      (r) => r.kind == RecKind.physioSession,
    );
    expect(rec.patientId, 'p_soham');

    // Not asked again; the amount is corrected, for the same patient.
    expect(await say(t, '4 needles used'), 'Soham Boridkar · Needles 4');
    expect(stock.left['n40'], 96);
    expect(await say(t, '2 more needles used'), 'Soham Boridkar · Needles 6');
    expect(stock.left['n40'], 94);

    await say(t, 'undo');
    expect(stock.left['n40'], 96);
  });

  testWidgets('says what is missing instead of guessing', (t) async {
    await start(t);
    expect(
      await say(t, 'used needles for Soham Boridkar'),
      contains('How many'),
    );
    expect(
      await say(t, '2 wipes used for Zxqwv Pqrst'),
      contains('No patient called'),
    );
    expect(repo.rows, isEmpty);
    expect(stock.left['s'], 30);
    // Other commands and chatter stay what they are.
    for (final other in [
      'add item swabs 500',
      'it is time to take 2 swabs',
      'Add swabs 500mg, 100 tablets',
      'how many swabs are left',
    ]) {
      await say(t, other);
      expect(repo.rows, isEmpty, reason: other);
    }
    expect(
      await say(t, '2 splints used for Soham Boridkar'),
      'Soham Boridkar · Splints 2 · Splints not in your stock',
    );
  });
}

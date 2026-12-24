import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/models/stock_transaction_model.dart';
import 'package:doctor_management_app/features/inventory/data/repo/inventory_repository.dart';
import 'package:doctor_management_app/features/inventory/data/services/inventory_local_service.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';

import '../support/isolated_app_dirs.dart';

/// The real local tables, without the sign-in and the upload.
class _Stock implements InventoryRepository {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);

  final local = InventoryLocalService.instance;

  @override
  Future<void> setUsage({
    required String usageId,
    required String medicineId,
    required int quantity,
    required DateTime at,
    String? visitId,
    String? note,
  }) => local.setUsage(
    StockTransactionModel(
      id: usageId,
      medicineId: medicineId,
      type: StockTransactionType.dispense,
      quantity: quantity,
      resultingStock: 0,
      note: note,
      linkedVisitId: visitId,
      createdAt: at,
    ),
  );
}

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

Map<String, dynamic> _t(String id, [String side = 'R']) => {
  'id': id,
  'name': id,
  'area': 'neck',
  'side': side,
  'place': 'Neck',
};

void main() {
  useIsolatedAppDirs();
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final stock = InventoryLocalService.instance;
  late _Repo repo;
  final n = DateTime.now();
  var now = DateTime(n.year, n.month, n.day, 12);

  setUp(() async {
    now = DateTime(n.year, n.month, n.day, 12);
    repo = _Repo();
    final db = await LocalDatabaseService.instance.localDatabase;
    await db.delete('stock_transactions');
    await db.delete('medicines');
    for (final (id, count) in [('needle', 100), ('swab', 3), ('gel', 5)]) {
      await stock.upsertMedicine(
        MedicineModel(
          id: id,
          name: id,
          unit: 'pcs',
          currentStock: count,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
  });

  Future<int> left(String id) async =>
      (await stock.getMedicine(id))!.currentStock;

  Future<BodySessionBook> open({
    String patient = 'p',
    bool canCount = true,
  }) async {
    final b = BodySessionBook(
      repo: repo,
      doctorId: 'd',
      patientId: patient,
      clock: () => now,
      supplies: SupplyStore(
        repo: repo,
        inventory: _Stock(),
        doctorId: 'd',
        canCount: canCount,
      ),
    );
    await b.load();
    return b;
  }

  Future<void> link() =>
      SupplyStore(
        repo: repo,
        inventory: _Stock(),
        doctorId: 'd',
        canCount: true,
      ).save(
        const SupplyKits().withLinks(const [
          Supply('Needles', 6, itemId: 'needle'),
          Supply('Swabs', 2, itemId: 'swab'),
          Supply('Ultrasound gel', 0, open: true, itemId: 'gel'),
        ]),
      );

  test('a treatment takes its kit once, however often it is saved', () async {
    await link();
    final b = await open();
    b.setTreatments(b.today, [_t('dry')]);
    b.setTreatments(b.today, [_t('dry')]);
    b.setExercises(b.today, [
      {'exerciseId': 'x', 'name': 'x'},
    ]);
    b.setSent(b.today, now);
    await b.saved;
    expect(await left('needle'), 94);
    expect(await left('swab'), 1);
    final moves = await stock.getTransactionsForMedicine('needle');
    expect(moves.single.quantity, 6);
    expect(
      suppliesLine(b.today.supplies.values.single),
      'Needles 6 · Swabs 2 · Glove pairs 1',
    );
  });

  test('changing the amount and removing the treatment give back', () async {
    await link();
    final b = await open();
    b.setTreatments(b.today, [_t('dry')]);
    final key = treatmentKey(_t('dry'));
    b.setSupplies(b.today, key, [
      b.today.supplies[key]!.first.copyWith(qty: 9),
    ]);
    await b.saved;
    expect(await left('needle'), 91);
    expect(await left('swab'), 3);
    b.setTreatments(b.today, []);
    await b.saved;
    expect(await left('needle'), 100);
    expect(await stock.getTransactionsForMedicine('needle'), isEmpty);
    b.setTreatments(b.today, [_t('dry')]);
    await b.saved;
    expect(await left('needle'), 94);
  });

  test('two places count twice', () async {
    await link();
    final b = await open();
    b.setTreatments(b.today, [_t('dry'), _t('dry', 'L')]);
    await b.saved;
    expect(await left('needle'), 88);
  });

  test('a short count stops at zero, and gives back only that', () async {
    await link();
    final b = await open();
    b.setTreatments(b.today, [_t('dry'), _t('dry', 'L')]);
    await b.saved;
    expect(await left('swab'), 0);
    b.setTreatments(b.today, []);
    await b.saved;
    expect(await left('swab'), 3);
  });

  test('the next visit starts from what this patient used', () async {
    await link();
    final b = await open();
    b.setTreatments(b.today, [_t('dry')]);
    final key = treatmentKey(_t('dry'));
    b.setSupplies(b.today, key, [
      for (final s in b.today.supplies[key]!)
        s.name == 'Needles' ? s.copyWith(qty: 4) : s,
    ]);
    await b.saved;
    now = now.add(const Duration(days: 7));
    final later = await open();
    later.setTreatments(later.today, [_t('dry', 'L')]);
    expect(later.today.supplies.values.single.first.qty, 4);
    final other = await open(patient: 'q');
    other.setTreatments(other.today, [_t('dry')]);
    expect(other.today.supplies.values.single.first.qty, 6);
    // Or they would still be taking stock in the next test.
    await later.saved;
    await other.saved;
  });

  test('treatments from before this take nothing when edited', () async {
    await link();
    final old = BodySessionBook(
      repo: repo,
      doctorId: 'd',
      patientId: 'p',
      clock: () => now,
    );
    await old.load();
    old.setTreatments(old.today, [_t('dry')]);
    await old.saved;
    final b = await open();
    b.setTreatments(b.today, [_t('dry'), _t('us')]);
    await b.saved;
    expect(await left('needle'), 100);
    expect(b.today.supplies.keys, [treatmentKey(_t('us'))]);
  });

  test(
    'only opening a bottle counts, and it learns how long one lasts',
    () async {
      await link();
      final key = treatmentKey(_t('us'));
      for (var i = 0; i < 8; i++) {
        now = DateTime(n.year, n.month, n.day - 60 + i * 7, 12);
        final b = await open();
        b.setTreatments(b.today, [_t('us')]);
        if (i == 0 || i == 5) {
          b.setSupplies(b.today, key, [
            b.today.supplies[key]!.single.copyWith(qty: 1),
          ]);
        }
        await b.saved;
      }
      expect(await left('gel'), 3);
      final life = BottleLife.of(
        await repo.all('d', RecKind.physioSession),
        'gel',
      );
      expect((life.lasts, life.since), (5, 3));
    },
  );

  test('without the inventory permission it is noted, not counted', () async {
    await link();
    final b = await open(canCount: false);
    b.setTreatments(b.today, [_t('dry')]);
    await b.saved;
    expect(b.today.supplies, isNotEmpty);
    expect(await left('needle'), 100);
  });

  test('the usual kit is kept for next time, without opened bottles', () {
    final kits = const SupplyKits().withKit('us', const [
      Supply('Gel', 1, open: true),
      Supply('Towel', 2),
    ]);
    expect(suppliesLine(kits.usual('us')), 'Gel · Towel 2');
    expect(kits.usual('dry').first.qty, 6);
    expect(kits.usual('hot'), isEmpty);
  });

  group('what was said to be used', () {
    ({Supply supply, int? qty, bool more}) said(
      String name,
      int? qty, {
      String id = '',
      bool more = false,
    }) => (supply: Supply(name, 0, itemId: id), qty: qty, more: more);

    test('replaces the usual amount, and is not taken twice', () async {
      await link();
      final b = await open();
      b.setTreatments(b.today, [_t('dry')]);
      b.use(b.today, [said('Needles', 3, id: 'needle')]);
      await b.saved;
      expect(await left('needle'), 97);
      b.use(b.today, [said('Needles', 3, id: 'needle')]);
      await b.saved;
      expect(await left('needle'), 97);
      b.use(b.today, [said('Needles', 2, id: 'needle', more: true)]);
      await b.saved;
      expect(await left('needle'), 95);
    });

    test('said before the treatment is added, it is what that used', () async {
      await link();
      final b = await open();
      b.use(b.today, [said('Needles', 3, id: 'needle'), said('Splints', 1)]);
      await b.saved;
      expect(await left('needle'), 97);
      b.setTreatments(b.today, [_t('dry')]);
      await b.saved;
      expect(await left('needle'), 97);
      expect(
        suppliesLine(b.today.supplies[treatmentKey(kOtherUse)]!),
        'Splints 1',
      );
      // Kept when the treatments change again.
      b.setTreatments(b.today, [_t('dry'), _t('us')]);
      expect(b.today.supplies[treatmentKey(kOtherUse)], hasLength(1));
      await b.saved;
    });

    test('counts one total over two treatments', () async {
      await link();
      final b = await open();
      b.setTreatments(b.today, [_t('dry'), _t('dry', 'L')]);
      await b.saved;
      expect(await left('needle'), 88);
      b.use(b.today, [said('Needles', 5, id: 'needle')]);
      await b.saved;
      expect(await left('needle'), 95);
    });

    test('taken back, the stock is as it was', () async {
      await link();
      final b = await open();
      final before = b.use(b.today, [said('Needles', 3, id: 'needle')]);
      await b.saved;
      final again = await open();
      again.putBack(again.today, before);
      await again.saved;
      expect(await left('needle'), 100);
      expect(again.today.supplies, isEmpty);
    });
  });
}

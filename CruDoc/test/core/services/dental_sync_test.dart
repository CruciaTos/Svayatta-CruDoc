import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/dental/data/dental_sync.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_catalog_model.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/dental/data/seed/dental_catalog_seed.dart';

import '../../support/isolated_app_dirs.dart';

void main() {
  useIsolatedAppDirs();
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  const testDoctorId = 'doc-dental-sync-test';
  late DentalRepository repository;

  setUp(() async {
    await LocalDatabaseService.instance.ensureLocalDataMatchesSignedInDoctor(
      testDoctorId,
    );
    await LocalDatabaseService.instance.wipeAllLocalData();
    repository = DentalRepository();
  });

  group('Dental sync mapper & permissions', () {
    test(
      'dentalSqliteRow sets remoteGone=0, syncStatus=synced, and leaves encrypted notes unchanged',
      () {
        const now = 1700000000000;
        for (final collection in dentalSyncCollections) {
          final row = dentalSqliteRow(
            collection,
            'doc-1',
            {
              'createdAt': 1600000000000,
              'updatedAt': 1650000000000,
              'notes': 'enc:v1:abc',
            },
            testDoctorId,
            now,
          );
          expect(row['remoteGone'], equals(0), reason: collection);
          expect(row['syncStatus'], equals('synced'), reason: collection);
          if (collection == 'tooth_chart_entries' ||
              collection == 'procedure_log_entries' ||
              collection == 'sterilization_log_entries') {
            expect(row['notes'], equals('enc:v1:abc'), reason: collection);
          }
        }
      },
    );

    test(
      'purgeTargetsFor with only patientsView includes the four gated dental tables and not the catalog',
      () {
        const access = ClinicAccess(
          clinicId: 'clinic-1',
          uid: 'staff-1',
          roleId: 'front_desk',
          roleName: 'Front Desk',
          kind: MemberKind.staff,
          perms: {ClinicPermission.patientsView},
        );

        final targets = FirestoreSyncService.purgeTargetsFor(access);

        expect(
          targets.tables,
          containsAll([
            'tooth_chart_entries',
            'procedure_log_entries',
            'treatment_plan_line_items',
            'sterilization_log_entries',
          ]),
        );
        expect(targets.tables, isNot(contains('dental_procedure_catalog')));
      },
    );
  });

  group('Dental repository, seed, and backfill', () {
    test(
      'first save is pending with given updatedAt; saving same id again bumps updatedAt',
      () async {
        final initialUpdatedAt = DateTime.fromMillisecondsSinceEpoch(1000000);
        final item = DentalProcedureCatalogModel(
          id: 'cat-save-test',
          doctorId: testDoctorId,
          code: 'TEST',
          name: 'Test Procedure',
          defaultPrice: 500.0,
          createdAt: initialUpdatedAt,
          updatedAt: initialUpdatedAt,
        );

        await repository.saveCatalogItem(item);

        final db = await LocalDatabaseService.instance.localDatabase;
        final firstRows = await db.query(
          'dental_procedure_catalog',
          where: 'id = ?',
          whereArgs: [item.id],
        );
        expect(firstRows, hasLength(1));
        expect(firstRows.first['syncStatus'], equals('pending'));
        expect(
          firstRows.first['updatedAt'],
          equals(initialUpdatedAt.millisecondsSinceEpoch),
        );

        await repository.saveCatalogItem(item.copyWith(defaultPrice: 750.0));

        final secondRows = await db.query(
          'dental_procedure_catalog',
          where: 'id = ?',
          whereArgs: [item.id],
        );
        expect(secondRows, hasLength(1));
        expect(secondRows.first['syncStatus'], equals('pending'));
        expect(
          secondRows.first['updatedAt'] as int,
          greaterThan(initialUpdatedAt.millisecondsSinceEpoch),
        );
      },
    );

    test(
      'seeding twice gives the same ids and archived default with changed fee keeps its fee',
      () async {
        await DentalCatalogSeed.seedIfNeeded(repository, testDoctorId);
        final firstSeed = await repository.getProcedureCatalog(testDoctorId);
        final firstIds = {for (final item in firstSeed) item.code: item.id};

        await LocalDatabaseService.instance.wipeAllLocalData();
        await DentalCatalogSeed.seedIfNeeded(repository, testDoctorId);
        final secondFreshSeed = await repository.getProcedureCatalog(
          testDoctorId,
        );
        final secondFreshIds = {
          for (final item in secondFreshSeed) item.code: item.id,
        };
        expect(secondFreshIds, equals(firstIds));

        final rct = secondFreshSeed.firstWhere((e) => e.code == 'RCT');
        await repository.saveCatalogItem(rct.copyWith(defaultPrice: 6200.0));
        await repository.archiveCatalogItem(rct.id);

        final revivedCount = await DentalCatalogSeed.seedIfNeeded(
          repository,
          testDoctorId,
        );
        expect(revivedCount, equals(1));

        final afterReseed = await repository.getProcedureCatalog(testDoctorId);
        final revivedRct = afterReseed.firstWhere((e) => e.code == 'RCT');
        expect(revivedRct.id, equals(firstIds['RCT']));
        expect(revivedRct.isActive, isTrue);
        expect(revivedRct.defaultPrice, equals(6200.0));
      },
    );

    test(
      'backfillDentalSync assigns seed id to synced default, marks rows pending, and updates procedure log reference',
      () async {
        final db = await LocalDatabaseService.instance.localDatabase;
        const oldCatalogId = 'random-rct-uuid';
        await db.insert('dental_procedure_catalog', {
          'id': oldCatalogId,
          'doctorId': testDoctorId,
          'code': 'RCT',
          'name': 'Root Canal Treatment',
          'category': 'endodontics',
          'defaultPrice': 4000.0,
          'defaultDurationMinutes': 60,
          'requiresToothSelection': 1,
          'isActive': 1,
          'isDeleted': 0,
          'createdAt': 1000,
          'updatedAt': 1000,
          'syncStatus': 'synced',
          'pendingDelete': 0,
          'lastSyncedAt': null,
        });
        await db.insert('procedure_log_entries', {
          'id': 'log-backfill-1',
          'doctorId': testDoctorId,
          'patientId': 'pat-backfill-1',
          'procedureCatalogId': oldCatalogId,
          'procedureName': 'Root Canal Treatment',
          'toothNumbers': '["11"]',
          'notationSystem': 'fdi',
          'status': 'completed',
          'notes': '',
          'performedAt': 1000,
          'isDeleted': 0,
          'createdAt': 1000,
          'updatedAt': 1000,
          'syncStatus': 'synced',
          'pendingDelete': 0,
          'lastSyncedAt': null,
        });

        await LocalDatabaseService.backfillDentalSync(db);

        final expectedSeedId = DentalCatalogSeed.seedId(testDoctorId, 'RCT');
        final catalogRows = await db.query(
          'dental_procedure_catalog',
          where: 'doctorId = ?',
          whereArgs: [testDoctorId],
        );
        expect(catalogRows, hasLength(1));
        expect(catalogRows.first['id'], equals(expectedSeedId));
        expect(catalogRows.first['syncStatus'], equals('pending'));

        final logRows = await db.query(
          'procedure_log_entries',
          where: 'id = ?',
          whereArgs: ['log-backfill-1'],
        );
        expect(logRows, hasLength(1));
        expect(logRows.first['procedureCatalogId'], equals(expectedSeedId));
        expect(logRows.first['syncStatus'], equals('pending'));
      },
    );
  });
}

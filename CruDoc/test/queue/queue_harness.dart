import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/appointments/data/services/visits_local_service.dart';
import 'package:doctor_management_app/features/messaging/data/repo/messaging_repository.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/queue/data/services/queue_local_service.dart';
import 'package:doctor_management_app/features/revenue/repo/revenue_repo.dart';

import '../support/isolated_app_dirs.dart';

/// Real SQLite (the app's own schema, opened through sqflite_common_ffi in
/// this test's private app folder) behind the real queue, visit and revenue
/// repositories. Only the outside world is faked: Firebase, the cloud sync
/// trigger, the patient lookup and the email sender.
const kTestClinicId = 'clinic-q';

class FakeSync implements FirestoreSyncService {
  @override
  Future<void> triggerPostWriteSync() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePatients implements PatientRepository {
  @override
  Future<Patient?> getPatient(String patientId) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMessaging implements MessagingRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A queue data source whose writes can be made to fail on demand.
class FlakyQueueLocal extends QueueLocalService {
  FlakyQueueLocal() : super.withDatabase(LocalDatabaseService.instance);

  bool failUpdates = false;

  @override
  Future<void> updateEntry(
    String entryId,
    Map<String, dynamic> data, {
    String syncStatus = 'pending',
    bool? pendingDelete,
    int? lastSyncedAt,
  }) async {
    if (failUpdates) throw StateError('disk full');
    return super.updateEntry(
      entryId,
      data,
      syncStatus: syncStatus,
      pendingDelete: pendingDelete,
      lastSyncedAt: lastSyncedAt,
    );
  }
}

/// Call once at the top of `main()`.
void useQueueDatabase() {
  useIsolatedAppDirs();
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });
}

class QueueHarness {
  QueueHarness._({
    required this.queueLocal,
    required this.visitLocal,
    required this.revenue,
    required this.visits,
    required this.queue,
  });

  final QueueLocalService queueLocal;
  final VisitLocalService visitLocal;
  final RevenueRepository revenue;
  final VisitRepository visits;
  final QueueRepository queue;

  /// A clean database (queue, visits, money, patients p1..p6) and a signed-in
  /// clinic, with repositories wired exactly as the app wires them.
  static Future<QueueHarness> create({QueueLocalService? queueLocal}) async {
    ClinicSession.instance.setAccessForTesting(
      ClinicAccess.owner(kTestClinicId),
    );
    final db = await LocalDatabaseService.instance.localDatabase;
    for (final table in [
      'walk_in_queue',
      'revenue_entries',
      'pending_payments',
      'visits',
      'patients',
    ]) {
      await db.delete(table);
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 1; i <= 6; i++) {
      await db.insert('patients', {
        'id': 'p$i',
        'doctorId': kTestClinicId,
        'firstName': 'Patient$i',
        'lastName': 'Test',
        'dateOfBirth': now,
        'createdAt': now,
        'updatedAt': now,
      });
    }

    final qLocal = queueLocal ?? QueueLocalService();
    final vLocal = VisitLocalService();
    final sync = FakeSync();
    final revenue = RevenueRepository(syncService: sync);
    final visits = VisitRepository(
      localService: vLocal,
      syncService: sync,
      patientRepository: FakePatients(),
      revenueRepository: revenue,
      messagingRepository: FakeMessaging(),
      queueLocalService: qLocal,
    );
    final queue = QueueRepository(
      localService: qLocal,
      syncService: sync,
      patientRepository: FakePatients(),
      visitLocalService: vLocal,
      visitRepository: visits,
    );
    return QueueHarness._(
      queueLocal: qLocal,
      visitLocal: vLocal,
      revenue: revenue,
      visits: visits,
      queue: queue,
    );
  }

  static void tearDownSession() =>
      ClinicSession.instance.setAccessForTesting(null);

  /// Books a visit directly in the database (no overlap or patient checks).
  Future<Visit> seedVisit(
    String id,
    DateTime start, {
    String patientId = 'p1',
    VisitType type = VisitType.clinic,
    VisitStatus status = VisitStatus.scheduled,
    String? groupId,
  }) async {
    final now = DateTime.now();
    final visit = Visit(
      id: id,
      doctorId: kTestClinicId,
      patientId: patientId,
      scheduledStart: start,
      durationMinutes: 30,
      address: type == VisitType.home ? '1 Test Road' : '',
      status: status,
      visitType: type,
      groupId: groupId,
      createdAt: now,
      updatedAt: now,
    );
    await visitLocal.upsertVisit(visit);
    return visit;
  }

  Future<Visit> visit(String id) async => (await visitLocal.getVisit(id))!;

  Future<QueueEntry> entry(String id) async =>
      (await queue.getEntry(id))!;

  /// Today's tokens by id, regardless of status.
  Future<List<QueueEntry>> today() => queueLocal.getTodaysQueue();

  Future<int> revenueEntryCount(String visitId) async {
    final db = await LocalDatabaseService.instance.localDatabase;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM revenue_entries WHERE visitId = ?',
      [visitId],
    );
    return (rows.first['n'] as num).toInt();
  }

  Future<int> pendingPaymentCount(String visitId) async {
    final db = await LocalDatabaseService.instance.localDatabase;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM pending_payments WHERE visitId = ?',
      [visitId],
    );
    return (rows.first['n'] as num).toInt();
  }

  Future<Map<String, Object?>> rawQueueRow(String id) async {
    final db = await LocalDatabaseService.instance.localDatabase;
    final rows = await db.query(
      'walk_in_queue',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.single;
  }
}

/// A time on today's calendar that is always already past (one minute after
/// midnight), so a pre-booked token at it counts as arrived.
DateTime earlyToday() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, 0, 1);
}

/// A time on today's calendar that has not come yet (just before midnight).
DateTime lateToday() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, 23, 58);
}

DateTime tomorrowAt(int hour) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + 1, hour);
}

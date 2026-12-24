import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:doctor_management_app/core/services/encryption_key_manager.dart';
import 'package:doctor_management_app/core/services/field_cipher.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/core/services/sync_row_mapper.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/services/patient_local_service.dart';
import 'package:doctor_management_app/features/appointments/data/services/visits_local_service.dart';
import 'package:doctor_management_app/features/inventory/data/services/inventory_local_service.dart';
import 'package:doctor_management_app/features/revenue/data/services/revenue_local_service.dart';
import 'package:doctor_management_app/features/queue/data/services/queue_local_service.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/data/dental_sync.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';

part 'firestore_sync_download.dart';
part 'firestore_sync_reconcile.dart';
part 'firestore_sync_upload.dart';

/// Non-visit collections where the Firestore collection name matches
/// the SQLite table name 1-to-1.
const List<String> _collections = [
  'patients',
  'revenue_entries',
  'pending_payments',
  'medicines',
  'stock_transactions',
  'walk_in_queue',
  'dental_records',
  'radiology_docs',
  ...dentalSyncCollections,
];

/// Visit-specific Firestore collections.
///
/// Both map into the single `visits` SQLite table.
/// Key = Firestore collection name; value = the `visitType` value that
/// every document in that collection carries.
///
/// On **upload**: a pending `visits` row is routed to `appointments`
///   when its `visitType` is `'clinic'`, or `visitations` when `'home'`.
/// On **download**: the collection name tells us which `visitType` to
///   stamp on the incoming SQLite row — the stored field is the fallback.
const Map<String, String> _visitFirestoreToType = {
  'appointments': 'clinic',
  'visitations': 'home',
};

/// Documents per page when catching up or comparing ids.
const int _pageSize = 300;

/// How far behind the saved cursor each catch-up and live listener
/// starts. A server timestamp is assigned before its write becomes
/// visible, so a write stamped just before the cursor can show up after a
/// later one; the overlap re-reads that stretch, and versions already held
/// are skipped.
const Duration _cursorOverlap = Duration(minutes: 10);

/// How often every server id is compared with this device's rows even
/// when the counts agree: catches what a count can't (a delete and an
/// add that cancel out, documents without a usable updatedAt).
const Duration _fullReconcileEvery = Duration(days: 7);

/// The same for a doctor narrowed to assigned patients, where a swapped
/// assignment leaves the count unchanged. Replaces the reconcile that ran
/// on every snapshot of the old unbounded listener.
const Duration _scopedReconcileEvery = Duration(hours: 6);

/// Count checks run on launch, reconnect and access change (post-write
/// syncs skip them), at most this often, and at least hourly.
const Duration _countCheckMinGap = Duration(minutes: 15);
const Duration _countCheckMaxGap = Duration(hours: 1);

/// Pages smaller than this are decrypted here: spawning a worker isolate
/// costs more than they do.
const int _workerMinDocs = 16;

/// Permission needed to read each synced collection (firestore.rules).
const Map<String, ClinicPermission> _readPermission = {
  'patients': ClinicPermission.patientsView,
  'revenue_entries': ClinicPermission.revenue,
  'pending_payments': ClinicPermission.billing,
  'medicines': ClinicPermission.inventory,
  'stock_transactions': ClinicPermission.inventory,
  'walk_in_queue': ClinicPermission.schedule,
  'dental_records': ClinicPermission.clinicalView,
  'radiology_docs': ClinicPermission.clinicalView,
  'tooth_chart_entries': ClinicPermission.clinicalView,
  'procedure_log_entries': ClinicPermission.clinicalView,
  'treatment_plan_line_items': ClinicPermission.clinicalView,
  'sterilization_log_entries': ClinicPermission.inventory,
  'appointments': ClinicPermission.schedule,
  'visitations': ClinicPermission.schedule,
};

/// Every Firestore collection this service caches locally.
Iterable<String> get _allSyncedCollections => [
  ..._collections,
  ..._visitFirestoreToType.keys,
];

/// The SQLite table a collection lands in. Both visit collections share
/// one table, and they are gated by the same permission.
String _tableFor(String collection) =>
    _visitFirestoreToType.containsKey(collection) ? 'visits' : collection;

/// Synced collections that a scoped doctor reads only for their own
/// patients: the patients themselves and the clinical records synced here.
const Set<String> _assignmentScopedCollections = {
  'patients',
  'dental_records',
  'radiology_docs',
  'tooth_chart_entries',
  'procedure_log_entries',
  'treatment_plan_line_items',
};

bool _narrowsToAssignment(String collection, ClinicAccess? access) =>
    access != null &&
    access.scopedToAssignedPatients &&
    _assignmentScopedCollections.contains(collection);

void _ensureCurrent(bool Function() current) {
  if (!current()) throw const _SessionChanged();
}

/// Background Firestore sync for the local-first SQLite data layer.
///
/// Phase 3 keeps this intentionally simple:
/// - upload pending SQLite rows in Firestore batches
/// - download rows changed since each collection's last sync time
/// - retry by leaving rows pending on failure
/// - trigger on startup, connectivity regained, and post-write calls
class FirestoreSyncService {
  FirestoreSyncService._();

  static final FirestoreSyncService instance = FirestoreSyncService._();

  final LocalDatabaseService _databaseService = LocalDatabaseService.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  StreamSubscription<dynamic>? _connectivitySubscription;

  bool _isSyncing = false;
  bool _isStarted = false;

  /// One live listener per collection, attached once it has caught up.
  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _liveByCollection = {};
  String? _subscribedDoctorId;

  /// Collections whose catch-up finished in this session.
  final Set<String> _caughtUpThisSession = {};

  /// Serializes writes into each table (catch-up pages, live snapshots,
  /// reconciles), so an older answer is never written over a newer one.
  final Map<String, Future<void>> _tableLocks = {};

  /// Collections to compare id by id on the next pass, and those whose rows
  /// must be rewritten even when the version matches (see
  /// [_noteAccessShape]).
  final Set<String> _forceReconcile = {};
  final Set<String> _forceRewrite = {};
  String? _pendingAccessShape;

  /// Bumped by [stop]: a catch-up, reconcile or live snapshot started under
  /// an older generation (or another doctor) stops before writing rows or
  /// moving a cursor into whichever database is open now.
  int _generation = 0;

  bool _countCheckDue = true;
  DateTime? _lastCountCheckRun;
  bool _syncAgain = false;
  bool _decryptWorkerFailed = false;

  /// Rows not to send again this run, as "collection/id": the ones the
  /// server refused on their own, and those whose batch timed out (it may
  /// still land). They stay pending on this device (so nothing drops them)
  /// and are tried again, one by one, the next time the app starts.
  final Set<String> _refusedThisRun = {};

  StreamSubscription<ClinicAccess?>? _accessSubscription;
  String? _accessKey;

  /// Whether the signed-in person may read [collection]. Collections they
  /// can't read are neither listened to nor pulled (the rules would refuse
  /// them); their own pending writes are still pushed.
  static bool canReadCollection(String collection) {
    final access = ClinicSession.instance.access;
    if (access == null) return true;
    final perm = _readPermission[collection];
    return perm == null || access.can(perm);
  }

  /// Which local tables and sync watermarks a person with [access] may no
  /// longer hold data for.
  ///
  /// Pure so the decision can be tested on its own: the deletion around it
  /// is glue. A null [access] purges nothing — the session is still
  /// resolving, and wiping the cache on every sign-in would be worse than
  /// waiting for the real answer.
  @visibleForTesting
  static ({Set<String> tables, Set<String> watermarks}) purgeTargetsFor(
    ClinicAccess? access,
  ) {
    if (access == null) {
      return (tables: <String>{}, watermarks: <String>{});
    }
    final tables = <String>{};
    final watermarks = <String>{};
    for (final collection in _allSyncedCollections) {
      final perm = _readPermission[collection];
      if (perm != null && !access.can(perm)) {
        tables.add(_tableFor(collection));
        // The watermark is keyed by collection for the visit collections and
        // by table name elsewhere, so clear both spellings.
        watermarks.add(collection);
        watermarks.add(_tableFor(collection));
      }
    }
    return (tables: tables, watermarks: watermarks);
  }

  static String _keyFor(ClinicAccess? a) => a == null
      ? ''
      // kind and clinicalAccessScope decide whether queries narrow to the
      // doctor's assigned patients, so a change to either has to restart
      // the listeners just like a change of role or permissions.
      : '${a.clinicId}|${a.roleId}|${a.kind.value}|${a.clinicalAccessScope}|'
            '${(a.perms.map((p) => p.key).toList()..sort()).join(',')}';

  Future<void> start() async {
    if (_isStarted) return;
    _isStarted = true;
    _countCheckDue = true;
    _lastCountCheckRun = null;

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((
      dynamic result,
    ) {
      try {
        if (result is ConnectivityResult) {
          if (result != ConnectivityResult.none) _syncAfterReconnect();
          return;
        }
        if (result is List<ConnectivityResult>) {
          if (result.any((r) => r != ConnectivityResult.none)) {
            _syncAfterReconnect();
          }
          return;
        }
        // Unknown payload shape — conservatively attempt synchronization.
        _syncAfterReconnect();
      } catch (_) {
        // Swallow listener errors to avoid crashing the subscription.
      }
    });

    await _scrubClinicalFields();
    // Live listeners attach inside synchronize(), once each collection has
    // caught up: listening to a collection never downloaded here would pull
    // all of it at once.

    // A role change in the same clinic changes what may be read: listen
    // again with the new set.
    _accessKey = _keyFor(ClinicSession.instance.access);
    _accessSubscription = ClinicSession.instance.stream.listen((access) {
      final key = _keyFor(access);
      if (access == null || key == _accessKey) return;
      _accessKey = key;
      final id = _currentDoctorId;
      if (id == null) return;
      _stopLiveSubscriptions();
      // Drop what this person may no longer read before listening again, so
      // a demotion takes effect on this device and not just on the server.
      unawaited(
        _purgeUnreadableCollections().then((_) => _scrubClinicalFields()).then((
          _,
        ) {
          _countCheckDue = true;
          _lastCountCheckRun = null;
          return synchronize();
        }),
      );
    });

    unawaited(synchronize());
  }

  void _syncAfterReconnect() {
    _countCheckDue = true;
    unawaited(synchronize());
  }

  Future<void> stop() async {
    _generation++;
    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    await _accessSubscription?.cancel();
    _accessSubscription = null;
    _accessKey = null;
    _stopLiveSubscriptions();
    _isStarted = false;
    // Phase 19: reset the sync-in-progress flag so the next doctor's
    // first synchronize() call is never silently dropped.
    _isSyncing = false;
    _syncAgain = false;
    _caughtUpThisSession.clear();
    _forceReconcile.clear();
    _forceRewrite.clear();
    _pendingAccessShape = null;
  }

  /// The tenant query for [collection], narrowed to the signed-in person's
  /// own patients when the clinic scopes its doctors that way.
  ///
  /// Patients carry the assignment, and clinical records carry a copy of
  /// their patient's (kept current by Cloud Functions). The narrowing is
  /// required rather than cosmetic: a rule for a query is satisfied from the
  /// query's own filters, so an unnarrowed read is refused outright. See
  /// `patientScopeAllowsList` / `clinicalScopeAllowsList` in firestore.rules.
  Query<Map<String, dynamic>> _scopedQuery(
    String collection,
    String doctorId,
  ) => scopedQueryFor(_firestore, collection, doctorId);

  /// [_scopedQuery] for other services that read the same collections
  /// (InitialFirestoreMigrationService), so they narrow the same way.
  static Query<Map<String, dynamic>> scopedQueryFor(
    FirebaseFirestore firestore,
    String collection,
    String doctorId,
  ) {
    final query = firestore
        .collection(collection)
        .where('doctorId', isEqualTo: doctorId);
    final access = ClinicSession.instance.access;
    if (_narrowsToAssignment(collection, access)) {
      return query.where('assignedDoctorUids', arrayContains: access!.uid);
    }
    return query;
  }

  /// Which locally cached rows to drop after a fresh server answer to a
  /// collection that is narrowed to the signed-in doctor's own patients.
  ///
  /// [serverIds] is the complete result the server just returned, so a local
  /// row missing from it is one this doctor can no longer reach — a patient
  /// reassigned to someone else, perhaps while this device was off — and its
  /// details should not stay on the device. Rows with unsent local changes
  /// are kept: they are this device's own work and have not reached the
  /// server yet. Only call this for an answer that came from the server, not
  /// from the offline cache, which may be partial.
  @visibleForTesting
  static Set<String> rowsToDropAfterScopedAnswer({
    required Iterable<Map<String, Object?>> localRows,
    required Set<String> serverIds,
  }) {
    // Only rows the server once had: a row still waiting to go up (one the
    // rules refused included) was never there to lose.
    return {
      for (final row in localRows)
        if (!serverIds.contains(row['id']) && row['syncStatus'] == 'synced')
          row['id']! as String,
    };
  }

  /// Whether a patient upload leaves out notes and conditions.
  ///
  /// Someone without clinical access never holds the real values (see
  /// ClinicSession.holdsClinicalFields), so sending theirs would blank the
  /// patient's on the server; the upload is a merge, so leaving them out
  /// keeps the server's. Except a patient's first upload: the front desk
  /// enters the condition when registering someone.
  @visibleForTesting
  static bool omitsClinicalFields(
    Map<String, Object?> row,
    bool holdsClinicalFields,
  ) => !holdsClinicalFields && row['lastSyncedAt'] != null;

  /// The assignment to send with a patient row, if any.
  ///
  /// Only a row this device created and has never uploaded (no lastSyncedAt)
  /// carries one, and only when it is exactly the signed-in person — the one
  /// non-empty value the rules let a client set. Anything else is left out:
  /// sending a stale or foreign assignment on an edit would be refused and
  /// leave the edit stuck unsent.
  @visibleForTesting
  static Map<String, dynamic> firstUploadAssignment(
    Map<String, Object?> row,
    String? currentUid,
  ) {
    if (row['lastSyncedAt'] != null || currentUid == null) return const {};
    final uids = Patient.assignedFromStored(row['assignedDoctorUids']);
    if (uids.length == 1 && uids.first == currentUid) {
      return {'assignedDoctorUids': uids};
    }
    return const {};
  }

  /// The change to a medicine's stock since the server last held it, or
  /// null when that is unknown (a medicine never uploaded, or from before the
  /// column): then the stock is set outright. Sending the change (as an
  /// increment) means two devices dispensing from the same stock add up
  /// instead of the last upload overwriting the other.
  @visibleForTesting
  static int? stockUploadDelta(Map<String, Object?> row) {
    final synced = (row['syncedStock'] as num?)?.toInt();
    if (synced == null) return null;
    return ((row['currentStock'] as num?)?.toInt() ?? 0) - synced;
  }

  /// Whether a downloaded version (its `updatedAt` [remoteUpdatedAtRaw])
  /// may overwrite the [local] row of [table] it matches by id.
  ///
  /// A synced row's own `updatedAt` is this device's clock whenever it was
  /// last edited here, so it is never compared with the server's: a clock
  /// running ahead would hide every later edit from other devices. What is
  /// compared is the server `updatedAt` last applied (`remoteUpdatedAt`; 0
  /// when unknown, then any version that isn't the one held replaces it).
  @visibleForTesting
  static bool remoteMayReplace(
    String table,
    Map<String, Object?> local,
    Object? remoteUpdatedAtRaw, {
    bool rewrite = false,
  }) => _remoteMayReplace(table, local, remoteUpdatedAtRaw, rewrite: rewrite);

  /// Runs [body] after every earlier write into [table] has finished.
  Future<T> _locked<T>(String table, Future<T> Function() body) {
    final previous = _tableLocks[table] ?? Future<void>.value();
    final done = Completer<void>();
    _tableLocks[table] = done.future;
    return previous.then((_) => body()).whenComplete(done.complete);
  }

  Future<void> triggerPostWriteSync() => synchronize();

  /// The signed-in doctor's UID, or `null` if nobody is signed in.
  ///
  /// Every Firestore read/write in this service is scoped to this value —
  /// without it, sync would pull or push every doctor's data.
  String? get _currentDoctorId => ClinicSession.instance.tenantId;

  Future<void> synchronize() async {
    if (_isSyncing) {
      // Run once more when the current pass ends, so a write or an access
      // change made meanwhile is not left waiting for the next trigger.
      _syncAgain = true;
      return;
    }
    final doctorId = _currentDoctorId;
    if (doctorId == null) return; // nothing to sync without a signed-in doctor
    _isSyncing = true;

    try {
      do {
        _syncAgain = false;
        await syncPass(
          () => _uploadPendingRows(doctorId),
          () => _downloadChangedRows(doctorId),
        );
        try {
          // Collections that caught up in this session listen; the rest wait
          // for their next successful catch-up (reconnect retries it).
          await _attachLiveListeners(doctorId);
        } catch (e) {
          debugPrint('Attaching live listeners failed: $e');
        }
      } while (_syncAgain && _isSyncing && _currentDoctorId == doctorId);
    } finally {
      _isSyncing = false;
    }
  }

  /// One sync pass: upload, then download. Separate tries, so an upload
  /// that fails (a row the server refuses, a bad network moment) never stops
  /// the download, or this device would stop hearing from the others.
  /// Pending rows stay pending; the next startup/connectivity/write trigger
  /// retries the same pass.
  @visibleForTesting
  static Future<void> syncPass(
    Future<void> Function() upload,
    Future<void> Function() download,
  ) async {
    try {
      await upload();
    } catch (e, st) {
      debugPrint('Sync upload failed: $e\n$st');
    }
    try {
      await download();
    } catch (e, st) {
      debugPrint('Sync download failed: $e\n$st');
    }
  }

  /// Downloads [collection]'s documents changed since its cursor, a page at
  /// a time in (updatedAt, document id) order, and saves the cursor after
  /// each page's rows have committed — an interrupted run resumes from the
  /// last saved page. A first run is simply cursor 0.
  ///
  /// Public for InitialFirestoreMigrationService, whose first pull is this.
  Future<void> catchUpCollection(String collection, String doctorId) async {
    final watch = Stopwatch()..start();
    final table = _tableFor(collection);
    final current = _sessionGuard(doctorId);
    final cursor = await _readCursor(collection);
    _ensureCurrent(current);
    var query = _scopedQuery(collection, doctorId);
    if (cursor.ms > 0) {
      query = query.where(
        'updatedAt',
        isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(
          _overlapStart(cursor.ms),
        ),
      );
    }
    query = query
        .orderBy('updatedAt')
        .orderBy(FieldPath.documentId)
        .limit(_pageSize);

    var pages = 0;
    var docs = 0;
    QueryDocumentSnapshot<Map<String, dynamic>>? last;
    while (true) {
      // From the server only: a cache answer can be partial, and a cursor
      // moved past documents it left out would never fetch them.
      final page = await (last == null ? query : query.startAfterDocument(last))
          .get(const GetOptions(source: Source.server));
      _ensureCurrent(current);
      pages++;
      docs += page.docs.length;
      await _locked(table, () async {
        _ensureCurrent(current);
        await _applyDocs(
          collection,
          doctorId,
          page.docs,
          stillCurrent: current,
        );
      });
      final newest = _newestOf(page.docs);
      _ensureCurrent(current);
      if (newest != null) await _saveCursor(collection, newest.ms, newest.id);
      if (page.docs.length < _pageSize) break;
      last = page.docs.last;
    }
    _caughtUpThisSession.add(collection);
    debugPrint(
      '[FirestoreSync] catch-up $collection: $pages pages, $docs docs, '
      '${watch.elapsedMilliseconds} ms',
    );
  }

  /// Whether the session that called this is still the one signed in: the
  /// same [stop] generation and the same doctor.
  bool Function() _sessionGuard(String doctorId) {
    final generation = _generation;
    return () => _generation == generation && _currentDoctorId == doctorId;
  }

  void _notifyTableChanged(String table) => notifyTable(table);

  /// Deletions that can still be undone, as `table/id`, and until when: their
  /// cloud copy is left alone, so an undone one was never deleted there.
  /// In memory only: after a restart the deletion simply goes up.
  static final Map<String, DateTime> _heldDeletes = {};
  static const _undoHold = Duration(seconds: 10);

  static void holdDelete(String table, String id) {
    final key = '$table/$id';
    final until = DateTime.now().add(_undoHold);
    _heldDeletes[key] = until;
    Timer(_undoHold, () {
      // Undone, or deleted again since.
      if (_heldDeletes[key] != until) return;
      _heldDeletes.remove(key);
      unawaited(instance.triggerPostWriteSync());
    });
  }

  static void releaseDelete(String table, String id) =>
      _heldDeletes.remove('$table/$id');

  /// Tells the screens reading [table] that it changed.
  static void notifyTable(String table) {
    switch (table) {
      case 'patients':
        unawaited(PatientLocalService.instance.notifyPatientsChanged());
        break;
      case 'visits':
        unawaited(VisitLocalService.instance.notifyVisitsChanged());
        break;
      case 'medicines':
        unawaited(InventoryLocalService.instance.notifyMedicinesChanged());
        break;
      case 'stock_transactions':
        unawaited(InventoryLocalService.instance.notifyTransactionsChanged());
        break;
      case 'revenue_entries':
        unawaited(RevenueLocalService.instance.notifyRevenueEntriesChanged());
        break;
      case 'pending_payments':
        unawaited(RevenueLocalService.instance.notifyPendingPaymentsChanged());
        break;
      case 'walk_in_queue':
        unawaited(QueueLocalService.instance.notifyQueueChanged());
        break;
      case 'dental_records':
        DentalRecordsRepository.notifyRecordsChanged();
        break;
      case 'radiology_docs':
        RadiologyRepository.notifyDocsChanged();
        break;
      case 'dental_procedure_catalog':
      case 'tooth_chart_entries':
      case 'procedure_log_entries':
      case 'treatment_plan_line_items':
      case 'sterilization_log_entries':
        DentalRepository.notifyChanged();
        break;
      default:
        break;
    }
  }
}

/// Thrown when the session a sync step started under has ended or switched.
class _SessionChanged implements Exception {
  const _SessionChanged();
}

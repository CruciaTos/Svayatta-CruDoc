import 'dart:async';

import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';

/// Cap for [VisitLocalService.watchRecentVisits] — enough to feed the
/// dashboard's activity card after it's merged with patient/inventory/
/// revenue activity and truncated further.
const int kRecentVisitsLimit = 50;

/// SQLite-backed visit data source.
///
/// Repositories read from this service in Phase 2. Writes are stored locally
/// first and mirrored to Firestore by the repository until the Phase 3 sync
/// engine takes over retry/upload responsibility.
class VisitLocalService {
  factory VisitLocalService({LocalDatabaseService? databaseService}) {
    if (databaseService != null) {
      return VisitLocalService._(databaseService);
    }
    return instance;
  }

  VisitLocalService._(this._databaseService);

  static final VisitLocalService instance = VisitLocalService._(
    LocalDatabaseService.instance,
  );

  VisitLocalService.withDatabase(this._databaseService);

  final LocalDatabaseService _databaseService;
  final StreamController<List<Visit>> _upcomingVisitsController =
      StreamController<List<Visit>>.broadcast();
  // Deliberately a separate controller from [_upcomingVisitsController]
  // rather than a parameterised `from` on that stream: the shell keeps
  // every tab's screen alive at once (see Shell's PageView), so the
  // dashboard's "today" query and the Events screen's "upcoming" query
  // can be live simultaneously. [_upcomingVisitsController] is single
  // and shared — a second concurrent `from` would just overwrite the
  // other listener's data on every re-emit. This controller always
  // recomputes "today" fresh from [DateTime.now()] at emit time (see
  // [_emitTodaysVisits]) rather than caching a start/end pair, so it
  // can't go stale if the app is left open across midnight.
  final StreamController<List<Visit>> _todaysVisitsController =
      StreamController<List<Visit>>.broadcast();
  final Map<String, StreamController<List<Visit>>> _patientVisitControllers =
      <String, StreamController<List<Visit>>>{};
  final StreamController<Map<String, Visit>> _lastVisitPerPatientController =
      StreamController<Map<String, Visit>>.broadcast();
  // Backs [watchRecentVisits] — the dashboard's "Recent Activity" feed.
  // Unlike [_upcomingVisitsController]/[_todaysVisitsController] (which
  // filter to `status = scheduled`), this returns every non-deleted visit
  // regardless of status, most-recently-touched first, so a visit just
  // marked completed/cancelled/missed shows up immediately.
  final StreamController<List<Visit>> _recentVisitsController =
      StreamController<List<Visit>>.broadcast();
  final StreamController<List<Visit>> _allVisitsController =
      StreamController<List<Visit>>.broadcast();

  Future<String> upsertVisit(
    Visit visit, {
    String syncStatus = 'pending',
    bool pendingDelete = false,
    int? lastSyncedAt,
  }) async {
    final db = await _databaseService.localDatabase;
    final row = _toRow(
      visit,
      syncStatus: syncStatus,
      pendingDelete: pendingDelete,
      lastSyncedAt: lastSyncedAt,
    );
    final count = await db.update(
      'visits',
      row,
      where: 'id = ?',
      whereArgs: [visit.id],
    );
    if (count == 0) {
      await db.insert(
        'visits',
        row,
        conflictAlgorithm: LocalConflictAlgorithm.replace,
      );
    }
    await _emitAll();
    return visit.id;
  }

  Future<void> updateVisit(
    String visitId,
    Map<String, dynamic> data, {
    String syncStatus = 'pending',
    bool? pendingDelete,
    int? lastSyncedAt,
  }) async {
    final db = await _databaseService.localDatabase;
    final row = _updateDataToRow(data)
      ..['syncStatus'] = syncStatus
      ..['updatedAt'] = _dateTimeToMillis(
        data['updatedAt'] is DateTime
            ? data['updatedAt'] as DateTime
            : DateTime.now(),
      );

    if (pendingDelete != null) {
      row['pendingDelete'] = pendingDelete ? 1 : 0;
    }
    if (lastSyncedAt != null) {
      row['lastSyncedAt'] = lastSyncedAt;
    }

    await db.update('visits', row, where: 'id = ?', whereArgs: [visitId]);
    await _emitAll();
  }

  Future<Visit?> getVisit(String visitId) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'visits',
      where: 'id = ? AND isActive = 1',
      whereArgs: [visitId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _fromRow(rows.first);
  }

  Stream<List<Visit>> watchUpcomingVisits({DateTime? from}) {
    Future<void>.microtask(() => _emitUpcomingVisits(from: from));
    return _upcomingVisitsController.stream;
  }

  /// Streams non-deleted, scheduled visits (both clinic appointments and
  /// home visitations) whose [Visit.scheduledStart] falls on today's
  /// calendar date — past, ongoing, or still upcoming today. Powers the
  /// dashboard's "Today's Visits" card.
  Stream<List<Visit>> watchTodaysVisits() {
    Future<void>.microtask(_emitTodaysVisits);
    return _todaysVisitsController.stream;
  }

  Stream<List<Visit>> watchVisitsForPatient(
    String patientId, {
    bool includeDeleted = false,
  }) {
    final key = _patientStreamKey(patientId, includeDeleted: includeDeleted);
    final controller = _patientVisitControllers.putIfAbsent(
      key,
      () => StreamController<List<Visit>>.broadcast(),
    );
    Future<void>.microtask(
      () => _emitVisitsForPatient(patientId, includeDeleted: includeDeleted),
    );
    return controller.stream;
  }

  /// Streams patientId -> their most recent visit that has already
  /// occurred (scheduledStart <= now, non-deleted). Used to power
  /// "last patient seen" summaries without an N+1 query per patient.
  Stream<Map<String, Visit>> watchLastVisitPerPatient() {
    Future<void>.microtask(_emitLastVisitPerPatient);
    return _lastVisitPerPatientController.stream;
  }

  /// Streams the most recently created/updated non-deleted visits
  /// (any status), newest `updatedAt` first, capped at
  /// [kRecentVisitsLimit]. Powers the dashboard's "Recent Activity" card.
  Stream<List<Visit>> watchRecentVisits() {
    Future<void>.microtask(_emitRecentVisits);
    return _recentVisitsController.stream;
  }

  Stream<List<Visit>> watchAllVisits() {
    Future<void>.microtask(_emitAllVisits);
    return _allVisitsController.stream;
  }

  Future<List<Visit>> findOverlapping({
    required DateTime start,
    required DateTime end,
    String? excludeVisitId,
  }) async {
    final db = await _databaseService.localDatabase;
    final lookbackStart = start.subtract(
      const Duration(minutes: kMaxVisitDurationMinutes),
    );
    final rows = await db.query(
      'visits',
      where: 'isActive = 1 AND scheduledStart >= ? AND scheduledStart < ?',
      whereArgs: [_dateTimeToMillis(lookbackStart), _dateTimeToMillis(end)],
      orderBy: 'scheduledStart ASC',
    );

    final overlapping = rows.map(_fromRow).where((visit) {
      if (visit.id == excludeVisitId) return false;
      if (visit.isDeleted) return false;
      if (visit.status != VisitStatus.scheduled) return false;
      return visit.scheduledStart.isBefore(end) &&
          start.isBefore(visit.scheduledEnd);
    }).toList()..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));

    return overlapping;
  }

  Future<void> markSynced(String visitId, {DateTime? syncedAt}) async {
    final db = await _databaseService.localDatabase;
    await db.update(
      'visits',
      {
        'syncStatus': 'synced',
        'pendingDelete': 0,
        'lastSyncedAt': _dateTimeToMillis(syncedAt ?? DateTime.now()),
      },
      where: 'id = ?',
      whereArgs: [visitId],
    );
    await _emitAll();
  }

  Future<void> notifyVisitsChanged() => _emitAll();

  Future<void> _emitAll() async {
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
    } catch (_) {
      return;
    }
    await _emitUpcomingVisits();
    await _emitTodaysVisits();
    await _emitLastVisitPerPatient();
    await _emitRecentVisits();
    await _emitAllVisits();
    for (final key in _patientVisitControllers.keys) {
      final parsed = _parsePatientStreamKey(key);
      await _emitVisitsForPatient(
        parsed.patientId,
        includeDeleted: parsed.includeDeleted,
      );
    }
  }

  Future<void> _emitLastVisitPerPatient() async {
    if (_lastVisitPerPatientController.isClosed) return;
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final rows = await db.query(
        'visits',
        where: 'isActive = 1 AND isDeleted = 0 AND scheduledStart <= ?',
        whereArgs: [_dateTimeToMillis(DateTime.now())],
        orderBy: 'scheduledStart DESC',
      );

      final result = <String, Visit>{};
      for (final row in rows) {
        final visit = _fromRow(row);
        // Rows are ordered most-recent-first, so the first time a patientId
        // is seen here is already their latest past visit.
        result.putIfAbsent(visit.patientId, () => visit);
      }

      if (!_lastVisitPerPatientController.isClosed) {
        _lastVisitPerPatientController.add(result);
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Future<void> _emitRecentVisits() async {
    if (_recentVisitsController.isClosed) return;
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final rows = await db.query(
        'visits',
        where: 'isActive = 1 AND isDeleted = 0',
        orderBy: 'updatedAt DESC',
        limit: kRecentVisitsLimit,
      );
      if (!_recentVisitsController.isClosed) {
        _recentVisitsController.add(rows.map(_fromRow).toList());
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Future<List<Visit>> getAllVisits() async {
    final db = await _databaseService.localDatabase;
    if (!db.isOpen) return const [];
    final rows = await db.query(
      'visits',
      where: 'isActive = 1 AND isDeleted = 0',
      orderBy: 'scheduledStart ASC',
    );
    return rows.map(_fromRow).toList();
  }

  Future<void> _emitAllVisits() async {
    if (_allVisitsController.isClosed) return;
    try {
      final list = await getAllVisits();
      if (!_allVisitsController.isClosed) {
        _allVisitsController.add(list);
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Future<void> _emitUpcomingVisits({DateTime? from}) async {
    if (_upcomingVisitsController.isClosed) return;
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final start = from ?? DateTime.now();
      final rows = await db.query(
        'visits',
        where:
            'isActive = 1 AND isDeleted = 0 AND status = ? AND scheduledStart >= ?',
        whereArgs: [VisitStatus.scheduled.value, _dateTimeToMillis(start)],
        orderBy: 'scheduledStart ASC',
      );
      if (!_upcomingVisitsController.isClosed) {
        _upcomingVisitsController.add(rows.map(_fromRow).toList());
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Future<void> _emitTodaysVisits() async {
    if (_todaysVisitsController.isClosed) return;
    try {
      final now = DateTime.now();
      final startOfDay = DateTime(now.year, now.month, now.day);
      final startOfNextDay = startOfDay.add(const Duration(days: 1));

      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final rows = await db.query(
        'visits',
        where:
            'isActive = 1 AND isDeleted = 0 AND status = ? '
            'AND scheduledStart >= ? AND scheduledStart < ?',
        whereArgs: [
          VisitStatus.scheduled.value,
          _dateTimeToMillis(startOfDay),
          _dateTimeToMillis(startOfNextDay),
        ],
        orderBy: 'scheduledStart ASC',
      );
      if (!_todaysVisitsController.isClosed) {
        _todaysVisitsController.add(rows.map(_fromRow).toList());
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Future<void> _emitVisitsForPatient(
    String patientId, {
    required bool includeDeleted,
  }) async {
    final key = _patientStreamKey(patientId, includeDeleted: includeDeleted);
    final controller = _patientVisitControllers[key];
    if (controller == null || controller.isClosed) return;
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final rows = await db.query(
        'visits',
        where: includeDeleted
            ? 'isActive = 1 AND patientId = ?'
            : 'isActive = 1 AND patientId = ? AND isDeleted = 0',
        whereArgs: [patientId],
        orderBy: 'scheduledStart DESC',
      );
      if (!controller.isClosed) {
        controller.add(rows.map(_fromRow).toList());
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Map<String, dynamic> _toRow(
    Visit visit, {
    required String syncStatus,
    required bool pendingDelete,
    int? lastSyncedAt,
  }) {
    return {
      'id': visit.id,
      'doctorId': visit.doctorId,
      'patientId': visit.patientId,
      'scheduledStart': _dateTimeToMillis(visit.scheduledStart),
      'durationMinutes': visit.durationMinutes,
      'address': visit.address,
      'latitude': visit.latitude,
      'longitude': visit.longitude,
      'mapsLink': visit.mapsLink,
      'visitType': visit.visitType.value,
      'status': visit.status.value,
      'isPaid': visit.isPaid ? 1 : 0,
      'amountCharged': visit.amountCharged,
      'isDeleted': visit.isDeleted ? 1 : 0,
      'isActive': pendingDelete ? 0 : 1,
      'invoiceId': visit.invoiceId,
      'packageId': visit.packageId,
      'groupId': visit.groupId,
      'treatmentType': visit.treatmentType,
      'therapistNotes': visit.therapistNotes,
      'therapistNotesAt': visit.therapistNotesAt == null
          ? null
          : _dateTimeToMillis(visit.therapistNotesAt!),
      'givenStart': visit.givenStart == null
          ? null
          : _dateTimeToMillis(visit.givenStart!),
      'quietStart': visit.quietStart == null
          ? null
          : _dateTimeToMillis(visit.quietStart!),
      'reminderStatus': visit.reminderStatus,
      'calendarEventId': visit.calendarEventId,
      'attendingDoctorUid': visit.attendingDoctorUid,
      'createdByUid': visit.createdByUid,
      'createdAt': _dateTimeToMillis(visit.createdAt),
      'updatedAt': _dateTimeToMillis(visit.updatedAt),
      'syncStatus': syncStatus,
      'pendingDelete': pendingDelete ? 1 : 0,
      'lastSyncedAt': lastSyncedAt,
    };
  }

  Map<String, dynamic> _updateDataToRow(Map<String, dynamic> data) {
    final row = <String, dynamic>{};
    for (final entry in data.entries) {
      switch (entry.key) {
        case 'scheduledStart':
        case 'createdAt':
        case 'updatedAt':
        case 'therapistNotesAt':
          if (entry.value is DateTime) {
            row[entry.key] = _dateTimeToMillis(entry.value as DateTime);
          } else if (entry.value is int) {
            row[entry.key] = entry.value;
          }
          break;
        // Null clears them: the patient goes by the visit's own time again.
        case 'givenStart':
        case 'quietStart':
          row[entry.key] = entry.value == null
              ? null
              : _dateTimeToMillis(entry.value as DateTime);
          break;
        case 'durationMinutes':
          row[entry.key] = (entry.value as num).toInt();
          break;
        case 'latitude':
        case 'longitude':
        case 'amountCharged':
          row[entry.key] = entry.value == null
              ? null
              : (entry.value as num).toDouble();
          break;
        case 'isDeleted':
        case 'isActive':
        case 'isPaid':
          if (entry.value is bool) {
            row[entry.key] = entry.value as bool ? 1 : 0;
          } else if (entry.value is int) {
            row[entry.key] = entry.value;
          }
          break;
        case 'patientId':
        case 'address':
        case 'mapsLink':
        case 'visitType':
        case 'status':
        case 'invoiceId':
        case 'packageId':
        case 'groupId':
        case 'treatmentType':
        case 'therapistNotes':
        case 'reminderStatus':
        case 'calendarEventId':
        case 'attendingDoctorUid':
        case 'createdByUid':
          row[entry.key] = entry.value;
          break;
      }
    }
    return row;
  }

  Visit _fromRow(Map<String, Object?> row) {
    return Visit(
      id: row['id'] as String,
      doctorId: row['doctorId'] as String? ?? '',
      patientId: row['patientId'] as String? ?? '',
      scheduledStart: _millisToDateTime(row['scheduledStart']),
      durationMinutes: (row['durationMinutes'] as num?)?.toInt() ?? 30,
      address: row['address'] as String? ?? '',
      latitude: (row['latitude'] as num?)?.toDouble(),
      longitude: (row['longitude'] as num?)?.toDouble(),
      visitType: VisitType.fromValue(row['visitType'] as String?),
      status: VisitStatus.fromValue(row['status'] as String?),
      isPaid: row['isPaid'] == 1,
      amountCharged: (row['amountCharged'] as num?)?.toDouble(),
      isDeleted: row['isDeleted'] == 1,
      mapsLink: row['mapsLink'] as String?,
      invoiceId: row['invoiceId'] as String?,
      packageId: row['packageId'] as String?,
      groupId: row['groupId'] as String?,
      treatmentType: row['treatmentType'] as String?,
      therapistNotes: row['therapistNotes'] as String?,
      therapistNotesAt: row['therapistNotesAt'] == null
          ? null
          : _millisToDateTime(row['therapistNotesAt']),
      givenStart: row['givenStart'] == null
          ? null
          : _millisToDateTime(row['givenStart']),
      quietStart: row['quietStart'] == null
          ? null
          : _millisToDateTime(row['quietStart']),
      reminderStatus: row['reminderStatus'] as String?,
      calendarEventId: row['calendarEventId'] as String?,
      attendingDoctorUid: row['attendingDoctorUid'] as String? ?? '',
      createdByUid: row['createdByUid'] as String? ?? '',
      createdAt: _millisToDateTime(row['createdAt']),
      updatedAt: _millisToDateTime(row['updatedAt']),
    );
  }

  String _patientStreamKey(String patientId, {required bool includeDeleted}) =>
      '$patientId|$includeDeleted';

  ({String patientId, bool includeDeleted}) _parsePatientStreamKey(String key) {
    final separatorIndex = key.lastIndexOf('|');
    if (separatorIndex == -1) {
      return (patientId: key, includeDeleted: false);
    }
    return (
      patientId: key.substring(0, separatorIndex),
      includeDeleted: key.substring(separatorIndex + 1) == 'true',
    );
  }

  int _dateTimeToMillis(DateTime value) => value.millisecondsSinceEpoch;

  DateTime _millisToDateTime(Object? value) {
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    return DateTime.now();
  }
}

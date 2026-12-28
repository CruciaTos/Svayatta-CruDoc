import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:doctor_management_app/features/dental/records/recall_rule_sync.dart';
import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_catalog_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/sterilization_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';

/// Local-first Data Repository for Dental Specialization features.
///
/// Handles SQLite caching, sync status updates, and optional Firestore sync.
class DentalRepository {
  final LocalDatabaseService _localDbService;
  final FirebaseFirestore? _firestore;

  DentalRepository({
    LocalDatabaseService? localDbService,
    FirebaseFirestore? firestore,
  }) : _localDbService = localDbService ?? LocalDatabaseService.instance,
       _firestore = firestore;

  /// For code with no providers, such as background tasks.
  static final DentalRepository instance = DentalRepository();

  FirebaseFirestore? get firestore => _firestore;

  static final StreamController<void> _changes =
      StreamController<void>.broadcast();
  static Stream<void> get changes => _changes.stream;
  static void notifyChanged() => _changes.add(null);

  void _changed() {
    notifyChanged();
    // The sync service needs Firebase, which unit tests don't start.
    try {
      unawaited(FirestoreSyncService.instance.triggerPostWriteSync());
    } catch (_) {}
  }

  /// Saves a row to be uploaded. A row that already exists keeps what sync
  /// knows about it and gets a new updatedAt.
  Future<void> _save(String table, Map<String, dynamic> row) async {
    final db = await _localDbService.localDatabase;
    final old = await db.query(
      table,
      columns: ['lastSyncedAt', 'remoteGone'],
      where: 'id = ?',
      whereArgs: [row['id']],
      limit: 1,
    );
    await db.insert(table, {
      ...row,
      'syncStatus': 'pending',
      if (old.isNotEmpty) ...{
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'lastSyncedAt': old.first['lastSyncedAt'],
        'remoteGone': old.first['remoteGone'],
      },
    }, conflictAlgorithm: LocalConflictAlgorithm.replace);
    _changed();
  }

  // ---------------------------------------------------------------------------
  // DENTAL PROCEDURE CATALOG
  // ---------------------------------------------------------------------------

  Future<List<DentalProcedureCatalogModel>> getProcedureCatalog(
    String doctorId, {
    bool includeArchived = false,
  }) async {
    final db = await _localDbService.localDatabase;
    final whereClause = includeArchived
        ? 'doctorId = ? AND isDeleted = 0'
        : 'doctorId = ? AND isDeleted = 0 AND isActive = 1';
    final rows = await db.query(
      'dental_procedure_catalog',
      where: whereClause,
      whereArgs: [doctorId],
      orderBy: 'name ASC',
    );
    return rows.map((r) => DentalProcedureCatalogModel.fromMap(r)).toList();
  }

  Future<void> saveCatalogItem(DentalProcedureCatalogModel item) =>
      _save('dental_procedure_catalog', item.toMap());

  Future<void> archiveCatalogItem(String id) async {
    final db = await _localDbService.localDatabase;
    await db.update(
      'dental_procedure_catalog',
      {
        'isActive': 0,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed();
  }

  Future<void> restoreCatalogItem(String id) async {
    final db = await _localDbService.localDatabase;
    await db.update(
      'dental_procedure_catalog',
      {
        'isActive': 1,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed();
  }

  /// Brings back an archived or deleted procedure. False if there is none.
  Future<bool> reviveCatalogItem(String id) async {
    final db = await _localDbService.localDatabase;
    final count = await db.update(
      'dental_procedure_catalog',
      {
        'isActive': 1,
        'isDeleted': 0,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (count > 0) _changed();
    return count > 0;
  }

  /// Soft-deletes catalog items (isDeleted, like procedure logs), so sync
  /// carries the deletion. Logged procedures keep their names.
  Future<void> deleteCatalogItems(Iterable<String> ids) async {
    final db = await _localDbService.localDatabase;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in ids) {
      await db.update(
        'dental_procedure_catalog',
        {'isDeleted': 1, 'updatedAt': now, 'syncStatus': 'pending'},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    _changed();
  }

  // ---------------------------------------------------------------------------
  // TOOTH CHART ENTRIES
  // ---------------------------------------------------------------------------

  Future<List<ToothChartEntryModel>> getToothChartForPatient(
    String patientId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'tooth_chart_entries',
      where: 'patientId = ? AND isDeleted = 0',
      whereArgs: [patientId],
      orderBy: 'recordedAt DESC',
    );
    return rows.map((r) => ToothChartEntryModel.fromMap(r)).toList();
  }

  /// Chart rows of every patient who may have untreated work: something that
  /// needs care, or an open plan. Without the notes, which would be decrypted
  /// row by row for the whole clinic.
  Future<List<ToothChartEntryModel>> getUntreatedChartRows(
    String doctorId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'tooth_chart_entries',
      columns: const [
        'id',
        'doctorId',
        'patientId',
        'toothNumber',
        'notationSystem',
        'surface',
        'condition',
        'treatment',
        'procedureLogId',
        'visitId',
        'baseEntryId',
        'recordedAt',
        'isDeleted',
        'createdAt',
        'updatedAt',
      ],
      where:
          'doctorId = ? AND isDeleted = 0 AND ('
          'patientId IN (SELECT patientId FROM tooth_chart_entries '
          'WHERE doctorId = ? AND isDeleted = 0 AND LOWER(condition) IN '
          "('caries', 'fractured', 'boneloss', 'periapicallesion')) "
          'OR patientId IN (SELECT patientId FROM treatment_plan_line_items '
          'WHERE doctorId = ? AND isDeleted = 0 AND LOWER(status) IN '
          "('proposed', 'accepted')))",
      whereArgs: [doctorId, doctorId, doctorId],
    );
    return rows.map((r) => ToothChartEntryModel.fromMap(r)).toList();
  }

  Future<List<ToothChartEntryModel>> getHistoryForTooth(
    String patientId,
    String toothNumber,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'tooth_chart_entries',
      where: 'patientId = ? AND toothNumber = ? AND isDeleted = 0',
      whereArgs: [patientId, toothNumber],
      orderBy: 'recordedAt DESC',
    );
    return rows.map((r) => ToothChartEntryModel.fromMap(r)).toList();
  }

  Future<void> saveToothChartEntry(ToothChartEntryModel entry) =>
      _save('tooth_chart_entries', entry.toMap());

  /// Soft-deletes a chart row (undoing a change in its own visit).
  Future<void> deleteToothChartEntry(String id) async {
    final db = await _localDbService.localDatabase;
    await db.update(
      'tooth_chart_entries',
      {
        'isDeleted': 1,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed();
  }

  // ---------------------------------------------------------------------------
  // PROCEDURE LOG ENTRIES
  // ---------------------------------------------------------------------------

  Future<List<DentalProcedureLogModel>> getProcedureLogsForPatient(
    String patientId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'procedure_log_entries',
      where: 'patientId = ? AND isDeleted = 0',
      whereArgs: [patientId],
      orderBy: 'performedAt DESC',
    );
    return rows.map((r) => DentalProcedureLogModel.fromMap(r)).toList();
  }

  /// Every completed procedure in the clinic, without its notes and
  /// materials (see [getUntreatedChartRows]).
  Future<List<DentalProcedureLogModel>> getCompletedProcedureLogs(
    String doctorId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'procedure_log_entries',
      columns: const [
        'id',
        'doctorId',
        'patientId',
        'visitId',
        'procedureCatalogId',
        'procedureName',
        'toothNumbers',
        'notationSystem',
        'status',
        'performedAt',
        'isDeleted',
        'createdAt',
        'updatedAt',
      ],
      where: "doctorId = ? AND isDeleted = 0 AND status = 'completed'",
      whereArgs: [doctorId],
    );
    return rows.map((r) => DentalProcedureLogModel.fromMap(r)).toList();
  }

  Future<List<DentalProcedureLogModel>> getProcedureLogsForVisit(
    String visitId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'procedure_log_entries',
      where: 'visitId = ? AND isDeleted = 0',
      whereArgs: [visitId],
      orderBy: 'performedAt DESC',
    );
    return rows.map((r) => DentalProcedureLogModel.fromMap(r)).toList();
  }

  Future<void> saveProcedureLog(DentalProcedureLogModel log) async {
    await _save('procedure_log_entries', log.toMap());
    if (log.status == 'completed') {
      unawaited(RecallRuleSync.run(log.doctorId, patientId: log.patientId));
    }
  }

  Future<void> deleteProcedureLog(String id) async {
    final db = await _localDbService.localDatabase;
    await db.update(
      'procedure_log_entries',
      {
        'isDeleted': 1,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed();
  }

  // ---------------------------------------------------------------------------
  // TREATMENT PLAN LINE ITEMS
  // ---------------------------------------------------------------------------

  Future<List<TreatmentPlanLineItemModel>> getTreatmentPlanLineItems(
    String patientId, {
    String? treatmentPlanId,
  }) async {
    final db = await _localDbService.localDatabase;
    final whereArgs = <dynamic>[patientId];
    var whereClause = 'patientId = ? AND isDeleted = 0';

    if (treatmentPlanId != null && treatmentPlanId.isNotEmpty) {
      whereClause += ' AND treatmentPlanId = ?';
      whereArgs.add(treatmentPlanId);
    }

    final rows = await db.query(
      'treatment_plan_line_items',
      where: whereClause,
      whereArgs: whereArgs,
      orderBy: 'sequence ASC, createdAt ASC',
    );
    return rows.map((r) => TreatmentPlanLineItemModel.fromMap(r)).toList();
  }

  /// Every patient's plan items, for the clinic-wide Treatment plans screen.
  Future<List<TreatmentPlanLineItemModel>> getAllTreatmentPlanLineItems(
    String doctorId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'treatment_plan_line_items',
      where: 'doctorId = ? AND isDeleted = 0',
      whereArgs: [doctorId],
      orderBy: 'updatedAt DESC',
    );
    return rows.map((r) => TreatmentPlanLineItemModel.fromMap(r)).toList();
  }

  Future<void> saveTreatmentPlanLineItem(
    TreatmentPlanLineItemModel item,
  ) => _save('treatment_plan_line_items', item.toMap());

  Future<void> updateTreatmentPlanLineItemStatus(
    String id,
    String newStatus,
  ) async {
    final db = await _localDbService.localDatabase;
    await db.update(
      'treatment_plan_line_items',
      {
        'status': newStatus,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed();
  }

  Future<void> deleteTreatmentPlanLineItem(String id) async {
    final db = await _localDbService.localDatabase;
    await db.update(
      'treatment_plan_line_items',
      {
        'isDeleted': 1,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'syncStatus': 'pending',
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    _changed();
  }

  // ---------------------------------------------------------------------------
  // STERILIZATION LOG ENTRIES
  // ---------------------------------------------------------------------------

  Future<List<SterilizationLogModel>> getSterilizationLogs(
    String doctorId,
  ) async {
    final db = await _localDbService.localDatabase;
    final rows = await db.query(
      'sterilization_log_entries',
      where: 'doctorId = ? AND isDeleted = 0',
      whereArgs: [doctorId],
      orderBy: 'cycleDate DESC',
    );
    return rows.map((r) => SterilizationLogModel.fromMap(r)).toList();
  }

  Future<void> saveSterilizationLog(SterilizationLogModel log) =>
      _save('sterilization_log_entries', log.toMap());
}

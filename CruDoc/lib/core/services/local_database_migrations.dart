part of 'local_database_service.dart';

Future<void> _backfillDentalSync(LocalDatabaseExecutor db) async {
  for (final table in dentalSyncCollections) {
    await db.update(table, {
      'syncStatus': 'pending',
    }, where: 'lastSyncedAt IS NULL');
  }
  final codes = {
    for (final t in DentalCatalogSeed.defaultTemplates)
      (t['code'] as String).toUpperCase(),
  };
  final rows = await db.query(
    'dental_procedure_catalog',
    columns: ['id', 'doctorId', 'code'],
    where: 'lastSyncedAt IS NULL',
    // The one in use gets the shared id.
    orderBy: 'isDeleted ASC, isActive DESC, createdAt ASC',
  );
  final taken = <String>{};
  for (final row in rows) {
    final code = (row['code'] as String? ?? '').toUpperCase();
    final doctorId = row['doctorId'] as String? ?? '';
    if (doctorId.isEmpty || !codes.contains(code)) continue;
    final newId = DentalCatalogSeed.seedId(doctorId, code);
    if (!taken.add(newId)) continue;
    final oldId = row['id']! as String;
    if (oldId == newId) continue;
    await db.update(
      'dental_procedure_catalog',
      {'id': newId},
      where: 'id = ?',
      whereArgs: [oldId],
    );
    for (final table in [
      'procedure_log_entries',
      'treatment_plan_line_items',
    ]) {
      await db.update(
        table,
        {'procedureCatalogId': newId},
        where: 'procedureCatalogId = ?',
        whereArgs: [oldId],
      );
    }
  }
}

extension _LocalDatabaseMigrations on LocalDatabaseService {
  Future<void> _createSchema(LocalDatabase db) async {
    await db.transaction((txn) async {
      await _createPatientsTable(txn);
      await _createVisitsTable(txn);
      await _createRevenueEntriesTable(txn);
      await _createPendingPaymentsTable(txn);
      await _createMedicinesTable(txn);
      await _createStockTransactionsTable(txn);
      await _createEmailLogTable(txn);
      await _createConsultationNotesTable(txn);
      await _createWalkInQueueTable(txn);
      await _createHomeopathyCaseSheetsTable(txn);
      await _createHomeopathySessionNotesTable(txn);
      await _createDentalProcedureCatalogTable(txn);
      await _createToothChartEntriesTable(txn);
      await _createProcedureLogEntriesTable(txn);
      await _createSterilizationLogEntriesTable(txn);
      await _createTreatmentPlanLineItemsTable(txn);
      await _createRadiologyDocsTable(txn);
      await _createPatientFilesTables(txn);
      await _createDentalRecordsTable(txn);
      await _createSyncStateTable(txn);
      await _createAppMetaTable(txn);
      await _createPendingUploadsTable(txn);
      await _createGeneratedDocumentsTable(txn);
      await _createIndexes(txn);
    });
  }

  /// Runs idempotent migrations in the same style as CruSam: inspect the
  /// existing table shape via PRAGMA table_info, then ALTER TABLE only when a
  /// column is missing. No versioned onUpgrade ladder is used.
  Future<void> _runGuardedMigrations(LocalDatabase db) async {
    await db.transaction((txn) async {
      await _createPatientsTable(txn);
      await _createVisitsTable(txn);
      await _createRevenueEntriesTable(txn);
      await _createPendingPaymentsTable(txn);
      await _createMedicinesTable(txn);
      await _createStockTransactionsTable(txn);
      await _createEmailLogTable(txn);
      await _createConsultationNotesTable(txn);
      await _createWalkInQueueTable(txn);
      await _createHomeopathyCaseSheetsTable(txn);
      await _createHomeopathySessionNotesTable(txn);
      await _createDentalProcedureCatalogTable(txn);
      await _createToothChartEntriesTable(txn);
      await _createProcedureLogEntriesTable(txn);
      await _createSterilizationLogEntriesTable(txn);
      await _createTreatmentPlanLineItemsTable(txn);
      await _createRadiologyDocsTable(txn);
      await _createPatientFilesTables(txn);
      await _createDentalRecordsTable(txn);
      await _createSyncStateTable(txn);
      await _createAppMetaTable(txn);
      await _createPendingUploadsTable(txn);
      await _createGeneratedDocumentsTable(txn);

      await _ensureColumns(txn, table: 'patients', columns: _patientsColumns);
      await _ensureColumns(txn, table: 'visits', columns: _visitsColumns);
      await _ensureColumns(
        txn,
        table: 'revenue_entries',
        columns: _revenueEntriesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'pending_payments',
        columns: _pendingPaymentsColumns,
      );
      await _ensureColumns(txn, table: 'medicines', columns: _medicinesColumns);
      await _ensureColumns(
        txn,
        table: 'stock_transactions',
        columns: _stockTransactionsColumns,
      );
      await _ensureColumns(txn, table: 'email_log', columns: _emailLogColumns);
      await _ensureColumns(
        txn,
        table: 'consultation_notes',
        columns: _consultationNotesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'walk_in_queue',
        columns: _walkInQueueColumns,
      );
      await _ensureColumns(
        txn,
        table: 'homeopathy_case_sheets',
        columns: _homeopathyCaseSheetsColumns,
      );
      await _ensureColumns(
        txn,
        table: 'homeopathy_session_notes',
        columns: _homeopathySessionNotesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'dental_procedure_catalog',
        columns: _dentalProcedureCatalogColumns,
      );
      await _ensureColumns(
        txn,
        table: 'tooth_chart_entries',
        columns: _toothChartEntriesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'procedure_log_entries',
        columns: _procedureLogEntriesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'sterilization_log_entries',
        columns: _sterilizationLogEntriesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'treatment_plan_line_items',
        columns: _treatmentPlanLineItemsColumns,
      );
      await _ensureColumns(
        txn,
        table: 'dental_records',
        columns: _dentalRecordsColumns,
      );
      await _ensureColumns(
        txn,
        table: 'radiology_docs',
        columns: _radiologyDocsColumns,
      );
      await _ensureColumns(
        txn,
        table: 'patient_files',
        columns: _patientFilesColumns,
      );
      await _ensureColumns(
        txn,
        table: 'file_folders',
        columns: _fileFoldersColumns,
      );
      await _ensureColumns(
        txn,
        table: 'sync_state',
        columns: _syncStateColumns,
      );
      await _ensureColumns(
        txn,
        table: 'pending_uploads',
        columns: _pendingUploadsColumns,
      );
      await _ensureColumns(
        txn,
        table: 'generated_documents',
        columns: _generatedDocumentsColumns,
      );

      const backfillKey = 'dentalSyncBackfillV1';
      final done = await txn.query(
        'app_meta',
        where: 'key = ?',
        whereArgs: [backfillKey],
      );
      if (done.isEmpty) {
        await _backfillDentalSync(txn);
        await txn.insert('app_meta', {'key': backfillKey, 'value': '1'});
      }

      await _createIndexes(txn);

      // Clean up any legacy placeholder stub patients that were created as unarchived
      await txn.execute('''
        UPDATE patients
        SET isArchived = 1, updatedAt = 0
        WHERE firstName = 'Patient'
          AND (lastName = '' OR lastName IS NULL)
          AND (phone = '' OR phone IS NULL)
          AND (gender = '' OR gender IS NULL)
          AND (notes = '' OR notes IS NULL)
          AND isArchived = 0
      ''');
    });
  }

  Future<void> _ensureColumns(
    LocalDatabaseExecutor db, {
    required String table,
    required Map<String, String> columns,
  }) async {
    final existingColumns = await _columnNames(db, table);
    for (final entry in columns.entries) {
      if (existingColumns.contains(entry.key)) continue;
      await db.execute('ALTER TABLE $table ADD COLUMN ${entry.value}');
    }
  }

  Future<Set<String>> _columnNames(
    LocalDatabaseExecutor db,
    String table,
  ) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.map((row) => row['name'] as String).toSet();
  }
}

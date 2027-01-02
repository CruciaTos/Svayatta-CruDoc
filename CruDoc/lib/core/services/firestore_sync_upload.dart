part of 'firestore_sync_service.dart';

/// How long a batch may take before the pass stops waiting for it, so a
/// hung network can't keep [_isSyncing] set for good.
const Duration _commitTimeout = Duration(seconds: 60);

/// Errors that blame the data, not the network: one row the server won't
/// take (the rules refuse it, a field is invalid, a precondition fails).
const Set<String> _rowRefusalCodes = {
  'permission-denied',
  'invalid-argument',
  'failed-precondition',
};

bool _isNetworkFailure(Object e) =>
    e is TimeoutException ||
    (e is FirebaseException && e.code == 'unavailable');

String _visitTargetCollection(Map<String, Object?> row) =>
    (row['visitType'] as String? ?? 'clinic') == 'home'
    ? 'visitations'
    : 'appointments';

Object _stockForUpload(Map<String, Object?> row) {
  final delta = FirestoreSyncService.stockUploadDelta(row);
  return delta == null
      ? (row['currentStock'] as num?)?.toInt() ?? 0
      : FieldValue.increment(delta);
}

Timestamp _timestampFromMillis(Object? value) {
  final millis =
      (value as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
  return Timestamp.fromMillisecondsSinceEpoch(millis);
}

extension _FirestoreSyncUpload on FirestoreSyncService {
  /// Uploads every collection's pending rows. A collection that fails is
  /// logged and the next one still goes; only a network failure ends the
  /// pass, as every other collection would fail the same way.
  Future<void> _uploadPendingRows(String doctorId) async {
    final db = await _databaseService.localDatabase;

    // ── non-visit collections (SQLite table == Firestore collection) ────────
    for (final collection in _collections) {
      try {
        await _uploadCollection(db, collection, doctorId);
      } catch (e, st) {
        debugPrint('Sync: uploading $collection failed: $e\n$st');
        if (_isNetworkFailure(e)) return;
      }
    }

    // ── visits table → appointments / visitations Firestore collections ──────
    try {
      await _uploadPendingVisits(db, doctorId);
    } catch (e, st) {
      debugPrint('Sync: uploading visits failed: $e\n$st');
    }
  }

  /// Commits [batch]. If it hasn't answered in [_commitTimeout] the pass
  /// moves on, but the write may still land later: [rows] are then marked
  /// synced when it does, and left out of this run's uploads meanwhile (a
  /// second copy of a stock change would count twice).
  Future<void> _commitBatch(
    WriteBatch batch,
    String table,
    List<_UploadedRow> rows,
  ) async {
    final commit = batch.commit();
    try {
      await commit.timeout(_commitTimeout);
    } on TimeoutException {
      _refusedThisRun.addAll([for (final r in rows) '$table/${r.id}']);
      unawaited(
        commit
            .then((_) => _markRowsSynced(table, rows))
            .then(
              (_) => _refusedThisRun.removeAll([
                for (final r in rows) '$table/${r.id}',
              ]),
            )
            .catchError((Object _) {}),
      );
      rethrow;
    }
  }

  Future<void> _uploadCollection(
    LocalDatabaseExecutor db,
    String collection,
    String doctorId,
  ) async {
    final hold = collection == 'dental_procedure_catalog'
        ? await _adoptServerDefaults(doctorId)
        : const <String>{};
    final rows = await db.query(
      collection,
      where: 'syncStatus = ?',
      whereArgs: ['pending'],
    );
    if (rows.isEmpty) return;

    // Firestore limits batches to 500 operations; use a safe chunk size
    // so very large pending queues still make progress instead of failing
    // permanently.
    const int maxBatchSize = 400;
    final uploaded = <_UploadedRow>[];
    final batchRows = <Map<String, Object?>>[];
    var currentBatch = _firestore.batch();
    var batchCount = 0;

    Future<void> commitCurrentBatch() async {
      if (batchCount == 0) return;
      try {
        await _commitBatch(currentBatch, collection, uploaded.toList());
        await _markRowsSynced(collection, uploaded.toList());
      } on FirebaseException catch (e) {
        if (!_rowRefusalCodes.contains(e.code)) rethrow;
        // One row the server refuses fails the whole batch, and with it
        // every other row of the table on every pass. Send them one at a
        // time.
        await _uploadRowsOneByOne(collection, batchRows.toList(), doctorId);
      }
      uploaded.clear();
      batchRows.clear();
      currentBatch = _firestore.batch();
      batchCount = 0;
    }

    for (final row in rows) {
      final id = row['id'] as String;
      // Phase 18/19: skip rows that belong to a different doctor.
      // The per-doctor DB file makes this an edge case, but guard
      // defensively so a stale row can never be uploaded under the
      // wrong account.
      final rowDoctorId = row['doctorId'] as String?;
      if (rowDoctorId != null && rowDoctorId != doctorId) continue;
      if (_refusedThisRun.contains('$collection/$id')) continue;
      if (hold.contains(id)) continue;
      if (row['pendingDelete'] == 1 &&
          FirestoreSyncService._heldDeletes.containsKey('$collection/$id')) {
        continue;
      }

      final ref = _firestore.collection(collection).doc(id);
      final pendingDelete = row['pendingDelete'] == 1;

      if (pendingDelete) {
        currentBatch.delete(ref);
      } else {
        currentBatch.set(
          ref,
          _firestoreDataFor(collection, row, doctorId),
          SetOptions(merge: true),
        );
      }
      uploaded.add(_UploadedRow.of(row));
      batchRows.add(row);
      batchCount++;

      if (batchCount >= maxBatchSize) {
        await commitCurrentBatch();
      }
    }

    await commitCurrentBatch();
  }

  /// An unedited default procedure that the server already has takes the
  /// server's copy instead of overwriting it (it may carry an edited fee).
  /// Returns the ids that could not be checked and must wait.
  Future<Set<String>> _adoptServerDefaults(String doctorId) async {
    const table = 'dental_procedure_catalog';
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      table,
      columns: ['id'],
      where:
          "doctorId = ? AND syncStatus = 'pending' AND lastSyncedAt IS NULL "
          'AND isDeleted = 0 AND isActive = 1 AND updatedAt = createdAt',
      whereArgs: [doctorId],
    );
    final hold = <String>{};
    for (final row in rows) {
      final id = row['id']! as String;
      try {
        final doc = await _firestore
            .collection(table)
            .doc(id)
            .get(const GetOptions(source: Source.server));
        if (!doc.exists) continue;
        // updatedAt 0 lets the downloaded copy replace the local one.
        await db.update(
          table,
          {
            'syncStatus': 'synced',
            'updatedAt': 0,
            'lastSyncedAt': DateTime.now().millisecondsSinceEpoch,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _locked(table, () => _applyDocs(table, doctorId, [doc]));
      } on FirebaseException catch (_) {
        hold.add(id);
      }
    }
    return hold;
  }

  /// Writes (or deletes) one pending [row] of [collection], routing a
  /// `visits` row to `appointments` or `visitations`, and a delete to both.
  Future<void> _writeRowNow(
    String collection,
    Map<String, Object?> row,
    String doctorId,
  ) async {
    final id = row['id'] as String;
    if (collection == 'visits') {
      if (row['pendingDelete'] == 1) {
        await _firestore.collection('appointments').doc(id).delete();
        await _firestore.collection('visitations').doc(id).delete();
        return;
      }
      final target = _visitTargetCollection(row);
      await _firestore
          .collection(target)
          .doc(id)
          .set(
            _firestoreDataFor(target, row, doctorId),
            SetOptions(merge: true),
          );
      return;
    }
    final ref = _firestore.collection(collection).doc(id);
    if (row['pendingDelete'] == 1) {
      await ref.delete();
    } else {
      await ref.set(
        _firestoreDataFor(collection, row, doctorId),
        SetOptions(merge: true),
      );
    }
  }

  /// Uploads [rows] of [collection] one by one after their batch was
  /// refused. A row the server refuses on its own (a clinic-wide radiology
  /// phrase a scoped doctor may not write, a record whose patient they
  /// cannot reach, an invalid field) is skipped for the rest of this run.
  Future<void> _uploadRowsOneByOne(
    String collection,
    List<Map<String, Object?>> rows,
    String doctorId,
  ) async {
    var refused = 0;
    for (final row in rows) {
      final id = row['id'] as String;
      try {
        await _writeRowNow(collection, row, doctorId);
        await _markRowsSynced(collection, [_UploadedRow.of(row)]);
      } on FirebaseException catch (e) {
        if (!_rowRefusalCodes.contains(e.code)) rethrow;
        refused++;
        _refusedThisRun.add('$collection/$id');
        debugPrint('Sync: $collection/$id refused (${e.code}): ${e.message}');
      }
    }
    if (refused > 0) {
      debugPrint(
        'Sync: $refused of ${rows.length} $collection rows refused by the '
        'server; kept on this device, tried again next start.',
      );
    }
  }

  /// Uploads pending rows from the `visits` SQLite table, routing each row
  /// to the correct Firestore collection based on its `visitType`:
  ///   `'clinic'`  →  `appointments`
  ///   `'home'`    →  `visitations`
  ///
  /// Soft-deletes are broadcast to **both** collections so a document is
  /// cleaned up even if its type changed between creation and deletion.
  Future<void> _uploadPendingVisits(
    LocalDatabaseExecutor db,
    String doctorId,
  ) async {
    final rows = await db.query(
      'visits',
      where: 'syncStatus = ?',
      whereArgs: ['pending'],
    );
    if (rows.isEmpty) return;

    // Chunk visit uploads too. Because deletes need to touch both
    // collections, each operation may count as 2 writes but Firestore's batch
    // limit is per operation, so keep chunk sizes conservative.
    const int maxBatchSize = 400;
    final uploaded = <_UploadedRow>[];
    final batchRows = <Map<String, Object?>>[];
    var currentBatch = _firestore.batch();
    var batchCount = 0;

    Future<void> commitCurrentBatch() async {
      if (batchCount == 0) return;
      try {
        await _commitBatch(currentBatch, 'visits', uploaded.toList());
        await _markRowsSynced('visits', uploaded.toList());
      } on FirebaseException catch (e) {
        if (!_rowRefusalCodes.contains(e.code)) rethrow;
        await _uploadRowsOneByOne('visits', batchRows.toList(), doctorId);
      }
      uploaded.clear();
      batchRows.clear();
      currentBatch = _firestore.batch();
      batchCount = 0;
    }

    for (final row in rows) {
      final id = row['id'] as String;
      // Phase 18/19: skip rows belonging to a different doctor.
      final rowDoctorId = row['doctorId'] as String?;
      if (rowDoctorId != null && rowDoctorId != doctorId) continue;
      if (_refusedThisRun.contains('visits/$id')) continue;

      final targetCollection = _visitTargetCollection(row);
      final pendingDelete = row['pendingDelete'] == 1;

      if (pendingDelete) {
        currentBatch.delete(_firestore.collection('appointments').doc(id));
        currentBatch.delete(_firestore.collection('visitations').doc(id));
        // Count as two ops conservatively
        batchCount += 2;
      } else {
        final ref = _firestore.collection(targetCollection).doc(id);
        currentBatch.set(
          ref,
          _firestoreDataFor(targetCollection, row, doctorId),
          SetOptions(merge: true),
        );
        batchCount++;
      }
      uploaded.add(_UploadedRow.of(row));
      batchRows.add(row);

      if (batchCount >= maxBatchSize) {
        await commitCurrentBatch();
      }
    }

    await commitCurrentBatch();
  }

  Map<String, dynamic> _firestoreDataFor(
    String collection,
    Map<String, Object?> row,
    String doctorId,
  ) {
    switch (collection) {
      case 'patients':
        return {
          'doctorId': doctorId,
          'firstName': FieldCipher.encrypt(row['firstName'] as String?),
          'lastName': FieldCipher.encrypt(row['lastName'] as String?),
          'phone': FieldCipher.encrypt(row['phone'] as String?),
          'email': row['email'] as String? ?? '',
          'gender': row['gender'] as String? ?? '',
          'dateOfBirth': _timestampFromMillis(row['dateOfBirth']),
          'diagnosis': FieldCipher.encrypt(row['diagnosis'] as String?),
          'notes': FieldCipher.encrypt(row['notes'] as String?),
          // An identifier from the clinic's previous software: encrypted
          // like the phone number, and not gated on clinical access, since
          // the front desk looks patients up by it after a migration.
          'oldId': FieldCipher.encrypt(row['oldId'] as String?),
          // Home address (PII): encrypted like the phone number. The pin is
          // a plain number, like the coordinates on a visit.
          'address': FieldCipher.encrypt(row['address'] as String?),
          'addressLat': (row['addressLat'] as num?)?.toDouble(),
          'addressLng': (row['addressLng'] as num?)?.toDouble(),
          // Sent only when set: the upload merges, so a device that has not
          // downloaded this patient's ABHA yet cannot blank it on the server.
          // abhaEdited: changed or removed by hand on this device.
          if ((row['abhaNumber'] as String? ?? '').isNotEmpty ||
              (row['abhaAddress'] as String? ?? '').isNotEmpty ||
              row['abhaEdited'] == 1) ...{
            'abhaNumber': FieldCipher.encrypt(row['abhaNumber'] as String?),
            'abhaAddress': FieldCipher.encrypt(row['abhaAddress'] as String?),
            'abhaVerifiedAt': row['abhaVerifiedAt'] is int
                ? _timestampFromMillis(row['abhaVerifiedAt'])
                : null,
          },
          // NULL: never set here. '': removed, which clears the server's.
          if (row['aadhaarLast4'] == '' ||
              Patient.validAadhaarLast4(row['aadhaarLast4']).isNotEmpty) ...{
            'aadhaarLast4': FieldCipher.encrypt(row['aadhaarLast4'] as String?),
            'aadhaarConsentAt': row['aadhaarConsentAt'] is int
                ? _timestampFromMillis(row['aadhaarConsentAt'])
                : null,
          },
          'packageBalance': (row['packageBalance'] as num?)?.toDouble() ?? 0,
          'isArchived': row['isArchived'] == 1,
          'isActive': row['isActive'] == 1,
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
          // The assignment belongs to the server once a patient exists there
          // (only assignPatient changes it, and the rules refuse a client
          // that tries), so it goes up only with a patient's very first
          // upload — a doctor's own new patient, assigned to themselves.
          ...FirestoreSyncService.firstUploadAssignment(
            row,
            ClinicSession.instance.access?.uid,
          ),
        }..removeWhere(
          (key, _) =>
              (key == 'diagnosis' || key == 'notes') &&
              FirestoreSyncService.omitsClinicalFields(
                row,
                ClinicSession.instance.holdsClinicalFields,
              ),
        );
      // appointments (VisitType.clinic) and visitations (VisitType.home) share
      // the same document shape. visitType is stored in the document so the
      // collection a document lives in can always be verified, and mapsLink is
      // now included so the map preview survives a full re-download.
      case 'appointments':
      case 'visitations':
        return {
          'doctorId': doctorId,
          'patientId': row['patientId'] as String? ?? '',
          'scheduledStart': _timestampFromMillis(row['scheduledStart']),
          'durationMinutes': (row['durationMinutes'] as num?)?.toInt() ?? 30,
          'address': FieldCipher.encrypt(row['address'] as String?),
          'latitude': (row['latitude'] as num?)?.toDouble(),
          'longitude': (row['longitude'] as num?)?.toDouble(),
          'mapsLink': row['mapsLink'] as String?,
          'visitType': row['visitType'] as String? ?? 'clinic',
          'status': row['status'] as String? ?? 'scheduled',
          'isPaid': row['isPaid'] == 1,
          'amountCharged': (row['amountCharged'] as num?)?.toDouble(),
          'isDeleted': row['isDeleted'] == 1,
          'isActive': row['isActive'] == 1,
          'invoiceId': row['invoiceId'] as String?,
          'packageId': row['packageId'] as String?,
          'groupId': row['groupId'] as String?,
          'treatmentType': row['treatmentType'] as String?,
          'therapistNotes': row['therapistNotes'] == null
              ? null
              : FieldCipher.encrypt(row['therapistNotes'] as String?),
          'therapistNotesAt': row['therapistNotesAt'] == null
              ? null
              : _timestampFromMillis(row['therapistNotesAt']),
          'givenStart': row['givenStart'] == null
              ? null
              : _timestampFromMillis(row['givenStart']),
          'quietStart': row['quietStart'] == null
              ? null
              : _timestampFromMillis(row['quietStart']),
          'reminderStatus': row['reminderStatus'] as String?,
          'calendarEventId': row['calendarEventId'] as String?,
          'attendingDoctorUid': row['attendingDoctorUid'] as String? ?? '',
          'createdByUid': row['createdByUid'] as String? ?? '',
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'revenue_entries':
        return {
          'doctorId': doctorId,
          'date': _timestampFromMillis(row['date']),
          'description': FieldCipher.encrypt(row['description'] as String?),
          'amount': FieldCipher.encrypt(
            ((row['amount'] as num?)?.toDouble() ?? 0).toString(),
          ),
          'type': row['type'] as String? ?? 'miscellaneous',
          'kind': row['kind'] as String? ?? 'income',
          'payer': row['payer'] == null
              ? null
              : FieldCipher.encrypt(row['payer'] as String?),
          'paymentMode': row['paymentMode'] as String?,
          'category': row['category'] as String?,
          'procedure': row['procedure'] == null
              ? null
              : FieldCipher.encrypt(row['procedure'] as String?),
          'patientId': row['patientId'] as String?,
          'visitId': row['visitId'] as String?,
          'isDeleted': row['isDeleted'] == 1,
          'attendingDoctorUid': row['attendingDoctorUid'] as String? ?? '',
          'createdByUid': row['createdByUid'] as String? ?? '',
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'pending_payments':
        return {
          'doctorId': doctorId,
          'date': _timestampFromMillis(row['date']),
          'description': FieldCipher.encrypt(row['description'] as String?),
          'amount': FieldCipher.encrypt(
            ((row['amount'] as num?)?.toDouble() ?? 0).toString(),
          ),
          'isPaid': row['isPaid'] == 1,
          'payer': row['payer'] == null
              ? null
              : FieldCipher.encrypt(row['payer'] as String?),
          'patientId': row['patientId'] as String?,
          'visitId': row['visitId'] as String?,
          'notes': row['notes'] == null
              ? null
              : FieldCipher.encrypt(row['notes'] as String?),
          'attendingDoctorUid': row['attendingDoctorUid'] as String? ?? '',
          'createdByUid': row['createdByUid'] as String? ?? '',
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'medicines':
        return {
          'doctorId': doctorId,
          'name': row['name'] as String? ?? '',
          'category': row['category'] as String? ?? '',
          'unit': row['unit'] as String? ?? '',
          'currentStock': _stockForUpload(row),
          'reorderThreshold': (row['reorderThreshold'] as num?)?.toInt() ?? 10,
          'goodStockLevel': (row['goodStockLevel'] as num?)?.toInt(),
          'unitPrice': (row['unitPrice'] as num?)?.toDouble(),
          'supplierName': row['supplierName'] as String?,
          'batchNumber': row['batchNumber'] as String?,
          'receiptStoragePath': row['receiptStoragePath'] as String?,
          'expiryDate': row['expiryDate'] == null
              ? null
              : _timestampFromMillis(row['expiryDate']),
          'lowStockNotifiedAt': row['lowStockNotifiedAt'] == null
              ? null
              : _timestampFromMillis(row['lowStockNotifiedAt']),
          'expiryNotifiedAt': row['expiryNotifiedAt'] == null
              ? null
              : _timestampFromMillis(row['expiryNotifiedAt']),
          'isActive': row['isActive'] == 1,
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'stock_transactions':
        return {
          'medicineId': row['medicineId'] as String? ?? '',
          'doctorId': doctorId,
          'type': row['type'] as String? ?? 'restock',
          'quantity': (row['quantity'] as num?)?.toInt() ?? 0,
          'resultingStock': (row['resultingStock'] as num?)?.toInt() ?? 0,
          'note': row['note'] as String?,
          'linkedVisitId': row['linkedVisitId'] as String?,
          'batchNumber': row['batchNumber'] as String?,
          'expiryDate': row['expiryDate'] == null
              ? null
              : _timestampFromMillis(row['expiryDate']),
          'unitCost': (row['unitCost'] as num?)?.toDouble(),
          'supplierName': row['supplierName'] as String?,
          'billKey': row['billKey'] as String?,
          'groupId': row['groupId'] as String?,
          'isActive': row['isActive'] == 1,
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'walk_in_queue':
        return {
          'doctorId': doctorId,
          'patientId': row['patientId'] as String?,
          'walkInName': row['walkInName'] as String?,
          'walkInPhone': row['walkInPhone'] as String?,
          'tokenNumber': (row['tokenNumber'] as num?)?.toInt() ?? 0,
          'queueDate': row['queueDate'] as String? ?? '',
          'status': row['status'] as String? ?? 'waiting',
          'priority': row['priority'] as String? ?? 'normal',
          'reason': row['reason'] as String?,
          'checkedInAt': _timestampFromMillis(row['checkedInAt']),
          'travelStartedAt': row['travelStartedAt'] == null
              ? null
              : _timestampFromMillis(row['travelStartedAt']),
          'arrivedAt': row['arrivedAt'] == null
              ? null
              : _timestampFromMillis(row['arrivedAt']),
          'calledAt': row['calledAt'] == null
              ? null
              : _timestampFromMillis(row['calledAt']),
          'consultationStartedAt': row['consultationStartedAt'] == null
              ? null
              : _timestampFromMillis(row['consultationStartedAt']),
          'completedAt': row['completedAt'] == null
              ? null
              : _timestampFromMillis(row['completedAt']),
          'linkedVisitId': row['linkedVisitId'] as String?,
          'groupId': row['groupId'] as String?,
          'isDeleted': row['isDeleted'] == 1,
          'attendingDoctorUid': row['attendingDoctorUid'] as String? ?? '',
          'createdByUid': row['createdByUid'] as String? ?? '',
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'dental_records':
        return {
          'doctorId': doctorId,
          'patientId': row['patientId'] as String? ?? '',
          'kind': row['kind'] as String? ?? '',
          'data': FieldCipher.encrypt(row['data'] as String?),
          'recordedAt': _timestampFromMillis(row['recordedAt']),
          'isDeleted': row['isDeleted'] == 1,
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'radiology_docs':
        return {
          'doctorId': doctorId,
          'kind': row['kind'] as String? ?? '',
          'patientId': row['patientId'] as String? ?? '',
          'data': FieldCipher.encrypt(row['data'] as String?),
          'isDeleted': row['isDeleted'] == 1,
          'createdAt': _timestampFromMillis(row['createdAt']),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      case 'dental_procedure_catalog':
      case 'tooth_chart_entries':
      case 'procedure_log_entries':
      case 'treatment_plan_line_items':
      case 'sterilization_log_entries':
        return {
          ...dentalFirestoreData(collection, row, doctorId),
          'updatedAt': FieldValue.serverTimestamp(),
        };
      default:
        throw ArgumentError('Unsupported sync collection: $collection');
    }
  }

  /// Marks the uploaded [rows] synced, except any changed while they were
  /// uploading: those stay pending and go up on the next pass. Otherwise
  /// the change would never be uploaded, and the server's copy (stamped
  /// later) would come back and overwrite it.
  Future<void> _markRowsSynced(
    String collection,
    List<_UploadedRow> rows,
  ) async {
    if (rows.isEmpty) return;

    final db = await _databaseService.localDatabase;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final row in rows) {
      await db.update(
        collection,
        {
          'syncStatus': 'synced',
          'pendingDelete': 0,
          'lastSyncedAt': now,
          // A pushed delete took the document off the server; any other
          // upload put it there.
          'remoteGone': row.pendingDelete ? 1 : 0,
        },
        where: row.stamped ? 'id = ? AND updatedAt IS ?' : 'id = ?',
        whereArgs: [row.id, if (row.stamped) row.updatedAt],
      );
      // The server now holds the uploaded stock, even if the row was edited
      // again meanwhile: the next upload sends only the change after it.
      if (collection == 'medicines' &&
          row.stock != null &&
          !row.pendingDelete) {
        await db.update(
          collection,
          {'syncedStock': row.stock},
          where: 'id = ?',
          whereArgs: [row.id],
        );
      }
    }
  }
}

/// A row as it was uploaded: its id and, when its table has one, its
/// `updatedAt` then, to tell whether it changed while uploading.
class _UploadedRow {
  _UploadedRow.of(Map<String, Object?> row)
    : id = row['id'] as String,
      stamped = row.containsKey('updatedAt'),
      updatedAt = row['updatedAt'],
      pendingDelete = row['pendingDelete'] == 1,
      stock = (row['currentStock'] as num?)?.toInt();

  final String id;
  final int? stock;
  final bool pendingDelete;
  final bool stamped;
  final Object? updatedAt;
}

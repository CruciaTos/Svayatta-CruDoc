part of 'firestore_sync_service.dart';

bool _remoteMayReplace(
  String table,
  Map<String, Object?> local,
  Object? remoteUpdatedAtRaw, {
  bool rewrite = false,
}) {
  // Pending local changes win.
  if (local['syncStatus'] == 'pending') return false;
  final localUpdatedAt = (local['updatedAt'] as num?)?.toInt() ?? 0;
  final remoteUpdatedAt = _millisOf(remoteUpdatedAtRaw);
  // An un-synced stub (a visit's placeholder patient) is always replaced.
  final isStub =
      localUpdatedAt <= 0 ||
      (table == 'patients' &&
          local['isArchived'] == 1 &&
          local['firstName'] == 'Patient');
  if (isStub || remoteUpdatedAt <= 0) return true;
  final seen = (local['remoteUpdatedAt'] as num?)?.toInt() ?? 0;
  // An older server version than the one applied: a stale answer.
  if (seen > 0 && remoteUpdatedAt < seen) return false;
  // Already holds this very version.
  final held = seen > 0 ? seen : localUpdatedAt;
  final remoteGone = (local['remoteGone'] as num?)?.toInt() ?? 0;
  if (remoteUpdatedAt == held) return rewrite || remoteGone != 0;
  return true;
}

Map<String, Object?> _plainData(Map<String, dynamic> raw) =>
    plainFirestoreValue(raw)! as Map<String, Object?>;

int _millisOf(Object? value) {
  if (value is Timestamp) return value.millisecondsSinceEpoch;
  if (value is DateTime) return value.millisecondsSinceEpoch;
  if (value is num) return value.toInt();
  return 0;
}

/// The newest server `updatedAt` among [docs] and that document's id, the
/// cursor they advance to. Documents without a Timestamp there (a write
/// still pending, a legacy string) don't move it.
({int ms, String id})? _newestOf(
  Iterable<DocumentSnapshot<Map<String, dynamic>>> docs,
) {
  ({int ms, String id})? newest;
  for (final d in docs) {
    final value = d.data()?['updatedAt'];
    if (value is! Timestamp) continue;
    final ms = value.millisecondsSinceEpoch;
    if (newest == null ||
        ms > newest.ms ||
        (ms == newest.ms && d.id.compareTo(newest.id) > 0)) {
      newest = (ms: ms, id: d.id);
    }
  }
  return newest;
}

extension _FirestoreSyncDownload on FirestoreSyncService {
  /// Brings every readable collection up to date: the documents changed
  /// since each one's cursor, then — on launch, reconnect and access change —
  /// the delete safety net ([_verifyCollection]).
  Future<void> _downloadChangedRows(String doctorId) async {
    final now = DateTime.now();
    final last = _lastCountCheckRun;
    final sinceLast = last == null ? null : now.difference(last);
    final checkCounts =
        sinceLast == null ||
        sinceLast >= _countCheckMaxGap ||
        (_countCheckDue && sinceLast >= _countCheckMinGap);
    if (checkCounts) {
      _countCheckDue = false;
      _lastCountCheckRun = now;
    }
    await _noteAccessShape();

    for (final collection in _allSyncedCollections) {
      if (!FirestoreSyncService.canReadCollection(collection)) continue;
      try {
        await catchUpCollection(collection, doctorId);
        if (checkCounts || _forceReconcile.contains(collection)) {
          await _verifyCollection(collection, doctorId);
        }
      } on _SessionChanged {
        // Signed out or switched mid-pass: write nothing more.
        return;
      } on FirebaseException catch (e) {
        if (e.code == 'unavailable') {
          // Offline: every other collection would fail the same way.
          _countCheckDue = true;
          _lastCountCheckRun = null;
          rethrow;
        }
        // Refused or failed for this collection only; the rest carry on.
        debugPrint('[FirestoreSync] syncing $collection failed: $e');
      } catch (e, st) {
        debugPrint('[FirestoreSync] syncing $collection failed: $e\n$st');
      }
    }

    _forceReconcile.removeWhere(
      (c) => !FirestoreSyncService.canReadCollection(c),
    );
    final shape = _pendingAccessShape;
    if (shape != null && _forceReconcile.isEmpty) {
      await _writeMeta(_accessShapeKey, shape);
      _pendingAccessShape = null;
    }
  }

  /// Writes a page of downloaded documents of [collection] into SQLite.
  ///
  /// The rules of the old per-document upsert hold: a row with local changes
  /// waiting to upload is never overwritten, nor is a synced row newer than
  /// the download (a stale answer arriving after a fresher one), an
  /// un-synced stub always is, and a visit's patient is made to exist first.
  /// What changed: a row already holding this exact version is skipped
  /// (catch-up overlaps re-read a few) unless [rewrite]; decrypting runs on
  /// a worker isolate; and the page is written in one transaction with one
  /// change notification per table instead of one per document.
  ///
  /// Callers hold the table's lock ([_locked]). Returns rows written.
  Future<int> _applyDocs(
    String collection,
    String doctorId,
    List<DocumentSnapshot<Map<String, dynamic>>> docs, {
    bool rewrite = false,
    bool Function()? stillCurrent,
  }) async {
    if (docs.isEmpty) return 0;
    final table = _tableFor(collection);
    final db = await _databaseService.localDatabase;
    final existing = await _existingRows(db, table, [
      for (final d in docs) d.id,
    ]);

    final ids = <String>[];
    final data = <Map<String, Object?>>[];
    for (final doc in docs) {
      final raw = doc.data();
      if (raw == null) continue;
      final local = existing[doc.id];
      if (local != null &&
          !_remoteMayReplace(
            table,
            local,
            raw['updatedAt'],
            rewrite: rewrite,
          )) {
        continue;
      }
      ids.add(doc.id);
      data.add(_plainData(raw));
    }
    if (ids.isEmpty) return 0;

    final mapped = await _mapRows(collection, doctorId, ids, data);
    // Remember which server version each row holds (see _remoteMayReplace),
    // and for medicines the stock the server holds (see stockUploadDelta).
    final serverMs = {
      for (final d in docs) d.id: _millisOf(d.data()?['updatedAt']),
    };
    final rows = [
      for (final r in mapped.whereType<Map<String, Object?>>())
        {
          ...r,
          'remoteUpdatedAt': serverMs[r['id']] ?? 0,
          if (table == 'medicines') 'syncedStock': r['currentStock'],
        },
    ];
    if (rows.isEmpty) return 0;

    // Foreign key safety: a visit's patient must exist before the visit.
    final parents = table == 'visits'
        ? await _missingParentPatients(db, doctorId, rows)
        : const <Map<String, Object?>>[];
    // Mapping can take a while (a worker isolate): don't write another
    // session's rows into whichever database is open now.
    if (stillCurrent != null && !stillCurrent()) return 0;

    final results = await db.writeBatch((batch) {
      for (final parent in parents) {
        batch.insert(
          'patients',
          parent,
          conflictAlgorithm: LocalConflictAlgorithm.ignore,
        );
      }
      for (final row in rows) {
        final id = row['id']! as String;
        if (existing.containsKey(id)) {
          batch.update(
            table,
            row,
            // Re-checked as it writes: an edit made on this device since the
            // read above still wins.
            where: 'id = ? AND syncStatus != ?',
            whereArgs: [id, 'pending'],
          );
        } else {
          // Ignore, not replace: a replace deletes the old row first, which
          // the visits' patient reference refuses.
          batch.insert(
            table,
            row,
            conflictAlgorithm: LocalConflictAlgorithm.ignore,
          );
        }
      }
    }, continueOnError: true);

    final failed = results.whereType<Exception>().length;
    if (failed > 0) {
      debugPrint(
        '[FirestoreSync] $failed of ${results.length} writes into $table '
        'failed; the next count check fetches them again',
      );
    }
    if (parents.isNotEmpty) _notifyTableChanged('patients');
    _notifyTableChanged(table);
    return rows.length - failed;
  }

  /// The local rows of [table] among [ids], with what [_remoteMayReplace]
  /// reads. One query per 500 ids (SQLite caps bound parameters).
  Future<Map<String, Map<String, Object?>>> _existingRows(
    LocalDatabaseExecutor db,
    String table,
    List<String> ids,
  ) async {
    final found = <String, Map<String, Object?>>{};
    for (var i = 0; i < ids.length; i += 500) {
      final chunk = ids.sublist(i, math.min(i + 500, ids.length));
      final rows = await db.query(
        table,
        columns: [
          'id',
          'syncStatus',
          'updatedAt',
          'remoteGone',
          'remoteUpdatedAt',
          if (table == 'patients') ...['isArchived', 'firstName'],
        ],
        where: 'id IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final r in rows) {
        found[r['id']! as String] = r;
      }
    }
    return found;
  }

  /// Decrypts and maps documents into rows on a worker isolate, given the
  /// raw clinic key; on this isolate for a few documents, or if the worker
  /// can't be used.
  Future<List<Map<String, Object?>?>> _mapRows(
    String collection,
    String doctorId,
    List<String> ids,
    List<Map<String, Object?>> data,
  ) async {
    final job = syncRowJob(
      collection: collection,
      doctorId: doctorId,
      holdsClinicalFields: ClinicSession.instance.holdsClinicalFields,
      keyBytes: EncryptionKeyManager.instance.currentKey?.bytes,
      ids: ids,
      data: data,
    );
    if (!_decryptWorkerFailed && ids.length >= _workerMinDocs) {
      try {
        return await compute(mapSyncRows, job, debugLabel: 'sync-decrypt');
      } catch (e) {
        _decryptWorkerFailed = true;
        debugPrint(
          '[FirestoreSync] decrypt worker unavailable, decrypting here: $e',
        );
      }
    }
    return mapSyncRows(job);
  }

  /// Patient rows to insert ahead of the visits in [rows] whose patient
  /// this device lacks: fetched from the server, or an archived stub when
  /// that fails, so the visit still saves without showing a made-up
  /// patient in the list.
  Future<List<Map<String, Object?>>> _missingParentPatients(
    LocalDatabaseExecutor db,
    String doctorId,
    List<Map<String, Object?>> rows,
  ) async {
    final wanted = <String>{
      for (final r in rows)
        if ((r['patientId'] as String? ?? '').trim().isNotEmpty)
          r['patientId']! as String,
    };
    if (wanted.isEmpty) return const [];
    final have = await _existingRows(db, 'patients', wanted.toList());
    final missing = [
      for (final id in wanted)
        if (!have.containsKey(id)) id,
    ];
    if (missing.isEmpty) return const [];

    final found = <DocumentSnapshot<Map<String, dynamic>>>[];
    // Someone who can't read patients would only be refused.
    if (FirestoreSyncService.canReadCollection('patients')) {
      for (var i = 0; i < missing.length; i += 20) {
        final batch = missing.sublist(i, math.min(i + 20, missing.length));
        final docs = await Future.wait(
          batch.map((id) async {
            try {
              final doc = await _firestore
                  .collection('patients')
                  .doc(id)
                  .get(const GetOptions(source: Source.server));
              return doc.exists && doc.data() != null ? doc : null;
            } catch (e) {
              debugPrint(
                '[FirestoreSync] Could not fetch missing parent patient $id '
                'from Firestore: $e',
              );
              return null;
            }
          }),
        );
        found.addAll(docs.whereType<DocumentSnapshot<Map<String, dynamic>>>());
      }
    }

    final parents = <Map<String, Object?>>[];
    if (found.isNotEmpty) {
      final mapped = await _mapRows(
        'patients',
        doctorId,
        [for (final d in found) d.id],
        [for (final d in found) _plainData(d.data()!)],
      );
      parents.addAll(mapped.whereType<Map<String, Object?>>());
    }
    final fetched = {for (final p in parents) p['id']};
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in missing) {
      if (fetched.contains(id)) continue;
      // An archived minimal stub: satisfies the foreign key without showing
      // dummy data in the UI. remoteGone, as the server is not known to hold
      // it; a later download of the real patient replaces it.
      parents.add({
        'id': id,
        'doctorId': doctorId,
        'firstName': 'Patient',
        'lastName': '',
        'phone': '',
        'email': '',
        'gender': '',
        'dateOfBirth': now,
        'diagnosis': '[]',
        'notes': '',
        'packageBalance': 0.0,
        'isArchived': 1,
        'isActive': 1,
        'createdAt': now,
        'updatedAt': 0,
        'syncStatus': 'synced',
        'pendingDelete': 0,
        'lastSyncedAt': 0,
        'remoteGone': 1,
      });
    }
    return parents;
  }

  Future<bool> _isPendingLocally(
    String table,
    String id,
    String doctorId,
  ) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      table,
      columns: ['syncStatus'],
      where: 'id = ? AND doctorId = ?',
      whereArgs: [id, doctorId],
      limit: 1,
    );
    return rows.isNotEmpty && rows.first['syncStatus'] == 'pending';
  }

  /// Apply a remote deletion (Firestore remove) into the local SQLite cache.
  ///
  /// Tries to mark rows soft-deleted (set `isDeleted=1` or `isArchived=1`) and
  /// mark them `syncStatus='synced'`. If the table has no suitable soft-delete
  /// column, falls back to deleting the local row. Notifies local services
  /// after changes so UI updates (unless [notify] is false: the caller
  /// notifies once for many). Every outcome marks the row `remoteGone`, so
  /// the delete safety net stops expecting it on the server. Returns whether
  /// a row changed.
  Future<bool> _applyRemoteDeletion(
    String firestoreCollection,
    String id,
    String doctorId, {
    String? sqliteTable,
    bool notify = true,
  }) async {
    final db = await _databaseService.localDatabase;
    final table = sqliteTable ?? firestoreCollection;
    final now = DateTime.now().millisecondsSinceEpoch;

    // Phase 17: if the local row has a pending local delete already
    // queued, the upload loop will push it to Firestore on the next
    // sync pass.  Do not clear syncStatus or pendingDelete here — just
    // let the upload complete normally.  The row will transition to
    // 'synced' once the upload succeeds.
    final pendingRows = await db.query(
      table,
      columns: ['syncStatus', 'pendingDelete'],
      where: 'id = ? AND doctorId = ?',
      whereArgs: [id, doctorId],
      limit: 1,
    );
    if (pendingRows.isNotEmpty &&
        pendingRows.first['syncStatus'] == 'pending' &&
        pendingRows.first['pendingDelete'] == 1) {
      // Local delete is already pending upload — the remote removal is
      // the expected echo.  Mark it synced so the upload loop won't
      // re-upload the deleted document.
      await db.update(
        table,
        {
          'syncStatus': 'synced',
          'pendingDelete': 0,
          'lastSyncedAt': now,
          'remoteGone': 1,
        },
        where: 'id = ? AND doctorId = ?',
        whereArgs: [id, doctorId],
      );
      if (notify) _notifyTableChanged(table);
      return true;
    }
    // A pending local edit wins: its upload settles the document, and a
    // removal that was real comes back on the next reconcile.
    if (pendingRows.isNotEmpty &&
        pendingRows.first['syncStatus'] == 'pending') {
      return false;
    }
    // Re-checked as each write runs, for an edit made since the read above.
    const notPending = "id = ? AND doctorId = ? AND syncStatus != 'pending'";

    // Try marking as soft-deleted via commonly used columns.
    // Order: isDeleted, isArchived. If neither affects a row, delete it.
    final hasIsActive =
        table != 'dental_records' &&
        table != 'radiology_docs' &&
        (table == 'dental_procedure_catalog' ||
            !dentalSyncCollections.contains(table));
    final isDeletedPayload = <String, Object?>{
      'isDeleted': 1,
      if (hasIsActive) 'isActive': 0,
      'syncStatus': 'synced',
      'pendingDelete': 0,
      'lastSyncedAt': now,
      'remoteGone': 1,
    };
    var updatedIsDeleted = 0;
    try {
      updatedIsDeleted = await db.update(
        table,
        isDeletedPayload,
        where: notPending,
        whereArgs: [id, doctorId],
      );
    } catch (_) {
      // This table has no isDeleted column — patients, for one. Fall through
      // to isArchived below. Before this, the error escaped to the listener,
      // which swallowed it, and a patient removed on the server stayed on
      // the device as though nothing had happened.
    }
    if (updatedIsDeleted > 0) {
      if (notify) _notifyTableChanged(table);
      return true;
    }

    if (hasIsActive) {
      const synced = {
        'syncStatus': 'synced',
        'pendingDelete': 0,
        'remoteGone': 1,
      };
      var updated = 0;
      try {
        updated = await db.update(
          table,
          {'isArchived': 1, 'isActive': 0, ...synced, 'lastSyncedAt': now},
          where: notPending,
          whereArgs: [id, doctorId],
        );
      } catch (_) {
        // No isArchived column either (medicines): isActive alone hides it.
        updated = await db.update(
          table,
          {'isActive': 0, ...synced, 'lastSyncedAt': now},
          where: notPending,
          whereArgs: [id, doctorId],
        );
      }
      if (updated > 0) {
        if (notify) _notifyTableChanged(table);
        return true;
      }
    }

    // No soft-delete column matched; remove the row entirely.
    final deleted = await db.delete(
      table,
      where: notPending,
      whereArgs: [id, doctorId],
    );
    if (deleted > 0 && notify) _notifyTableChanged(table);
    return deleted > 0;
  }
}

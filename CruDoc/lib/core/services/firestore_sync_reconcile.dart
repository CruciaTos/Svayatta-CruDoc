part of 'firestore_sync_service.dart';

const String _accessShapeKey = 'sync.accessShape';

String _mismatchKey(String collection) =>
    'sync.reconcileMismatch.$collection';

int _overlapStart(int cursorMs) {
  final start = cursorMs - _cursorOverlap.inMilliseconds;
  return start < 0 ? 0 : start;
}

extension _FirestoreSyncReconcile on FirestoreSyncService {
  /// Deletes locally cached rows for collections the signed-in person may no
  /// longer read, so losing a permission does not leave patient data sitting
  /// on the device where it stays readable offline.
  ///
  /// Pending local edits in those tables go too. Having lost read access,
  /// this device can no longer push them — the rules refuse the write — so
  /// keeping them would only leave records behind on disk. Watermarks are
  /// reset as well, so if the permission comes back the collection is
  /// downloaded again from scratch rather than resuming from a watermark
  /// that no longer matches an emptied table.
  Future<void> _purgeUnreadableCollections() async {
    final targets = FirestoreSyncService.purgeTargetsFor(
      ClinicSession.instance.access,
    );
    if (targets.tables.isEmpty) return;

    try {
      final db = await _databaseService.localDatabase;
      for (final table in targets.tables) {
        await db.delete(
          table,
          where: dentalSyncCollections.contains(table)
              ? 'lastSyncedAt IS NOT NULL'
              : null,
        );
      }
      // Downloaded from scratch if the permission comes back.
      _caughtUpThisSession.removeAll(targets.watermarks);
      for (final name in targets.watermarks) {
        await db.delete(
          'sync_state',
          where: 'collectionName = ?',
          whereArgs: [name],
        );
      }
    } catch (e) {
      debugPrint('Purge after a permission change failed: $e');
    }
  }

  /// Blanks notes and conditions already on this device when the signed-in
  /// person may not hold them, keeping a new patient's that hasn't gone up.
  Future<void> _scrubClinicalFields() async {
    if (ClinicSession.instance.holdsClinicalFields) return;
    try {
      final db = await _databaseService.localDatabase;
      final changed = await db.update(
        'patients',
        {'diagnosis': '[]', 'notes': ''},
        where:
            "lastSyncedAt IS NOT NULL AND (notes != '' OR diagnosis != '[]')",
      );
      if (changed > 0) _notifyTableChanged('patients');
    } catch (e) {
      debugPrint('Clearing clinical fields from this device failed: $e');
    }
  }

  /// Applies [FirestoreSyncService.rowsToDropAfterScopedAnswer] to
  /// [collection]'s table, given every id the server holds for this doctor.
  /// Returns how many rows went.
  Future<int> _reconcileScopedCollection(
    String collection,
    String doctorId,
    Set<String> serverIds, {
    required int syncedBefore,
  }) async {
    final table = _tableFor(collection);
    final db = await _databaseService.localDatabase;
    final local = await db.query(
      table,
      columns: ['id', 'syncStatus'],
      // Only rows that came from (or reached) the server before the ids
      // were read.
      where: 'doctorId = ? AND lastSyncedAt IS NOT NULL AND lastSyncedAt < ?',
      whereArgs: [doctorId, syncedBefore],
    );
    final drop = FirestoreSyncService.rowsToDropAfterScopedAnswer(
      localRows: local,
      serverIds: serverIds,
    );
    if (drop.isEmpty) return 0;
    return _dropSyncedRows(table, drop);
  }

  /// Deletes the synced rows among [ids] from [table] (rows waiting to
  /// upload stay), one change notification for all. A row something else
  /// still points at (a patient with visits) is kept, not fatal.
  Future<int> _dropSyncedRows(String table, Set<String> ids) async {
    final db = await _databaseService.localDatabase;
    var dropped = 0;
    for (final id in ids) {
      try {
        dropped += await db.delete(
          table,
          where: 'id = ? AND syncStatus = ?',
          whereArgs: [id, 'synced'],
        );
      } catch (e) {
        debugPrint('[FirestoreSync] could not drop $table/$id: $e');
      }
    }
    if (dropped > 0) _notifyTableChanged(table);
    return dropped;
  }

  /// Attaches a live listener to every readable collection that has caught
  /// up and has none yet. Each listens only to documents changed since its
  /// cursor (less [_cursorOverlap]), not to the whole collection: everything
  /// older is already in SQLite.
  Future<void> _attachLiveListeners(String doctorId) async {
    // Not before start() (a write can sync during the first pull), and never
    // for a session that has since stopped or switched.
    if (!_isStarted || _currentDoctorId != doctorId) return;
    if (_subscribedDoctorId != doctorId) {
      _stopLiveSubscriptions();
      _subscribedDoctorId = doctorId;
    }
    for (final collection in _allSyncedCollections) {
      if (!FirestoreSyncService.canReadCollection(collection)) continue;
      if (_liveByCollection.containsKey(collection)) continue;
      // Only after a catch-up finished in this session: a cursor left
      // mid-collection by an interrupted first pull, or one months old,
      // would make the listener the unbounded download that catch-up pages
      // through. The next successful catch-up attaches it.
      if (!_caughtUpThisSession.contains(collection)) continue;
      final cursor = await _readCursor(collection);
      // Stopped, re-scoped or attached elsewhere while reading the cursor.
      if (!_isStarted ||
          _subscribedDoctorId != doctorId ||
          _liveByCollection.containsKey(collection) ||
          !FirestoreSyncService.canReadCollection(collection)) {
        continue;
      }
      // Caught up with nothing on the server: only what's written from now.
      final fromMs = cursor.ms > 0
          ? _overlapStart(cursor.ms)
          : _overlapStart(DateTime.now().millisecondsSinceEpoch);
      _liveByCollection[collection] = _listen(collection, doctorId, fromMs);
    }
  }

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>> _listen(
    String collection,
    String doctorId,
    int fromMs,
  ) {
    // Decided when the listener starts; a role or scope change restarts
    // every listener (see the access subscription in start()).
    final narrowed = _narrowsToAssignment(
      collection,
      ClinicSession.instance.access,
    );
    final table = _tableFor(collection);
    final generation = _generation;
    final query = _scopedQuery(collection, doctorId).where(
      'updatedAt',
      isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(fromMs),
    );
    late final StreamSubscription<QuerySnapshot<Map<String, dynamic>>> sub;
    sub = query.snapshots().listen(
      (snapshot) => unawaited(
        _locked(
          table,
          () => _onLiveSnapshot(
            collection,
            doctorId,
            narrowed,
            snapshot,
            generation,
          ),
        ),
      ),
      onError: (Object e) {
        debugPrint('Live listener on $collection: $e');
        // The stream has ended; the next sync pass attaches a new one.
        if (identical(_liveByCollection[collection], sub)) {
          _liveByCollection.remove(collection);
        }
      },
    );
    return sub;
  }

  Future<void> _onLiveSnapshot(
    String collection,
    String doctorId,
    bool narrowed,
    QuerySnapshot<Map<String, dynamic>> snapshot,
    int generation,
  ) async {
    bool current() =>
        _generation == generation && _subscribedDoctorId == doctorId;
    if (!current()) return;
    final changed = <DocumentSnapshot<Map<String, dynamic>>>[];
    final removed = <String>[];
    for (final change in snapshot.docChanges) {
      if (change.type == DocumentChangeType.removed) {
        // This device's own write still waiting for the server: its
        // serverTimestamp placeholder fails the updatedAt filter locally, so
        // the document leaves the query until the write is acknowledged and
        // it comes back. Not a delete.
        if (snapshot.metadata.hasPendingWrites ||
            change.doc.metadata.hasPendingWrites) {
          continue;
        }
        removed.add(change.doc.id);
      } else {
        changed.add(change.doc);
      }
    }
    try {
      for (var i = 0; i < changed.length; i += _pageSize) {
        await _applyDocs(
          collection,
          doctorId,
          changed.sublist(i, math.min(i + _pageSize, changed.length)),
          stillCurrent: current,
        );
      }
    } catch (e, st) {
      // The cursor stays put, so the next catch-up fetches these again.
      debugPrint('Live sync update failed in $collection: $e\n$st');
      return;
    }
    for (final id in removed) {
      if (!current()) return;
      try {
        await _applyLiveRemoval(collection, doctorId, narrowed, id, current);
      } catch (e, st) {
        // Swallow per-doc errors so the listener stays alive.
        debugPrint('Live sync removal failed in $collection: $e\n$st');
      }
    }
    // Only from a server answer, and only after its rows committed.
    if (snapshot.metadata.isFromCache) return;
    final newest = _newestOf(changed);
    if (newest == null || !current()) return;
    try {
      await _saveCursor(collection, newest.ms, newest.id);
    } catch (e) {
      debugPrint('[FirestoreSync] saving the $collection cursor failed: $e');
    }
  }

  /// A document left a live query. Under the updatedAt filter that is
  /// normally a delete; a narrowed query also loses a patient (and their
  /// records) reassigned to someone else, and a visit used to leave its old
  /// date window. Looked up on the server to tell which.
  Future<void> _applyLiveRemoval(
    String collection,
    String doctorId,
    bool narrowed,
    String id,
    bool Function() stillCurrent,
  ) async {
    final table = _tableFor(collection);
    // An edit made here and not yet uploaded wins; the upload settles it.
    if (await _isPendingLocally(table, id, doctorId)) return;
    DocumentSnapshot<Map<String, dynamic>>? fetched;
    try {
      fetched = await _firestore
          .collection(collection)
          .doc(id)
          .get(const GetOptions(source: Source.server));
    } on FirebaseException catch (e) {
      if (!(narrowed && e.code == 'permission-denied')) {
        // Couldn't ask (offline, a blip): never delete on a guess. The next
        // reconcile settles it.
        return;
      }
      // Refused: no longer this doctor's to read.
      fetched = null;
    }
    if (!stillCurrent()) return;
    final doc = fetched;
    final data = doc?.data();
    if (doc != null &&
        doc.exists &&
        data != null &&
        (!narrowed ||
            Patient.assignedFromStored(
              data['assignedDoctorUids'],
            ).contains(ClinicSession.instance.access?.uid))) {
      // Still there (and still this doctor's): keep it, with its new data.
      await _applyDocs(collection, doctorId, [doc], stillCurrent: stillCurrent);
    } else if (narrowed) {
      // Leaving a narrowed query usually means "no longer yours", not
      // "deleted": it comes off the device rather than being archived on it.
      await _dropSyncedRows(table, {id});
    } else {
      await _applyRemoteDeletion(collection, id, doctorId, sqliteTable: table);
    }
  }

  void _stopLiveSubscriptions() {
    for (final sub in _liveByCollection.values) {
      sub.cancel();
    }
    _liveByCollection.clear();
    _subscribedDoctorId = null;
  }

  /// The delete safety net. A listener filtered on updatedAt never hears of
  /// an older document being deleted, so compare the server's count for the
  /// same query with the rows this device believes the server holds; on a
  /// mismatch, or when the periodic comparison is due, compare every id.
  /// A count that fails (offline, refused) is skipped silently.
  Future<void> _verifyCollection(String collection, String doctorId) async {
    final current = _sessionGuard(doctorId);
    final cursor = await _readCursor(collection);
    final narrowed = _narrowsToAssignment(
      collection,
      ClinicSession.instance.access,
    );
    final every = narrowed ? _scopedReconcileEvery : _fullReconcileEvery;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final due =
        _forceReconcile.contains(collection) ||
        (cursor.lastCountCheckAt > 0 &&
            nowMs - cursor.lastCountCheckAt >= every.inMilliseconds);
    if (!due) {
      int? server;
      try {
        server = (await _scopedQuery(collection, doctorId).count().get()).count;
      } catch (_) {
        return;
      }
      if (server == null) return;
      final local = await _localServerHeldCount(collection, doctorId);
      _ensureCurrent(current);
      if (server == local) {
        // First check on this device: start the periodic clock now rather
        // than comparing every id straight away.
        if (cursor.lastCountCheckAt <= 0) {
          await _setLastCountCheckAt(collection, nowMs);
        }
        return;
      }
      // The last reconcile already left exactly this mismatch: running it
      // again would re-read the whole collection for nothing.
      if (await _readMeta(_mismatchKey(collection)) == '$server:$local') {
        return;
      }
      debugPrint(
        '[FirestoreSync] $collection: server holds $server, this device '
        'expects $local; comparing ids',
      );
    }
    await _reconcileIds(collection, doctorId);
  }

  /// Rows of [collection] the server should still hold: ones it sent or
  /// accepted (lastSyncedAt set, whether or not edited here since), minus
  /// those known to be gone from it. Soft-deleted rows (isDeleted,
  /// isArchived) still count: their documents are still there. A row that
  /// never synced (no lastSyncedAt) is never counted — nor, below, touched.
  Future<int> _localServerHeldCount(String collection, String doctorId) async {
    final db = await _databaseService.localDatabase;
    final visitType = _visitFirestoreToType[collection];
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${_tableFor(collection)} '
      'WHERE doctorId = ? AND remoteGone = 0 AND lastSyncedAt IS NOT NULL'
      '${visitType == null ? '' : ' AND visitType = ?'}',
      [doctorId, ?visitType],
    );
    return (rows.first['n'] as num?)?.toInt() ?? 0;
  }

  /// Compares every server id of [collection] with this device: downloads
  /// whatever is missing or out of date, and treats synced rows the server
  /// no longer returns as removed there (dropped instead, for a doctor
  /// narrowed to their own patients). Rows waiting to upload are never
  /// touched.
  Future<void> _reconcileIds(String collection, String doctorId) async {
    final watch = Stopwatch()..start();
    // Rows synced after this (a live update, this device's own upload) may
    // be missing from pages already read; they are left out of the removal
    // step below.
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    final table = _tableFor(collection);
    final narrowed = _narrowsToAssignment(
      collection,
      ClinicSession.instance.access,
    );
    final rewrite = _forceRewrite.contains(collection);
    final current = _sessionGuard(doctorId);
    final query = _scopedQuery(
      collection,
      doctorId,
    ).orderBy(FieldPath.documentId).limit(_pageSize);
    final serverIds = <String>{};
    var pages = 0;
    QueryDocumentSnapshot<Map<String, dynamic>>? last;
    while (true) {
      final page = await (last == null ? query : query.startAfterDocument(last))
          .get(const GetOptions(source: Source.server));
      _ensureCurrent(current);
      pages++;
      for (final d in page.docs) {
        serverIds.add(d.id);
      }
      await _locked(table, () async {
        _ensureCurrent(current);
        await _applyDocs(
          collection,
          doctorId,
          page.docs,
          rewrite: rewrite,
          stillCurrent: current,
        );
      });
      if (page.docs.length < _pageSize) break;
      last = page.docs.last;
    }

    // Every page arrived, so serverIds is the complete answer.
    final gone = await _locked(table, () async {
      _ensureCurrent(current);
      if (narrowed) {
        return _reconcileScopedCollection(
          collection,
          doctorId,
          serverIds,
          syncedBefore: startedAt,
        );
      }
      final db = await _databaseService.localDatabase;
      final visitType = _visitFirestoreToType[collection];
      final local = await db.query(
        table,
        columns: ['id'],
        where:
            "doctorId = ? AND syncStatus = 'synced' AND remoteGone = 0 "
            'AND lastSyncedAt IS NOT NULL AND lastSyncedAt < ?'
            '${visitType == null ? '' : ' AND visitType = ?'}',
        whereArgs: [doctorId, startedAt, ?visitType],
      );
      var removed = 0;
      for (final row in local) {
        final id = row['id']! as String;
        if (serverIds.contains(id)) continue;
        final changed = await _applyRemoteDeletion(
          collection,
          id,
          doctorId,
          sqliteTable: table,
          notify: false,
        );
        if (changed) removed++;
      }
      if (removed > 0) _notifyTableChanged(table);
      return removed;
    });

    _ensureCurrent(current);
    _forceReconcile.remove(collection);
    _forceRewrite.remove(collection);
    // A mismatch the reconcile could not fix (a document that never lands
    // here) is remembered, so the count check does not page the whole
    // collection again until either count moves or the periodic run is due.
    final local = await _localServerHeldCount(collection, doctorId);
    _ensureCurrent(current);
    await _writeMeta(
      _mismatchKey(collection),
      local == serverIds.length ? '' : '${serverIds.length}:$local',
    );
    await _setLastCountCheckAt(
      collection,
      DateTime.now().millisecondsSinceEpoch,
    );
    debugPrint(
      '[FirestoreSync] id reconcile $collection: $pages pages, '
      '${serverIds.length} on the server, $gone removed here, '
      '${watch.elapsedMilliseconds} ms',
    );
  }

  /// Notices a change, since the last pass and across restarts, in what this
  /// person's rows hold or which rows they get: clinical fields becoming
  /// readable, or a collection narrowed to (or widened from) assigned
  /// patients. The delta catch-up never re-sends a version the device
  /// already has, and the old unbounded listeners did, so such a change is
  /// now settled by comparing every id — rewriting patients, so their
  /// clinical fields fill in.
  Future<void> _noteAccessShape() async {
    final access = ClinicSession.instance.access;
    final holds = ClinicSession.instance.holdsClinicalFields;
    final narrowed = [
      for (final c in _assignmentScopedCollections)
        if (_narrowsToAssignment(c, access)) c,
    ]..sort();
    final shape = '${holds ? 1 : 0}|${narrowed.join(',')}';
    final stored = await _readMeta(_accessShapeKey);
    if (stored == shape) {
      _pendingAccessShape = null;
      return;
    }
    if (stored == null) {
      // First pass with this check: nothing earlier to compare with.
      await _writeMeta(_accessShapeKey, shape);
      return;
    }
    final parts = stored.split('|');
    final heldBefore = parts.first == '1';
    final narrowedBefore = parts.length > 1 && parts[1].isNotEmpty
        ? parts[1].split(',').toSet()
        : <String>{};
    if (holds &&
        !heldBefore &&
        FirestoreSyncService.canReadCollection('patients')) {
      _forceReconcile.add('patients');
      _forceRewrite.add('patients');
    }
    for (final c in _assignmentScopedCollections) {
      if (narrowedBefore.contains(c) != narrowed.contains(c) &&
          FirestoreSyncService.canReadCollection(c)) {
        _forceReconcile.add(c);
      }
    }
    _pendingAccessShape = shape;
  }

  /// [collection]'s delta cursor: the newest server `updatedAt` applied (and
  /// that document's id), plus when its ids were last compared with the
  /// server. Installs from before the cursor columns only kept
  /// `lastSyncTime`, a strict watermark; it carries over as the cursor.
  Future<({int ms, String docId, int lastCountCheckAt})> _readCursor(
    String collection,
  ) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'sync_state',
      columns: [
        'lastSyncTime',
        'cursorUpdatedAtMs',
        'cursorDocId',
        'lastCountCheckAt',
      ],
      where: 'collectionName = ?',
      whereArgs: [collection],
      limit: 1,
    );
    if (rows.isEmpty) return (ms: 0, docId: '', lastCountCheckAt: 0);
    final row = rows.first;
    final cursor = (row['cursorUpdatedAtMs'] as num?)?.toInt() ?? 0;
    final legacy = (row['lastSyncTime'] as num?)?.toInt() ?? 0;
    return (
      ms: cursor > legacy ? cursor : legacy,
      docId: row['cursorDocId'] as String? ?? '',
      lastCountCheckAt: (row['lastCountCheckAt'] as num?)?.toInt() ?? 0,
    );
  }

  /// Moves [collection]'s cursor forward to ([ms], [docId]); never back.
  /// Called only once the rows it covers have committed. `lastSyncTime`
  /// follows, for anything still reading it.
  Future<void> _saveCursor(String collection, int ms, String docId) async {
    final db = await _databaseService.localDatabase;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = await db.update(
      'sync_state',
      {
        'cursorUpdatedAtMs': ms,
        'cursorDocId': docId,
        'lastSyncTime': ms,
        'updatedAt': now,
      },
      where:
          'collectionName = ? AND (cursorUpdatedAtMs < ? OR '
          '(cursorUpdatedAtMs = ? AND cursorDocId < ?))',
      whereArgs: [collection, ms, ms, docId],
    );
    if (updated > 0) return;
    // No row yet (or one already further on, which this leaves alone).
    await db.insert('sync_state', {
      'collectionName': collection,
      'lastSyncTime': ms,
      'cursorUpdatedAtMs': ms,
      'cursorDocId': docId,
      'hasCompletedInitialMigration': 0,
      'lastCountCheckAt': 0,
      'updatedAt': now,
    }, conflictAlgorithm: LocalConflictAlgorithm.ignore);
  }

  Future<void> _setLastCountCheckAt(String collection, int millis) async {
    final db = await _databaseService.localDatabase;
    await db.insert('sync_state', {
      'collectionName': collection,
      'lastSyncTime': 0,
      'hasCompletedInitialMigration': 0,
      'updatedAt': millis,
    }, conflictAlgorithm: LocalConflictAlgorithm.ignore);
    await db.update(
      'sync_state',
      {'lastCountCheckAt': millis},
      where: 'collectionName = ?',
      whereArgs: [collection],
    );
  }

  Future<String?> _readMeta(String key) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'app_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> _writeMeta(String key, String value) async {
    final db = await _databaseService.localDatabase;
    await db.insert('app_meta', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: LocalConflictAlgorithm.replace);
  }
}

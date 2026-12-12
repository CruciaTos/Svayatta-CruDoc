# Sync the five dental tables to Firestore

Date: 2026-12-12. Approved by the user. Nothing has been built yet.

## ▶ DO NOW
Tasks 1 to 9 in order, then the Checks, then stop at **GATE**.

## The problem (already confirmed, don't re-investigate)
These SQLite tables are never uploaded, so they exist on one device only:
`dental_procedure_catalog`, `tooth_chart_entries`, `procedure_log_entries`,
`treatment_plan_line_items`, `sterilization_log_entries`.

`firestore.rules` already allows all five. The sync service never lists them, and
`firestore.indexes.json` has no indexes for them. Every write to these tables goes through
`lib/features/dental/data/repositories/dental_repository.dart`.

## Rules (How to work)
- Paths are relative to `CruDoc/`.
- Do all tasks first; run the Checks once at the end. Run slow commands in the background
  and carry on. If a task says STOP or does not fit the code, skip that part, note it, carry
  on. Only **GATE** stops the run.
- **Do not deploy anything** (no rules, no indexes, no functions). **Do not commit.**
- **Do not edit `firestore.rules`.**
- **Do not touch `lib/features/advisor/`, `lib/features/campaigns/`,
  `lib/features/mobile/mobile_campaigns.dart`** or the advisor tests and dashboard goldens:
  someone else has uncommitted work there.
- Change nothing that isn't listed here. No refactors, no new packages.
- `notes` and `materials` in the chart and procedure log tables are **already encrypted in
  SQLite**. Never call `decrypt` on them in sync code.

## Task 1: `remoteGone` column
`lib/core/services/local_database_service.dart`. Add this entry to each of
`_dentalProcedureCatalogColumns`, `_toothChartEntriesColumns`, `_procedureLogEntriesColumns`,
`_sterilizationLogEntriesColumns`, `_treatmentPlanLineItemsColumns`:

```dart
'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
```

Don't change the `CREATE TABLE` statements; `_ensureColumns` adds it.

## Task 2: new file `lib/features/dental/data/dental_sync.dart`
Pure functions, no singletons except `FieldCipher.encrypt` (the download mapper runs on a
worker isolate).

```dart
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:doctor_management_app/core/services/field_cipher.dart';

/// The dental tables synced to Firestore. Table name == collection name.
/// The catalog comes first: logs and plans point at it.
const List<String> dentalSyncCollections = [
  'dental_procedure_catalog',
  'tooth_chart_entries',
  'procedure_log_entries',
  'treatment_plan_line_items',
  'sterilization_log_entries',
];

Timestamp? _ts(Object? v) =>
    v is num ? Timestamp.fromMillisecondsSinceEpoch(v.toInt()) : null;

/// The Firestore document for a local row. The caller adds `updatedAt`.
Map<String, dynamic> dentalFirestoreData(
  String collection,
  Map<String, Object?> row,
  String doctorId,
) {
  String s(String k, [String d = '']) => row[k] as String? ?? d;
  bool b(String k) => row[k] == 1;
  final common = <String, dynamic>{
    'doctorId': doctorId,
    'isDeleted': b('isDeleted'),
    'createdAt': _ts(row['createdAt']),
  };
  switch (collection) {
    case 'dental_procedure_catalog':
      return {
        ...common,
        'code': s('code'),
        'name': s('name'),
        'category': s('category', 'general'),
        'defaultPrice': row['defaultPrice'],
        'defaultDurationMinutes': row['defaultDurationMinutes'],
        'requiresToothSelection': b('requiresToothSelection'),
        'isActive': b('isActive'),
      };
    case 'tooth_chart_entries':
      return {
        ...common,
        'patientId': s('patientId'),
        'toothNumber': s('toothNumber'),
        'notationSystem': s('notationSystem', 'fdi'),
        'surface': row['surface'],
        'condition': row['condition'],
        'treatment': row['treatment'],
        'procedureLogId': row['procedureLogId'],
        'visitId': row['visitId'],
        'baseEntryId': row['baseEntryId'],
        'notes': FieldCipher.encrypt(row['notes'] as String?),
        'recordedAt': _ts(row['recordedAt']),
      };
    case 'procedure_log_entries':
      final materials = row['materials'] as String?;
      return {
        ...common,
        'patientId': s('patientId'),
        'visitId': row['visitId'],
        'procedureCatalogId': row['procedureCatalogId'],
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'notationSystem': s('notationSystem', 'fdi'),
        'status': s('status', 'completed'),
        'notes': FieldCipher.encrypt(row['notes'] as String?),
        'materials': materials == null ? null : FieldCipher.encrypt(materials),
        'performedAt': _ts(row['performedAt']),
      };
    case 'treatment_plan_line_items':
      return {
        ...common,
        'patientId': s('patientId'),
        'treatmentPlanId': s('treatmentPlanId'),
        'procedureCatalogId': row['procedureCatalogId'],
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'estimatedPrice': row['estimatedPrice'],
        'sequence': row['sequence'],
        'status': s('status', 'proposed'),
      };
    case 'sterilization_log_entries':
      // Plain text on purpose: the model reads these as plain text.
      return {
        ...common,
        'cycleDate': _ts(row['cycleDate']),
        'operatorName': s('operatorName'),
        'loadDescription': s('loadDescription'),
        'result': s('result', 'pass'),
        'notes': s('notes'),
        'autoclaveName': s('autoclaveName'),
        'cycleNumber': row['cycleNumber'],
        'program': s('program'),
        'temperatureC': row['temperatureC'],
        'pressureKpa': row['pressureKpa'],
        'holdMinutes': row['holdMinutes'],
        'chemicalIndicator': s('chemicalIndicator', 'not_used'),
        'biologicalIndicator': s('biologicalIndicator', 'not_used'),
        'overrideReason': s('overrideReason'),
        'createdBy': s('createdBy'),
        'editedAt': _ts(row['editedAt']),
        'editedBy': s('editedBy'),
        'correctionNote': s('correctionNote'),
      };
    default:
      throw ArgumentError('Unsupported dental collection: $collection');
  }
}

/// The SQLite row for a downloaded document. [data] has Timestamps already
/// turned into milliseconds.
Map<String, Object?> dentalSqliteRow(
  String collection,
  String id,
  Map<String, Object?> data,
  String doctorId,
  int now,
) {
  String s(String k, [String d = '']) => data[k] as String? ?? d;
  int t(String k) => (data[k] as num?)?.toInt() ?? now;
  int flag(String k, {bool d = false}) => (data[k] as bool? ?? d) ? 1 : 0;
  int? whole(String k) => (data[k] as num?)?.toInt();
  final common = <String, Object?>{
    'id': id,
    'doctorId': doctorId,
    'isDeleted': flag('isDeleted'),
    'createdAt': t('createdAt'),
    'updatedAt': t('updatedAt'),
    'syncStatus': 'synced',
    'pendingDelete': 0,
    'lastSyncedAt': now,
    'remoteGone': 0,
  };
  switch (collection) {
    case 'dental_procedure_catalog':
      return {
        ...common,
        'code': s('code'),
        'name': s('name'),
        'category': s('category', 'general'),
        'defaultPrice': (data['defaultPrice'] as num?)?.toDouble(),
        'defaultDurationMinutes': whole('defaultDurationMinutes'),
        'requiresToothSelection': flag('requiresToothSelection', d: true),
        'isActive': flag('isActive', d: true),
      };
    case 'tooth_chart_entries':
      return {
        ...common,
        'patientId': s('patientId'),
        'toothNumber': s('toothNumber'),
        'notationSystem': s('notationSystem', 'fdi'),
        'surface': data['surface'] as String?,
        'condition': data['condition'] as String?,
        'treatment': data['treatment'] as String?,
        'procedureLogId': data['procedureLogId'] as String?,
        'visitId': data['visitId'] as String?,
        'baseEntryId': data['baseEntryId'] as String?,
        'notes': s('notes'),
        'recordedAt': t('recordedAt'),
      };
    case 'procedure_log_entries':
      return {
        ...common,
        'patientId': s('patientId'),
        'visitId': data['visitId'] as String?,
        'procedureCatalogId': data['procedureCatalogId'] as String?,
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'notationSystem': s('notationSystem', 'fdi'),
        'status': s('status', 'completed'),
        'notes': s('notes'),
        'materials': data['materials'] as String?,
        'performedAt': t('performedAt'),
      };
    case 'treatment_plan_line_items':
      return {
        ...common,
        'patientId': s('patientId'),
        'treatmentPlanId': s('treatmentPlanId'),
        'procedureCatalogId': data['procedureCatalogId'] as String?,
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'estimatedPrice': (data['estimatedPrice'] as num?)?.toDouble() ?? 0,
        'sequence': whole('sequence') ?? 0,
        'status': s('status', 'proposed'),
      };
    case 'sterilization_log_entries':
      return {
        ...common,
        'cycleDate': t('cycleDate'),
        'operatorName': s('operatorName'),
        'loadDescription': s('loadDescription'),
        'result': s('result', 'pass'),
        'notes': s('notes'),
        'autoclaveName': s('autoclaveName'),
        'cycleNumber': whole('cycleNumber') ?? 0,
        'program': s('program'),
        'temperatureC': whole('temperatureC'),
        'pressureKpa': whole('pressureKpa'),
        'holdMinutes': whole('holdMinutes'),
        'chemicalIndicator': s('chemicalIndicator', 'not_used'),
        'biologicalIndicator': s('biologicalIndicator', 'not_used'),
        'overrideReason': s('overrideReason'),
        'createdBy': s('createdBy'),
        'editedAt': whole('editedAt'),
        'editedBy': s('editedBy'),
        'correctionNote': s('correctionNote'),
      };
    default:
      throw ArgumentError('Unsupported dental collection: $collection');
  }
}
```

## Task 3: sync service and mapper

### `lib/core/services/sync_row_mapper.dart`
Import `dental_sync.dart`. In `syncSqliteRowFor`, before `default:`:

```dart
    case 'dental_procedure_catalog':
    case 'tooth_chart_entries':
    case 'procedure_log_entries':
    case 'treatment_plan_line_items':
    case 'sterilization_log_entries':
      return dentalSqliteRow(collection, id, data, doctorId, now);
```

### `lib/core/services/firestore_sync_service.dart`
1. `_collections`: add `...dentalSyncCollections,` as the **last** entry.
2. `_readPermission`: add
   - `'tooth_chart_entries'`, `'procedure_log_entries'`, `'treatment_plan_line_items'`:
     `ClinicPermission.clinicalView`
   - `'sterilization_log_entries'`: `ClinicPermission.inventory`
   - nothing for `dental_procedure_catalog` (every member reads it).
3. `_assignmentScopedCollections`: add `tooth_chart_entries`, `procedure_log_entries`,
   `treatment_plan_line_items`.
4. `_firestoreDataFor`, before `default:`:

```dart
      case 'dental_procedure_catalog':
      case 'tooth_chart_entries':
      case 'procedure_log_entries':
      case 'treatment_plan_line_items':
      case 'sterilization_log_entries':
        return {
          ...dentalFirestoreData(collection, row, doctorId),
          'updatedAt': FieldValue.serverTimestamp(),
        };
```
5. `_notifyTableChanged`, before `default:`: the same five cases, calling
   `DentalRepository.notifyChanged();` (added in Task 4).
6. `_applyRemoteDeletion`: of the five, only the catalog has `isActive`. Change `hasIsActive` to

```dart
    final hasIsActive =
        table != 'dental_records' &&
        table != 'radiology_docs' &&
        (table == 'dental_procedure_catalog' ||
            !dentalSyncCollections.contains(table));
```
7. `_purgeUnreadableCollections`: a dental row that was never uploaded exists nowhere else,
   so keep it:

```dart
      for (final table in targets.tables) {
        await db.delete(
          table,
          where: dentalSyncCollections.contains(table)
              ? 'lastSyncedAt IS NOT NULL'
              : null,
        );
      }
```
8. Default procedures must not overwrite the clinic's edited ones. Add this method:

```dart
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
```
   In `_uploadPendingRows`, make this the first statement inside
   `for (final collection in _collections)`, **before** the `db.query` for pending rows
   (adopted rows must not be uploaded):

```dart
      final hold = collection == 'dental_procedure_catalog'
          ? await _adoptServerDefaults(doctorId)
          : const <String>{};
```
   In the row loop, next to the `_refusedThisRun` check: `if (hold.contains(id)) continue;`

Do **not** add these to `InitialFirestoreMigrationService`; the normal catch-up pulls them.

## Task 4: repository marks every write and tells the screens
`lib/features/dental/data/repositories/dental_repository.dart`.

Add imports for `dart:async` (already there) and `firestore_sync_service.dart`, then:

```dart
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
```

- `saveCatalogItem`, `saveToothChartEntry`, `saveProcedureLog`,
  `saveTreatmentPlanLineItem`, `saveSterilizationLog` use `_save(table, x.toMap())`
  instead of `db.insert`. Keep the `RecallRuleSync.run` line in `saveProcedureLog`.
- Call `_changed();` at the end of `archiveCatalogItem`, `restoreCatalogItem`,
  `deleteCatalogItems` (once, after the loop), `deleteToothChartEntry`,
  `deleteProcedureLog`, `updateTreatmentPlanLineItemStatus`, `deleteTreatmentPlanLineItem`.

### Screens refresh after a download
In `lib/features/dental/presentation/providers/dental_providers.dart` add:

```dart
final dentalDataVersionProvider = StreamProvider<int>((ref) async* {
  yield 0;
  var version = 0;
  await for (final _ in DentalRepository.changes) {
    yield ++version;
  }
});
```
Make `ref.watch(dentalDataVersionProvider);` the first line of **every** `FutureProvider`
in that file and in `dental_desktop_providers.dart`.

## Task 5: default procedures get the same id on every device
`lib/features/dental/data/seed/dental_catalog_seed.dart`:

```dart
  static String seedId(String doctorId, String code) =>
      '${doctorId}_seed_${code.toUpperCase()}';
```
- In `seedIfNeeded`, use `id: seedId(doctorId, code)` instead of `_uuid.v4()`; remove the
  unused `uuid` import.
- Before building `newItem`: if a row with that id exists (archived or deleted), restore it
  instead of overwriting, so an edited fee survives. Add to the repository:

```dart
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
```
  In the loop: `if (await repository.reviveCatalogItem(seedId(doctorId, code))) { insertedCount++; continue; }`

## Task 6: one-time backfill of existing rows
In `local_database_service.dart`:

```dart
  /// Queues every dental row never uploaded, and gives default procedures
  /// the shared id so two devices don't end up with two of each.
  @visibleForTesting
  static Future<void> backfillDentalSync(LocalDatabaseExecutor db) async {
    for (final table in dentalSyncCollections) {
      await db.update(
        table,
        {'syncStatus': 'pending'},
        where: 'lastSyncedAt IS NULL',
      );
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
```
In `_runGuardedMigrations`, inside the transaction, after all the `_ensureColumns` calls:

```dart
      const backfillKey = 'dentalSyncBackfillV1';
      final done = await txn.query(
        'app_meta',
        where: 'key = ?',
        whereArgs: [backfillKey],
      );
      if (done.isEmpty) {
        await backfillDentalSync(txn);
        await txn.insert('app_meta', {'key': backfillKey, 'value': '1'});
      }
```

## Task 7: indexes (do not deploy)
`firestore.indexes.json`, in `indexes`, copy the shape of the two existing `dental_records`
entries:
- `(doctorId ASC, updatedAt ASC)` for all **five** collections.
- `(doctorId ASC, assignedDoctorUids CONTAINS, updatedAt ASC)` for `tooth_chart_entries`,
  `procedure_log_entries`, `treatment_plan_line_items`.

## Task 8: stale comment
`functions/src/reminders/recalls.ts` around line 21 says `procedure_log_entries` is not
synced. Reword to say the server acts on the recalls the app's rules produced. Comment only.

## Task 9: tests, new file `test/core/services/dental_sync_test.dart`
1. For each collection, `dentalSqliteRow` returns `remoteGone == 0`, `syncStatus == 'synced'`
   and passes an `enc:v1:abc` value in `notes` through unchanged.
2. `FirestoreSyncService.purgeTargetsFor` for a member with only `patientsView` includes all
   the four permission-gated dental tables, not the catalog.
3. Repository (set up like `test/dental_repository_and_seed_test.dart`): a first save is
   `pending` with the given `updatedAt`; saving the same id again bumps `updatedAt`.
4. Seeding twice gives the same ids; an archived default with a changed fee keeps the fee
   when seeded again.
5. `backfillDentalSync`: a `synced` default with a random id gets the seed id, becomes
   `pending`, and a log pointing at the old id points at the new one.

## Checks (once, at the end)
- `flutter analyze` on the files you changed: no new issues.
- `flutter test --timeout 90s test/core/services test/dental_repository_and_seed_test.dart`
  Make sure no other `flutter test` is running in this folder.
  `test/dental_phase2_*` and `test/dental_phase3_4_5_test.dart` already hang or fail on main;
  compare with a clean worktree before blaming this change.
- `python -c "import json;json.load(open('firestore.indexes.json'))"` succeeds.

## GATE
Stop. Report: files changed, test results, anything skipped and why. Claude reviews the diff
before anything is committed or deployed.

## For the user, after review (not Antigravity)
- Deploy the indexes first (`firebase deploy --only firestore:indexes`). Without them the
  app uploads but cannot download the dental tables.
- Confirm the deployed rules and the `stamp*Assignment` functions are current; neither was
  checked. Scoped doctors depend on the functions.
- Two-device test: record on A, see it on B.

## Left open
- Procedure names and sterilisation text stay unencrypted, as the app stores them today.
- Sterilisation cycle numbers recorded on two devices may repeat: both are kept.
- The advisor's "records not synced" count can include these tables once its owner is done
  in `lib/features/advisor/`.

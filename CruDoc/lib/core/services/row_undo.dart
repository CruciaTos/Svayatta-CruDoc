import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';

/// Rows of the on-device database as they were at one moment: table, then
/// row id, then columns.
typedef RowSnapshot = Map<String, Map<String, Map<String, Object?>>>;

/// Which rows of a table an action may touch.
typedef RowScope = Map<String, (String where, List<Object?> args)>;

class _Change {
  _Change(this.table, this.id, this.before, this.after, this.columns);

  final String table;
  final String id;

  /// Null when the action created the row.
  final Map<String, Object?>? before;
  final Map<String, Object?> after;

  /// What the action changed: only these are put back.
  final Set<String> columns;
}

/// Takes back one action by restoring exactly the columns it changed, in
/// every row it changed, and removing the rows it created. Anything changed
/// again since is left alone: [apply] then refuses instead of overwriting.
class RowUndo {
  RowUndo._(this._changes, this._onApplied);

  final List<_Change> _changes;
  final void Function(RowUndo undo)? _onApplied;
  bool _done = false;

  /// Bookkeeping columns, never compared or restored as they were.
  static const _own = {
    'updatedAt',
    'syncStatus',
    'pendingDelete',
    'lastSyncedAt',
    'remoteGone',
    'syncedStock',
  };

  static Future<RowSnapshot> snapshot(RowScope scope) async {
    final db = await LocalDatabaseService.instance.localDatabase;
    return {
      for (final e in scope.entries)
        e.key: {
          for (final r in await db.query(
            e.key,
            where: e.value.$1,
            whereArgs: e.value.$2,
          ))
            r['id']! as String: Map.of(r),
        },
    };
  }

  /// What changed between two snapshots, or null when nothing did.
  /// [since] is when the action began: a row missing from [before] counts as
  /// created by it only if it is that new. [mine] leaves out rows the action
  /// has nothing to do with (a change synced in at the same moment).
  static RowUndo? between(
    RowSnapshot before,
    RowSnapshot after, {
    required DateTime since,
    bool Function(String table, Map<String, Object?> row)? mine,
    void Function(RowUndo undo)? onApplied,
  }) {
    final changes = <_Change>[];
    for (final t in after.entries) {
      for (final r in t.value.entries) {
        final was = before[t.key]?[r.key];
        if (mine != null && !mine(t.key, r.value)) continue;
        if (was == null) {
          final created = (r.value['createdAt'] as num?)?.toInt() ?? 0;
          if (created < since.millisecondsSinceEpoch) continue;
          changes.add(_Change(t.key, r.key, null, r.value, const {}));
          continue;
        }
        final columns = {
          for (final c in r.value.entries)
            if (!_own.contains(c.key) && was[c.key] != c.value) c.key,
        };
        if (columns.isEmpty) continue;
        changes.add(_Change(t.key, r.key, was, r.value, columns));
      }
    }
    return changes.isEmpty ? null : RowUndo._(changes, onApplied);
  }

  /// Runs [action], which touches only rows in [scope], and returns how to
  /// take it back. Null where there is no on-device copy (the web).
  ///
  /// [deletes] names the rows it deletes, as (table, id): the cloud copy is
  /// kept until the time to undo has passed.
  static Future<RowUndo?> record(
    RowScope scope,
    Future<void> Function() action, {
    List<(String, String)> deletes = const [],
  }) async {
    if (kIsWeb) {
      await action();
      return null;
    }
    final since = DateTime.now();
    final before = await _tryRead(() => snapshot(scope));
    for (final d in deletes) {
      FirestoreSyncService.holdDelete(d.$1, d.$2);
    }
    try {
      await action();
    } catch (_) {
      for (final d in deletes) {
        FirestoreSyncService.releaseDelete(d.$1, d.$2);
      }
      rethrow;
    }
    if (before == null) return null;
    final after = await _tryRead(() => snapshot(scope));
    return after == null ? null : between(before, after, since: since);
  }

  /// [record] for deleting the one row [id] of [table].
  static Future<RowUndo?> deletion(
    String table,
    String id,
    Future<void> Function() action,
  ) => record({table: ('id = ?', [id])}, action, deletes: [(table, id)]);

  /// A failed read only costs the Undo button, never the action itself.
  static Future<RowSnapshot?> _tryRead(
    Future<RowSnapshot> Function() read,
  ) async {
    try {
      return await read();
    } catch (e) {
      debugPrint('Undo not available: $e');
      return null;
    }
  }

  /// Ids in [table] whose [column] this undo moves away from [value].
  Set<String> leaving(String table, String column, Object value) => {
    for (final c in _changes)
      if (c.table == table &&
          c.after[column] == value &&
          c.before?[column] != value)
        c.id,
  };

  static bool _hidden(Map<String, Object?> row) =>
      row['isDeleted'] == 1 || row['isActive'] == 0;

  /// Puts everything back. Throws [UndoStaleException], changing nothing,
  /// when any of it was changed again meanwhile. Works once.
  Future<void> apply({VoidCallback? sync}) async {
    if (_done) return;
    _done = true;
    try {
      final db = await LocalDatabaseService.instance.localDatabase;
      await db.transaction((txn) async {
        for (final c in _changes) {
          final rows = await txn.query(
            c.table,
            where: 'id = ?',
            whereArgs: [c.id],
            limit: 1,
          );
          final now = rows.isEmpty ? null : rows.first;
          final watched = c.before == null
              ? c.after.keys.where((k) => !_own.contains(k))
              : c.columns;
          if (now == null || watched.any((k) => now[k] != c.after[k])) {
            throw const UndoStaleException();
          }
        }
        final at = DateTime.now().millisecondsSinceEpoch;
        for (final c in _changes) {
          final before = c.before;
          final gone = before == null || _hidden(before);
          await txn.update(
            c.table,
            {
              if (before == null) ...{
                if (c.after.containsKey('isDeleted')) 'isDeleted': 1,
                if (c.after.containsKey('isActive')) 'isActive': 0,
              } else
                for (final k in c.columns) k: before[k],
              'updatedAt': at,
              'syncStatus': 'pending',
              if (c.after.containsKey('pendingDelete'))
                'pendingDelete': gone && !_keepsTombstones(c.table) ? 1 : 0,
            },
            where: 'id = ?',
            whereArgs: [c.id],
          );
        }
      });
    } catch (_) {
      _done = false;
      rethrow;
    }
    for (final c in _changes) {
      FirestoreSyncService.releaseDelete(c.table, c.id);
    }
    for (final table in {for (final c in _changes) c.table}) {
      FirestoreSyncService.notifyTable(table);
    }
    _onApplied?.call(this);
    if (sync != null) {
      sync();
    } else {
      unawaited(FirestoreSyncService.instance.triggerPostWriteSync());
    }
  }

  /// Clinical tables sync a deletion as a marked row, not a removed one.
  static bool _keepsTombstones(String table) =>
      table.startsWith('dental_') ||
      table == 'tooth_chart_entries' ||
      table == 'procedure_log_entries' ||
      table == 'treatment_plan_line_items' ||
      table == 'sterilization_log_entries';
}

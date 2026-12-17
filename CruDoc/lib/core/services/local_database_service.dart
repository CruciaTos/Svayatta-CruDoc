import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common/sqlite_api.dart' as sqflite_common;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as sqflite_ffi;
import 'package:sqflite_sqlcipher/sqflite.dart' as sqlcipher;

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/database/sqlcipher_local_database.dart';
import 'package:doctor_management_app/core/database/windows_local_database.dart';
import 'package:doctor_management_app/features/dental/data/dental_sync.dart';
import 'package:doctor_management_app/features/dental/data/seed/dental_catalog_seed.dart';

part 'local_database_columns.dart';
part 'local_database_migrations.dart';
part 'local_database_open.dart';
part 'local_database_tables.dart';

const String _databaseNamePrefix = 'crudoc';
const int _databaseVersion = 2;
const String _cachedDoctorIdKey = 'cachedDoctorId';

bool get _useFfi => LocalDatabaseService.debugUseFfi || Platform.isWindows;

/// Singleton SQLite database service for CruDoc's local-first data layer.
///
/// Phase 1 only creates the local schema and guarded migrations. Repositories
/// continue using their current data sources until Phase 2 wires them to these
/// tables one collection at a time.
class LocalDatabaseService extends ChangeNotifier {
  LocalDatabaseService._();

  static final LocalDatabaseService instance = LocalDatabaseService._();

  sqflite_common.Database? _database;
  String? _databaseDoctorId;

  /// Whether the database connection is currently open.
  bool get isOpen => _database != null && _database!.isOpen;

  /// The open in progress, so callers arriving together share it. Without
  /// this, startup's parallel callers each opened (and on a bad file,
  /// deleted and reopened) the file under one another: "database_closed".
  Future<sqflite_common.Database>? _opening;
  String? _openingDoctorId;

  /// Tests set this: `flutter test` has no SQLCipher plugin, so off Windows
  /// (the Linux CI runner) they open the same FFI database Windows does.
  @visibleForTesting
  static bool debugUseFfi = false;

  Future<sqflite_common.Database> get database async {
    if (kIsWeb) {
      throw UnsupportedError(
        'SQLite is disabled on Web. Repositories read directly from Cloud Firestore on Web.',
      );
    }

    String requestedDoctorId = 'signed_out';
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        requestedDoctorId = scopeFor(
          ClinicSession.instance.access?.clinicId ?? uid,
          uid,
        );
      }
    } catch (_) {
      requestedDoctorId = 'signed_out';
    }
    while (true) {
      final existing = _database;
      if (existing != null && _databaseDoctorId == requestedDoctorId) {
        return existing;
      }
      final pending = _opening;
      if (pending == null) break;
      if (_openingDoctorId == requestedDoctorId) return pending;
      // Another person's file is opening: let it finish, then switch.
      try {
        await pending;
      } catch (_) {}
    }

    final opening = _switchTo(requestedDoctorId);
    _opening = opening;
    _openingDoctorId = requestedDoctorId;
    try {
      return await opening;
    } finally {
      if (identical(_opening, opening)) {
        _opening = null;
        _openingDoctorId = null;
      }
    }
  }

  /// Closes the open file (if it is someone else's) and opens [doctorId]'s.
  Future<sqflite_common.Database> _switchTo(String doctorId) async {
    final existing = _database;
    if (existing != null) {
      _database = null;
      _databaseDoctorId = null;
      await existing.close();
    }

    final fileName = _databaseFileNameForDoctor(doctorId);
    final db = _useFfi
        ? await _openWindowsDatabaseWithRecovery(fileName)
        : await _openSqlCipherDatabaseWithRecovery(fileName);

    _database = db;
    _databaseDoctorId = doctorId;
    return db;
  }

  /// [LocalDatabase]-typed access to the same underlying connection as
  /// [database]. This is the entry point repositories and local services
  /// should use — it carries no `sqflite_sqlcipher` or `sqflite_common_ffi`
  /// types in its signature. Windows gets [WindowsDatabase]; every other
  /// native platform keeps the existing [SqlCipherDatabase]. Consumers on
  /// either platform see the same [LocalDatabase] contract.
  ///
  /// `FirestoreSyncService` and `InitialFirestoreMigrationService` continue
  /// to use [database] directly and are unaffected by this — both backends
  /// hand back the same `sqflite_common.Database` type those services
  /// already import (via `sqflite_sqlcipher`'s re-export of it).
  Future<LocalDatabase> get localDatabase async {
    final db = await database;
    return _useFfi ? WindowsDatabase(db) : SqlCipherDatabase(db);
  }

  /// Whose cache a database file holds. An owner (or a doctor working
  /// alone) keeps the plain uid, so their existing file is reused; anyone
  /// else gets one file per clinic and person, so a receptionist on a
  /// shared PC never opens data a doctor's login synced.
  static String scopeFor(String tenantId, String uid) =>
      tenantId == uid ? uid : '$tenantId/$uid';

  String _databaseFileNameForDoctor(String doctorId) {
    final safeDoctorId = doctorId.trim().isEmpty
        ? 'signed_out'
        : doctorId.replaceAll('/', '_');
    return '${_databaseNamePrefix}_$safeDoctorId.db';
  }

  /// Deletes the cache file of [scope] (see [scopeFor]) after the person
  /// lost access to that clinic. Closes it first if it is the open one.
  Future<void> deleteDatabaseForScope(String scope) async {
    if (kIsWeb) return;
    if (_databaseDoctorId == scope) await close();
    final fileName = _databaseFileNameForDoctor(scope);
    if (_useFfi) {
      final path = await _windowsDatabasePath(fileName);
      await sqflite_ffi.databaseFactoryFfi.deleteDatabase(path);
    } else {
      final path = p.join(await sqlcipher.getDatabasesPath(), fileName);
      await sqlcipher.deleteDatabase(path);
    }
  }

  /// The folder holding the records database files ([isRecordsFileName]),
  /// for Settings → Storage. Null on the web.
  Future<Directory?> recordsDirectory() async {
    if (kIsWeb) return null;
    if (_useFfi) {
      return Directory(p.dirname(await _windowsDatabasePath('_')));
    }
    return Directory(await sqlcipher.getDatabasesPath());
  }

  /// Whether [fileName] is one of the records database files: a
  /// `crudoc_<scope>.db` cache or its -wal / -shm / -journal companion.
  static bool isRecordsFileName(String fileName) => RegExp(
    '^${RegExp.escape(_databaseNamePrefix)}_.*\\.db(-wal|-shm|-journal)?\$',
  ).hasMatch(fileName);

  /// Whether [error] says the file itself can't be read with this key
  /// (corrupt, or encrypted with a key this device no longer has), so a fresh
  /// file is the only way forward. Anything else (`open_failed`: disk full,
  /// file locked, no permission) says nothing about the data, so it is
  /// rethrown for the user to see instead of the file being set aside.
  @visibleForTesting
  static bool isRecoverableOpenError(Object error) =>
      _isRecoverableOpenError(error);

  /// Renames the unreadable database at [dbPath] (and its -wal/-shm/-journal
  /// companions) to `<dbPath>.bak-<timestamp>` so a fresh file can be opened
  /// in its place, then deletes all but the newest [_backupsKept] backups.
  /// Throws if the rename fails: the caller must not go on to open a new
  /// file over data it could not set aside.
  @visibleForTesting
  static Future<void> setAsideUnreadableDatabase(
    String dbPath, {
    DateTime? now,
  }) => _setAsideUnreadableDatabase(dbPath, now: now);

  /// Whether this device already holds a SQLCipher passphrase (or uses
  /// unencrypted Windows SQLite). Background tasks check this before opening
  /// the database so they never invent a fresh passphrase if Keystore isn't
  /// unlocked yet.
  Future<bool> hasPassphraseStored() => _hasPassphraseStored();

  Future<void> close() async {
    final db = _database;
    _database = null;
    _databaseDoctorId = null;
    _opening = null;
    _openingDoctorId = null;

    if (db == null) return;
    if (db.isOpen) {
      try {
        await db.close();
      } catch (_) {}
    }
  }

  /// Queues every dental row never uploaded, and gives default procedures
  /// the shared id so two devices don't end up with two of each.
  @visibleForTesting
  static Future<void> backfillDentalSync(LocalDatabaseExecutor db) =>
      _backfillDentalSync(db);

  Future<String?> _getMeta(String key) async {
    final db = await localDatabase;
    final rows = await db.query(
      'app_meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> _setMeta(String key, String value) async {
    final db = await localDatabase;
    await db.insert('app_meta', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: LocalConflictAlgorithm.replace);
  }

  /// Ensures the local cache on this device actually belongs to
  /// [signedInDoctorId]. If the device previously cached a *different*
  /// doctor's data (e.g. this tablet was reassigned, or someone signed out
  /// and a different account signed in), every local table is wiped before
  /// any new data is loaded — otherwise the previous doctor's patients,
  /// visits, and revenue would still be sitting in this device's cache and
  /// could even get merged back up to the new doctor's Firestore data on
  /// the next sync.
  ///
  /// Safe to call on every app start / sign-in. No-ops when the cache
  /// already belongs to this doctor or the cache is empty (first run).
  Future<void> ensureLocalDataMatchesSignedInDoctor(
    String signedInDoctorId,
  ) async {
    final cachedDoctorId = await _getMeta(_cachedDoctorIdKey);
    if (cachedDoctorId == null || cachedDoctorId.isEmpty) {
      await _setMeta(_cachedDoctorIdKey, signedInDoctorId);
      return;
    }
    if (cachedDoctorId == signedInDoctorId) return;

    await wipeAllLocalData();
    await _setMeta(_cachedDoctorIdKey, signedInDoctorId);
  }

  /// Deletes every row from every local table and resets sync watermarks,
  /// so the next sync pass rebuilds the cache from scratch for whichever
  /// doctor is now signed in. Called on doctor-switch (see above) and on
  /// sign-out.
  Future<void> wipeAllLocalData() async {
    final db = await localDatabase;
    await db.transaction((txn) async {
      for (final table in const [
        'patients',
        'visits',
        'revenue_entries',
        'pending_payments',
        'medicines',
        'stock_transactions',
        'email_log',
        'consultation_notes',
        'walk_in_queue',
        'homeopathy_case_sheets',
        'homeopathy_session_notes',
        'dental_procedure_catalog',
        'tooth_chart_entries',
        'procedure_log_entries',
        'sterilization_log_entries',
        'treatment_plan_line_items',
        'dental_records',
        'radiology_docs',
        'sync_state',
      ]) {
        await txn.delete(table);
      }
    });
  }
}

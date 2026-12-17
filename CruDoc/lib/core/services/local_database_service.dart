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

/// Singleton SQLite database service for CruDoc's local-first data layer.
///
/// Phase 1 only creates the local schema and guarded migrations. Repositories
/// continue using their current data sources until Phase 2 wires them to these
/// tables one collection at a time.
class LocalDatabaseService extends ChangeNotifier {
  LocalDatabaseService._();

  static final LocalDatabaseService instance = LocalDatabaseService._();

  static const String _databaseNamePrefix = 'crudoc';
  static const int _databaseVersion = 2;

  static final FlutterSecureStorage _secureStorage = kIsWeb
      ? const FlutterSecureStorage()
      : const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
        );
  static const _dbPassphraseKey = 'crudoc_local_db_passphrase';

  sqflite_common.Database? _database;
  String? _databaseDoctorId;

  /// Whether the database connection is currently open.
  bool get isOpen => _database != null && _database!.isOpen;

  /// The open in progress, so callers arriving together share it. Without
  /// this, startup's parallel callers each opened (and on a bad file,
  /// deleted and reopened) the file under one another: "database_closed".
  Future<sqflite_common.Database>? _opening;
  String? _openingDoctorId;

  /// The passphrase read or created once per process, so parallel first
  /// opens can't each create (and save) a different one.
  static Future<String>? _passphrase;

  /// Set once, the first time a Windows database is opened in this process.
  /// `sqfliteFfiInit()` just points `sqflite_common_ffi` at its `sqlite3`
  /// loader — safe to call more than once, but there's no reason to redo it
  /// on every doctor switch.
  static bool _windowsFfiInitialized = false;

  /// Tests set this: `flutter test` has no SQLCipher plugin, so off Windows
  /// (the Linux CI runner) they open the same FFI database Windows does.
  @visibleForTesting
  static bool debugUseFfi = false;

  static bool get _useFfi => debugUseFfi || Platform.isWindows;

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

  Future<sqflite_common.Database> _openSqlCipherDatabaseWithRecovery(
    String fileName,
  ) async {
    final databasesPath = await sqlcipher.getDatabasesPath();
    final dbPath = p.join(databasesPath, fileName);
    final passphrase = await _getOrCreatePassphrase();

    Future<sqflite_common.Database> open() => sqlcipher.openDatabase(
      dbPath,
      password: passphrase,
      version: _databaseVersion,
      onConfigure: (db) async {
        await SqlCipherDatabase(db).execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createSchema(SqlCipherDatabase(db));
      },
      onOpen: (db) async {
        final localDb = SqlCipherDatabase(db);
        await localDb.execute('PRAGMA foreign_keys = ON');
        await _runGuardedMigrations(localDb);
      },
    );

    try {
      return await open();
    } on sqflite_common.DatabaseException catch (error) {
      if (!isRecoverableOpenError(error)) {
        rethrow;
      }
      // Set the unreadable file aside (never delete it); if that fails the
      // error surfaces and nothing is lost.
      await setAsideUnreadableDatabase(dbPath);
      return open();
    }
  }

  /// Windows counterpart of [_openSqlCipherDatabaseWithRecovery]. Same
  /// recovery behavior, same schema/migration calls, same
  /// `PRAGMA foreign_keys = ON` — just opened through `sqflite_common_ffi`
  /// instead of `sqflite_sqlcipher` (which has no Windows implementation),
  /// and with no passphrase: the local cache is unencrypted at rest on
  /// Windows today. See the doc comment on [WindowsDatabase] for why that's
  /// an intentional gap, not an oversight.
  Future<sqflite_common.Database> _openWindowsDatabaseWithRecovery(
    String fileName,
  ) async {
    if (!_windowsFfiInitialized) {
      sqflite_ffi.sqfliteFfiInit();
      _windowsFfiInitialized = true;
    }

    final dbPath = await _windowsDatabasePath(fileName);

    Future<sqflite_common.Database> open() =>
        sqflite_ffi.databaseFactoryFfi.openDatabase(
          dbPath,
          options: sqflite_common.OpenDatabaseOptions(
            version: _databaseVersion,
            onConfigure: (db) async {
              await WindowsDatabase(db).execute('PRAGMA foreign_keys = ON');
            },
            onCreate: (db, version) async {
              await _createSchema(WindowsDatabase(db));
            },
            onOpen: (db) async {
              final localDb = WindowsDatabase(db);
              await localDb.execute('PRAGMA foreign_keys = ON');
              await _runGuardedMigrations(localDb);
            },
          ),
        );

    try {
      return await open();
    } on sqflite_common.DatabaseException catch (error) {
      if (!isRecoverableOpenError(error)) {
        rethrow;
      }
      // Set the unreadable file aside (never delete it); if that fails the
      // error surfaces and nothing is lost.
      await setAsideUnreadableDatabase(dbPath);
      return open();
    }
  }

  /// `databaseFactoryFfi.getDatabasesPath()` has a "lame implementation" by
  /// its own package's documentation (it's not meaningful outside
  /// mobile/desktop plugin sandboxing) — so, unlike the SQLCipher path,
  /// Windows resolves its database directory via `path_provider`, which
  /// this project already depends on and already uses for other
  /// Windows-specific paths (see `windows_update_installer.dart`).
  Future<String> _windowsDatabasePath(String fileName) async {
    Directory baseDir;
    try {
      baseDir = await getApplicationSupportDirectory();
    } catch (_) {
      baseDir = Directory.systemTemp;
    }
    final dbDir = Directory(p.join(baseDir.path, 'databases'));
    if (!await dbDir.exists()) {
      await dbDir.create(recursive: true);
    }
    return p.join(dbDir.path, fileName);
  }

  /// Whether [error] says the file itself can't be read with this key
  /// (corrupt, or encrypted with a key this device no longer has), so a fresh
  /// file is the only way forward. Anything else (`open_failed`: disk full,
  /// file locked, no permission) says nothing about the data, so it is
  /// rethrown for the user to see instead of the file being set aside.
  @visibleForTesting
  static bool isRecoverableOpenError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('file is not a database') ||
        message.contains('not a database') ||
        message.contains('unable to determine format version') ||
        message.contains('hmac');
  }

  /// How many `.bak-<millis>` copies of one database file are kept.
  static const int _backupsKept = 2;

  static const List<String> _sqliteCompanions = ['-wal', '-shm', '-journal'];

  /// Renames the unreadable database at [dbPath] (and its -wal/-shm/-journal
  /// companions) to `<dbPath>.bak-<timestamp>` so a fresh file can be opened
  /// in its place, then deletes all but the newest [_backupsKept] backups.
  /// Throws if the rename fails: the caller must not go on to open a new
  /// file over data it could not set aside.
  @visibleForTesting
  static Future<void> setAsideUnreadableDatabase(
    String dbPath, {
    DateTime? now,
  }) async {
    final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final main = File(dbPath);
    if (await main.exists()) {
      final backup = '$dbPath.bak-$stamp';
      debugPrint(
        'LocalDatabase: ${p.basename(dbPath)} cannot be read; set aside as '
        '${p.basename(backup)} and starting a fresh file.',
      );
      await main.rename(backup);
      for (final suffix in _sqliteCompanions) {
        final companion = File('$dbPath$suffix');
        if (await companion.exists()) {
          await companion.rename('$backup$suffix');
        }
      }
    }

    // Keep only the newest backups of this file.
    final name = p.basename(dbPath);
    final pattern = RegExp('^${RegExp.escape(name)}\\.bak-(\\d+)\$');
    final backups = <int, String>{};
    await for (final entity in Directory(p.dirname(dbPath)).list()) {
      final match = pattern.firstMatch(p.basename(entity.path));
      if (match != null) backups[int.parse(match.group(1)!)] = entity.path;
    }
    final newestFirst = backups.keys.toList()..sort((a, b) => b - a);
    for (final old in newestFirst.skip(_backupsKept)) {
      final path = backups[old]!;
      for (final suffix in ['', ..._sqliteCompanions]) {
        try {
          final file = File('$path$suffix');
          if (await file.exists()) await file.delete();
        } catch (_) {
          // An old backup that won't delete is only wasted space.
        }
      }
    }
  }

  /// Whether this device already holds a SQLCipher passphrase (or uses
  /// unencrypted Windows SQLite). Background tasks check this before opening
  /// the database so they never invent a fresh passphrase if Keystore isn't
  /// unlocked yet.
  Future<bool> hasPassphraseStored() async {
    if (kIsWeb || Platform.isWindows) return true;
    try {
      final existing = await _secureStorage.read(key: _dbPassphraseKey);
      return existing != null && existing.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Encrypts the local SQLite file at rest with a random 256-bit passphrase
  /// unique to this device install. The passphrase itself lives only in
  /// OS-backed secure storage (Android Keystore / iOS Keychain) — it never
  /// needs to sync between devices, since the local database is just a
  /// disposable cache of Firestore data, re-downloadable from scratch.
  Future<String> _getOrCreatePassphrase() {
    final passphrase = _passphrase ??= _readOrCreatePassphrase();
    // A failed read is retried next time rather than remembered.
    passphrase.catchError((Object _) {
      if (identical(_passphrase, passphrase)) _passphrase = null;
      return '';
    });
    return passphrase;
  }

  Future<String> _readOrCreatePassphrase() async {
    final existing = await _secureStorage.read(key: _dbPassphraseKey);
    if (existing != null && existing.isNotEmpty) return existing;

    // No key, yet records files exist: the key was lost (Keystore reset,
    // reinstall that kept the files). They can't be opened with a new key;
    // the open then sets each aside as a .bak (never deletes it), so say so.
    if (await _recordsFilesExist()) {
      debugPrint(
        'LocalDatabase: the database passphrase is missing but records '
        'files exist. Creating a new passphrase; the old files will be '
        'renamed to .bak-<time> copies, not deleted.',
      );
    }

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final passphrase = base64UrlEncode(bytes);
    await _secureStorage.write(key: _dbPassphraseKey, value: passphrase);
    return passphrase;
  }

  Future<bool> _recordsFilesExist() async {
    try {
      final dir = Directory(await sqlcipher.getDatabasesPath());
      if (!await dir.exists()) return false;
      return await dir.list().any((e) => isRecordsFileName(p.basename(e.path)));
    } catch (_) {
      return false;
    }
  }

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
        await backfillDentalSync(txn);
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

  /// Queues every dental row never uploaded, and gives default procedures
  /// the shared id so two devices don't end up with two of each.
  @visibleForTesting
  static Future<void> backfillDentalSync(LocalDatabaseExecutor db) async {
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

  Future<void> _createPatientsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS patients (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        firstName TEXT NOT NULL DEFAULT '',
        lastName TEXT NOT NULL DEFAULT '',
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        gender TEXT NOT NULL DEFAULT '',
        dateOfBirth INTEGER NOT NULL,
        diagnosis TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        oldId TEXT NOT NULL DEFAULT '',
        address TEXT NOT NULL DEFAULT '',
        addressLat REAL,
        addressLng REAL,
        abhaNumber TEXT NOT NULL DEFAULT '',
        abhaAddress TEXT NOT NULL DEFAULT '',
        abhaVerifiedAt INTEGER,
        abhaEdited INTEGER NOT NULL DEFAULT 0,
        aadhaarLast4 TEXT,
        aadhaarConsentAt INTEGER,
        packageBalance REAL NOT NULL DEFAULT 0,
        isArchived INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER,
        assignedDoctorUids TEXT NOT NULL DEFAULT ''
      )
    ''');
  }

  Future<void> _createVisitsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS visits (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL,
        scheduledStart INTEGER NOT NULL,
        durationMinutes INTEGER NOT NULL DEFAULT 30,
        address TEXT NOT NULL DEFAULT '',
        latitude REAL,
        longitude REAL,
        mapsLink TEXT,
        visitType TEXT NOT NULL DEFAULT 'clinic'
          CHECK (visitType IN ('clinic', 'home')),
        status TEXT NOT NULL DEFAULT 'scheduled'
          CHECK (status IN ('scheduled', 'completed', 'cancelled', 'missed')),
        isPaid INTEGER NOT NULL DEFAULT 0,
        amountCharged REAL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        invoiceId TEXT,
        packageId TEXT,
        groupId TEXT,
        treatmentType TEXT,
        therapistNotes TEXT,
        therapistNotesAt INTEGER,
        reminderStatus TEXT,
        calendarEventId TEXT,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER,
        FOREIGN KEY (patientId) REFERENCES patients (id) ON DELETE RESTRICT
      )
    ''');
  }

  Future<void> _createRevenueEntriesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS revenue_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        date INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'miscellaneous'
          CHECK (type IN ('visit', 'online', 'miscellaneous')),
        kind TEXT NOT NULL DEFAULT 'income',
        payer TEXT,
        paymentMode TEXT,
        category TEXT,
        procedure TEXT,
        patientId TEXT,
        visitId TEXT,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createPendingPaymentsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pending_payments (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        date INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        amount REAL NOT NULL DEFAULT 0,
        isPaid INTEGER NOT NULL DEFAULT 0,
        payer TEXT,
        patientId TEXT,
        visitId TEXT,
        notes TEXT,
        isActive INTEGER NOT NULL DEFAULT 1,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createMedicinesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS medicines (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        unit TEXT NOT NULL DEFAULT '',
        currentStock INTEGER NOT NULL DEFAULT 0,
        reorderThreshold INTEGER NOT NULL DEFAULT 10,
        goodStockLevel INTEGER,
        unitPrice REAL,
        supplierName TEXT,
        batchNumber TEXT,
        expiryDate INTEGER,
        lowStockNotifiedAt INTEGER,
        expiryNotifiedAt INTEGER,
        imageUrl TEXT,
        receiptStoragePath TEXT,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  Future<void> _createStockTransactionsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_transactions (
        id TEXT PRIMARY KEY,
        medicineId TEXT NOT NULL,
        doctorId TEXT NOT NULL DEFAULT '',
        type TEXT NOT NULL DEFAULT 'restock'
          CHECK (type IN ('restock', 'dispense', 'adjustment', 'expired_writeoff')),
        quantity INTEGER NOT NULL DEFAULT 0,
        resultingStock INTEGER NOT NULL DEFAULT 0,
        note TEXT,
        linkedVisitId TEXT,
        batchNumber TEXT,
        expiryDate INTEGER,
        unitCost REAL,
        supplierName TEXT,
        billKey TEXT,
        groupId TEXT,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER,
        FOREIGN KEY (medicineId) REFERENCES medicines (id) ON DELETE RESTRICT
      )
    ''');
  }

  Future<void> _createSyncStateTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_state (
        collectionName TEXT PRIMARY KEY,
        lastSyncTime INTEGER NOT NULL DEFAULT 0,
        hasCompletedInitialMigration INTEGER NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _createAppMetaTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  /// Files waiting to go to Firebase Cloud Storage (see StorageSyncQueue).
  ///
  /// Deliberately NOT in [wipeAllLocalData]: unlike the Firestore cache, a
  /// staged file exists nowhere else, so wiping this table would lose it.
  /// `localPath` is relative to the staging root, because an absolute path
  /// can go stale when the OS moves the app container.
  Future<void> _createPendingUploadsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pending_uploads (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL,
        patientId TEXT,
        kind TEXT NOT NULL,
        localPath TEXT NOT NULL,
        contentType TEXT NOT NULL,
        compress INTEGER NOT NULL DEFAULT 0,
        linkCollection TEXT,
        linkDocId TEXT,
        linkField TEXT,
        linkHandler TEXT,
        linkArgs TEXT,
        replacePath TEXT,
        deleteLocalAfter INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'uploading', 'done', 'failed', 'cancelled')),
        attempts INTEGER NOT NULL DEFAULT 0,
        lastError TEXT,
        resultPath TEXT,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL
      )
    ''');
  }

  /// Where each generated invoice / prescription PDF went in Cloud Storage
  /// (see GeneratedDocumentSync). Not cleared by [wipeAllLocalData]: the path is
  /// only recorded here.
  Future<void> _createGeneratedDocumentsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS generated_documents (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        type TEXT NOT NULL DEFAULT '',
        documentNumber TEXT NOT NULL DEFAULT '',
        storagePath TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static const String _cachedDoctorIdKey = 'cachedDoctorId';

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

  Future<void> _createIndexes(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_doctor
      ON patients (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_active_created
      ON patients (isActive, isArchived, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_name_lookup
      ON patients (firstName, lastName)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_phone_lookup
      ON patients (phone)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_sync_pending
      ON patients (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patients_updated_at
      ON patients (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_doctor
      ON visits (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_doc_deleted_start
      ON visits (doctorId, isDeleted, scheduledStart DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_upcoming
      ON visits (isActive, isDeleted, status, scheduledStart)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_patient_history
      ON visits (patientId, isDeleted, scheduledStart DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_overlap_lookup
      ON visits (scheduledStart)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_sync_pending
      ON visits (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_visits_updated_at
      ON visits (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_doctor
      ON revenue_entries (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_doc_deleted_date
      ON revenue_entries (doctorId, isDeleted, date DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_active_date
      ON revenue_entries (isActive, isDeleted, date DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_type
      ON revenue_entries (type)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_kind
      ON revenue_entries (kind)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_sync_pending
      ON revenue_entries (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_revenue_entries_updated_at
      ON revenue_entries (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_doctor
      ON pending_payments (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_active_unpaid
      ON pending_payments (isActive, isPaid, date DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_sync_pending
      ON pending_payments (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_payments_updated_at
      ON pending_payments (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_active_name
      ON medicines (isActive, name)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_category
      ON medicines (category)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_sync_pending
      ON medicines (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_medicines_updated_at
      ON medicines (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_stock_transactions_medicine_history
      ON stock_transactions (medicineId, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_stock_transactions_sync_pending
      ON stock_transactions (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_stock_transactions_updated_at
      ON stock_transactions (updatedAt)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_doctor
      ON email_log (doctorId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_doc_status_attempt
      ON email_log (doctorId, status, attemptedAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_gmail_msg_id
      ON email_log (gmailMessageId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_email_log_visit_id
      ON email_log (visitId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_visit
      ON consultation_notes (visitId, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_doctor
      ON consultation_notes (doctorId, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_status
      ON consultation_notes (visitId, status)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_consultation_notes_patient
      ON consultation_notes (patientId, status, createdAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_walk_in_queue_doctor_date
      ON walk_in_queue (doctorId, queueDate, isDeleted)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_walk_in_queue_status
      ON walk_in_queue (doctorId, queueDate, status)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_homeopathy_case_sheets_patient
      ON homeopathy_case_sheets (patientId, doctorId, caseDate DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_homeopathy_case_sheets_doctor
      ON homeopathy_case_sheets (doctorId, updatedAt DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_homeopathy_session_notes_patient
      ON homeopathy_session_notes (patientId, doctorId, sessionDate DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_dental_records_sync_pending
      ON dental_records (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_radiology_docs_sync_pending
      ON radiology_docs (syncStatus, pendingDelete)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_pending_uploads_status
      ON pending_uploads (doctorId, status)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_generated_documents_patient
      ON generated_documents (doctorId, patientId, type)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patient_files_recent
      ON patient_files (doctorId, isDeleted, createdAt)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patient_files_patient
      ON patient_files (doctorId, patientId, isDeleted)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_patient_files_sha256
      ON patient_files (sha256)
    ''');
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

  static const Map<String, String> _patientsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'firstName': "firstName TEXT NOT NULL DEFAULT ''",
    'lastName': "lastName TEXT NOT NULL DEFAULT ''",
    'phone': "phone TEXT NOT NULL DEFAULT ''",
    'email': "email TEXT NOT NULL DEFAULT ''",
    'gender': "gender TEXT NOT NULL DEFAULT ''",
    'dateOfBirth': 'dateOfBirth INTEGER NOT NULL DEFAULT 0',
    'diagnosis': "diagnosis TEXT NOT NULL DEFAULT ''",
    'notes': "notes TEXT NOT NULL DEFAULT ''",
    // The patient's id in the software the clinic used before CruDoc, kept
    // so imported visit history can be matched to the right patient.
    'oldId': "oldId TEXT NOT NULL DEFAULT ''",
    // Home address (typed text or a Maps link) and its pin, when known.
    'address': "address TEXT NOT NULL DEFAULT ''",
    'addressLat': 'addressLat REAL',
    'addressLng': 'addressLng REAL',
    'abhaNumber': "abhaNumber TEXT NOT NULL DEFAULT ''",
    'abhaAddress': "abhaAddress TEXT NOT NULL DEFAULT ''",
    'abhaVerifiedAt': 'abhaVerifiedAt INTEGER',
    // 1 once ABHA was changed on this device, so a removal is uploaded.
    'abhaEdited': 'abhaEdited INTEGER NOT NULL DEFAULT 0',
    'aadhaarLast4': 'aadhaarLast4 TEXT',
    'aadhaarConsentAt': 'aadhaarConsentAt INTEGER',
    'packageBalance': 'packageBalance REAL NOT NULL DEFAULT 0',
    'isArchived': 'isArchived INTEGER NOT NULL DEFAULT 0',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    // JSON array of doctor uids; '' means nobody in particular. Only
    // meaningful in a clinic that scopes doctors to assigned patients.
    'assignedDoctorUids': "assignedDoctorUids TEXT NOT NULL DEFAULT ''",
    // 1 once the server is known not to hold this row any more (removed
    // there, or deleted from here and pushed). The delete safety net in
    // FirestoreSyncService compares a count of the others with the server.
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    // The server `updatedAt` (millis) of the last version applied from the
    // server, on every synced table. A synced row is compared with a new
    // download by this, never by `updatedAt`, which holds this device's
    // clock after a local edit (a skewed clock must not hide others' edits).
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _visitsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'attendingDoctorUid': "attendingDoctorUid TEXT NOT NULL DEFAULT ''",
    'createdByUid': "createdByUid TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'scheduledStart': 'scheduledStart INTEGER NOT NULL DEFAULT 0',
    'durationMinutes': 'durationMinutes INTEGER NOT NULL DEFAULT 30',
    'address': "address TEXT NOT NULL DEFAULT ''",
    'latitude': 'latitude REAL',
    'longitude': 'longitude REAL',
    'mapsLink': 'mapsLink TEXT',
    'visitType': "visitType TEXT NOT NULL DEFAULT 'clinic'",
    'status': "status TEXT NOT NULL DEFAULT 'scheduled'",
    'isPaid': 'isPaid INTEGER NOT NULL DEFAULT 0',
    'amountCharged': 'amountCharged REAL',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'invoiceId': 'invoiceId TEXT',
    'packageId': 'packageId TEXT',
    'groupId': 'groupId TEXT',
    'treatmentType': 'treatmentType TEXT',
    'therapistNotes': 'therapistNotes TEXT',
    'therapistNotesAt': 'therapistNotesAt INTEGER',
    'reminderStatus': 'reminderStatus TEXT',
    'calendarEventId': 'calendarEventId TEXT',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _revenueEntriesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'attendingDoctorUid': "attendingDoctorUid TEXT NOT NULL DEFAULT ''",
    'createdByUid': "createdByUid TEXT NOT NULL DEFAULT ''",
    'date': 'date INTEGER NOT NULL DEFAULT 0',
    'description': "description TEXT NOT NULL DEFAULT ''",
    'amount': 'amount REAL NOT NULL DEFAULT 0',
    'type': "type TEXT NOT NULL DEFAULT 'miscellaneous'",
    'kind': "kind TEXT NOT NULL DEFAULT 'income'",
    'payer': 'payer TEXT',
    'paymentMode': 'paymentMode TEXT',
    'category': 'category TEXT',
    'procedure': 'procedure TEXT',
    'patientId': 'patientId TEXT',
    'visitId': 'visitId TEXT',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _pendingPaymentsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'attendingDoctorUid': "attendingDoctorUid TEXT NOT NULL DEFAULT ''",
    'createdByUid': "createdByUid TEXT NOT NULL DEFAULT ''",
    'date': 'date INTEGER NOT NULL DEFAULT 0',
    'description': "description TEXT NOT NULL DEFAULT ''",
    'amount': 'amount REAL NOT NULL DEFAULT 0',
    'isPaid': 'isPaid INTEGER NOT NULL DEFAULT 0',
    'payer': 'payer TEXT',
    'patientId': 'patientId TEXT',
    'visitId': 'visitId TEXT',
    'notes': 'notes TEXT',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _medicinesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'name': "name TEXT NOT NULL DEFAULT ''",
    'category': "category TEXT NOT NULL DEFAULT ''",
    'unit': "unit TEXT NOT NULL DEFAULT ''",
    'currentStock': 'currentStock INTEGER NOT NULL DEFAULT 0',
    'reorderThreshold': 'reorderThreshold INTEGER NOT NULL DEFAULT 10',
    'goodStockLevel': 'goodStockLevel INTEGER',
    'unitPrice': 'unitPrice REAL',
    'supplierName': 'supplierName TEXT',
    'batchNumber': 'batchNumber TEXT',
    'expiryDate': 'expiryDate INTEGER',
    'lowStockNotifiedAt': 'lowStockNotifiedAt INTEGER',
    'expiryNotifiedAt': 'expiryNotifiedAt INTEGER',
    'imageUrl': 'imageUrl TEXT',
    'receiptStoragePath': 'receiptStoragePath TEXT',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
    // currentStock as the server last held it (set on download and after an
    // upload). NULL = unknown: the upload then sets the stock outright.
    // Otherwise it sends only the change since, so two devices dispensing
    // from the same stock add up instead of overwriting each other.
    'syncedStock': 'syncedStock INTEGER',
  };

  static const Map<String, String> _stockTransactionsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'medicineId': "medicineId TEXT NOT NULL DEFAULT ''",
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'type': "type TEXT NOT NULL DEFAULT 'restock'",
    'quantity': 'quantity INTEGER NOT NULL DEFAULT 0',
    'resultingStock': 'resultingStock INTEGER NOT NULL DEFAULT 0',
    'note': 'note TEXT',
    'linkedVisitId': 'linkedVisitId TEXT',
    // A purchase from a supplier's bill: the batch received, its expiry
    // (millis), cost per unit, supplier and bill (inventory bill scan).
    'batchNumber': 'batchNumber TEXT',
    'expiryDate': 'expiryDate INTEGER',
    'unitCost': 'unitCost REAL',
    'supplierName': 'supplierName TEXT',
    'billKey': 'billKey TEXT',
    // Written and read by the Firestore sync (firestore_sync_service.dart).
    'groupId': 'groupId TEXT',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _syncStateColumns = {
    'collectionName': 'collectionName TEXT PRIMARY KEY',
    'lastSyncTime': 'lastSyncTime INTEGER NOT NULL DEFAULT 0',
    'hasCompletedInitialMigration':
        'hasCompletedInitialMigration INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    // Delta-sync cursor (FirestoreSyncService): the newest server updatedAt
    // applied and that document's id, saved only after its rows committed.
    'cursorUpdatedAtMs': 'cursorUpdatedAtMs INTEGER NOT NULL DEFAULT 0',
    'cursorDocId': "cursorDocId TEXT NOT NULL DEFAULT ''",
    // When the last full id reconcile against the server finished.
    'lastCountCheckAt': 'lastCountCheckAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createConsultationNotesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS consultation_notes (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        visitId TEXT NOT NULL DEFAULT '',
        transcript TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        chiefComplaint TEXT NOT NULL DEFAULT '',
        symptoms TEXT NOT NULL DEFAULT '[]',
        diagnosisSuggestions TEXT NOT NULL DEFAULT '[]',
        medicines TEXT NOT NULL DEFAULT '[]',
        advice TEXT NOT NULL DEFAULT '',
        followUpDate INTEGER,
        vitals TEXT NOT NULL DEFAULT '{}',
        physio TEXT NOT NULL DEFAULT '{}',
        confidenceNote TEXT NOT NULL DEFAULT '',
        consentGiven INTEGER NOT NULL DEFAULT 1,
        consentAt INTEGER,
        audioStoragePath TEXT,
        scanFileIds TEXT NOT NULL DEFAULT '[]',
        status TEXT NOT NULL DEFAULT 'draft'
          CHECK (status IN ('draft', 'confirmed', 'discarded')),
        createdAt INTEGER NOT NULL,
        confirmedAt INTEGER,
        confirmedByUid TEXT,
        updatedAt INTEGER,
        specialty TEXT NOT NULL DEFAULT '',
        queueEntryId TEXT,
        authorUid TEXT NOT NULL DEFAULT '',
        editedAt INTEGER,
        editedByUid TEXT,
        syncStatus TEXT NOT NULL DEFAULT 'local'
      )
    ''');
  }

  static const Map<String, String> _consultationNotesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'visitId': "visitId TEXT NOT NULL DEFAULT ''",
    'transcript': "transcript TEXT NOT NULL DEFAULT ''",
    'notes': "notes TEXT NOT NULL DEFAULT ''",
    'chiefComplaint': "chiefComplaint TEXT NOT NULL DEFAULT ''",
    'symptoms': "symptoms TEXT NOT NULL DEFAULT '[]'",
    'diagnosisSuggestions': "diagnosisSuggestions TEXT NOT NULL DEFAULT '[]'",
    'medicines': "medicines TEXT NOT NULL DEFAULT '[]'",
    'advice': "advice TEXT NOT NULL DEFAULT ''",
    'followUpDate': 'followUpDate INTEGER',
    'vitals': "vitals TEXT NOT NULL DEFAULT '{}'",
    'physio': "physio TEXT NOT NULL DEFAULT '{}'",
    'confidenceNote': "confidenceNote TEXT NOT NULL DEFAULT ''",
    'consentGiven': 'consentGiven INTEGER NOT NULL DEFAULT 1',
    'consentAt': 'consentAt INTEGER',
    'audioStoragePath': 'audioStoragePath TEXT',
    'scanFileIds': "scanFileIds TEXT NOT NULL DEFAULT '[]'",
    'status': "status TEXT NOT NULL DEFAULT 'draft'",
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'confirmedAt': 'confirmedAt INTEGER',
    'confirmedByUid': 'confirmedByUid TEXT',
    'updatedAt': 'updatedAt INTEGER',
    'specialty': "specialty TEXT NOT NULL DEFAULT ''",
    'queueEntryId': 'queueEntryId TEXT',
    'authorUid': "authorUid TEXT NOT NULL DEFAULT ''",
    'editedAt': 'editedAt INTEGER',
    'editedByUid': 'editedByUid TEXT',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'local'",
  };

  Future<void> _createEmailLogTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS email_log (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT,
        visitId TEXT,
        recipientEmail TEXT NOT NULL DEFAULT '',
        recipientName TEXT,
        subject TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'pending'
          CHECK (status IN ('pending', 'sent', 'failed')),
        gmailMessageId TEXT,
        gmailThreadId TEXT,
        failureReason TEXT,
        senderEmail TEXT NOT NULL DEFAULT '',
        attemptedAt INTEGER NOT NULL,
        sentAt INTEGER,
        createdAt INTEGER NOT NULL
      )
    ''');
  }

  static const Map<String, String> _emailLogColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': 'patientId TEXT',
    'visitId': 'visitId TEXT',
    'recipientEmail': "recipientEmail TEXT NOT NULL DEFAULT ''",
    'recipientName': 'recipientName TEXT',
    'subject': "subject TEXT NOT NULL DEFAULT ''",
    'status': "status TEXT NOT NULL DEFAULT 'pending'",
    'gmailMessageId': 'gmailMessageId TEXT',
    'gmailThreadId': 'gmailThreadId TEXT',
    'failureReason': 'failureReason TEXT',
    'senderEmail': "senderEmail TEXT NOT NULL DEFAULT ''",
    'attemptedAt': 'attemptedAt INTEGER NOT NULL DEFAULT 0',
    'sentAt': 'sentAt INTEGER',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createWalkInQueueTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS walk_in_queue (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT,
        walkInName TEXT,
        walkInPhone TEXT,
        tokenNumber INTEGER NOT NULL DEFAULT 0,
        queueDate TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT 'waiting',
        priority TEXT NOT NULL DEFAULT 'normal',
        reason TEXT,
        checkedInAt INTEGER NOT NULL,
        calledAt INTEGER,
        consultationStartedAt INTEGER,
        completedAt INTEGER,
        linkedVisitId TEXT,
        groupId TEXT,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        attendingDoctorUid TEXT NOT NULL DEFAULT '',
        createdByUid TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _walkInQueueColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'attendingDoctorUid': "attendingDoctorUid TEXT NOT NULL DEFAULT ''",
    'createdByUid': "createdByUid TEXT NOT NULL DEFAULT ''",
    'patientId': 'patientId TEXT',
    'walkInName': 'walkInName TEXT',
    'walkInPhone': 'walkInPhone TEXT',
    'tokenNumber': 'tokenNumber INTEGER NOT NULL DEFAULT 0',
    'queueDate': "queueDate TEXT NOT NULL DEFAULT ''",
    'status': "status TEXT NOT NULL DEFAULT 'waiting'",
    'priority': "priority TEXT NOT NULL DEFAULT 'normal'",
    'reason': 'reason TEXT',
    'checkedInAt': 'checkedInAt INTEGER NOT NULL DEFAULT 0',
    'calledAt': 'calledAt INTEGER',
    'consultationStartedAt': 'consultationStartedAt INTEGER',
    'completedAt': 'completedAt INTEGER',
    'linkedVisitId': 'linkedVisitId TEXT',
    'groupId': 'groupId TEXT',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createHomeopathySessionNotesTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS homeopathy_session_notes (
        id TEXT PRIMARY KEY,
        patientId TEXT NOT NULL DEFAULT '',
        doctorId TEXT NOT NULL DEFAULT '',
        visitId TEXT NOT NULL DEFAULT '',
        sessionDate INTEGER NOT NULL,
        problemToday TEXT NOT NULL DEFAULT '',
        symptomStatus TEXT NOT NULL DEFAULT 'unspecified',
        symptomDetails TEXT NOT NULL DEFAULT '',
        oldSymptomsReturned TEXT NOT NULL DEFAULT '',
        newSymptoms TEXT NOT NULL DEFAULT '',
        modalitiesToday TEXT NOT NULL DEFAULT '',
        mentalStateToday TEXT NOT NULL DEFAULT '',
        generalsToday TEXT NOT NULL DEFAULT '',
        complianceNotes TEXT NOT NULL DEFAULT '',
        intercurrentIllness TEXT NOT NULL DEFAULT '',
        responseToRemedy TEXT NOT NULL DEFAULT 'notApplicable',
        heringsLawObservation TEXT NOT NULL DEFAULT '',
        clinicalImpression TEXT NOT NULL DEFAULT '',
        remedyGiven TEXT NOT NULL DEFAULT '',
        potency TEXT NOT NULL DEFAULT '',
        repetition TEXT NOT NULL DEFAULT '',
        adviceGiven TEXT NOT NULL DEFAULT '',
        nextFollowUpDate INTEGER,
        transcript TEXT NOT NULL DEFAULT '',
        confidenceNote TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _homeopathySessionNotesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'visitId': "visitId TEXT NOT NULL DEFAULT ''",
    'sessionDate': 'sessionDate INTEGER NOT NULL DEFAULT 0',
    'problemToday': "problemToday TEXT NOT NULL DEFAULT ''",
    'symptomStatus': "symptomStatus TEXT NOT NULL DEFAULT 'unspecified'",
    'symptomDetails': "symptomDetails TEXT NOT NULL DEFAULT ''",
    'oldSymptomsReturned': "oldSymptomsReturned TEXT NOT NULL DEFAULT ''",
    'newSymptoms': "newSymptoms TEXT NOT NULL DEFAULT ''",
    'modalitiesToday': "modalitiesToday TEXT NOT NULL DEFAULT ''",
    'mentalStateToday': "mentalStateToday TEXT NOT NULL DEFAULT ''",
    'generalsToday': "generalsToday TEXT NOT NULL DEFAULT ''",
    'complianceNotes': "complianceNotes TEXT NOT NULL DEFAULT ''",
    'intercurrentIllness': "intercurrentIllness TEXT NOT NULL DEFAULT ''",
    'responseToRemedy':
        "responseToRemedy TEXT NOT NULL DEFAULT 'notApplicable'",
    'heringsLawObservation': "heringsLawObservation TEXT NOT NULL DEFAULT ''",
    'clinicalImpression': "clinicalImpression TEXT NOT NULL DEFAULT ''",
    'remedyGiven': "remedyGiven TEXT NOT NULL DEFAULT ''",
    'potency': "potency TEXT NOT NULL DEFAULT ''",
    'repetition': "repetition TEXT NOT NULL DEFAULT ''",
    'adviceGiven': "adviceGiven TEXT NOT NULL DEFAULT ''",
    'nextFollowUpDate': 'nextFollowUpDate INTEGER',
    'transcript': "transcript TEXT NOT NULL DEFAULT ''",
    'confidenceNote': "confidenceNote TEXT NOT NULL DEFAULT ''",
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
  };

  Future<void> _createHomeopathyCaseSheetsTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS homeopathy_case_sheets (
        id TEXT PRIMARY KEY,
        patientId TEXT NOT NULL DEFAULT '',
        doctorId TEXT NOT NULL DEFAULT '',
        caseDate INTEGER NOT NULL,
        caseType TEXT NOT NULL DEFAULT 'chronic',
        isCompleted INTEGER NOT NULL DEFAULT 0,
        chiefProblem TEXT NOT NULL DEFAULT '',
        priority TEXT NOT NULL DEFAULT 'normal',
        consultationReason TEXT NOT NULL DEFAULT '',
        referralSource TEXT NOT NULL DEFAULT '',
        priorHomeopathyExperience TEXT NOT NULL DEFAULT '',
        patientPerceivedCause TEXT NOT NULL DEFAULT '',
        overview TEXT NOT NULL DEFAULT '{}',
        chiefComplaint TEXT NOT NULL DEFAULT '{}',
        modalities TEXT NOT NULL DEFAULT '{}',
        generalSymptoms TEXT NOT NULL DEFAULT '{}',
        physicalSymptoms TEXT NOT NULL DEFAULT '{}',
        femaleReproductive TEXT NOT NULL DEFAULT '{}',
        mentalEmotional TEXT NOT NULL DEFAULT '{}',
        dreamsSleep TEXT NOT NULL DEFAULT '{}',
        sexualHistory TEXT NOT NULL DEFAULT '{}',
        medicalHistory TEXT NOT NULL DEFAULT '{}',
        physicalExamination TEXT NOT NULL DEFAULT '{}',
        investigations TEXT NOT NULL DEFAULT '{}',
        peculiarSymptoms TEXT NOT NULL DEFAULT '',
        prescriptionNotes TEXT NOT NULL DEFAULT '{}',
        repertorizationNotes TEXT NOT NULL DEFAULT '',
        miasmaticTendency TEXT NOT NULL DEFAULT '',
        suggestedRemedies TEXT NOT NULL DEFAULT '',
        followUp TEXT NOT NULL DEFAULT '{}',
        additionalNotes TEXT NOT NULL DEFAULT '',
        caseSheetCategory TEXT NOT NULL DEFAULT 'general',
        childhoodHistory TEXT NOT NULL DEFAULT '{}',
        childrenCaseSheet TEXT NOT NULL DEFAULT '{}',
        femaleEndocrine TEXT NOT NULL DEFAULT '{}',
        acuteSheet TEXT NOT NULL DEFAULT '{}',
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced',
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _homeopathyCaseSheetsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'caseDate': 'caseDate INTEGER NOT NULL DEFAULT 0',
    'caseType': "caseType TEXT NOT NULL DEFAULT 'chronic'",
    'isCompleted': 'isCompleted INTEGER NOT NULL DEFAULT 0',
    'chiefProblem': "chiefProblem TEXT NOT NULL DEFAULT ''",
    'priority': "priority TEXT NOT NULL DEFAULT 'normal'",
    'consultationReason': "consultationReason TEXT NOT NULL DEFAULT ''",
    'referralSource': "referralSource TEXT NOT NULL DEFAULT ''",
    'priorHomeopathyExperience':
        "priorHomeopathyExperience TEXT NOT NULL DEFAULT ''",
    'patientPerceivedCause': "patientPerceivedCause TEXT NOT NULL DEFAULT ''",
    'overview': "overview TEXT NOT NULL DEFAULT '{}'",
    'chiefComplaint': "chiefComplaint TEXT NOT NULL DEFAULT '{}'",
    'modalities': "modalities TEXT NOT NULL DEFAULT '{}'",
    'generalSymptoms': "generalSymptoms TEXT NOT NULL DEFAULT '{}'",
    'physicalSymptoms': "physicalSymptoms TEXT NOT NULL DEFAULT '{}'",
    'femaleReproductive': "femaleReproductive TEXT NOT NULL DEFAULT '{}'",
    'mentalEmotional': "mentalEmotional TEXT NOT NULL DEFAULT '{}'",
    'dreamsSleep': "dreamsSleep TEXT NOT NULL DEFAULT '{}'",
    'sexualHistory': "sexualHistory TEXT NOT NULL DEFAULT '{}'",
    'medicalHistory': "medicalHistory TEXT NOT NULL DEFAULT '{}'",
    'physicalExamination': "physicalExamination TEXT NOT NULL DEFAULT '{}'",
    'investigations': "investigations TEXT NOT NULL DEFAULT '{}'",
    'peculiarSymptoms': "peculiarSymptoms TEXT NOT NULL DEFAULT ''",
    'prescriptionNotes': "prescriptionNotes TEXT NOT NULL DEFAULT '{}'",
    'repertorizationNotes': "repertorizationNotes TEXT NOT NULL DEFAULT ''",
    'miasmaticTendency': "miasmaticTendency TEXT NOT NULL DEFAULT ''",
    'suggestedRemedies': "suggestedRemedies TEXT NOT NULL DEFAULT ''",
    'followUp': "followUp TEXT NOT NULL DEFAULT '{}'",
    'additionalNotes': "additionalNotes TEXT NOT NULL DEFAULT ''",
    'caseSheetCategory': "caseSheetCategory TEXT NOT NULL DEFAULT 'general'",
    'childhoodHistory': "childhoodHistory TEXT NOT NULL DEFAULT '{}'",
    'childrenCaseSheet': "childrenCaseSheet TEXT NOT NULL DEFAULT '{}'",
    'femaleEndocrine': "femaleEndocrine TEXT NOT NULL DEFAULT '{}'",
    'acuteSheet': "acuteSheet TEXT NOT NULL DEFAULT '{}'",
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
  };

  Future<void> _createDentalProcedureCatalogTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dental_procedure_catalog (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        code TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'general',
        defaultPrice REAL,
        defaultDurationMinutes INTEGER,
        requiresToothSelection INTEGER NOT NULL DEFAULT 1,
        isActive INTEGER NOT NULL DEFAULT 1,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _dentalProcedureCatalogColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'code': "code TEXT NOT NULL DEFAULT ''",
    'name': "name TEXT NOT NULL DEFAULT ''",
    'category': "category TEXT NOT NULL DEFAULT 'general'",
    'defaultPrice': 'defaultPrice REAL',
    'defaultDurationMinutes': 'defaultDurationMinutes INTEGER',
    'requiresToothSelection':
        'requiresToothSelection INTEGER NOT NULL DEFAULT 1',
    'isActive': 'isActive INTEGER NOT NULL DEFAULT 1',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createToothChartEntriesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tooth_chart_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        toothNumber TEXT NOT NULL DEFAULT '',
        notationSystem TEXT NOT NULL DEFAULT 'fdi',
        surface TEXT,
        condition TEXT,
        treatment TEXT,
        procedureLogId TEXT,
        visitId TEXT,
        baseEntryId TEXT,
        notes TEXT NOT NULL DEFAULT '',
        recordedAt INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _toothChartEntriesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'toothNumber': "toothNumber TEXT NOT NULL DEFAULT ''",
    'notationSystem': "notationSystem TEXT NOT NULL DEFAULT 'fdi'",
    'surface': 'surface TEXT',
    'condition': 'condition TEXT',
    'treatment': 'treatment TEXT',
    'procedureLogId': 'procedureLogId TEXT',
    'visitId': 'visitId TEXT',
    'baseEntryId': 'baseEntryId TEXT',
    'notes': "notes TEXT NOT NULL DEFAULT ''",
    'recordedAt': 'recordedAt INTEGER NOT NULL DEFAULT 0',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createProcedureLogEntriesTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS procedure_log_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        visitId TEXT,
        procedureCatalogId TEXT,
        procedureName TEXT NOT NULL DEFAULT '',
        toothNumbers TEXT NOT NULL DEFAULT '[]',
        notationSystem TEXT NOT NULL DEFAULT 'fdi',
        status TEXT NOT NULL DEFAULT 'completed',
        notes TEXT NOT NULL DEFAULT '',
        materials TEXT,
        performedAt INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _procedureLogEntriesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'visitId': 'visitId TEXT',
    'procedureCatalogId': 'procedureCatalogId TEXT',
    'procedureName': "procedureName TEXT NOT NULL DEFAULT ''",
    'toothNumbers': "toothNumbers TEXT NOT NULL DEFAULT '[]'",
    'notationSystem': "notationSystem TEXT NOT NULL DEFAULT 'fdi'",
    'status': "status TEXT NOT NULL DEFAULT 'completed'",
    'notes': "notes TEXT NOT NULL DEFAULT ''",
    'materials': 'materials TEXT',
    'performedAt': 'performedAt INTEGER NOT NULL DEFAULT 0',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  /// Oral & Maxillofacial Radiology records (studies, reports, referrers,
  /// templates, settings) as JSON documents by kind. Image files live on
  /// disk in the app's support folder, never in the database.
  /// Dental clinical records (perio exams, endo notes, consents, recalls,
  /// pain scores...) as JSON documents by kind.
  Future<void> _createDentalRecordsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dental_records (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL,
        data TEXT NOT NULL DEFAULT '{}',
        recordedAt INTEGER NOT NULL,
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dental_records_kind '
      'ON dental_records (doctorId, kind, patientId, isDeleted)',
    );
  }

  static const Map<String, String> _dentalRecordsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'kind': "kind TEXT NOT NULL DEFAULT ''",
    'data': "data TEXT NOT NULL DEFAULT '{}'",
    'recordedAt': 'recordedAt INTEGER NOT NULL DEFAULT 0',
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'pending'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createRadiologyDocsTable(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS radiology_docs (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL,
        patientId TEXT NOT NULL DEFAULT '',
        data TEXT NOT NULL DEFAULT '{}',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_radiology_docs_kind '
      'ON radiology_docs (doctorId, kind, isDeleted)',
    );
  }

  static const Map<String, String> _radiologyDocsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'kind': "kind TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'data': "data TEXT NOT NULL DEFAULT '{}'",
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'pending'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  /// The Files screen: patient files and the folders people keep them in
  /// (see lib/features/files). `visibleTo` is a JSON list of person ids.
  Future<void> _createPatientFilesTables(LocalDatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS patient_files (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        ownerUid TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL,
        folderId TEXT NOT NULL DEFAULT '',
        rootId TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        contentType TEXT NOT NULL DEFAULT '',
        sizeBytes INTEGER NOT NULL DEFAULT 0,
        visibleTo TEXT NOT NULL DEFAULT '[]',
        localPath TEXT NOT NULL DEFAULT '',
        storagePath TEXT NOT NULL DEFAULT '',
        cloudStatus TEXT NOT NULL DEFAULT '',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        thumb TEXT NOT NULL DEFAULT '',
        viewPath TEXT NOT NULL DEFAULT '',
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        lastSyncedAt INTEGER,
        sha256 TEXT NOT NULL DEFAULT '',
        receivedFromUid TEXT NOT NULL DEFAULT '',
        receivedFromName TEXT NOT NULL DEFAULT '',
        teeth TEXT NOT NULL DEFAULT '[]',
        note TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS file_folders (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        ownerUid TEXT NOT NULL DEFAULT '',
        parentId TEXT NOT NULL DEFAULT '',
        rootId TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL DEFAULT '',
        sharing TEXT NOT NULL DEFAULT 'private',
        visibleTo TEXT NOT NULL DEFAULT '[]',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'pending'
          CHECK (syncStatus IN ('synced', 'pending')),
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _patientFilesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'ownerUid': "ownerUid TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'folderId': "folderId TEXT NOT NULL DEFAULT ''",
    'rootId': "rootId TEXT NOT NULL DEFAULT ''",
    'name': "name TEXT NOT NULL DEFAULT ''",
    'contentType': "contentType TEXT NOT NULL DEFAULT ''",
    'sizeBytes': 'sizeBytes INTEGER NOT NULL DEFAULT 0',
    'visibleTo': "visibleTo TEXT NOT NULL DEFAULT '[]'",
    'localPath': "localPath TEXT NOT NULL DEFAULT ''",
    'storagePath': "storagePath TEXT NOT NULL DEFAULT ''",
    'cloudStatus': "cloudStatus TEXT NOT NULL DEFAULT ''",
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'thumb': "thumb TEXT NOT NULL DEFAULT ''",
    'viewPath': "viewPath TEXT NOT NULL DEFAULT ''",
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'pending'",
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'sha256': "sha256 TEXT NOT NULL DEFAULT ''",
    'receivedFromUid': "receivedFromUid TEXT NOT NULL DEFAULT ''",
    'receivedFromName': "receivedFromName TEXT NOT NULL DEFAULT ''",
    'teeth': "teeth TEXT NOT NULL DEFAULT '[]'",
    'note': "note TEXT NOT NULL DEFAULT ''",
  };

  static const Map<String, String> _fileFoldersColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'ownerUid': "ownerUid TEXT NOT NULL DEFAULT ''",
    'parentId': "parentId TEXT NOT NULL DEFAULT ''",
    'rootId': "rootId TEXT NOT NULL DEFAULT ''",
    'name': "name TEXT NOT NULL DEFAULT ''",
    'sharing': "sharing TEXT NOT NULL DEFAULT 'private'",
    'visibleTo': "visibleTo TEXT NOT NULL DEFAULT '[]'",
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'pending'",
    'lastSyncedAt': 'lastSyncedAt INTEGER',
  };

  Future<void> _createSterilizationLogEntriesTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sterilization_log_entries (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        cycleDate INTEGER NOT NULL,
        operatorName TEXT NOT NULL DEFAULT '',
        loadDescription TEXT NOT NULL DEFAULT '',
        result TEXT NOT NULL DEFAULT 'pass',
        notes TEXT NOT NULL DEFAULT '',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        autoclaveName TEXT NOT NULL DEFAULT '',
        cycleNumber INTEGER NOT NULL DEFAULT 0,
        program TEXT NOT NULL DEFAULT '',
        temperatureC INTEGER,
        pressureKpa INTEGER,
        holdMinutes INTEGER,
        chemicalIndicator TEXT NOT NULL DEFAULT 'not_used',
        biologicalIndicator TEXT NOT NULL DEFAULT 'not_used',
        overrideReason TEXT NOT NULL DEFAULT '',
        createdBy TEXT NOT NULL DEFAULT '',
        editedAt INTEGER,
        editedBy TEXT NOT NULL DEFAULT '',
        correctionNote TEXT NOT NULL DEFAULT '',
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _sterilizationLogEntriesColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'cycleDate': 'cycleDate INTEGER NOT NULL DEFAULT 0',
    'operatorName': "operatorName TEXT NOT NULL DEFAULT ''",
    'loadDescription': "loadDescription TEXT NOT NULL DEFAULT ''",
    'result': "result TEXT NOT NULL DEFAULT 'pass'",
    'notes': "notes TEXT NOT NULL DEFAULT ''",
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'autoclaveName': "autoclaveName TEXT NOT NULL DEFAULT ''",
    'cycleNumber': 'cycleNumber INTEGER NOT NULL DEFAULT 0',
    'program': "program TEXT NOT NULL DEFAULT ''",
    'temperatureC': 'temperatureC INTEGER',
    'pressureKpa': 'pressureKpa INTEGER',
    'holdMinutes': 'holdMinutes INTEGER',
    'chemicalIndicator': "chemicalIndicator TEXT NOT NULL DEFAULT 'not_used'",
    'biologicalIndicator':
        "biologicalIndicator TEXT NOT NULL DEFAULT 'not_used'",
    'overrideReason': "overrideReason TEXT NOT NULL DEFAULT ''",
    'createdBy': "createdBy TEXT NOT NULL DEFAULT ''",
    'editedAt': 'editedAt INTEGER',
    'editedBy': "editedBy TEXT NOT NULL DEFAULT ''",
    'correctionNote': "correctionNote TEXT NOT NULL DEFAULT ''",
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  Future<void> _createTreatmentPlanLineItemsTable(
    LocalDatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS treatment_plan_line_items (
        id TEXT PRIMARY KEY,
        doctorId TEXT NOT NULL DEFAULT '',
        patientId TEXT NOT NULL DEFAULT '',
        treatmentPlanId TEXT NOT NULL DEFAULT '',
        procedureCatalogId TEXT,
        procedureName TEXT NOT NULL DEFAULT '',
        toothNumbers TEXT NOT NULL DEFAULT '[]',
        estimatedPrice REAL NOT NULL DEFAULT 0,
        sequence INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'proposed',
        isDeleted INTEGER NOT NULL DEFAULT 0,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        syncStatus TEXT NOT NULL DEFAULT 'synced'
          CHECK (syncStatus IN ('synced', 'pending')),
        pendingDelete INTEGER NOT NULL DEFAULT 0,
        lastSyncedAt INTEGER
      )
    ''');
  }

  static const Map<String, String> _treatmentPlanLineItemsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'treatmentPlanId': "treatmentPlanId TEXT NOT NULL DEFAULT ''",
    'procedureCatalogId': 'procedureCatalogId TEXT',
    'procedureName': "procedureName TEXT NOT NULL DEFAULT ''",
    'toothNumbers': "toothNumbers TEXT NOT NULL DEFAULT '[]'",
    'estimatedPrice': 'estimatedPrice REAL NOT NULL DEFAULT 0',
    'sequence': 'sequence INTEGER NOT NULL DEFAULT 0',
    'status': "status TEXT NOT NULL DEFAULT 'proposed'",
    'isDeleted': 'isDeleted INTEGER NOT NULL DEFAULT 0',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
    'syncStatus': "syncStatus TEXT NOT NULL DEFAULT 'synced'",
    'pendingDelete': 'pendingDelete INTEGER NOT NULL DEFAULT 0',
    'lastSyncedAt': 'lastSyncedAt INTEGER',
    'remoteGone': 'remoteGone INTEGER NOT NULL DEFAULT 0',
    'remoteUpdatedAt': 'remoteUpdatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _pendingUploadsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': 'patientId TEXT',
    'kind': "kind TEXT NOT NULL DEFAULT ''",
    'localPath': "localPath TEXT NOT NULL DEFAULT ''",
    'contentType': "contentType TEXT NOT NULL DEFAULT ''",
    'compress': 'compress INTEGER NOT NULL DEFAULT 0',
    'linkCollection': 'linkCollection TEXT',
    'linkDocId': 'linkDocId TEXT',
    'linkField': 'linkField TEXT',
    'linkHandler': 'linkHandler TEXT',
    'linkArgs': 'linkArgs TEXT',
    'replacePath': 'replacePath TEXT',
    'deleteLocalAfter': 'deleteLocalAfter INTEGER NOT NULL DEFAULT 0',
    'status': "status TEXT NOT NULL DEFAULT 'pending'",
    'attempts': 'attempts INTEGER NOT NULL DEFAULT 0',
    'lastError': 'lastError TEXT',
    'resultPath': 'resultPath TEXT',
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
  };

  static const Map<String, String> _generatedDocumentsColumns = {
    'id': 'id TEXT PRIMARY KEY',
    'doctorId': "doctorId TEXT NOT NULL DEFAULT ''",
    'patientId': "patientId TEXT NOT NULL DEFAULT ''",
    'type': "type TEXT NOT NULL DEFAULT ''",
    'documentNumber': "documentNumber TEXT NOT NULL DEFAULT ''",
    'storagePath': "storagePath TEXT NOT NULL DEFAULT ''",
    'createdAt': 'createdAt INTEGER NOT NULL DEFAULT 0',
    'updatedAt': 'updatedAt INTEGER NOT NULL DEFAULT 0',
  };
}

part of 'local_database_service.dart';

final FlutterSecureStorage _secureStorage = kIsWeb
    ? const FlutterSecureStorage()
    : const FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true),
      );
const String _dbPassphraseKey = 'crudoc_local_db_passphrase';

/// The passphrase read or created once per process, so parallel first
/// opens can't each create (and save) a different one.
Future<String>? _passphrase;

/// Set once, the first time a Windows database is opened in this process.
/// `sqfliteFfiInit()` just points `sqflite_common_ffi` at its `sqlite3`
/// loader — safe to call more than once, but there's no reason to redo it
/// on every doctor switch.
bool _windowsFfiInitialized = false;

/// How many `.bak-<millis>` copies of one database file are kept.
const int _backupsKept = 2;

const List<String> _sqliteCompanions = ['-wal', '-shm', '-journal'];

bool _isRecoverableOpenError(Object error) {
  final message = error.toString().toLowerCase();
  return message.contains('file is not a database') ||
      message.contains('not a database') ||
      message.contains('unable to determine format version') ||
      message.contains('hmac');
}

Future<void> _setAsideUnreadableDatabase(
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

extension _LocalDatabaseOpen on LocalDatabaseService {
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
      if (!_isRecoverableOpenError(error)) {
        rethrow;
      }
      // Set the unreadable file aside (never delete it); if that fails the
      // error surfaces and nothing is lost.
      await _setAsideUnreadableDatabase(dbPath);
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
      if (!_isRecoverableOpenError(error)) {
        rethrow;
      }
      // Set the unreadable file aside (never delete it); if that fails the
      // error surfaces and nothing is lost.
      await _setAsideUnreadableDatabase(dbPath);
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

  Future<bool> _hasPassphraseStored() async {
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
      return await dir.list().any(
        (e) => LocalDatabaseService.isRecordsFileName(p.basename(e.path)),
      );
    } catch (_) {
      return false;
    }
  }
}

import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';

/// The sync decisions behind four data-loss bugs: a failed upload freezing
/// the download, a skewed clock hiding other devices' edits, a database
/// deleted instead of set aside, and stock overwritten across devices.
void main() {
  group('syncPass (a failed upload must not freeze the download)', () {
    test('still downloads when the upload throws', () async {
      var downloaded = false;
      await FirestoreSyncService.syncPass(
        () async => throw StateError('poison row'),
        () async => downloaded = true,
      );
      expect(downloaded, isTrue);
    });

    test('a failed download does not throw out of the pass', () async {
      var uploaded = false;
      await FirestoreSyncService.syncPass(() async => uploaded = true, () async {
        throw StateError('offline');
      });
      expect(uploaded, isTrue);
    });
  });

  group('remoteMayReplace (clock skew)', () {
    // The device clock runs a day ahead, so the row's own updatedAt is far
    // later than anything the server stamps.
    final skewed = DateTime(2030).millisecondsSinceEpoch;
    final serverV1 = DateTime(2026, 5, 1).millisecondsSinceEpoch;
    final serverV2 = DateTime(2026, 5, 2).millisecondsSinceEpoch;

    Map<String, Object?> synced({int seen = 0, String status = 'synced'}) => {
      'syncStatus': status,
      'updatedAt': skewed,
      'remoteUpdatedAt': seen,
      'remoteGone': 0,
    };

    test('takes a newer server version although the local clock is ahead', () {
      expect(
        FirestoreSyncService.remoteMayReplace(
          'patients',
          synced(seen: serverV1),
          Timestamp.fromMillisecondsSinceEpoch(serverV2),
        ),
        isTrue,
      );
    });

    test('takes a differing version when no server version is recorded', () {
      expect(
        FirestoreSyncService.remoteMayReplace(
          'patients',
          synced(),
          Timestamp.fromMillisecondsSinceEpoch(serverV1),
        ),
        isTrue,
      );
    });

    test('skips the version already applied, and an older one', () {
      expect(
        FirestoreSyncService.remoteMayReplace(
          'patients',
          synced(seen: serverV2),
          Timestamp.fromMillisecondsSinceEpoch(serverV2),
        ),
        isFalse,
      );
      expect(
        FirestoreSyncService.remoteMayReplace(
          'patients',
          synced(seen: serverV2),
          Timestamp.fromMillisecondsSinceEpoch(serverV1),
        ),
        isFalse,
      );
    });

    test('a rewrite re-applies the version already held', () {
      expect(
        FirestoreSyncService.remoteMayReplace(
          'patients',
          synced(seen: serverV2),
          Timestamp.fromMillisecondsSinceEpoch(serverV2),
          rewrite: true,
        ),
        isTrue,
      );
    });

    test('a row with local changes waiting is never replaced', () {
      expect(
        FirestoreSyncService.remoteMayReplace(
          'patients',
          synced(seen: serverV1, status: 'pending'),
          Timestamp.fromMillisecondsSinceEpoch(serverV2),
        ),
        isFalse,
      );
    });
  });

  group('database open recovery', () {
    test('only an unreadable file is recoverable, not a failed open', () {
      for (final unreadable in [
        'file is not a database (code 26)',
        'hmac check failed',
        'unable to determine format version',
      ]) {
        expect(LocalDatabaseService.isRecoverableOpenError(unreadable), isTrue);
      }
      // Disk full, file locked: the data may be fine, so it must not be
      // set aside; the error reaches the user instead.
      expect(
        LocalDatabaseService.isRecoverableOpenError(
          'open_failed /data/crudoc_x.db',
        ),
        isFalse,
      );
      expect(
        LocalDatabaseService.isRecoverableOpenError('database is locked'),
        isFalse,
      );
    });

    test('sets the file aside instead of deleting it, keeping two', () async {
      final dir = await Directory.systemTemp.createTemp('crudoc_bak_test');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}crudoc_u.db';

      for (var i = 1; i <= 3; i++) {
        await File(path).writeAsString('data $i');
        await File('$path-wal').writeAsString('wal $i');
        await LocalDatabaseService.setAsideUnreadableDatabase(
          path,
          now: DateTime.fromMillisecondsSinceEpoch(i * 1000),
        );
        expect(File(path).existsSync(), isFalse, reason: 'moved, not copied');
        expect(File('$path-wal').existsSync(), isFalse);
      }

      final names = dir.listSync().map((e) => e.uri.pathSegments.last).toList()
        ..sort();
      expect(names, [
        'crudoc_u.db.bak-2000',
        'crudoc_u.db.bak-2000-wal',
        'crudoc_u.db.bak-3000',
        'crudoc_u.db.bak-3000-wal',
      ]);
      expect(await File('$path.bak-3000').readAsString(), 'data 3');
    });
  });

  group('stockUploadDelta (two devices dispensing)', () {
    test('sends only the change since the server last held the stock', () {
      expect(
        FirestoreSyncService.stockUploadDelta({
          'currentStock': 7,
          'syncedStock': 10,
        }),
        -3,
      );
    });

    test('is null, so the stock is set outright, when unknown', () {
      expect(
        FirestoreSyncService.stockUploadDelta({'currentStock': 7}),
        isNull,
      );
    });
  });
}

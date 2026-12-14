import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/core/services/field_cipher.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';

/// Repairs rows on this device that hold ciphertext ("enc:v1:...") where
/// readable text belongs. That happens when a sync ran before the clinic key
/// was right, and the unreadable text was saved as if it were the value. Once
/// the key is loaded, each such value is decrypted in place. Values that still
/// will not decrypt are left alone, and sync status and timestamps are never
/// touched, so nothing is re-uploaded.
class CipherHeal {
  CipherHeal._();

  static const _columns = <String, List<String>>{
    'patients': [
      'firstName',
      'lastName',
      'phone',
      'diagnosis',
      'notes',
      'oldId',
      'address',
      'abhaNumber',
      'abhaAddress',
      'aadhaarLast4',
    ],
    'visits': ['address', 'therapistNotes'],
  };

  /// Returns how many values were repaired.
  static Future<int> run() async {
    if (!FieldCipher.isReady) return 0;
    var fixed = 0;
    try {
      final db = await LocalDatabaseService.instance.database;
      for (final entry in _columns.entries) {
        for (final column in entry.value) {
          final rows = await db.query(
            entry.key,
            columns: ['id', column],
            where: "$column LIKE 'enc:v1:%'",
          );
          for (final row in rows) {
            final raw = row[column] as String?;
            final plain = FieldCipher.decrypt(raw);
            if (plain.isEmpty || plain == raw || plain.startsWith('enc:v1:')) {
              continue;
            }
            await db.update(
              entry.key,
              {column: plain},
              where: 'id = ?',
              whereArgs: [row['id']],
            );
            fixed++;
          }
        }
      }
    } catch (e) {
      debugPrint('[CipherHeal] could not repair readable text: $e');
    }
    if (fixed > 0) debugPrint('[CipherHeal] repaired $fixed values');
    return fixed;
  }
}

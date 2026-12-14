import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:path_provider/path_provider.dart';

/// Pictures of the doctor's own payment QR codes, kept on this device.
abstract final class OwnQrStore {
  static const int max = 3;

  static Future<Directory> _dir() async {
    final root = await getApplicationSupportDirectory();
    final uid = FirebaseAuth.instance.currentUser?.uid ?? 'local';
    return Directory('${root.path}/own_qr/$uid').create(recursive: true);
  }

  /// Oldest first.
  static Future<List<File>> load() async {
    final files = (await _dir()).listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  static Future<void> add(String sourcePath) async {
    if ((await load()).length >= max) return;
    final dir = await _dir();
    final name = DateTime.now().millisecondsSinceEpoch;
    await File(sourcePath).copy('${dir.path}/$name.img');
  }

  static Future<void> remove(File file) async {
    if (await file.exists()) await file.delete();
  }
}

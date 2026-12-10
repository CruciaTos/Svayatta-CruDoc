import 'dart:io';

import 'package:flutter/foundation.dart';

/// Reads a developer setting the same way the Gemini client does: the
/// process environment, then `.env.local` in the working directory, in
/// `CruDoc/`, or next to the executable (standalone builds). Empty on the
/// web, which has neither, and when the setting isn't there.
///
/// For values a build can also take as `--dart-define`; check that first,
/// since `String.fromEnvironment` needs a constant name.
abstract final class LocalEnv {
  static String read(String key) {
    if (kIsWeb) return '';
    try {
      final value = Platform.environment[key];
      if (value != null && value.trim().isNotEmpty) return value.trim();
    } catch (_) {}
    final files = [
      File('.env.local'),
      File('CruDoc${Platform.pathSeparator}.env.local'),
      if (_exeDir != null) File('$_exeDir${Platform.pathSeparator}.env.local'),
    ];
    for (final file in files) {
      final value = _fromFile(file, key);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String? get _exeDir {
    try {
      return File(Platform.resolvedExecutable).parent.path;
    } catch (_) {
      return null;
    }
  }

  static String _fromFile(File file, String key) {
    try {
      if (!file.existsSync()) return '';
      for (final line in file.readAsLinesSync()) {
        final i = line.indexOf('=');
        if (line.trim().startsWith('#') || i <= 0) continue;
        if (line.substring(0, i).trim() == key) {
          return line.substring(i + 1).trim().replaceAll(RegExp(r'''^["']|["']$'''), '');
        }
      }
    } catch (_) {}
    return '';
  }
}

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// A folder that looks like a scanner or X-ray program saves into it.
typedef FoundFolder = ({String path, int count, DateTime newest});

const _maxDepth = 7;
const _maxShown = 6;

// No .obj, .jpg or .pdf: too common elsewhere to mean a scanner.
const _hitExt = {'.stl', '.ply', '.dcm', '.dicom'};

bool _skipName(String name) {
  final n = name.toLowerCase();
  return n.startsWith('.') ||
      n.startsWith(r'$') ||
      n.startsWith('program files') ||
      const {
        'windows',
        'system volume information',
        'appdata',
        'node_modules',
        'build',
      }.contains(n);
}

typedef _Search = ({
  List<String> roots,
  List<String> skip,
  List<String> added,
  List<String> never,
  Duration limit,
});

typedef _Hits = ({int count, int newest});

/// A read-only look over drives for folders with scans in them. It runs in
/// its own isolate, so it can be stopped when the window closes.
class FolderSearch {
  /// [skip] and [added] are not looked into. [never] are folders too broad
  /// to suggest, such as the user's home; drive roots are always among them.
  FolderSearch({
    required List<String> roots,
    List<String> skip = const [],
    List<String> added = const [],
    List<String> never = const [],
    Duration limit = const Duration(seconds: 60),
  }) {
    // A drive that hangs on a read never reaches the walk's own time check.
    _backstop = Timer(limit + const Duration(seconds: 10), cancel);
    _run((roots: roots, skip: skip, added: added, never: never, limit: limit));
  }

  final _result = Completer<List<FoundFolder>>();
  final _port = ReceivePort();
  late final Timer _backstop;
  Isolate? _isolate;

  /// Empty when nothing was found or the search was stopped.
  Future<List<FoundFolder>> get result => _result.future;

  Future<void> _run(_Search search) async {
    _port.listen((message) {
      _finish(message is List<FoundFolder> ? message : const []);
    });
    try {
      final isolate = await Isolate.spawn(
        _entry,
        (_port.sendPort, search),
        onError: _port.sendPort,
        onExit: _port.sendPort,
      );
      if (_result.isCompleted) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } catch (_) {
      _finish(const []);
    }
  }

  void _finish(List<FoundFolder> found) {
    if (_result.isCompleted) return;
    _backstop.cancel();
    _port.close();
    _result.complete(found);
  }

  void cancel() {
    _isolate?.kill(priority: Isolate.immediate);
    _finish(const []);
  }
}

void _entry((SendPort, _Search) message) {
  final (port, search) = message;
  Isolate.exit(port, _suggest(_walk(search), search));
}

/// Folders with scans directly inside them. Level by level, so what is near
/// the top of a drive is found even when time runs out.
Map<String, _Hits> _walk(_Search search) {
  final time = Stopwatch()..start();
  final skip = {
    for (final s in [...search.skip, ...search.added]) p.canonicalize(s),
  };
  final hits = <String, _Hits>{};
  final queue = Queue<(String, int)>.of([for (final r in search.roots) (r, 0)]);
  while (queue.isNotEmpty && time.elapsed < search.limit) {
    final (dir, depth) = queue.removeFirst();
    if (skip.contains(p.canonicalize(dir))) continue;
    var count = 0;
    var newest = 0;
    var opened = 0;
    try {
      // Links are listed as links, so neither branch follows them.
      for (final e in Directory(dir).listSync(followLinks: false)) {
        final name = p.basename(e.path);
        if (e is Directory) {
          if (depth < _maxDepth && !_skipName(name)) {
            queue.add((e.path, depth + 1));
          }
          continue;
        }
        if (e is! File || name.startsWith('.') || name.startsWith('~')) {
          continue;
        }
        final ext = p.extension(name).toLowerCase();
        var hit = _hitExt.contains(ext);
        if (ext.isEmpty && opened < 3 && name.toUpperCase() != 'DICOMDIR') {
          opened++;
          hit = _isDicom(e);
        }
        if (!hit) continue;
        final modified = e.statSync().modified.millisecondsSinceEpoch;
        count++;
        if (modified > newest) newest = modified;
      }
    } on FileSystemException {
      // Not ours to read.
    }
    if (count > 0) hits[dir] = (count: count, newest: newest);
  }
  return hits;
}

bool _isDicom(File f) {
  RandomAccessFile? raf;
  try {
    raf = f.openSync();
    raf.setPositionSync(128);
    return String.fromCharCodes(raf.readSync(4)) == 'DICM';
  } on FileSystemException {
    return false;
  } finally {
    raf?.closeSync();
  }
}

/// Programs keep a sub-folder per patient, so the folder above two or more
/// of them is the one to watch.
List<FoundFolder> _suggest(Map<String, _Hits> hits, _Search search) {
  final never = {for (final n in search.never) p.canonicalize(n)};
  bool allowed(String dir) =>
      p.dirname(dir) != dir &&
      !never.contains(p.canonicalize(dir)) &&
      // add() would refuse a folder around one already added.
      !search.added.any((a) => p.equals(a, dir) || p.isWithin(dir, a));

  final children = <String, Set<String>>{};
  for (final hit in hits.keys) {
    for (var c = hit; p.dirname(c) != c; c = p.dirname(c)) {
      (children[p.dirname(c)] ??= {}).add(c);
    }
  }
  bool parentOfMany(String dir) =>
      (children[dir]?.length ?? 0) >= 2 && allowed(dir);

  final targets = <String>{};
  for (final hit in hits.keys) {
    var target = hit;
    // Up to two levels: a patient folder, then a case folder inside it.
    final parent = p.dirname(hit);
    for (final up in [parent, p.dirname(parent)]) {
      if (parentOfMany(up)) {
        target = up;
        break;
      }
    }
    if (target != hit) {
      while (parentOfMany(p.dirname(target))) {
        target = p.dirname(target);
      }
    }
    if (allowed(target)) targets.add(target);
  }

  final found = <FoundFolder>[];
  for (final t in targets) {
    if (targets.any((other) => p.isWithin(other, t))) continue;
    var count = 0;
    var newest = 0;
    for (final h in hits.entries) {
      if (!p.equals(t, h.key) && !p.isWithin(t, h.key)) continue;
      count += h.value.count;
      if (h.value.newest > newest) newest = h.value.newest;
    }
    found.add((
      path: t,
      count: count,
      newest: DateTime.fromMillisecondsSinceEpoch(newest),
    ));
  }
  found.sort((a, b) => b.newest.compareTo(a.newest));
  return found.take(_maxShown).toList();
}

/// This computer's own drives. Network drives are left out: slow, and often
/// another computer's files.
Future<List<String>> localDrives() async {
  if (!Platform.isWindows) {
    return [?Platform.environment['HOME']];
  }
  try {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      '[IO.DriveInfo]::GetDrives() | Where-Object { '
          "(\$_.DriveType -eq 'Fixed' -or \$_.DriveType -eq 'Removable') "
          r'-and $_.IsReady } | ForEach-Object { $_.Name }',
    ]).timeout(const Duration(seconds: 15));
    final drives = [
      for (final line in '${result.stdout}'.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    if (drives.isNotEmpty) return drives;
  } catch (_) {
    // Fall back to the system drive.
  }
  return ['${Platform.environment['SystemDrive'] ?? 'C:'}\\'];
}

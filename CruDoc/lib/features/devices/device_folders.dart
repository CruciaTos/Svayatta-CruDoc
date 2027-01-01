import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/devices/twain_helper.dart';

/// Mouth scanners and X-ray programs save to a folder on a computer, so
/// phones have nothing to watch.
bool get devicesSupported =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// The built-in folder the X-ray sensor window saves its pictures to.
const kCapturesFolderId = 'captures';

/// A folder a scanner or X-ray program saves into. The path belongs to this
/// computer, so it is never synced.
class DeviceFolder {
  const DeviceFolder({
    required this.id,
    required this.name,
    required this.path,
  });

  final String id;
  final String name;
  final String path;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'path': path};

  factory DeviceFolder.fromJson(Map<String, dynamic> j) => DeviceFolder(
    id: j['id'] as String,
    name: j['name'] as String,
    path: j['path'] as String,
  );
}

enum DeviceFileKind { scan3d, xray, report }

class DeviceFile {
  const DeviceFile({
    required this.path,
    required this.folderId,
    required this.folderName,
    required this.kind,
    required this.size,
    required this.modified,
    required this.relative,
  });

  final String path;
  final String folderId;
  final String folderName;
  final DeviceFileKind kind;
  final int size;
  final DateTime modified;

  /// Path inside the folder: scanner programs often put the patient's name in
  /// the sub-folder.
  final String relative;

  String get key => '$relative|$size|${modified.millisecondsSinceEpoch}';
}

class DeviceFoldersState {
  const DeviceFoldersState({
    this.folders = const [],
    this.errors = const {},
    this.pending = const [],
    this.ready = false,
  });

  final List<DeviceFolder> folders;

  /// By folder id.
  final Map<String, String> errors;

  /// Newest first.
  final List<DeviceFile> pending;
  final bool ready;
}

// ============================================================ listing

typedef _Entry = ({
  String path,
  String relative,
  DeviceFileKind kind,
  int size,
  int modified,
});

typedef _Listing = ({List<_Entry> files, bool complete});

const _scanExt = {'.stl', '.ply', '.obj'};
const _xrayExt = {
  '.dcm',
  '.dicom',
  '.jpg',
  '.jpeg',
  '.png',
  '.tif',
  '.tiff',
  '.bmp',
};

DeviceFileKind? _kindOf(File f, String name) {
  if (name.startsWith('.') || name.startsWith('~')) return null;
  // The index of a patient CD carries the DICOM mark but holds no picture.
  if (name.toUpperCase() == 'DICOMDIR') return null;
  final ext = p.extension(name).toLowerCase();
  if (_scanExt.contains(ext)) return DeviceFileKind.scan3d;
  if (ext == '.pdf') return DeviceFileKind.report;
  if (_xrayExt.contains(ext)) return DeviceFileKind.xray;
  if (ext.isNotEmpty) return null;
  RandomAccessFile? raf;
  try {
    raf = f.openSync();
    raf.setPositionSync(128);
    return String.fromCharCodes(raf.readSync(4)) == 'DICM'
        ? DeviceFileKind.xray
        : null;
  } on FileSystemException {
    return null;
  } finally {
    raf?.closeSync();
  }
}

/// Every file CruDoc takes under [root], or null when [root] can't be reached.
_Listing? _walk(String root, bool capturesOnly) {
  final files = <_Entry>[];
  var complete = true;
  bool visit(Directory dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      return false;
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (e is Directory) {
        if (!capturesOnly && !name.startsWith('.') && !visit(e)) {
          complete = false;
        }
      } else if (e is File) {
        if (capturesOnly && p.extension(name).toLowerCase() != '.png') {
          continue;
        }
        final kind = _kindOf(e, name);
        if (kind == null) continue;
        final stat = e.statSync();
        if (stat.type == FileSystemEntityType.notFound) continue;
        files.add((
          path: e.path,
          relative: p.relative(e.path, from: root),
          kind: kind,
          size: stat.size,
          modified: stat.modified.millisecondsSinceEpoch,
        ));
      }
    }
    return true;
  }

  if (!visit(Directory(root))) return null;
  return (files: files, complete: complete);
}

/// 3Shape saves its own text format under the DICOM extension.
Future<bool> is3ShapeFile(String path) async {
  if (p.extension(path).toLowerCase() != '.dcm') return false;
  RandomAccessFile? raf;
  try {
    raf = await File(path).open();
    var head = await raf.read(132);
    if (head.length == 132 && String.fromCharCodes(head, 128) == 'DICM') {
      return false;
    }
    // A byte order mark may come before the text.
    if (head.length > 3 && head[0] == 0xEF) head = head.sublist(3);
    return head.isNotEmpty && head.first == 0x3C; // <
  } on FileSystemException {
    return false;
  } finally {
    await raf?.close();
  }
}

// Top level, so the closure sent to the isolate carries only its arguments.
Future<_Listing?> _list(String root, {bool capturesOnly = false}) =>
    Isolate.run(() => _walk(root, capturesOnly));

String _keyOf(_Entry e) => '${e.relative}|${e.size}|${e.modified}';

// ============================================================ watching

class _Watched {
  _Watched(this.folder);

  DeviceFolder folder;

  /// Null until loaded; nothing is offered before it is.
  Set<String>? seen;

  /// When each not yet settled key was first met.
  final first = <String, DateTime>{};
  List<_Entry> ready = const [];
  String? error;

  StreamSubscription<FileSystemEvent>? watch;
  Timer? debounce;
  Timer? retry;
  Future<void>? looking;
  bool again = false;
  bool gone = false;
  Future<void> writing = Future.value();

  void stop() {
    gone = true;
    watch?.cancel();
    watch = null;
    debounce?.cancel();
    retry?.cancel();
  }
}

/// The folder logic, free of Flutter plugins so it can be tested with real
/// folders.
class DeviceFolderWatcher {
  DeviceFolderWatcher({
    required this.supportDir,
    required this.capturesDir,
    required this.prefs,
    this.onChanged,
    this.settle = const Duration(seconds: 2),
    this.debounce = const Duration(seconds: 1),
    this.backstop = const Duration(seconds: 60),
  });

  static const prefsKey = 'device_folders';

  /// Raised when a new kind of file is taken.
  static const _seenVersion = 2;

  final Future<Directory> Function() supportDir;
  final Future<Directory> Function() capturesDir;
  final Future<SharedPreferences> Function() prefs;
  final void Function(DeviceFoldersState)? onChanged;
  final Duration settle;
  final Duration debounce;
  final Duration backstop;

  DeviceFoldersState state = const DeviceFoldersState();

  final _user = <_Watched>[];
  _Watched? _captures;
  Directory? _seenDir;
  Timer? _timer;
  bool _held = false;
  bool _ready = false;
  bool _disposed = false;
  Future<void>? _started;

  /// Adding, removing and renaming take turns.
  Future<void> _edits = Future.value();

  Iterable<_Watched> get _all => [..._user, ?_captures];

  Future<void> start() => _started ??= _start();

  Future<void> _start() async {
    try {
      _seenDir = Directory(p.join((await supportDir()).path, 'device_folders'));
      await _seenDir!.create(recursive: true);
      final captures = await capturesDir();
      final saved = (await prefs()).getString(prefsKey);
      if (_disposed) return;
      _captures = _Watched(
        DeviceFolder(
          id: kCapturesFolderId,
          name: 'X-ray sensor',
          path: captures.path,
        ),
      )..seen = <String>{};
      if (saved != null) {
        for (final j in jsonDecode(saved) as List) {
          _user.add(_Watched(DeviceFolder.fromJson(j as Map<String, dynamic>)));
        }
      }
    } catch (e) {
      debugPrint('[DeviceFolders] start: $e');
    }
    if (_disposed) return;
    _ready = true;
    _emit();
    if (_captures == null) return;
    _timer = Timer.periodic(backstop, (_) => unawaited(lookNow()));
    await lookNow();
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    for (final w in _all) {
      w.stop();
    }
    await Future.wait([for (final w in _all) ?w.looking]);
    await Future.wait([for (final w in _all) w.writing]);
  }

  Future<void> lookNow() async {
    await Future.wait([for (final w in _all) _look(w)]);
  }

  void holdCaptures(bool hold) {
    if (_held == hold) return;
    _held = hold;
    _emit();
    final c = _captures;
    if (!hold && c != null) unawaited(_look(c));
  }

  Future<T> _edit<T>(Future<T> Function() body) {
    final done = _edits.then((_) => body());
    _edits = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<String?> add(String path, {String? name}) => _edit(() async {
    await start();
    if (_captures == null) return 'Couldn\'t set up folders on this computer.';
    final full = p.normalize(p.absolute(path));
    // Network shares are fine; a whole drive is not.
    if (full == '/' || RegExp(r'^[A-Za-z]:[\\/]?$').hasMatch(full)) {
      return 'Pick a folder, not a whole drive.';
    }
    if (!await Directory(full).exists()) return 'That folder doesn\'t exist.';
    for (final w in _all) {
      final other = w.folder.path;
      if (p.equals(other, full) ||
          p.isWithin(other, full) ||
          p.isWithin(full, other)) {
        return w.folder.id == kCapturesFolderId
            ? 'That folder is used by CruDoc itself.'
            : 'That folder overlaps "${w.folder.name}", already added.';
      }
    }
    final listing = await _list(full);
    if (listing == null) return 'Can\'t reach that folder.';
    final w = _Watched(
      DeviceFolder(
        id: const Uuid().v4(),
        name: (name?.trim().isNotEmpty ?? false)
            ? name!.trim()
            : p.basename(full),
        path: full,
      ),
    );
    // Saved before watching starts, so years of old scans don't flood in.
    w.seen = {for (final e in listing.files) _keyOf(e)};
    try {
      await _saveSeen(w);
    } catch (e) {
      debugPrint('[DeviceFolders] baseline: $e');
      return 'Couldn\'t add that folder. Try again.';
    }
    if (_disposed) return null;
    _user.add(w);
    await _saveFolders();
    _emit();
    await _look(w);
    return null;
  });

  Future<void> remove(String id) => _edit(() async {
    final i = _user.indexWhere((w) => w.folder.id == id);
    if (i < 0) return;
    final w = _user.removeAt(i)..stop();
    await _saveFolders();
    _emit();
    await w.looking;
    await w.writing;
    try {
      await _seenFile(w).delete();
    } on FileSystemException {
      // Never written.
    }
  });

  Future<void> rename(String id, String name) => _edit(() async {
    if (name.trim().isEmpty) return;
    for (final w in _user) {
      if (w.folder.id == id) {
        w.folder = DeviceFolder(id: id, name: name.trim(), path: w.folder.path);
      }
    }
    await _saveFolders();
    _emit();
  });

  Future<void> markDone(List<DeviceFile> files) async {
    final touched = <_Watched>{};
    for (final f in files) {
      for (final w in _all) {
        if (w.folder.id != f.folderId) continue;
        w.seen?.add(f.key);
        if (w == _captures) {
          try {
            await File(f.path).delete();
          } on FileSystemException catch (e) {
            debugPrint('[DeviceFolders] deleting a capture: $e');
          }
        } else {
          touched.add(w);
        }
      }
    }
    _emit();
    for (final w in touched) {
      await _saveSeen(w);
    }
  }

  Future<void> _saveFolders() async => (await prefs()).setString(
    prefsKey,
    jsonEncode([for (final w in _user) w.folder.toJson()]),
  );

  File _seenFile(_Watched w) =>
      File(p.join(_seenDir!.path, '${w.folder.id}.json'));

  Future<void> _saveSeen(_Watched w) {
    final done = w.writing.then((_) async {
      final file = _seenFile(w);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(
        jsonEncode({'v': _seenVersion, 'seen': w.seen!.toList()}),
        flush: true,
      );
      await temp.rename(file.path);
    });
    w.writing = done.catchError((Object e) {
      debugPrint('[DeviceFolders] saving seen files: $e');
    });
    return done;
  }

  Future<({Set<String> keys, int version})?> _loadSeen(_Watched w) async {
    try {
      final saved = jsonDecode(await _seenFile(w).readAsString());
      // The first version saved a bare list.
      final list = saved is List ? saved : (saved as Map)['seen'] as List;
      return (
        keys: {for (final k in list) k as String},
        version: saved is List ? 1 : (saved as Map)['v'] as int,
      );
    } catch (e) {
      debugPrint('[DeviceFolders] seen files of ${w.folder.name}: $e');
      return null;
    }
  }

  /// One look at a time per folder; a request during a look runs after it.
  Future<void> _look(_Watched w) {
    if (w.looking != null) {
      w.again = true;
      return w.looking!;
    }
    return w.looking = () async {
      try {
        do {
          w.again = false;
          await _lookOnce(w);
        } while (w.again && !w.gone);
      } catch (e) {
        debugPrint('[DeviceFolders] looking in ${w.folder.name}: $e');
      } finally {
        w.looking = null;
      }
    }();
  }

  Future<void> _lookOnce(_Watched w) async {
    if (w.gone) return;
    final builtIn = w == _captures;
    final listing = await _list(w.folder.path, capturesOnly: builtIn);
    if (w.gone) return;
    if (listing == null) {
      // A USB or network drive that went away: nothing is pruned or
      // forgotten, or it would all look new when it comes back.
      w
        ..error = 'Can\'t reach this folder'
        ..ready = const []
        ..first.clear()
        ..watch?.cancel()
        ..watch = null;
      _emit();
      return;
    }
    w.error = null;
    _watch(w);

    if (w.seen == null) {
      final saved = await _loadSeen(w);
      if (saved == null) {
        // The list is lost: start again from what is there now, rather than
        // offering every old scan.
        w.seen = {for (final e in listing.files) _keyOf(e)};
        await _saveSeen(w);
      } else {
        w.seen = saved.keys;
        if (saved.version < _seenVersion) {
          // PDFs weren't taken then, so the old ones are not new.
          w.seen!.addAll([
            for (final e in listing.files)
              if (e.kind == DeviceFileKind.report) _keyOf(e),
          ]);
          await _saveSeen(w);
        }
      }
    }
    final seen = w.seen!;
    final keys = {for (final e in listing.files) _keyOf(e)};
    // An empty listing may be an unplugged drive's empty mount point.
    if (!builtIn && listing.complete && keys.isNotEmpty) {
      final before = seen.length;
      seen.removeWhere((k) => !keys.contains(k));
      if (seen.length != before) await _saveSeen(w);
    }

    // Big scans are written slowly: wait until a file stops changing.
    final now = DateTime.now();
    final ready = <_Entry>[];
    var unsettled = false;
    w.first.removeWhere((k, _) => !keys.contains(k));
    for (final e in listing.files) {
      final key = _keyOf(e);
      if (seen.contains(key)) continue;
      final since = w.first.putIfAbsent(key, () => now);
      if (now.difference(since) >= settle && await _readable(e.path)) {
        ready.add(e);
      } else {
        unsettled = true;
      }
    }
    if (w.gone) return;
    w.ready = ready;
    w.retry?.cancel();
    if (unsettled) w.retry = Timer(settle, () => unawaited(_look(w)));
    _emit();
  }

  static Future<bool> _readable(String path) async {
    try {
      await (await File(path).open()).close();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Network folders drop events and some systems can't watch at all, so the
  /// timed look stays as a backstop and tries the watch again.
  void _watch(_Watched w) {
    if (w.watch != null) return;
    void lost() {
      w.watch?.cancel();
      w.watch = null;
    }

    try {
      w.watch = Directory(w.folder.path)
          .watch(recursive: true)
          .listen(
            (_) {
              w.debounce?.cancel();
              w.debounce = Timer(debounce, () => unawaited(_look(w)));
            },
            onError: (Object e) {
              debugPrint('[DeviceFolders] watching ${w.folder.name}: $e');
              lost();
            },
            onDone: lost,
          );
    } catch (e) {
      debugPrint('[DeviceFolders] can\'t watch ${w.folder.name}: $e');
    }
  }

  void _emit() {
    if (_disposed) return;
    final pending = [
      for (final w in _all)
        if (!(_held && w == _captures))
          for (final e in w.ready)
            if (!(w.seen?.contains(_keyOf(e)) ?? true))
              DeviceFile(
                path: e.path,
                folderId: w.folder.id,
                folderName: w.folder.name,
                kind: e.kind,
                size: e.size,
                modified: DateTime.fromMillisecondsSinceEpoch(e.modified),
                relative: e.relative,
              ),
    ]..sort((a, b) => b.modified.compareTo(a.modified));
    state = DeviceFoldersState(
      folders: [for (final w in _user) w.folder],
      errors: {
        for (final w in _user)
          if (w.error != null) w.folder.id: w.error!,
      },
      pending: pending,
      ready: _ready,
    );
    onChanged?.call(state);
  }
}

// ============================================================ provider

class DeviceFoldersNotifier extends Notifier<DeviceFoldersState> {
  DeviceFolderWatcher? _watcher;

  /// Counted: the full-mouth screen stays open under the capture window.
  int _holds = 0;

  @override
  DeviceFoldersState build() {
    _watcher = null;
    // Nothing is watched on phones, or for anyone but a dentist.
    if (!devicesSupported || !ref.watch(isDentalProvider)) {
      return const DeviceFoldersState(ready: true);
    }
    late final DeviceFolderWatcher watcher;
    watcher = DeviceFolderWatcher(
      supportDir: getApplicationSupportDirectory,
      capturesDir: TwainHelper.capturesDir,
      prefs: SharedPreferences.getInstance,
      // Later, because the capture window holds captures while it builds.
      onChanged: (_) => scheduleMicrotask(() {
        if (_watcher == watcher) state = watcher.state;
      }),
    );
    _watcher = watcher;
    ref.onDispose(() {
      _watcher = null;
      watcher.dispose();
    });
    watcher.holdCaptures(_holds > 0);
    unawaited(watcher.start());
    return const DeviceFoldersState();
  }

  /// Returns why the folder was refused, or null when it was added.
  Future<String?> add(String path, {String? name}) async => _watcher == null
      ? 'Folders work on a computer only.'
      : await _watcher!.add(path, name: name);

  Future<void> remove(String id) async => _watcher?.remove(id);

  Future<void> rename(String id, String name) async =>
      _watcher?.rename(id, name);

  Future<void> markDone(List<DeviceFile> files) async =>
      _watcher?.markDone(files);

  Future<void> lookNow() async => _watcher?.lookNow();

  /// While the capture window is open its pictures are its own.
  void holdCaptures(bool hold) {
    _holds += hold ? 1 : -1;
    if (_holds < 0) _holds = 0;
    _watcher?.holdCaptures(_holds > 0);
  }
}

final deviceFoldersProvider =
    NotifierProvider<DeviceFoldersNotifier, DeviceFoldersState>(
      DeviceFoldersNotifier.new,
    );

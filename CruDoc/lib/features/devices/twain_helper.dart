import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A sensor or scanner whose driver is installed on this PC.
class TwainSource {
  const TwainSource({required this.name, this.maker = '', this.bits = 32});

  final String name;
  final String maker;

  /// The driver's own build. A 32-bit driver only loads in the 32-bit
  /// helper, a 64-bit one only in the other.
  final int bits;
}

enum TwainStage { opening, waiting, receiving }

/// What a capture ended with. Neither [files] nor [error] is filled when it
/// was cancelled. Both are when some pages came and then one failed.
class TwainResult {
  const TwainResult({this.files = const [], this.error});

  /// The pictures the driver sent, as PNG files in [TwainHelper.capturesDir].
  /// The caller deletes them once they are saved on a patient.
  final List<File> files;
  final String? error;

  bool get cancelled => files.isEmpty && error == null;
}

/// A capture in progress.
class TwainCapture {
  TwainCapture._(this._process);

  final Process _process;
  final _stage = StreamController<TwainStage>.broadcast();
  final _result = Completer<TwainResult>();
  Timer? _kill;

  Stream<TwainStage> get stages => _stage.stream;
  Future<TwainResult> get result => _result.future;

  /// Asks the driver to close. A driver that doesn't answer is ended.
  void cancel() {
    if (_result.isCompleted || _kill != null) return;
    try {
      _process.stdin.writeln('cancel');
    } catch (_) {}
    _kill = Timer(const Duration(seconds: 6), _process.kill);
  }
}

/// Talks to X-ray sensors and scanners through their Windows TWAIN drivers.
///
/// Drivers run inside `crudoc_sensor32.exe` / `crudoc_sensor64.exe` (source in
/// windows/sensor_helper), next to CruDoc.exe: most dental drivers are 32-bit
/// and can't load into CruDoc itself, and a driver that crashes or hangs only
/// takes the helper with it.
class TwainHelper {
  TwainHelper({String? folder, this.extraArgs = const [], this.environment})
    : _folder = folder ?? p.dirname(Platform.resolvedExecutable);

  static final instance = TwainHelper();

  final String _folder;

  /// For tests: points the helper at a stand-in TWAIN manager.
  final List<String> extraArgs;
  final Map<String, String>? environment;

  File _exe(int bits) => File(p.join(_folder, 'crudoc_sensor$bits.exe'));

  bool get available =>
      !kIsWeb &&
      Platform.isWindows &&
      (_exe(32).existsSync() || _exe(64).existsSync());

  /// Captures wait here until they are saved on a patient, so a picture the
  /// patient was exposed for survives a crash or a closed window.
  static Future<Directory> capturesDir() async {
    final dir = Directory(
      p.join((await getApplicationSupportDirectory()).path, 'sensor_captures'),
    );
    await dir.create(recursive: true);
    return dir;
  }

  /// The sensors and scanners installed on this PC.
  Future<List<TwainSource>> list() async {
    if (!available) return const [];
    final found = await Future.wait([_list(32), _list(64)]);
    final names = <String>{};
    return [
      for (final s in found.expand((l) => l))
        if (names.add(s.name)) s,
    ];
  }

  Future<List<TwainSource>> _list(int bits) async {
    if (!_exe(bits).existsSync()) return const [];
    Process? process;
    try {
      process = await Process.start(_exe(bits).path, [
        ...extraArgs,
        'list',
      ], environment: environment);
      unawaited(process.stderr.drain<void>());
      final sources = <TwainSource>[];
      await for (final e in _events(
        process,
      ).timeout(const Duration(seconds: 15))) {
        if (e['event'] == 'source') {
          sources.add(
            TwainSource(
              name: '${e['name']}',
              maker: '${e['maker'] ?? ''}',
              bits: bits,
            ),
          );
        }
      }
      return sources;
    } catch (e) {
      debugPrint('[TwainHelper] listing $bits-bit drivers: $e');
      process?.kill();
      return const [];
    }
  }

  static Stream<Map<String, dynamic>> _events(Process process) => process.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .map((line) {
        try {
          final j = jsonDecode(line);
          if (j is Map<String, dynamic>) return j;
        } on FormatException {
          // A driver printed something of its own.
        }
        return const <String, dynamic>{};
      });

  /// Opens [source] and waits for its picture. [showDriver] shows the maker's
  /// own window, which many sensors need to be made ready. [many] takes every
  /// page a document scanner holds; an X-ray sensor is asked for one picture.
  Future<TwainCapture> capture(
    TwainSource source, {
    bool showDriver = true,
    bool many = false,
    Directory? into,
  }) async {
    final dir = into ?? await capturesDir();
    await _rescueRaw(dir);
    final process = await Process.start(_exe(source.bits).path, [
      ...extraArgs,
      'capture',
      source.name,
      dir.path,
      showDriver ? 'show' : 'hide',
      many ? 'all' : 'one',
    ], environment: environment);
    final capture = TwainCapture._(process);
    unawaited(process.stderr.drain<void>());
    unawaited(_follow(capture));
    return capture;
  }

  Future<void> _follow(TwainCapture c) async {
    final raw = <String>[];
    String? error;
    var ended = false;
    var cancelled = false;
    try {
      await for (final e in _events(c._process)) {
        switch (e['event']) {
          case 'state':
            final stage = TwainStage.values.asNameMap()[e['state']];
            if (stage != null) c._stage.add(stage);
          case 'image':
            raw.add('${e['path']}');
          case 'error':
            error = '${e['message']}';
          case 'cancelled':
            cancelled = true;
          case 'end':
            ended = true;
        }
      }
    } catch (e) {
      debugPrint('[TwainHelper] reading the helper: $e');
    }
    final code = await c._process.exitCode;
    final killed = c._kill != null;
    c._kill?.cancel();

    final files = <File>[];
    for (final path in raw) {
      try {
        files.add(await _toPng(File(path)));
      } catch (e) {
        debugPrint('[TwainHelper] reading $path: $e');
        error ??=
            'The sensor sent a picture CruDoc can\'t read. It is kept in '
            '${p.dirname(path)}.';
      }
    }
    if (files.isEmpty && !ended && !cancelled && !killed) {
      error ??= 'The sensor\'s driver stopped working (code $code).';
    }
    if (files.isEmpty && (cancelled || killed)) error = null;
    await c._stage.close();
    c._result.complete(
      // Pictures that arrived count even when the driver failed afterwards.
      TwainResult(files: files, error: error),
    );
  }

  /// Pictures the helper wrote just before CruDoc was closed or crashed.
  Future<void> _rescueRaw(Directory dir) async {
    await for (final e in dir.list()) {
      if (e is! File) continue;
      if (!const ['.bmp', '.pgm'].contains(p.extension(e.path))) continue;
      try {
        await _toPng(e);
      } catch (error) {
        debugPrint('[TwainHelper] rescuing ${e.path}: $error');
      }
    }
  }

  /// The helper writes BMP, or PGM for 16-bit greys; the rest of the app
  /// keeps PNG. Nothing is lost: PNG holds 16-bit greys too.
  static Future<File> _toPng(File raw) async {
    final out = File(p.setExtension(raw.path, '.png'));
    final (from, to) = (raw.path, out.path);
    await Isolate.run(() {
      final bytes = File(from).readAsBytesSync();
      final image = from.endsWith('.pgm')
          ? _deepGrey(bytes)
          : img.decodeBmp(bytes);
      if (image == null) throw const FormatException('not a picture');
      // Written beside it first, so a half-written PNG is never picked up.
      File('$to.part')
        ..writeAsBytesSync(img.encodePng(image), flush: true)
        ..renameSync(to);
    });
    await raw.delete();
    return out;
  }

  /// The helper's own 16-bit PGM. The image package reads these as if they
  /// were 8-bit, which would throw away most of the X-ray's greys.
  static img.Image? _deepGrey(Uint8List bytes) {
    final head = RegExp(r'^P5\n(\d+) (\d+)\n65535\n').firstMatch(
      latin1.decode(bytes.sublist(0, bytes.length < 40 ? bytes.length : 40)),
    );
    if (head == null) return null;
    final w = int.parse(head[1]!), h = int.parse(head[2]!);
    if (bytes.length != head.end + w * h * 2) return null;
    final image = img.Image(
      width: w,
      height: h,
      format: img.Format.uint16,
      numChannels: 1,
    );
    final data = ByteData.sublistView(bytes, head.end);
    var at = 0;
    for (final px in image) {
      px.r = data.getUint16(at);
      at += 2;
    }
    return image;
  }
}

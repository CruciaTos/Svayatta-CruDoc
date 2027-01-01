/// Finds body points on Windows, which has no ML Kit: Google's MediaPipe
/// finder (the same family of model), in a page nobody sees.
///
/// The page, the finder and the photo are served on 127.0.0.1 while the
/// posture screen is open, under a name no other program can guess, and the
/// page may not contact any other address. See assets/pose_finder/.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

class PagePostureDetector implements PostureDetector {
  static const _assets = 'assets/pose_finder/';
  static const _files = {
    'index.html': 'text/html; charset=utf-8',
    'find.js': 'text/javascript; charset=utf-8',
    'vision_bundle.js': 'text/javascript; charset=utf-8',
    'vision_wasm_internal.js': 'text/javascript; charset=utf-8',
    'vision_wasm_internal.wasm': 'application/wasm',
    'pose.task': 'application/octet-stream',
  };

  /// The page once it can look. Starting one takes Windows up to 10 seconds,
  /// so the same one reads every photo until [close].
  Future<InAppWebViewController>? _started;
  HttpServer? _server;
  HeadlessInAppWebView? _page;
  final _asking = <Future<void>>{};
  final _photos = <int, String>{};
  int _last = 0;
  bool _closed = false;

  @override
  void warmUp() => unawaited(
    _ready().then<void>(
      (_) {},
      onError: (Object e) => debugPrint('[Posture] not started: $e'),
    ),
  );

  @override
  Future<PostureReading?> read(
    String path,
    PostureView view,
    double width,
    double height,
  ) async {
    final id = ++_last;
    _photos[id] = path;
    try {
      final web = await _ready();
      await _ask(web, 'window.look($id)');
      final answer = await _until(web, 'window.answers[$id]');
      final marks = marksFromPage('$answer', width, height);
      return marks == null
          ? null
          : postureFromMarks(marks, view, width, height);
    } catch (e) {
      debugPrint('[Posture] the page found nothing: $e');
      return null;
    } finally {
      _photos.remove(id);
    }
  }

  Future<InAppWebViewController> _ready() async {
    final starting = _started ??= _start();
    try {
      return await starting;
    } catch (_) {
      // The next photo tries again.
      if (identical(_started, starting)) _started = null;
      rethrow;
    }
  }

  Future<InAppWebViewController> _start() async {
    if (_closed) throw StateError('closed');
    await _stop();
    final random = math.Random.secure();
    final name = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen((r) => unawaited(_serve(r, name)));
    final made = Completer<InAppWebViewController>();
    final page = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri('http://127.0.0.1:${server.port}/$name/index.html'),
      ),
      initialSettings: InAppWebViewSettings(isInspectable: kDebugMode),
      onWebViewCreated: made.complete,
      onConsoleMessage: kDebugMode
          ? (_, m) => debugPrint('[Posture] ${m.message}')
          : null,
    );
    _page = page;
    await page.run().timeout(const Duration(seconds: 30));
    final web = await made.future.timeout(const Duration(seconds: 5));
    await _until(web, 'typeof window.look === "function" || null');
    return web;
  }

  /// Runs [source] in the page.
  ///
  /// The page must not call the app instead (addJavaScriptHandler): closing
  /// it while such a call is still being answered crashes the whole app.
  Future<Object?> _ask(InAppWebViewController web, String source) {
    if (_closed) throw StateError('closed');
    final said = web.evaluateJavascript(source: source).then<Object?>((v) => v);
    late final Future<void> asking;
    asking = said
        .then<void>((_) {}, onError: (_) {})
        .whenComplete(() => _asking.remove(asking));
    _asking.add(asking);
    return said.timeout(const Duration(seconds: 30));
  }

  /// Asks [source] until it answers something.
  Future<Object> _until(InAppWebViewController web, String source) async {
    final waited = Stopwatch()..start();
    while (waited.elapsed < const Duration(seconds: 30)) {
      if (await _ask(web, source) case final said?) return said;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw TimeoutException('The page did not answer.');
  }

  Future<void> _serve(HttpRequest r, String name) async {
    final res = r.response;
    try {
      final parts = r.uri.pathSegments;
      final file = parts.length == 2 && parts.first == name ? parts.last : '';
      res.headers
        // Nothing of the photo is to stay in the browser's own folder.
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('x-content-type-options', 'nosniff');
      final photo = file.startsWith('photo-')
          ? _photos[int.tryParse(file.substring(6))]
          : null;
      if (photo != null) {
        res.headers.contentType = ContentType.binary;
        await res.addStream(File(photo).openRead());
      } else if (_files[file] case final type?) {
        final data = await rootBundle.load('$_assets$file');
        res.headers.set(HttpHeaders.contentTypeHeader, type);
        res.add(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      debugPrint('[Posture] not served: $e');
    } finally {
      try {
        await res.close();
      } catch (_) {
        // The page went away first.
      }
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    try {
      // Closing it while it starts would leave it running.
      await _started;
    } catch (_) {
      // It never started.
    }
    await _stop();
  }

  Future<void> _stop() async {
    final page = _page, server = _server;
    _page = null;
    _server = null;
    await server?.close(force: true);
    try {
      await Future.wait([..._asking]).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      // Closing it now could crash the app; a page that hangs is left alone.
      return;
    }
    await page?.dispose();
  }
}

/// MediaPipe's numbers for the points this app measures, by ML Kit's names.
const _names = {
  0: 'nose',
  7: 'leftEar',
  8: 'rightEar',
  11: 'leftShoulder',
  12: 'rightShoulder',
  23: 'leftHip',
  24: 'rightHip',
  25: 'leftKnee',
  26: 'rightKnee',
  27: 'leftAnkle',
  28: 'rightAnkle',
};

/// What the page answered, in pixels, or null when nobody was found. Throws
/// when the page could not look.
@visibleForTesting
Map<String, PostureMark>? marksFromPage(
  String answer,
  double width,
  double height,
) {
  final said = jsonDecode(answer) as Map<String, dynamic>;
  if (said['error'] case final e?) throw StateError('$e');
  Map<String, PostureMark>? marks(Object? list) => list is! List
      ? null
      : {
          for (final MapEntry(key: i, value: name) in _names.entries)
            if (list[i] case [final num x, final num y, final num seen])
              name: (x: x * width, y: y * height, sure: seen >= 0.6),
        };
  final plain = marks(said['plain']);
  return plain == null
      ? null
      : steadyMarks(plain, marks(said['mirror']), width, height);
}

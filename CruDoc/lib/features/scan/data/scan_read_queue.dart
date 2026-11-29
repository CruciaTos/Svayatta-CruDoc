/// This device's reading of scanned pages, started as soon as each is taken so
/// that Review photos has little left to wait for. One reader, one page at a
/// time. What it reads stays in memory, is never written down or printed, and
/// goes when the page is dropped.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';

/// Where one page's reading stands.
enum ScanReadStatus { reading, read, noText, failed }

/// The page was dropped before it was read.
class ScanReadDropped implements Exception {
  const ScanReadDropped();
}

class _Job {
  _Job(this.jpeg) {
    // Nobody need be waiting when it fails.
    done.future.ignore();
  }

  final Uint8List jpeg;
  final done = Completer<OcrPage>();
  ScanReadStatus status = ScanReadStatus.reading;
}

/// A page is known by its very bytes: a retaken or turned picture is another
/// page.
class ScanReadQueue extends ChangeNotifier {
  ScanReadQueue(this._make);

  final OcrEngine? Function() _make;
  OcrEngine? _engine;
  bool? _available;

  /// In the order they are to be read.
  final _jobs = <_Job>[];
  int _users = 0;
  int _paused = 0;
  bool _running = false;
  bool _telling = false;
  bool _disposed = false;

  /// Whether this device can read pages.
  bool get available =>
      _available ??= !_disposed && (_engine ??= _make()) != null;

  int _at(Uint8List jpeg) => _jobs.indexWhere((j) => identical(j.jpeg, jpeg));

  /// Reads [jpeg] before whatever else is waiting: the newest page first.
  void start(Uint8List jpeg) {
    if (_disposed || !available || _at(jpeg) >= 0) return;
    _jobs.insert(0, _Job(jpeg));
    _changed();
    unawaited(_pump());
  }

  /// What [jpeg] says: at once if it has been read, else when its turn comes.
  /// Fails as the reader did, or with [ScanReadDropped].
  Future<OcrPage> read(Uint8List jpeg) {
    if (_disposed || !available) return Future.error(const ScanReadDropped());
    var i = _at(jpeg);
    if (i < 0) {
      i = _jobs.length;
      _jobs.add(_Job(jpeg));
      _changed();
      unawaited(_pump());
    }
    return _jobs[i].done.future;
  }

  /// Those of [order] that are waiting are read first, in that order.
  void prefer(Iterable<Uint8List> order) {
    var next = 0;
    for (final jpeg in order) {
      final i = _at(jpeg);
      if (i >= next) _jobs.insert(next++, _jobs.removeAt(i));
    }
  }

  /// Forgets [jpeg] and what it said. A reading under way is thrown away.
  void drop(Uint8List jpeg) {
    final i = _at(jpeg);
    if (i < 0) return;
    final job = _jobs.removeAt(i);
    if (!job.done.isCompleted) job.done.completeError(const ScanReadDropped());
    _closeIfIdle();
    _changed();
  }

  /// Null for a page that was never asked for.
  ScanReadStatus? statusOf(Uint8List jpeg) {
    final i = _at(jpeg);
    return i < 0 ? null : _jobs[i].status;
  }

  /// How [pages] stand together: [ScanReadStatus.reading] while any is being
  /// read, [ScanReadStatus.read] once all are, else null (nothing to show).
  ScanReadStatus? overall(Iterable<Uint8List> pages) {
    var all = pages.isNotEmpty;
    var waiting = false;
    for (final jpeg in pages) {
      final status = statusOf(jpeg);
      if (status == ScanReadStatus.reading) waiting = true;
      if (status != ScanReadStatus.read && status != ScanReadStatus.noText) {
        all = false;
      }
    }
    if (waiting) return _paused > 0 ? null : ScanReadStatus.reading;
    return all ? ScanReadStatus.read : null;
  }

  /// Someone has pages coming: the reader is kept until [release].
  void retain() => _users++;

  void release() {
    _users--;
    _closeIfIdle();
  }

  /// No new page is begun until [resume].
  void pause() {
    _paused++;
    _changed();
  }

  void resume() {
    _paused--;
    _changed();
    unawaited(_pump());
  }

  /// Told after the moment: pages are dropped while screens are being taken
  /// down.
  void _changed() {
    if (_telling || _disposed) return;
    _telling = true;
    scheduleMicrotask(() {
      _telling = false;
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> _pump() async {
    if (_running || _disposed) return;
    // Taken before looking, so everything asked for in this turn is seen.
    _running = true;
    await Future<void>.value();
    final job = _disposed || _paused > 0
        ? null
        : _jobs.where((j) => j.status == ScanReadStatus.reading).firstOrNull;
    if (job == null) {
      _running = false;
      return;
    }
    try {
      final engine = _engine ??= _make();
      if (engine == null) throw const ScanReadDropped();
      final page = await engine.read(job.jpeg);
      if (_jobs.contains(job)) {
        job.status = page.isEmpty ? ScanReadStatus.noText : ScanReadStatus.read;
        job.done.complete(page);
        _changed();
      }
    } catch (e) {
      // Only the kind of failure: a page's words are never printed.
      debugPrint('[ScanRead] could not read a page: ${e.runtimeType}');
      if (_jobs.contains(job)) {
        job.status = ScanReadStatus.failed;
        job.done.completeError(e);
        _changed();
      }
    } finally {
      _running = false;
      unawaited(_pump());
    }
  }

  /// With no page held and nobody about to bring one, the reader is let go.
  void _closeIfIdle() {
    if (_jobs.isNotEmpty || _users > 0) return;
    _close();
  }

  void _close() {
    final engine = _engine;
    if (engine == null) return;
    _engine = null;
    unawaited(
      engine.close().catchError((Object e) {
        debugPrint('[ScanRead] reader did not close: ${e.runtimeType}');
      }),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    for (final job in _jobs) {
      if (!job.done.isCompleted) {
        job.done.completeError(const ScanReadDropped());
      }
    }
    _jobs.clear();
    _close();
    super.dispose();
  }
}

/// One camera's share of the reading: its pages are read as they are taken,
/// and forgotten again unless they are handed on.
class ScanCameraReads {
  /// [afterClosing]: nothing is read while the camera is open.
  ScanCameraReads(this.queue, {required bool afterClosing})
    : _paused = afterClosing {
    queue.retain();
    if (_paused) queue.pause();
  }

  final ScanReadQueue queue;
  final bool _paused;
  final _mine = Set<Uint8List>.identity();
  bool _handed = false;
  bool _closed = false;

  void taken(Uint8List jpeg) {
    if (_handed || _closed) return;
    _mine.add(jpeg);
    queue.start(jpeg);
  }

  /// A page was retaken or cut again.
  void replaced(Uint8List old, Uint8List next) {
    if (_handed || _closed) return;
    if (_mine.remove(old)) queue.drop(old);
    taken(next);
  }

  /// The camera is done and passes [kept] on; whoever takes them drops them.
  void handOver(Iterable<Uint8List> kept) {
    if (_handed || _closed) return;
    _handed = true;
    final on = Set<Uint8List>.identity()..addAll(kept);
    for (final jpeg in _mine) {
      if (!on.contains(jpeg)) queue.drop(jpeg);
    }
    _mine.clear();
  }

  /// The camera is gone.
  void close() {
    if (_closed) return;
    handOver(const []);
    _closed = true;
    if (_paused) queue.resume();
    queue.release();
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

/// Seconds, counted twenty times a second, for the slow motion on the desk:
/// the fish, the swaying vines and the steam. A ticker would draw a frame on
/// every refresh of the screen, up to 120 a second, for movement this gentle.
///
/// One clock for all of them, so they share their frames. It runs only while
/// something is listening and the app is on screen.
class AmbientClock extends ChangeNotifier implements ValueListenable<double> {
  AmbientClock._();

  static final AmbientClock instance = AmbientClock._();

  static const _step = Duration(milliseconds: 50);

  Timer? _timer;
  AppLifecycleListener? _app;
  double _seconds = 0;

  @override
  double get value => _seconds;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_app != null) return;
    _app = AppLifecycleListener(onShow: _start, onHide: _stop);
    _start();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _stop();
    _app?.dispose();
    _app = null;
  }

  void _start() {
    _timer ??= Timer.periodic(_step, (_) {
      _seconds += _step.inMicroseconds / 1e6;
      notifyListeners();
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Seconds in step with the screen, up to sixty a second, for the fish,
/// whose quick turns and darts look choppy at the [AmbientClock]'s twenty.
/// Only the fish's own small layer is redrawn on it. It runs only while
/// something is listening, and stops with the app's frames when it is hidden.
class SmoothClock extends ChangeNotifier implements ValueListenable<double> {
  SmoothClock._();

  static final SmoothClock instance = SmoothClock._();

  /// Skips frames that come sooner than this, so a 120 Hz screen draws the
  /// fish sixty times a second, not a hundred and twenty.
  static const _gap = 0.015;

  Ticker? _ticker;
  double _origin = 0;
  double _seconds = 0;

  @override
  double get value => _seconds;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _ticker ??= Ticker(_tick)..start();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _origin = _seconds;
    _ticker?.dispose();
    _ticker = null;
  }

  void _tick(Duration elapsed) {
    final s = _origin + elapsed.inMicroseconds / 1e6;
    if (s - _seconds < _gap) return;
    _seconds = s;
    notifyListeners();
  }
}

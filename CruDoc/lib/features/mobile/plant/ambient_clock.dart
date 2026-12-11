import 'dart:async';

import 'package:flutter/foundation.dart';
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

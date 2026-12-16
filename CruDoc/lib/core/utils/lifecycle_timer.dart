import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

bool _isAppForeground() {
  try {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
  } catch (_) {
    // Pure Dart unit tests without WidgetsBinding.
    return true;
  }
}

/// A periodic timer that pauses automatically while the app is hidden/backgrounded
/// and cancels both the timer and lifecycle listener on [cancel].
class LifecyclePeriodicTimer {
  LifecyclePeriodicTimer(
    this.duration,
    this.onTick, {
    bool fireOnResume = false,
  }) : _fireOnResume = fireOnResume {
    _foreground = _isAppForeground();
    try {
      // Only attach when WidgetsBinding is initialized.
      WidgetsBinding.instance;
      _lifecycle = AppLifecycleListener(onShow: _onShow, onHide: _onHide);
    } catch (_) {}
    if (_foreground) _start();
  }

  final Duration duration;
  final void Function(Timer timer) onTick;
  final bool _fireOnResume;

  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _foreground = true;
  bool _cancelled = false;

  void _start() {
    if (_cancelled || _timer != null || !_foreground) return;
    _timer = Timer.periodic(duration, (t) {
      if (_cancelled) {
        t.cancel();
        return;
      }
      onTick(t);
      // A caller that cancels the tick's Timer means "stop for good".
      if (!t.isActive) cancel();
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _onHide() {
    _foreground = false;
    _stop();
  }

  void _onShow() {
    if (_cancelled) return;
    final wasAway = !_foreground;
    _foreground = true;
    _start();
    if (wasAway && _fireOnResume && _timer != null) {
      onTick(_timer!);
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _stop();
    _lifecycle?.dispose();
    _lifecycle = null;
  }
}

/// One shared 1-second clock for countdowns, elapsed timers, and waiting UI.
///
/// Only ticks while at least one listener is attached and the app is visible.
class SecondClock extends ChangeNotifier implements ValueListenable<DateTime> {
  SecondClock._();

  static final SecondClock instance = SecondClock._();

  LifecyclePeriodicTimer? _timer;
  DateTime _now = DateTime.now();

  @override
  DateTime get value => _now;

  @override
  void addListener(VoidCallback listener) {
    final wasEmpty = !hasListeners;
    super.addListener(listener);
    if (wasEmpty) {
      _now = DateTime.now();
      _timer = LifecyclePeriodicTimer(
        const Duration(seconds: 1),
        (_) {
          _now = DateTime.now();
          notifyListeners();
        },
        fireOnResume: true,
      );
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      _timer?.cancel();
      _timer = null;
    }
  }
}

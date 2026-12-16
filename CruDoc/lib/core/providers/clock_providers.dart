import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';

/// Shared per-second clock backed by [SecondClock.instance].
///
/// Only ticks while watched and while the app is in the foreground.
final secondClockProvider = StreamProvider.autoDispose<DateTime>((ref) {
  final controller = StreamController<DateTime>();
  void onTick() {
    if (!controller.isClosed) controller.add(SecondClock.instance.value);
  }

  SecondClock.instance.addListener(onTick);
  controller.add(DateTime.now());
  ref.onDispose(() {
    SecondClock.instance.removeListener(onTick);
    unawaited(controller.close());
  });
  return controller.stream;
});

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:crudoc_shared/theme/cru_tokens.dart' show CruMotion;
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

// How screens and sheets arrive. One kind of motion on phones, short, and
// never skipped: see [PacedSimulation].

/// How long a phone page takes to slide in or out.
const kPageTime = Duration(milliseconds: 340);

/// The same on a phone in Low-end mode.
const kPageTimeLowEnd = Duration(milliseconds: 220);

/// Runs from [begin] to [end] over [duration], but on the time that was
/// drawn, not the time that passed.
///
/// Building a new screen can take longer than a frame. An animation on the
/// clock then jumps over that part of itself, which is what looks laggy. Here
/// a late frame holds the motion for a moment and it carries on from where it
/// was, so the eye always sees all of it.
class PacedSimulation extends Simulation {
  PacedSimulation({
    required this.begin,
    required this.end,
    required Duration duration,
  }) : _length =
           duration.inMicroseconds /
           Duration.microsecondsPerSecond *
           (end - begin).abs();

  final double begin;
  final double end;
  final double _length;

  /// The most one frame may move it on: two frames at 60 Hz, so a phone that
  /// keeps up 30 a second still runs on time.
  static const double _most = 0.034;

  /// Off in tests, which move time on in large steps.
  @visibleForTesting
  static bool enabled =
      kIsWeb || !Platform.environment.containsKey('FLUTTER_TEST');

  double _at = 0;
  double _shown = 0;

  void _moveTo(double time) {
    final passed = math.max(0.0, time - _at);
    _at = math.max(_at, time);
    _shown += enabled ? math.min(passed, _most) : passed;
  }

  @override
  double x(double time) {
    _moveTo(time);
    if (_length <= 0) return end;
    return begin + (end - begin) * math.min(1, _shown / _length);
  }

  @override
  double dx(double time) => _length <= 0 ? 0 : (end - begin) / _length;

  @override
  bool isDone(double time) {
    _moveTo(time);
    return _shown >= _length;
  }
}

/// Paces a route's own motion.
mixin PacedRoute<T> on TransitionRoute<T> {
  @override
  Simulation? createSimulation({required bool forward}) {
    final time = forward ? transitionDuration : reverseTransitionDuration;
    // Nothing to pace, or reduced motion: Flutter's own handling.
    if (time == Duration.zero || WidgetsBinding.instance.disableAnimations) {
      return super.createSimulation(forward: forward);
    }
    return PacedSimulation(
      begin: controller!.value,
      end: forward ? 1 : 0,
      duration: time,
    );
  }
}

/// Done once the screen [context] is in has finished arriving (or is on its way
/// out again). True when it is there to stay: the time for work that would
/// make it stutter on the way in.
///
/// Its route's animation alone does not tell: Flutter lays a new screen out
/// once unseen, and says it is complete while it does.
Future<bool> screenArrived(BuildContext context) async {
  final route = ModalRoute.of(context);
  final animation = route?.animation;
  if (route == null || animation == null) return true;
  while (route.isActive && route.offstage) {
    await WidgetsBinding.instance.endOfFrame;
  }
  if (animation.status == AnimationStatus.forward) {
    final settled = Completer<void>();
    void listen(AnimationStatus s) {
      if (s != AnimationStatus.forward && !settled.isCompleted) {
        settled.complete();
      }
    }

    animation.addStatusListener(listen);
    await settled.future;
    animation.removeStatusListener(listen);
  }
  return animation.status == AnimationStatus.completed;
}

/// Opens a full page. Looks as the theme says ([CruPageMotion] on a phone).
class CruPageRoute<T> extends MaterialPageRoute<T> with PacedRoute<T> {
  CruPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
  });
}

/// Phone pages slide in from the right and can be swiped back from the left
/// edge. Both pages only move, nothing fades, so even a slow phone draws it
/// without effort.
class CruPageMotion extends CupertinoPageTransitionsBuilder {
  const CruPageMotion();

  @override
  Duration get transitionDuration =>
      CruMotion.forceReduced ? kPageTimeLowEnd : kPageTime;

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  /// Computers keep Flutter's own.
  static const theme = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: CruPageMotion(),
      TargetPlatform.iOS: CruPageMotion(),
    },
  );
}

class _CruSheetRoute<T> extends ModalBottomSheetRoute<T> with PacedRoute<T> {
  _CruSheetRoute({
    required super.builder,
    required super.isScrollControlled,
    super.capturedThemes,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.backgroundColor,
    super.elevation,
    super.shape,
    super.clipBehavior,
    super.constraints,
    super.modalBarrierColor,
    super.isDismissible,
    super.enableDrag,
    super.showDragHandle,
    super.useSafeArea,
    super.settings,
  });
}

/// Flutter's `showModalBottomSheet`, with a motion that a slow first frame
/// cannot eat ([PacedSimulation]).
Future<T?> showCruSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final words = MaterialLocalizations.of(context);
  return navigator.push(
    _CruSheetRoute<T>(
      builder: builder,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      isScrollControlled: isScrollControlled,
      barrierLabel: barrierLabel ?? words.scrimLabel,
      barrierOnTapHint: words.scrimOnTapHint(words.bottomSheetLabel),
      backgroundColor: backgroundColor,
      elevation: elevation,
      shape: shape,
      clipBehavior: clipBehavior,
      constraints: constraints,
      isDismissible: isDismissible,
      modalBarrierColor:
          barrierColor ?? Theme.of(context).bottomSheetTheme.modalBarrierColor,
      enableDrag: enableDrag,
      showDragHandle: showDragHandle,
      settings: routeSettings,
      useSafeArea: useSafeArea,
    ),
  );
}

/// Goes back from the page at [context], as its Back does; false when it
/// stayed (a PopScope refused, or it is closing a part of itself).
Future<bool> leaveRoute(BuildContext context) async {
  if (!context.mounted) return false;
  final route = ModalRoute.of(context);
  await Navigator.of(context).maybePop();
  return route?.isCurrent != true;
}

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The phone app's opening animation, the same ripple as More ⇄ Revenue
/// (see `mobile_wave.dart`): the element at [_origin] (Home's Curo bar)
/// fades in where it is, then the rest ripple out from it: those above
/// drift down into place from above, those below rise from below, nearer
/// ones first. One controller lives here, so it plays once per mount: list
/// items rebuilt on scroll or by new data never replay it.
class MobileEntrance extends StatefulWidget {
  const MobileEntrance({super.key, required this.child});

  final Widget child;

  @override
  State<MobileEntrance> createState() => _MobileEntranceState();
}

/// Each element's own fade and drift (the wave's step).
const Duration _each = Duration(milliseconds: 220);

/// The gap between one ring of the ripple and the next.
const Duration _stagger = Duration(milliseconds: 60);

/// The order the ripple starts from: Home's Curo bar.
const int _origin = 2;

/// The furthest ring; anything further arrives with it.
const int _lastRing = 4;

/// How far an element drifts as it arrives, as in the wave.
const double _drift = 18;

final Duration _total = _each + _stagger * _lastRing;

class _MobileEntranceState extends State<MobileEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _total,
  );

  @override
  void initState() {
    super.initState();
    // Starts after the first frame, so startup jank doesn't eat it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controller.isCompleted) return;
      // At startup the opening splash still covers this screen: wait until
      // it begins to fade, so the ripple plays as it lifts, not hidden.
      if (StartupCover.covering.value) {
        StartupCover.covering.addListener(_onUncovered);
      } else {
        _controller.forward();
      }
    });
  }

  void _onUncovered() {
    if (StartupCover.covering.value) return;
    StartupCover.covering.removeListener(_onUncovered);
    // A beat after the fade begins, so the mark has started to dissolve.
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (mounted && !_controller.isCompleted) _controller.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion or Low-end mode: everything is simply there.
    if (CruMotion.of(context, _each) == Duration.zero) _controller.value = 1;
  }

  @override
  void dispose() {
    StartupCover.covering.removeListener(_onUncovered);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _EntranceScope(animation: _controller, child: widget.child);
}

class _EntranceScope extends InheritedWidget {
  const _EntranceScope({required this.animation, required super.child});

  final Animation<double> animation;

  @override
  bool updateShouldNotify(_EntranceScope old) => animation != old.animation;
}

/// One element of the entrance at position [order] from the top of the
/// screen (the bottom bar is last). Orders before [_origin] come from
/// above, after it from below. Paint only: layout is untouched. With no
/// [MobileEntrance] above, it is just [child].
class MobileEntranceItem extends StatelessWidget {
  const MobileEntranceItem({
    super.key,
    required this.order,
    required this.child,
  });

  final int order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_EntranceScope>();
    if (scope == null) return child;
    final distance = order - _origin;
    final start = _stagger * distance.abs().clamp(0, _lastRing);
    final total = _total.inMicroseconds;
    final shown = scope.animation.drive(
      CurveTween(
        curve: Interval(
          start.inMicroseconds / total,
          (start + _each).inMicroseconds / total,
          curve: Curves.easeInOutCubic,
        ),
      ),
    );
    return AnimatedBuilder(
      animation: shown,
      builder: (context, child) => Transform.translate(
        // Drifts in towards the origin: from above or below.
        offset: Offset(0, distance.sign * _drift * (1 - shown.value)),
        child: child,
      ),
      child: FadeTransition(
        opacity: shown,
        alwaysIncludeSemantics: true,
        child: child,
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The phone app's opening animation: elements fade in and rise, one after
/// the other. One controller lives here, so it plays once per mount: list
/// items rebuilt on scroll or by new data never replay it.
class MobileEntrance extends StatefulWidget {
  const MobileEntrance({super.key, required this.child});

  final Widget child;

  @override
  State<MobileEntrance> createState() => _MobileEntranceState();
}

/// Each element's own fade and rise.
const Duration _each = Duration(milliseconds: 240);

/// The gap between one element starting and the next.
const Duration _stagger = Duration(milliseconds: 45);

/// The last step; later orders arrive with it.
const int _lastOrder = 6;

final Duration _total = _each + _stagger * _lastOrder;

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

/// One element of the entrance, [order] steps after the first. Paint only:
/// layout is untouched. With no [MobileEntrance] above, it is just [child].
class MobileEntranceItem extends StatelessWidget {
  const MobileEntranceItem({
    super.key,
    required this.order,
    required this.child,
  });

  final int order;
  final Widget child;

  static const double _rise = 12;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_EntranceScope>();
    if (scope == null) return child;
    final start = _stagger * order.clamp(0, _lastOrder);
    final total = _total.inMicroseconds;
    final shown = scope.animation.drive(
      CurveTween(
        curve: Interval(
          start.inMicroseconds / total,
          (start + _each).inMicroseconds / total,
          curve: CruMotion.curve,
        ),
      ),
    );
    return AnimatedBuilder(
      animation: shown,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, _rise * (1 - shown.value)),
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

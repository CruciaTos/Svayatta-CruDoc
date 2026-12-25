import 'dart:async';

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

// The way into a full-screen 3D view. A 3D page needs a second or two to
// start, and starting it holds the whole app up. So the empty stage comes in
// first, on its own; the 3D page starts behind it once nothing moves; and the
// stage clears when there is something to see.

/// How long the stage takes to come in.
const kStageTime = Duration(milliseconds: 420);

/// Going back: the stage closes over the view, then the screen fades.
const _backTime = Duration(milliseconds: 380);
const _liftTime = Duration(milliseconds: 520);

/// Where, going back, the stage has closed and the screen starts to fade.
const double _closed = 0.6;

/// If the 3D page has said nothing by now, show it anyway: it has its own
/// words for loading and for what went wrong.
const _patience = Duration(seconds: 12);

/// The 3D pages' own background (their --top and --bottom).
(Color, Color) stageColors(CruColors c) => (
  Color.alphaBlend(c.inset, c.surface),
  Color.alphaBlend(Color.lerp(c.inset, c.track, 0.6)!, c.surface),
);

/// Fades a [StagePage]'s screen in over the one before it, and out again.
class StageRoute<T> extends PageRoute<T> with PacedRoute<T> {
  StageRoute({required this.builder});

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _time(kStageTime);

  @override
  Duration get reverseTransitionDuration => _time(_backTime);

  Duration _time(Duration d) {
    final at = navigator?.context;
    return at == null ? d : CruMotion.of(at, d);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: builder(context),
  );

  late final _shown = CurvedAnimation(
    parent: animation!,
    curve: Curves.easeInOut,
    reverseCurve: const Interval(0, _closed, curve: Curves.easeInOut),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: _shown, child: child);

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }
}

/// A 3D view and the empty stage in front of it.
class StagePage extends StatefulWidget {
  const StagePage({
    super.key,
    required this.ready,
    required this.label,
    required this.builder,
    this.back,
    this.closes = true,
  });

  /// The view has drawn what it was asked to show.
  final bool ready;

  /// Said only when the wait is long enough to notice.
  final String label;

  /// Builds the view. False until the screen has arrived: do not start the
  /// 3D page yet, only what it will need.
  // ignore: avoid_positional_boolean_parameters
  final Widget Function(BuildContext context, bool start) builder;

  /// The way back, until the view shows its own.
  final Widget? back;

  /// Going back, the stage closes over the view before the screen fades.
  final bool closes;

  @override
  State<StagePage> createState() => _StagePageState();
}

class _StagePageState extends State<StagePage>
    with SingleTickerProviderStateMixin {
  /// 1 while the stage is empty, 0 once the view is in the open.
  late final _cover = AnimationController(vsync: this, value: 1);
  Animation<double>? _route;
  Timer? _wait;
  bool _start = false;
  bool _leaving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route == _route && _route != null) return;
    _route?.removeStatusListener(_onRoute);
    _route = route?..addStatusListener(_onRoute);
    unawaited(
      screenArrived(context).then((stays) {
        if (stays && mounted && !_start) setState(_begin);
      }),
    );
  }

  @override
  void didUpdateWidget(StagePage old) {
    super.didUpdateWidget(old);
    if (widget.ready == old.ready) return;
    if (widget.ready) {
      _lift();
    } else {
      // The view lost its page and is starting over.
      _cover.value = 1;
      _watch();
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _route?.removeStatusListener(_onRoute);
    _cover.dispose();
    super.dispose();
  }

  void _onRoute(AnimationStatus s) {
    if (!mounted) return;
    final leaving = s == AnimationStatus.reverse;
    if (leaving != _leaving) setState(() => _leaving = leaving);
  }

  void _begin() {
    _start = true;
    if (widget.ready) {
      _lift();
    } else {
      _watch();
    }
  }

  void _watch() {
    _wait?.cancel();
    _wait = Timer(_patience, _lift);
  }

  void _lift() {
    _wait?.cancel();
    if (!mounted || !_start) return;
    unawaited(
      _cover.animateTo(
        0,
        duration: CruMotion.of(context, _liftTime),
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = _route ?? kAlwaysCompleteAnimation;
    return AnimatedBuilder(
      animation: Listenable.merge([_cover, if (_leaving) route]),
      child: widget.builder(context, _start),
      builder: (context, view) {
        final closing = _leaving && widget.closes
            ? ((1 - route.value) / (1 - _closed)).clamp(0.0, 1.0)
            : 0.0;
        final cover = _cover.value > closing ? _cover.value : closing;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Behind a closed stage there is nothing to draw, and a screen
            // without a 3D page in it fades smoothly.
            Offstage(offstage: _leaving && cover >= 1, child: view),
            if (cover > 0)
              IgnorePointer(
                ignoring: cover < 1 || _leaving,
                child: _Stage(
                  opacity: cover,
                  label: _start && !_leaving ? widget.label : null,
                  back: widget.back,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage({required this.opacity, required this.label, this.back});

  final double opacity;
  final String? label;
  final Widget? back;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final (top, bottom) = stageColors(c);
    final pad = MediaQuery.paddingOf(context);
    final label = this.label;
    final back = this.back;
    return Stack(
      fit: StackFit.expand,
      children: [
        // The colour itself fades, not a picture of it.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                top.withValues(alpha: opacity),
                bottom.withValues(alpha: opacity),
              ],
            ),
          ),
        ),
        if (label != null)
          Center(
            // Not at once: a short wait needs no words.
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 1100),
              curve: const Interval(0.6, 1),
              builder: (context, shown, child) => Opacity(
                // Gone before the view shows through behind it.
                opacity: shown * (opacity * 5 - 4).clamp(0.0, 1.0),
                child: child,
              ),
              child: SizedBox(
                width: 160,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: CruType.subhead.tint(c.label2),
                    ),
                    const SizedBox(height: CruSpace.s12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(CruRadius.control),
                      child: LinearProgressIndicator(
                        minHeight: 2,
                        color: c.label3,
                        backgroundColor: c.track,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (back != null)
          Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.only(
                // Where both 3D pages draw theirs.
                left: CruSpace.s12,
                top: pad.top + CruSpace.s4,
              ),
              child: Opacity(opacity: opacity, child: back),
            ),
          ),
      ],
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/morph_tag.dart';

// A card that grows into a full screen and goes back into itself, as a music
// player does. Used by the way to a home visit and by the consultation.

const _group = 'grow';

/// Longer than the app's usual motion: a card growing to the whole screen,
/// as a music player does, reads as one thing only if the eye can follow it.
const kGrowTime = Duration(milliseconds: 420);

final _cards = <String, GlobalKey<_GrowCardState>>{};

/// A card a screen can grow out of, known by its [id] whatever its face shows
/// at the time.
class GrowCard extends StatefulWidget {
  GrowCard({required String id, required this.face, this.copy})
    : super(key: _cards.putIfAbsent(id, GlobalKey.new));

  final WidgetBuilder face;

  /// A lighter look-alike for the moment it grows, when the face holds
  /// something live. Else the face itself.
  final WidgetBuilder? copy;

  @override
  State<GrowCard> createState() => _GrowCardState();
}

class _GrowCardState extends State<GrowCard> {
  final _tags = MorphRegistry();

  @override
  Widget build(BuildContext context) => MorphScope(
    side: MorphSide.source,
    group: _group,
    registry: _tags,
    child: Builder(builder: widget.face),
  );
}

/// Opens [page] out of the first of the [from] cards on screen; back, or a
/// swipe down, puts it into whichever of them is there by then. Inside, the
/// page reads [Grown], and marks what travels with [GrownPanel].
///
/// [replace]: a card has grown already, and [page] takes over from what it
/// shows, fading in over it.
Future<T?> openGrowCard<T>(
  BuildContext context, {
  required List<String> from,
  required Widget page,
  ThemeData? theme,
  bool replace = false,
}) {
  final look = theme ?? Theme.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = _GrowRoute<T>(
    transitionDuration: CruMotion.of(context, kGrowTime),
    reverseTransitionDuration: CruMotion.of(context, kGrowTime),
    pageBuilder: (_, animation, _) => Theme(
      data: look,
      child: _GrowingPage(
        animation: animation,
        from: from,
        page: page,
        takesOver: replace,
      ),
    ),
  );
  return replace ? navigator.pushReplacement(route) : navigator.push(route);
}

class _GrowRoute<T> extends PageRouteBuilder<T> with PacedRoute<T> {
  _GrowRoute({
    required super.pageBuilder,
    super.transitionDuration,
    super.reverseTransitionDuration,
  });
}

/// How far the card has grown, for the parts of the page inside it.
class Grown extends InheritedWidget {
  const Grown({
    super.key,
    required this.t,
    required this.box,
    required this.settled,
    required this.hidden,
    required this.panelKey,
    required this.registry,
    required this.onDrag,
    required this.onDragEnd,
    required super.child,
  });

  final double t;

  /// The box now. The page is laid out for the full screen; what belongs at
  /// the bottom stays at the bottom of this.
  final Size box;
  final bool settled;
  final Set<String> hidden;
  final GlobalKey panelKey;
  final MorphRegistry? registry;
  final GestureDragUpdateCallback onDrag;
  final GestureDragEndCallback onDragEnd;

  static Grown of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Grown>()!;

  @override
  bool updateShouldNotify(Grown old) =>
      t != old.t ||
      box != old.box ||
      settled != old.settled ||
      hidden != old.hidden ||
      registry != old.registry;
}

/// The part of the page, down to the bottom of the screen, whose [MorphTag]s
/// travel from the card.
class GrownPanel extends StatelessWidget {
  const GrownPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final grown = Grown.of(context);
    return KeyedSubtree(
      key: grown.panelKey,
      child: MorphScope(
        side: MorphSide.destination,
        group: _group,
        registry: grown.registry,
        hidden: grown.hidden,
        child: child,
      ),
    );
  }
}

/// The handle at the top: a tap or a swipe down puts the card back.
class GrowHandle extends StatelessWidget {
  const GrowHandle({super.key});

  static double heightOf(BuildContext context) =>
      MediaQuery.paddingOf(context).top + 44;

  @override
  Widget build(BuildContext context) {
    final grown = Grown.of(context);
    return Opacity(
      opacity: const Interval(0.5, 1).transform(grown.t),
      child: Semantics(
        button: true,
        label: 'Back',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).maybePop(),
          onVerticalDragUpdate: grown.onDrag,
          onVerticalDragEnd: grown.onDragEnd,
          child: Container(
            height: heightOf(context),
            padding: EdgeInsets.only(
              top: MediaQuery.paddingOf(context).top + CruSpace.s12,
            ),
            alignment: Alignment.topCenter,
            child: Container(
              width: 40,
              height: 5,
              decoration: ShapeDecoration(
                color: Colors.white.withValues(alpha: 0.75),
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The card's box growing to the whole screen. What both ends show travels
/// from one to the other; a swipe down carries the screen with the finger
/// and, let go, sends it back into the card.
class _GrowingPage extends StatefulWidget {
  const _GrowingPage({
    required this.animation,
    required this.from,
    required this.page,
    required this.takesOver,
  });

  final Animation<double> animation;
  final List<String> from;
  final Widget page;
  final bool takesOver;

  @override
  State<_GrowingPage> createState() => _GrowingPageState();
}

class _GrowingPageState extends State<_GrowingPage>
    with SingleTickerProviderStateMixin {
  final _panel = GlobalKey();
  late final _t = CurvedAnimation(
    parent: widget.animation,
    curve: CruMotion.curve,
    reverseCurve: CruMotion.curve.flipped,
  );

  /// How far down the finger has carried the screen.
  late final _drag = AnimationController.unbounded(vsync: this);
  Rect? _from;
  Widget Function(BuildContext)? _copy;
  List<MorphFlight> _flights = const [];

  /// Going back found no card: the screen fades where the card was.
  bool _lost = false;

  /// The first of the cards that is on screen now.
  _GrowCardState? get _card =>
      [for (final id in widget.from) ?_cards[id]?.currentState].firstOrNull;

  @override
  void initState() {
    super.initState();
    _findCard();
    widget.animation.addStatusListener(_onStatus);
    _follow();
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    _t.dispose();
    _drag.dispose();
    super.dispose();
  }

  /// Going back: the card may have moved, or changed with the visit.
  void _onStatus(AnimationStatus s) {
    if (!mounted || s != AnimationStatus.reverse) return;
    _drag.stop();
    _findCard();
    _measure();
    _follow();
  }

  /// Looks again over the first frames, while there is still little to see:
  /// a page may be loading as it opens, and the screen below, asleep until
  /// now, may only just be catching up as it closes.
  void _follow([int frames = 12]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.animation.status == AnimationStatus.reverse) _findCard();
      _measure();
      if (frames > 1 && widget.animation.isAnimating) _follow(frames - 1);
    });
  }

  void _findCard() {
    final card = _card;
    final box = card?.context.findRenderObject();
    if (card == null || box is! RenderBox || !box.hasSize || !box.attached) {
      _lost = true;
      _copy = null;
      return;
    }
    _lost = false;
    _from = box.localToGlobal(Offset.zero) & box.size;
    // As it looks now: what starts next may change the card under it.
    _copy = card.widget.copy ?? card.widget.face;
  }

  void _measure() {
    if (!mounted) return;
    final card = _card;
    final source = card?.context.findRenderObject();
    final panel = _panel.currentContext?.findRenderObject();
    final from = _from;
    final screen = MediaQuery.sizeOf(context);
    setState(() {
      _flights =
          card != null &&
              source is RenderBox &&
              source.attached &&
              panel is RenderBox &&
              panel.hasSize &&
              from != null
          ? pairMorphFlights(
              captureMorphTags(
                registry: card._tags,
                side: MorphSide.source,
                group: _group,
                root: source,
                origin: from.topLeft,
              ),
              captureMorphTags(
                registry: card._tags,
                side: MorphSide.destination,
                group: _group,
                root: panel,
                // Where the panel ends up: the bottom of the full screen.
                origin: Offset(
                  0,
                  screen.height - panel.size.height + _drag.value,
                ),
              ),
              // Dragged down, the button may be past the edge: still pair it.
              Offset.zero & Size(screen.width, screen.height * 2),
            )
          : const [];
    });
  }

  /// Home is drawn behind the screen only while the screen is moving.
  void _showBehind(bool show) =>
      ModalRoute.of(context)?.overlayEntries.firstOrNull?.opaque = !show;

  void _onDrag(DragUpdateDetails d) {
    if (!widget.animation.isCompleted) return;
    _showBehind(true);
    _drag.value = math.max(0, _drag.value + d.delta.dy);
  }

  void _onDragEnd(DragEndDetails d) {
    if (!widget.animation.isCompleted) return;
    if (_drag.value > 120 || d.velocity.pixelsPerSecond.dy > 700) {
      unawaited(Navigator.of(context).maybePop());
      return;
    }
    _drag
        .animateTo(
          0,
          duration: CruMotion.of(context, CruMotion.standard),
          curve: CruMotion.curve,
        )
        .then((_) {
          if (mounted && widget.animation.isCompleted) _showBehind(false);
        });
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([_t, _drag]),
      child: widget.page,
      builder: (context, page) {
        final fading =
            widget.takesOver &&
            widget.animation.status == AnimationStatus.forward;
        final t = fading ? 1.0 : _t.value;
        // A new route is first laid out once unseen, as if already open.
        final settled =
            widget.animation.isCompleted &&
            !(ModalRoute.of(context)?.offstage ?? false);
        final area = Offset(0, _drag.value) & screen;
        final start =
            _from ??
            Rect.fromLTWH(0, screen.height, screen.width, screen.height / 3);
        final rect = Rect.lerp(start, area, t)!;
        final still = settled && _drag.value == 0;
        final flying = settled || fading ? const <MorphFlight>[] : _flights;
        final look = 1 - const Interval(0, 0.22).transform(t);
        // Square only at rest: the screen's own corners take over.
        final shape = cruShape(
          still
              ? 0
              : CruRadius.card * (1 - const Interval(0.9, 1).transform(t)) +
                    (settled ? CruRadius.card : 0),
        );
        return Stack(
          children: [
            // Always here, so the screen below keeps its place in the tree
            // (and its state) when a swipe starts.
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: still || fading
                        ? 0
                        : 0.4 *
                              t *
                              (1 - _drag.value / screen.height).clamp(0.0, 1.0),
                  ),
                ),
              ),
            ),
            Positioned.fromRect(
              rect: rect,
              child: Opacity(
                opacity: fading
                    ? _t.value
                    : _lost
                    ? const Interval(0, 0.35).transform(t)
                    : 1,
                child: ClipPath(
                  clipper: ShapeBorderClipper(shape: shape),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      IgnorePointer(
                        ignoring: !settled,
                        child: OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: screen.width,
                          maxWidth: screen.width,
                          minHeight: screen.height,
                          maxHeight: screen.height,
                          child: Grown(
                            t: t,
                            box: rect.size,
                            settled: settled,
                            hidden: {for (final f in flying) f.id},
                            panelKey: _panel,
                            registry: _card?._tags,
                            onDrag: _onDrag,
                            onDragEnd: _onDragEnd,
                            child: page!,
                          ),
                        ),
                      ),
                      if (look > 0 && _copy != null)
                        IgnorePointer(
                          child: ExcludeSemantics(
                            child: Opacity(
                              opacity: look,
                              child: OverflowBox(
                                alignment: Alignment.topLeft,
                                minWidth: start.width,
                                maxWidth: start.width,
                                minHeight: start.height,
                                maxHeight: start.height,
                                child: MorphScope(
                                  side: MorphSide.source,
                                  group: _group,
                                  registry: null,
                                  hidden: {for (final f in flying) f.id},
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: Builder(builder: _copy!),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (flying.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: Material(
                    type: MaterialType.transparency,
                    child: MorphFlights(t: t, flights: flying),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

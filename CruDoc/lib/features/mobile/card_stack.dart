import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One card of a [CardStack].
class StackCard {
  const StackCard({
    required this.id,
    required this.slab,
    required this.builder,
  });

  /// Stays the same while the card is about the same thing.
  final String id;

  /// The card's surface with nothing on it, for when only its edge shows.
  final Widget slab;
  final WidgetBuilder builder;
}

/// Cards on top of one another, the next two peeking out below. A swipe left
/// takes the front one away, a swipe right brings it back. Left alone, the
/// stack goes back to its first card, so a glance always finds that one.
///
/// Swiped sideways and not up: the page it is on scrolls that way.
class CardStack extends StatefulWidget {
  const CardStack({super.key, required this.cards});

  final List<StackCard> cards;

  @override
  State<CardStack> createState() => _CardStackState();
}

class _CardStackState extends State<CardStack> with TickerProviderStateMixin {
  static const _backAfter = Duration(seconds: 20);

  /// Which card is in front; between two while one is on its way.
  late final _pos = AnimationController.unbounded(vsync: this)
    ..addListener(_moved);

  /// The stack coming forward after its first card has gone.
  late final _rise = AnimationController(vsync: this, value: 1);

  /// The card in front, and the one it is going to.
  int _shown = 0, _target = 0;
  bool _dragging = false, _byHand = false;
  Timer? _back;

  /// Since when the page is awake: a stack changed while another page was on
  /// top is simply as it is now, with nothing left to play.
  bool _awake = false;
  DateTime _awakeSince = DateTime(0);

  int get _last => widget.cards.length - 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final awake = TickerMode.valuesOf(context).enabled;
    if (awake && !_awake) _awakeSince = DateTime.now();
    _awake = awake;
  }

  @override
  void didUpdateWidget(CardStack old) {
    super.didUpdateWidget(old);
    final ids = [for (final c in widget.cards) c.id];
    if (_target > 0) {
      // The card being looked at stays in front, wherever it is now.
      final now = ids.indexOf(old.cards[_target].id);
      if (now != _target) _jump(math.max(0, now));
      return;
    }
    if (_pos.value > _last) _jump(0);
    final gone = old.cards.first.id;
    if (ids.contains(gone) ||
        _dragging ||
        old.cards.length < 2 ||
        old.cards[1].id != ids.first ||
        !_awake ||
        DateTime.now().difference(_awakeSince) <
            const Duration(milliseconds: 800)) {
      return;
    }
    final time = CruMotion.of(context);
    if (time == Duration.zero) return;
    _rise.value = 0;
    _rise.animateTo(1, duration: time, curve: CruMotion.curve);
  }

  @override
  void dispose() {
    _back?.cancel();
    _pos.dispose();
    _rise.dispose();
    super.dispose();
  }

  void _moved() {
    final shown = _pos.value.round().clamp(0, _last);
    if (shown == _shown) return;
    if (_byHand) MobileHaptics.select();
    setState(() => _shown = shown);
  }

  /// Puts card [i] in front at once, as part of a rebuild.
  void _jump(int i) {
    _shown = _target = i;
    _dragging = false;
    _pos.value = i.toDouble();
  }

  void _go(int i) {
    _target = i;
    final time = CruMotion.of(context);
    if (time == Duration.zero) {
      _pos.value = i.toDouble();
    } else {
      _pos.animateTo(i.toDouble(), duration: time, curve: CruMotion.curve);
    }
  }

  /// Starts the wait before going back to the first card.
  void _touched() {
    _back?.cancel();
    if (_target == 0) return;
    _back = Timer(_backAfter, () {
      if (!mounted) return;
      // A page or a sheet opened from the card is still there, or a finger.
      if (_dragging || !(ModalRoute.of(context)?.isCurrent ?? true)) {
        _touched();
        return;
      }
      _byHand = false;
      _go(0);
    });
  }

  void _onStart(DragStartDetails _) {
    _pos.stop();
    _dragging = _byHand = true;
  }

  void _onDrag(DragUpdateDetails d) {
    if (!_dragging) return;
    // How far a card goes to be away (see `_RenderDeck._place`), so it stays
    // under the finger.
    final by =
        -d.delta.dx / (MediaQuery.sizeOf(context).width - MobileMetrics.gutter);
    final beyond = by < 0 ? _pos.value <= 0 : _pos.value >= _last;
    _pos.value = (_pos.value + (beyond ? by * 0.25 : by)).clamp(
      -0.25,
      _last + 0.25,
    );
  }

  void _onEnd([DragEndDetails? d]) {
    if (!_dragging) return;
    _dragging = false;
    final speed = d?.primaryVelocity ?? 0;
    final to = speed < -300
        ? _target + 1
        : speed > 300
        ? _target - 1
        : _pos.value.round();
    _go(to.clamp(0, _last));
    _touched();
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.cards;
    final many = cards.length > 1;
    final from = math.max(0, _shown - 1);
    // Two more than peek out: the last is there, hidden, for the next swipe.
    final to = math.min(_last, _shown + 3);
    final deck = _Deck(
      position: _pos,
      rise: _rise,
      first: from,
      count: cards.length,
      veil: context.cru.canvas,
      children: [
        for (var i = from; i <= to; i++)
          i <= _shown + 1
              ? RepaintBoundary(
                  key: ValueKey(cards[i].id),
                  child: Builder(builder: cards[i].builder),
                )
              : KeyedSubtree(
                  key: ValueKey('slab:${cards[i].id}'),
                  child: cards[i].slab,
                ),
      ],
    );
    return Column(
      children: [
        Listener(
          onPointerDown: (_) => _touched(),
          child: GestureDetector(
            onHorizontalDragStart: many ? _onStart : null,
            onHorizontalDragUpdate: many ? _onDrag : null,
            onHorizontalDragEnd: many ? _onEnd : null,
            onHorizontalDragCancel: many ? _onEnd : null,
            child: deck,
          ),
        ),
        if (many) ...[
          const SizedBox(height: CruSpace.s10),
          Semantics(
            label: 'Card ${_shown + 1} of ${cards.length}',
            child: CustomPaint(
              size: Size(_Dots.widthFor(cards.length), _Dots.height),
              painter: _Dots(_pos, cards.length, mobileInk(context)),
            ),
          ),
        ],
      ],
    );
  }
}

/// Where the front card is among them all: at most seven dots, moving along
/// under it when there are more.
class _Dots extends CustomPainter {
  _Dots(this.position, this.count, this.color) : super(repaint: position);

  final Animation<double> position;
  final int count;
  final Color color;

  static const height = 6.0, _gap = 12.0, _most = 7;

  static double widthFor(int count) => math.min(count, _most) * _gap;

  @override
  void paint(Canvas canvas, Size size) {
    final p = position.value.clamp(0.0, count - 1.0);
    final spare = math.max(0, count - _most).toDouble();
    final start = (p - _most ~/ 2).clamp(0.0, spare);
    for (var i = 0; i < count; i++) {
      final at = i - start;
      if (at <= -1 || at >= _most) continue;
      // Smaller at an end that has more beyond it.
      final left = start > 0 ? ((at + 1) / 2).clamp(0.0, 1.0) : 1.0;
      final right = start < spare ? ((_most - at) / 2).clamp(0.0, 1.0) : 1.0;
      final on = (1 - (i - p).abs()).clamp(0.0, 1.0);
      canvas.drawCircle(
        Offset((at + 0.5) * _gap, size.height / 2),
        size.height / 2 * math.min(left, right),
        Paint()..color = color.withValues(alpha: lerpDouble(0.22, 0.9, on)!),
      );
    }
  }

  @override
  bool shouldRepaint(_Dots old) =>
      count != old.count || color != old.color || position != old.position;
}

/// Lays the cards on one another, all of one height: the first card's, or a
/// taller one's once that has been in front. So a swipe does not move the
/// page, and what sits at the bottom of a card stays where it was.
class _Deck extends MultiChildRenderObjectWidget {
  const _Deck({
    required this.position,
    required this.rise,
    required this.first,
    required this.count,
    required this.veil,
    required super.children,
  });

  final Animation<double> position, rise;

  /// Which card the first child is, and how many cards there are.
  final int first, count;

  /// Laid over the cards behind, so they step back into the page.
  final Color veil;

  @override
  _RenderDeck createRenderObject(BuildContext context) =>
      _RenderDeck(position, rise, first, count, veil);

  @override
  void updateRenderObject(BuildContext context, _RenderDeck deck) => deck
    ..first = first
    ..count = count
    ..veil = veil
    ..markNeedsLayout();
}

class _DeckData extends ContainerBoxParentData<RenderBox> {
  double natural = 0;
}

class _RenderDeck extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _DeckData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _DeckData> {
  _RenderDeck(this.position, this.rise, this.first, this.count, this.veil);

  final Animation<double> position, rise;
  int first, count;
  Color veil;

  static const _step = 10.0, _shrink = 0.05, _peeking = 2;

  /// Every card's height now.
  double _height = 0;

  /// What [_height] was last worked out from: it only grows until the cards
  /// are others.
  int _countThen = 0;
  double _firstThen = 0;

  double get _at => position.value.clamp(0.0, count - 1.0);

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _DeckData) child.parentData = _DeckData();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    position.addListener(markNeedsLayout);
    rise.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    position.removeListener(markNeedsLayout);
    rise.removeListener(markNeedsPaint);
    super.detach();
  }

  List<(int, RenderBox)> get _cards {
    final out = <(int, RenderBox)>[];
    var i = first;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      out.add((i++, c));
    }
    return out;
  }

  RenderBox? get _front {
    final front = _at.round();
    for (final (i, card) in _cards) {
      if (i == front) return card;
    }
    return null;
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final cards = _cards;
    var low = 0.0, high = 0.0;
    for (final (i, card) in cards) {
      card.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      final own = (card.parentData! as _DeckData).natural = card.size.height;
      if (i == _at.floor()) low = own;
      if (i == _at.ceil()) high = own;
    }
    final tall = lerpDouble(low, high, _at - _at.floor())!;
    final firstNow = first == 0 && cards.isNotEmpty
        ? (cards.first.$2.parentData! as _DeckData).natural
        : _firstThen;
    final others = count != _countThen || firstNow != _firstThen;
    _height = others ? tall : math.max(_height, tall);
    _countThen = count;
    _firstThen = firstNow;
    for (final (_, card) in cards) {
      if ((card.parentData! as _DeckData).natural >= _height) continue;
      card.layout(
        BoxConstraints(minWidth: width, maxWidth: width, minHeight: _height),
        parentUsesSize: true,
      );
    }
    size = constraints.constrain(
      Size(width, _height + _step * math.min(count - 1, _peeking)),
    );
  }

  /// How far back card [i] is: 0 in front, never more than what peeks out.
  double _depth(int i) =>
      i < _at ? 0 : (i - _at + 1 - rise.value).clamp(0.0, _peeking.toDouble());

  Matrix4 _place(int i) {
    final away = i < _at
        ? i - _at
        : i == 0
        ? -math.min(0.0, position.value)
        : 0.0;
    final depth = _depth(i), scale = 1 - _shrink * depth;
    return Matrix4.translationValues(
        away * (size.width + MobileMetrics.gutter) + size.width / 2,
        _height + _step * depth,
        0,
      )
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1))
      ..multiply(Matrix4.translationValues(-size.width / 2, -_height, 0));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final (i, card) in _cards.reversed) {
      if (i - _at <= -1) continue;
      final depth = _depth(i);
      final box = Offset.zero & Size(size.width, _height);
      final shape = cruShape(CruRadius.card);

      void draw(PaintingContext context, Offset offset) {
        // Taller than the front card for now: cut to its height.
        if (card.size.height > _height + 0.5) {
          context.pushClipPath(
            needsCompositing,
            offset,
            box,
            shape.getOuterPath(box),
            (context, offset) => context.paintChild(card, offset),
          );
        } else {
          context.paintChild(card, offset);
        }
        if (depth > 0) {
          context.canvas.drawPath(
            shape.getOuterPath(box.shift(offset)),
            Paint()
              ..color = veil.withValues(alpha: math.min(depth * 0.34, 0.6)),
          );
        }
      }

      context.pushTransform(needsCompositing, offset, _place(i), (
        context,
        offset,
      ) {
        // Wholly behind another: only its lower edge can be seen, unless the
        // first card is being pulled off it to the right.
        if (rise.value == 1 && position.value >= 0 && depth >= 1) {
          context.pushClipRect(
            needsCompositing,
            offset,
            Rect.fromLTRB(
              0,
              math.max(0, _height - CruRadius.card * 2),
              size.width,
              _height + 1,
            ),
            draw,
          );
        } else {
          draw(context, offset);
        }
      });
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    for (final (i, card) in _cards) {
      if (card == child) transform.multiply(_place(i));
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final front = _front;
    return front != null &&
        result.addWithPaintTransform(
          transform: _place(_at.round()),
          position: position,
          hitTest: (result, at) => front.hitTest(result, position: at),
        );
  }

  /// Only the front card is read out.
  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final front = _front;
    if (front != null) visitor(front);
  }
}

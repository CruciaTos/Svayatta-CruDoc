import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The Curo composer's surface: the chat bar on Home and the input in the
/// open chat are this same pill, so the bar can turn into the composer
/// without a visible change.
///
/// Day keeps the plain surface fill. Evening uses the raised [CruColors.inset]
/// grey, which stands off the near-black page, with a faint inner shadow
/// along the top edge.
class CuroPill extends StatelessWidget {
  const CuroPill({
    super.key,
    required this.child,
    this.fixedHeight = false,
    this.padding = const EdgeInsets.only(
      left: CruSpace.s16,
      right: CruSpace.s8,
    ),
  });

  /// One line tall, and the radius that makes it a full pill.
  static const height = 56.0;
  static const radius = height / 2;

  final Widget child;

  /// Exactly [height] tall (the bar); otherwise at least that, growing with
  /// its content (the composer).
  final bool fixedHeight;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final evening = c.isEvening;
    return Container(
      constraints: fixedHeight
          ? const BoxConstraints.tightFor(height: height)
          : const BoxConstraints(minHeight: height),
      decoration: BoxDecoration(
        color: evening ? c.inset : c.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.separator),
        boxShadow: c.paneShadow,
      ),
      child: CustomPaint(
        painter: evening
            ? _InnerShadowPainter(
                color: c.scrim.withValues(alpha: 0.28),
                radius: radius,
              )
            : null,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// An inset shadow: Flutter has none, so blur the area outside the rounded
/// rectangle, shifted down a little, and keep only what falls inside it.
class _InnerShadowPainter extends CustomPainter {
  const _InnerShadowPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  static const _offset = 2.0;
  static const _sigma = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(radius, size.shortestSide / 2);
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(r),
    );
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rrect.outerRect.inflate(_sigma * 4 + _offset))
      ..addRRect(rrect.shift(const Offset(0, _offset)));
    canvas
      ..save()
      ..clipRRect(rrect)
      ..drawPath(
        outside,
        Paint()
          ..color = color
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, _sigma),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_InnerShadowPainter old) =>
      old.color != color || old.radius != radius;
}

/// Cycles through [questions], typing each one over the last from left to
/// right: at step k the first k characters are the new question and the rest
/// is still the old one, until the old tail is gone. No deleting phase.
class CuroHintTyper {
  CuroHintTyper({
    required this.questions,
    required this.canRun,
    required this.instant,
    this.every = const Duration(seconds: 20),
    this.perCharacter = const Duration(milliseconds: 35),
  }) : text = ValueNotifier(questions.first);

  final List<String> questions;

  /// False while the bar is off screen or covered: a rotation then waits.
  final bool Function() canRun;

  /// True when the person asked for reduced motion: swap with no typing.
  final bool Function() instant;
  final Duration every;
  final Duration perCharacter;

  /// What the bar shows right now, mid-typing included.
  final ValueNotifier<String> text;

  int _index = 0;
  LifecyclePeriodicTimer? _rotate;
  LifecyclePeriodicTimer? _type;

  /// The question the bar is settled on (or typing towards).
  String get target => questions[_index];

  void start() {
    _rotate ??= LifecyclePeriodicTimer(every, (_) => _next());
  }

  /// Stops rotating and settles on the current question at once.
  void pause() {
    _rotate?.cancel();
    _rotate = null;
    finish();
  }

  /// Completes a typing in progress.
  void finish() {
    _type?.cancel();
    _type = null;
    text.value = target;
  }

  void _next() {
    if (!canRun() || questions.length < 2) return;
    final old = text.value;
    _index = (_index + 1) % questions.length;
    final next = target;
    _type?.cancel();
    if (instant()) {
      text.value = next;
      return;
    }
    final steps = next.length > old.length ? next.length : old.length;
    var k = 0;
    _type = LifecyclePeriodicTimer(perCharacter, (timer) {
      k++;
      if (k >= steps) {
        timer.cancel();
        _type = null;
        text.value = next;
        return;
      }
      final typed = next.substring(0, math.min(k, next.length));
      final tail = k < old.length ? old.substring(k) : '';
      text.value = typed + tail;
    });
  }

  void dispose() {
    _rotate?.cancel();
    _type?.cancel();
    text.dispose();
  }
}

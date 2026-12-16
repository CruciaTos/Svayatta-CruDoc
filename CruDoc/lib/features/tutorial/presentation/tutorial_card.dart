import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/tutorial/domain/tutorial_step.dart';

import 'package:doctor_management_app/features/tutorial/presentation/tutorial_controller.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The tour's card: title, one line of body, progress, and Skip / Back /
/// Next. The welcome card carries the app mark and "Start tour" instead.
class TutorialCard extends StatelessWidget {
  const TutorialCard({
    super.key,
    required this.state,
    required this.onNext,
    required this.onBack,
    required this.onSkip,
  });

  final TutorialState state;
  final VoidCallback onNext;
  final VoidCallback onBack;
  final VoidCallback onSkip;

  /// What a screen reader announces as the card changes.
  static String announcement(TutorialState s) {
    final welcome = s.step?.isWelcome ?? false;
    final lead = welcome ? '' : 'Step ${s.position} of ${s.total}. ';
    return '$lead${s.title}. ${s.body}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final step = state.step;
    if (step == null) return const SizedBox.shrink();
    final welcome = step.isWelcome;

    return Semantics(
      container: true,
      liveRegion: true,
      label: announcement(state),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: c.surface,
          shape: cruShape(
            CruRadius.card,
            side: BorderSide(color: c.cardBorder),
          ),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(CruSpace.s20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (welcome) ...[
                const _AppMark(),
                const SizedBox(height: CruSpace.s16),
              ],
              if (step.ai) ...[
                const _AiBadge(),
                const SizedBox(height: CruSpace.s12),
              ],
              ExcludeSemantics(
                child: Row(
                  children: [
                    if (step.icon != null && !welcome) ...[
                      _StepIcon(icon: step.icon!, ai: step.ai),
                      const SizedBox(width: CruSpace.s12),
                    ],
                    Expanded(
                      child: Text(
                        state.title,
                        style: CruType.title2.tint(c.label),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: CruSpace.s8),
              ExcludeSemantics(
                child: Text(state.body, style: CruType.body.tint(c.label2)),
              ),
              if (step.gesture != null) ...[
                const SizedBox(height: CruSpace.s16),
                ExcludeSemantics(
                  child: _GestureDemo(
                    key: ValueKey(step.id),
                    gesture: step.gesture!,
                  ),
                ),
              ],
              if (!welcome) ...[
                const SizedBox(height: CruSpace.s16),
                ExcludeSemantics(
                  child: _Progress(
                    position: state.position,
                    total: state.total,
                  ),
                ),
              ],
              const SizedBox(height: CruSpace.s20),
              // Tab order follows the row: Skip, Back, Next.
              Row(
                children: [
                  _SkipButton(onPressed: onSkip),
                  const Spacer(),
                  if (!state.isFirst) ...[
                    CruButton(
                      label: 'Back',
                      kind: CruButtonKind.inset,
                      semanticLabel: 'Previous step',
                      onPressed: onBack,
                    ),
                    const SizedBox(width: CruSpace.s8),
                  ],
                  CruButton(
                    label: welcome
                        ? 'Start tour'
                        : state.isLast
                        ? 'Done'
                        : 'Next',
                    semanticLabel: welcome
                        ? 'Start tour'
                        : state.isLast
                        ? 'Finish tour'
                        : 'Next step',
                    onPressed: onNext,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The CruDoc mark, as in the sidebar.
class _AppMark extends StatelessWidget {
  const _AppMark();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return ExcludeSemantics(
      child: Container(
        width: CruSize.appMark,
        height: CruSize.appMark,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: c.accent,
          shape: cruShape(CruRadius.appMark),
        ),
        child: CruIcon(
          CruIcons.plus,
          size: 16,
          strokeWidth: 3.4,
          color: c.onAccent,
        ),
      ),
    );
  }
}

/// Violet is for AI only: this badge sits on the scribe step alone.
class _AiBadge extends StatelessWidget {
  const _AiBadge();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s8,
        vertical: CruSpace.s4,
      ),
      decoration: ShapeDecoration(
        color: c.aiTint,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CruIcon(CruIcons.sparkle, size: 13, color: c.ai),
          const SizedBox(width: CruSpace.s4),
          Text('AI', style: CruType.micro.w600.tint(c.ai)),
        ],
      ),
    );
  }
}

/// A filling bar plus "2 of 7".
class _Progress extends StatelessWidget {
  const _Progress({required this.position, required this.total});

  final int position;
  final int total;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final value = total == 0 ? 0.0 : position / total;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(CruRadius.full),
            child: SizedBox(
              height: CruSpace.s4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: c.track),
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: value),
                    duration: CruMotion.of(context, CruMotion.standard),
                    curve: CruMotion.curve,
                    builder: (context, v, _) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: v,
                      child: ColoredBox(color: c.accent),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: CruSpace.s12),
        Text(
          '$position of $total',
          style: CruType.caption.tabular.tint(c.label2),
        ),
      ],
    );
  }
}

/// The step's icon in a soft tile (violet on the AI step only).
class _StepIcon extends StatelessWidget {
  const _StepIcon({required this.icon, required this.ai});

  final CruIconData icon;
  final bool ai;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      width: CruSize.control,
      height: CruSize.control,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: ai ? c.aiTint : c.inset,
        shape: cruShape(CruRadius.iconTile),
      ),
      child: CruIcon(icon, size: 20, color: ai ? c.ai : c.label),
    );
  }
}

/// A fingertip acting out [gesture] on a strip, looping. Still (the end
/// pose) when motion is reduced.
class _GestureDemo extends StatefulWidget {
  const _GestureDemo({super.key, required this.gesture});

  final TutorialGesture gesture;

  @override
  State<_GestureDemo> createState() => _GestureDemoState();
}

class _GestureDemoState extends State<_GestureDemo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = CruMotion.of(context, CruMotion.standard) == Duration.zero;
    if (reduced) {
      _loop
        ..stop()
        ..value = 0.6;
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      height: 64,
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.control),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedBuilder(
        animation: _loop,
        builder: (context, _) => CustomPaint(
          painter: _GesturePainter(
            gesture: widget.gesture,
            t: _loop.value,
            finger: c.label,
            row: c.surface,
            ring: c.label3,
            done: c.green,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _GesturePainter extends CustomPainter {
  _GesturePainter({
    required this.gesture,
    required this.t,
    required this.finger,
    required this.row,
    required this.ring,
    required this.done,
  });

  final TutorialGesture gesture;
  final double t;
  final Color finger;
  final Color row;
  final Color ring;
  final Color done;

  static double _ease(double x) => Curves.easeInOutCubic.transform(
    x.clamp(0.0, 1.0),
  );

  /// 0 → 1 over [a, b] of the loop.
  double _span(double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);

  void _finger(Canvas canvas, Offset at, double opacity, {double r = 11}) {
    canvas.drawCircle(
      at,
      r,
      Paint()..color = finger.withValues(alpha: 0.18 * opacity),
    );
    canvas.drawCircle(
      at,
      r * 0.55,
      Paint()..color = finger.withValues(alpha: 0.55 * opacity),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    // Fade in at the start, out at the end of every loop.
    final fade = math.min(_span(0, 0.12), 1 - _span(0.82, 0.95));
    switch (gesture) {
      case TutorialGesture.swipe:
        // Three "screens" side by side sliding one page left.
        final shift = _ease(_span(0.15, 0.6));
        final w = size.width * 0.42;
        final gap = CruSpace.s8;
        final x0 = (size.width - w) / 2 - shift * (w + gap);
        for (var i = 0; i < 3; i++) {
          final r = RRect.fromRectAndRadius(
            Rect.fromLTWH(x0 + i * (w + gap), 10, w, size.height - 20),
            const Radius.circular(CruRadius.iconTile),
          );
          canvas.drawRRect(r, Paint()..color = row);
        }
        final fx = size.width * (0.72 - 0.44 * _ease(_span(0.15, 0.6)));
        _finger(canvas, Offset(fx, cy), fade);
      case TutorialGesture.swipeRight:
        final rowRect = Rect.fromLTWH(
          CruSpace.s12,
          12,
          size.width - CruSpace.s24,
          size.height - 24,
        );
        final slide = _ease(_span(0.15, 0.55)) * rowRect.width * 0.38;
        final back = _ease(_span(0.7, 0.85)) * slide;
        final dx = slide - back;
        // The action showing from under the row.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rowRect,
            const Radius.circular(CruRadius.iconTile),
          ),
          Paint()..color = done.withValues(alpha: 0.85),
        );
        final tick = Path()
          ..moveTo(rowRect.left + 16, cy)
          ..lineTo(rowRect.left + 22, cy + 6)
          ..lineTo(rowRect.left + 33, cy - 6);
        canvas.drawPath(
          tick,
          Paint()
            ..color = row.withValues(alpha: (dx / 30).clamp(0.0, 1.0))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rowRect.shift(Offset(dx, 0)),
            const Radius.circular(CruRadius.iconTile),
          ),
          Paint()..color = row,
        );
        _finger(canvas, Offset(rowRect.left + 40 + dx, cy), fade);
      case TutorialGesture.hold:
        final c = Offset(size.width / 2, cy);
        // A ring fills while the finger stays down.
        final fill = _span(0.15, 0.7);
        final rect = Rect.fromCircle(center: c, radius: 20);
        canvas.drawArc(
          rect,
          -math.pi / 2,
          2 * math.pi,
          false,
          Paint()
            ..color = ring.withValues(alpha: 0.35 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
        canvas.drawArc(
          rect,
          -math.pi / 2,
          2 * math.pi * fill,
          false,
          Paint()
            ..color = finger.withValues(alpha: 0.7 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round,
        );
        _finger(canvas, c, fade, r: 11 + 2 * fill);
      case TutorialGesture.tap:
        final c = Offset(size.width / 2, cy);
        final ripple = _span(0.2, 0.6);
        canvas.drawCircle(
          c,
          10 + 18 * _ease(ripple),
          Paint()
            ..color = ring.withValues(alpha: 0.5 * (1 - ripple) * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        final press = t > 0.18 && t < 0.3 ? 0.85 : 1.0;
        _finger(canvas, c, fade, r: 11 * press);
    }
  }

  @override
  bool shouldRepaint(_GesturePainter old) =>
      old.t != t || old.gesture != gesture || old.finger != finger;
}

/// Plain text on a capsule that fills on hover.
class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onPressed,
      semanticLabel: 'Skip tour',
      scaleOnPress: false,
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        height: CruSize.control,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: hovered ? c.hoverFill : Colors.transparent,
          shape: const StadiumBorder(),
        ),
        child: Text('Skip', style: CruType.text.w500.tint(c.label2)),
      ),
    );
  }
}

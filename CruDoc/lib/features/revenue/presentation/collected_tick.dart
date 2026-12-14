import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The full-screen "collected" moment: a green disc grows, its tick draws,
/// the amount follows. Closes itself, or on a tap.
Future<void> showCollectedTick(
  BuildContext context, {
  required String amount,
  required String detail,
}) {
  unawaited(HapticFeedback.mediumImpact());
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) => _Tick(amount: amount, detail: detail),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

class _Tick extends StatefulWidget {
  const _Tick({required this.amount, required this.detail});

  final String amount;
  final String detail;

  @override
  State<_Tick> createState() => _TickState();
}

class _TickState extends State<_Tick> with SingleTickerProviderStateMixin {
  static const double _size = 112;

  late final AnimationController _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();
  Timer? _close;

  @override
  void initState() {
    super.initState();
    _close = Timer(const Duration(milliseconds: 2200), _done);
  }

  void _done() {
    _close?.cancel();
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _close?.cancel();
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Animation<double> part(double from, double to) => CurvedAnimation(
      parent: _run,
      curve: Interval(from, to, curve: Curves.easeOutCubic),
    );
    final disc = part(0, 0.4);
    final tick = part(0.3, 0.7);
    final ring = part(0.35, 1);
    final words = part(0.55, 0.9);
    return Material(
      color: c.surface,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _done,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _run,
                builder: (context, _) => CustomPaint(
                  size: const Size.square(_size),
                  painter: _TickPainter(
                    disc: disc.value,
                    tick: tick.value,
                    ring: ring.value,
                    fill: c.green,
                    stroke: c.surface,
                  ),
                ),
              ),
              const SizedBox(height: CruSpace.s32),
              FadeTransition(
                opacity: words,
                child: Column(
                  children: [
                    Text(
                      widget.amount,
                      style: CruType.largeTitle.tabular.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    Text(widget.detail, style: CruType.text.tint(c.label2)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  const _TickPainter({
    required this.disc,
    required this.tick,
    required this.ring,
    required this.fill,
    required this.stroke,
  });

  final double disc;
  final double tick;
  final double ring;
  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.center(Offset.zero);
    final r = size.width / 2;
    // A ring that spreads out from the disc and fades.
    if (ring > 0 && ring < 1) {
      canvas.drawCircle(
        mid,
        r * (1 + ring * 0.7),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = fill.withValues(alpha: 0.5 * (1 - ring)),
      );
    }
    canvas.drawCircle(mid, r * disc, Paint()..color = fill);
    if (tick <= 0) return;
    final path = Path()
      ..moveTo(size.width * 0.28, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.67)
      ..lineTo(size.width * 0.73, size.height * 0.37);
    final line = path.computeMetrics().first;
    canvas.drawPath(
      line.extractPath(0, line.length * tick),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = stroke,
    );
  }

  @override
  bool shouldRepaint(_TickPainter old) =>
      old.disc != disc || old.tick != tick || old.ring != ring;
}

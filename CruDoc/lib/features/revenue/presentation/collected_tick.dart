import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The full-screen "collected" moment: a green disc grows, its tick draws,
/// the amount follows.
///
/// With no [onShare] it closes itself, or on a tap. Given one, it waits:
/// the receipt is the point of the screen, so it stays until the user has
/// shared it or said Done.
Future<void> showCollectedTick(
  BuildContext context, {
  required String amount,
  required String detail,
  Future<String?> Function()? onShare,
}) {
  unawaited(HapticFeedback.mediumImpact());
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) =>
        _Tick(amount: amount, detail: detail, onShare: onShare),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

/// The "payment received" moment for money the bank's SMS has confirmed:
/// green floods the screen from the middle, a white disc draws its tick, a
/// ring of dots bursts out, and the amount follows. Only for a credit the
/// bank reported; a payment marked by hand gets [showCollectedTick].
Future<void> showBankConfirmedTick(
  BuildContext context, {
  required String amount,
  required String detail,
  String? reference,
}) {
  unawaited(HapticFeedback.heavyImpact());
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) =>
        _Confirmed(amount: amount, detail: detail, reference: reference),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

class _Confirmed extends StatefulWidget {
  const _Confirmed({
    required this.amount,
    required this.detail,
    this.reference,
  });

  final String amount;
  final String detail;
  final String? reference;

  @override
  State<_Confirmed> createState() => _ConfirmedState();
}

class _ConfirmedState extends State<_Confirmed>
    with SingleTickerProviderStateMixin {
  static const double _size = 112;

  late final AnimationController _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..forward();
  Timer? _close;

  @override
  void initState() {
    super.initState();
    // A second, lighter tap as the tick lands.
    Timer(const Duration(milliseconds: 520), HapticFeedback.lightImpact);
    _close = Timer(const Duration(milliseconds: 2800), _done);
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
    final flood = part(0, 0.35);
    final disc = part(0.2, 0.45);
    final tick = part(0.35, 0.6);
    final burst = part(0.4, 1);
    final words = part(0.55, 0.85);
    return Material(
      color: c.surface,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _done,
        child: AnimatedBuilder(
          animation: _run,
          builder: (context, _) => CustomPaint(
            painter: _FloodPainter(progress: flood.value, color: c.green),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: const Size.square(_size),
                    painter: _ConfirmedPainter(
                      disc: disc.value,
                      tick: tick.value,
                      burst: burst.value,
                      disk: c.surface,
                      mark: c.green,
                    ),
                  ),
                  const SizedBox(height: CruSpace.s32),
                  FadeTransition(
                    opacity: words,
                    child: Column(
                      children: [
                        Text(
                          widget.amount,
                          style: CruType.largeTitle.tabular.tint(c.surface),
                        ),
                        const SizedBox(height: CruSpace.s8),
                        Text(
                          widget.detail,
                          style: CruType.text.tint(c.surface),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: CruSpace.s4),
                        Text(
                          [
                            'Confirmed by bank SMS',
                            if (widget.reference case final ref?) 'Ref $ref',
                          ].join(' · '),
                          style: CruType.caption.tabular.tint(
                            c.surface.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Green growing from the middle until it covers the screen.
class _FloodPainter extends CustomPainter {
  const _FloodPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final mid = size.center(Offset.zero);
    final reach = (size.width * size.width + size.height * size.height);
    canvas.drawCircle(mid, progress * 0.5 * math.sqrt(reach), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_FloodPainter old) => old.progress != progress;
}

class _ConfirmedPainter extends CustomPainter {
  const _ConfirmedPainter({
    required this.disc,
    required this.tick,
    required this.burst,
    required this.disk,
    required this.mark,
  });

  final double disc;
  final double tick;
  final double burst;
  final Color disk;
  final Color mark;

  static const _dots = 12;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.center(Offset.zero);
    final r = size.width / 2;
    // Dots flying out from the disc and fading, like a soft confetti ring.
    if (burst > 0 && burst < 1) {
      final dot = Paint()..color = disk.withValues(alpha: 0.9 * (1 - burst));
      for (var i = 0; i < _dots; i++) {
        final angle = i * 2 * math.pi / _dots;
        final distance = r * (1.05 + burst * (i.isEven ? 0.85 : 0.6));
        final at = mid + Offset.fromDirection(angle, distance);
        canvas.drawCircle(at, (i.isEven ? 4.0 : 3.0) * (1 - burst * 0.6), dot);
      }
    }
    canvas.drawCircle(mid, r * disc, Paint()..color = disk);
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
        ..color = mark,
    );
  }

  @override
  bool shouldRepaint(_ConfirmedPainter old) =>
      old.disc != disc || old.tick != tick || old.burst != burst;
}

class _Tick extends StatefulWidget {
  const _Tick({required this.amount, required this.detail, this.onShare});

  final String amount;
  final String detail;

  /// Does the sending. Returns a line to show when it worked -- "Sent to
  /// Rahul on WhatsApp" -- or null when there is nothing to say.
  final Future<String?> Function()? onShare;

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
  bool _sharing = false;
  String? _shareError;
  String? _shareNote;

  @override
  void initState() {
    super.initState();
    // With a receipt to hand over, the screen waits for the user instead.
    if (widget.onShare == null) {
      _close = Timer(const Duration(milliseconds: 2200), _done);
    }
  }

  /// Share invoice, then Done. Only when the caller gave us something to
  /// share -- otherwise the screen is a flash of confirmation and closes
  /// itself. Width is pinned so the buttons never meet unbounded
  /// constraints inside the shrink-wrapped Column above them.
  Widget _actions(CruColors c) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 360),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s24,
        CruSpace.s32,
        CruSpace.s24,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CruButton(
            label: _sharing ? 'Sending\u2026' : 'Send invoice',
            icon: CruIcons.share,
            expand: true,
            large: true,
            onPressed: _sharing ? null : _share,
          ),
          if (_shareNote case final n?) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              n,
              textAlign: TextAlign.center,
              style: CruType.subhead.tint(c.greenText),
            ),
          ],
          if (_shareError case final e?) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              e,
              textAlign: TextAlign.center,
              style: CruType.subhead.tint(c.redText),
            ),
          ],
          const SizedBox(height: CruSpace.s8),
          CruButton(
            label: 'Done',
            kind: CruButtonKind.inset,
            expand: true,
            large: true,
            onPressed: _sharing ? null : _done,
          ),
        ],
      ),
    ),
  );

  Future<void> _share() async {
    final share = widget.onShare;
    if (share == null || _sharing) return;
    setState(() {
      _sharing = true;
      _shareError = null;
      _shareNote = null;
    });
    try {
      final note = await share();
      if (mounted) {
        setState(() {
          _sharing = false;
          _shareNote = note;
        });
      }
    } catch (e) {
      debugPrint('share receipt failed: $e');
      if (!mounted) return;
      setState(() {
        _sharing = false;
        _shareError = "Couldn't prepare the receipt. Try again.";
      });
    }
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
        onTap: widget.onShare == null ? _done : null,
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
              if (widget.onShare != null) _actions(c),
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

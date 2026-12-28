import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_insights.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const double _plotHeight = 148;

/// Room above the plot for the highest dot and its ring.
const double _plotTop = 8;

/// Room at the right for the scale ("₹2k").
const double _scaleWidth = 38;

/// The page's lead card, on ink: what came in, how it compares, and the
/// shape of it. "Total" is the running total against the last period (the
/// dashed line); "Daily" is each day on its own. A tap shows one point, a
/// long press slides along them; a plain sideways drag is left to the page.
class RevenueTrendCard extends StatefulWidget {
  const RevenueTrendCard({super.key, required this.overview, this.running});

  final RevenueOverview overview;

  /// Null on Today, which only has bars.
  final RunningTotal? running;

  @override
  State<RevenueTrendCard> createState() => _RevenueTrendCardState();
}

class _RevenueTrendCardState extends State<RevenueTrendCard> {
  bool _daily = false;
  int? _picked;

  bool get _bars => _daily || widget.running == null;

  List<ChartBar> get _chartBars => widget.overview.chart.bars;

  /// Points along the bottom, and how many of them have happened.
  int get _slots => _bars ? _chartBars.length : widget.running!.slots;
  int get _live => _bars
      ? _chartBars.where((b) => b.kind != BarKind.future).length
      : widget.running!.current.length;

  /// Null once new data has fewer points than the picked one.
  int? get _shown {
    final i = _picked;
    return i == null || i >= _live ? null : i;
  }

  int? _at(double dx, double width) {
    if (_slots == 0 || _live == 0 || width <= 0) return null;
    final i = _bars
        ? (dx / (width / _slots)).floor()
        : (dx / width * (_slots - 1)).round();
    return i.clamp(0, _live - 1);
  }

  void _tap(int? i) {
    if (i == null) return;
    MobileHaptics.select();
    setState(() => _picked = i == _picked ? null : i);
  }

  void _slide(int? i) {
    if (i == null || i == _picked) return;
    MobileHaptics.select();
    setState(() => _picked = i);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru.onInk();
    final o = widget.overview;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: cruShape(MobileCard.radius),
        gradient: const LinearGradient(
          begin: Alignment.bottomLeft,
          end: Alignment.topRight,
          colors: [CruBrand.ink900, CruBrand.ink800, CruBrand.ink600],
          stops: [0, 0.45, 1],
        ),
        shadows: [
          BoxShadow(
            color: CruBrand.ink800.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _title(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.subhead.tint(c.label2),
                  ),
                ),
                if (widget.running != null) ...[
                  const SizedBox(width: CruSpace.s8),
                  _ViewSwitch(
                    daily: _daily,
                    dailyLabel: o.window.period == RevenuePeriod.year
                        ? 'Monthly'
                        : 'Daily',
                    onChanged: (v) => setState(() {
                      _daily = v;
                      _picked = null;
                    }),
                  ),
                ] else if (o.chart.note != null)
                  Text(
                    o.chart.note!,
                    style: MobileType.caption.tint(c.label2),
                  ),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                DashFormat.rupees(_amount()),
                style: MobileType.metric.copyWith(
                  fontSize: 36,
                  height: 44 / 36,
                  letterSpacing: -1,
                  color: c.label,
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s4),
            _caption(c),
            const SizedBox(height: CruSpace.s16),
            _chart(c),
            if (!_bars && widget.running!.previous != null) ...[
              const SizedBox(height: CruSpace.s12),
              _legend(c),
            ],
          ],
        ),
      ),
    );
  }

  /// "Tuesday, 1 September" out of "Tuesday, 1 September: ₹3,000".
  static String _name(ChartBar b) {
    final at = b.semantic.lastIndexOf(':');
    return at < 0 ? b.semantic : b.semantic.substring(0, at);
  }

  String _title() {
    final i = _shown;
    if (i == null) return 'Collected';
    if (_bars) return _name(_chartBars[i]);
    final d = widget.running!.dates[i];
    return widget.overview.window.period == RevenuePeriod.year
        ? 'Up to ${DateFormat('MMMM').format(d)}'
        : 'Up to ${DateFormat('d MMMM').format(d)}';
  }

  double _amount() {
    final i = _shown;
    if (i == null) return widget.overview.collected;
    return _bars ? _chartBars[i].amount : widget.running!.current[i];
  }

  Widget _caption(CruColors c) {
    final o = widget.overview;
    final quiet = MobileType.caption.tabular.tint(c.label2);
    Widget line(String text) =>
        Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet);
    // As tall as the pill, so picking a point never moves the chart.
    Widget box(Widget child) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: child,
      ),
    );

    final i = _shown;
    if (i != null) {
      final before = _bars ? null : widget.running!.previous;
      return box(
        line(
          before != null && i < before.length
              ? '${DashFormat.rupees(before[i])} by then '
                    '${widget.running!.previousLabel}'
              : 'Tap again for the total',
        ),
      );
    }
    final pct = o.comparison.percent;
    if (pct == null) {
      // No percentage of nothing: "August, same days: ₹0".
      final then = o.comparisonLabel;
      return box(
        line(
          '${then[0].toUpperCase()}${then.substring(1)}: '
          '${DashFormat.rupees(0)}',
        ),
      );
    }
    if (pct == 0) return box(line('Same as ${o.comparisonLabel}'));
    return box(
      Row(
        children: [
          Container(
            constraints: const BoxConstraints(minHeight: 24),
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s8),
            decoration: ShapeDecoration(
              color: c.inset,
              shape: const StadiumBorder(),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CruIcon(
                  pct > 0 ? CruIcons.arrowUp : CruIcons.arrowDown,
                  size: 12,
                  strokeWidth: 2.4,
                  color: c.label,
                  semanticLabel: pct > 0 ? 'Up' : 'Down',
                ),
                const SizedBox(width: CruSpace.s4),
                Text(
                  '${pct.abs()}%',
                  style: MobileType.micro.w600.tabular.tint(c.label),
                ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s8),
          Expanded(child: line('vs ${o.comparisonLabel}')),
        ],
      ),
    );
  }

  Widget _chart(CruColors c) {
    if (_slots == 0) return const SizedBox.shrink();
    final scaler = MediaQuery.textScalerOf(context);
    final labels = scaler.scale(16) + CruSpace.s8;
    final running = widget.running;
    final high = _bars
        ? widget.overview.chart.scaleMax
        : math.max(running!.high, 1.0);
    final ticks = RevenueBuilder.niceTicks(high);

    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - _scaleWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // The chart speaks for itself below.
          excludeFromSemantics: true,
          onTapUp: (d) => _tap(_at(d.localPosition.dx, width)),
          onLongPressStart: (d) => _slide(_at(d.localPosition.dx, width)),
          onLongPressMoveUpdate: (d) => _slide(_at(d.localPosition.dx, width)),
          child: SizedBox(
            height: _plotTop + _plotHeight + labels,
            child: Stack(
              children: [
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_bars),
                    tween: Tween(begin: 0, end: 1),
                    duration: CruMotion.of(context),
                    curve: CruMotion.curve,
                    builder: (context, t, _) => CustomPaint(
                      painter: _TrendPainter(
                        bars: _bars ? _chartBars : null,
                        running: _bars ? null : running,
                        xLabels: _xLabels(),
                        ticks: ticks,
                        high: high,
                        picked: _shown,
                        reveal: t,
                        colors: c,
                        scaler: scaler,
                      ),
                    ),
                  ),
                ),
                if (_bars)
                  // One spoken, tappable stop for each day.
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: width,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, b) in _chartBars.indexed)
                          Expanded(
                            child: Semantics(
                              label: b.semantic,
                              selected: i == _shown,
                              onTap: i < _live ? () => _tap(i) : null,
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  )
                else
                  Positioned.fill(
                    child: Semantics(
                      label: _spoken(running!),
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _spoken(RunningTotal r) {
    final at = r.current.length - 1;
    final before = r.previous;
    return [
      'Running total, ${DashFormat.rupees(at < 0 ? 0 : r.current[at])} so far',
      if (before != null && at >= 0 && at < before.length)
        '${DashFormat.rupees(before[at])} by then ${r.previousLabel}',
      if (before != null)
        '${DashFormat.rupees(before.last)} in all ${r.previousLabel}',
    ].join('. ');
  }

  /// Text under each slot; null for none.
  List<String?> _xLabels() {
    final n = _slots;
    final period = widget.overview.window.period;
    if (period == RevenuePeriod.year) {
      // Twelve months only fit as initials.
      return [
        for (var m = 1; m <= n; m++)
          DateFormat('MMM').format(DateTime(2000, m)).substring(0, 1),
      ];
    }
    if (n == 7) {
      final monday = widget.overview.window.full.start;
      final start = RevenueBuilder.weekStart(monday);
      return [
        for (var i = 0; i < 7; i++)
          DateFormat('EEE').format(RevenueBuilder.addDays(start, i)),
      ];
    }
    return [
      for (var i = 0; i < n; i++)
        i == 0 || (i + 1) % 7 == 0 ? '${i + 1}' : null,
    ];
  }

  Widget _legend(CruColors c) {
    final period = widget.overview.window.period;
    final now = switch (period) {
      RevenuePeriod.week => 'This week',
      RevenuePeriod.year => 'This year',
      _ => 'This month',
    };
    final then = widget.running!.previousLabel;
    Widget key(String text, {required bool dashed}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size(18, 3),
          painter: _KeyPainter(
            color: dashed ? c.label3 : c.label,
            dashed: dashed,
          ),
        ),
        const SizedBox(width: CruSpace.s6),
        Text(text, style: MobileType.caption.tint(c.label2)),
      ],
    );
    return Wrap(
      spacing: CruSpace.s16,
      runSpacing: CruSpace.s4,
      children: [
        key(now, dashed: false),
        key('${then[0].toUpperCase()}${then.substring(1)}', dashed: true),
      ],
    );
  }
}

/// "Total | Daily" on the ink card: the chosen one is white.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({
    required this.daily,
    required this.dailyLabel,
    required this.onChanged,
  });

  final bool daily;
  final String dailyLabel;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru.onInk();
    Widget option(String label, bool value) {
      final on = daily == value;
      return Semantics(
        selected: on,
        child: CruPressable(
          onTap: () {
            if (on) return;
            MobileHaptics.select();
            onChanged(value);
          },
          semanticLabel: label,
          scaleOnPress: false,
          builder: (context, _) => AnimatedContainer(
            duration: CruMotion.of(context, CruMotion.fast),
            curve: CruMotion.curve,
            constraints: const BoxConstraints(minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: CruBrand.white.withValues(alpha: on ? 1 : 0),
              shape: const StadiumBorder(),
            ),
            child: Text(
              label,
              style: MobileType.micro.tint(on ? CruBrand.ink800 : c.label2),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(CruSpace.s2),
      decoration: ShapeDecoration(color: c.inset, shape: const StadiumBorder()),
      // An aligned child would take all the width it is given.
      child: IntrinsicWidth(
        child: Row(
          children: [
            Expanded(child: option('Total', false)),
            Expanded(child: option(dailyLabel, true)),
          ],
        ),
      ),
    );
  }
}

/// Draws one of two charts on the same scale lines: [bars], or [running]
/// as a filled line with the last period dashed behind it.
class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.bars,
    required this.running,
    required this.xLabels,
    required this.ticks,
    required this.high,
    required this.picked,
    required this.reveal,
    required this.colors,
    required this.scaler,
  });

  final List<ChartBar>? bars;
  final RunningTotal? running;
  final List<String?> xLabels;
  final List<double> ticks;

  /// The amount at the top of the plot.
  final double high;
  final int? picked;

  /// 0 to 1 as the chart comes in.
  final double reveal;
  final CruColors colors;
  final TextScaler scaler;

  static const double _bottom = _plotTop + _plotHeight;

  double _y(double amount) =>
      _bottom - _plotHeight * (amount / high).clamp(0.0, 1.0);

  TextPainter _text(String s, Color color) => TextPainter(
    text: TextSpan(text: s, style: MobileType.micro.tabular.tint(color)),
    textDirection: ui.TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - _scaleWidth;
    final grid = Paint()
      ..color = CruBrand.white.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (final t in ticks) {
      final y = _y(t);
      canvas.drawLine(Offset(0, y), Offset(width, y), grid);
      final label = _text(DashFormat.rupeesCompact(t), colors.label2);
      label.paint(
        canvas,
        Offset(size.width - label.width, y - label.height / 2),
      );
      label.dispose();
    }
    if (bars != null) {
      _paintBars(canvas, width, bars!);
    } else if (running != null) {
      _paintLines(canvas, width, running!);
    }
  }

  void _xLabel(Canvas canvas, double x, double width, int i, bool strong) {
    final s = xLabels[i];
    if (s == null) return;
    final label = _text(s, strong ? colors.label : colors.label2);
    final left = (x - label.width / 2)
        .clamp(0.0, math.max(0.0, width - label.width))
        .toDouble();
    label.paint(canvas, Offset(left, _bottom + CruSpace.s8));
    label.dispose();
  }

  void _paintBars(Canvas canvas, double width, List<ChartBar> bars) {
    final slot = width / bars.length;
    final w = (slot - (bars.length > 16 ? 3 : 10)).clamp(
      2.0,
      CruSize.barWidth,
    );
    for (final (i, b) in bars.indexed) {
      final x = slot * (i + 0.5);
      final paid = b.amount > 0;
      final h = paid
          ? math.max(CruSize.barStub, (_bottom - _y(b.amount)) * reveal)
          : 3.0;
      final strong = picked == null ? b.isToday : i == picked;
      final alpha = strong
          ? 1.0
          : paid
          ? 0.5
          : b.kind == BarKind.future
          ? 0.1
          : 0.22;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(x - w / 2, _bottom - h, w, h),
          topLeft: Radius.circular(math.min(w / 2, 4)),
          topRight: Radius.circular(math.min(w / 2, 4)),
        ),
        Paint()..color = CruBrand.white.withValues(alpha: alpha),
      );
      _xLabel(canvas, x, width, i, strong);
    }
  }

  void _paintLines(Canvas canvas, double width, RunningTotal r) {
    final step = r.slots < 2 ? 0.0 : width / (r.slots - 1);
    List<Offset> points(List<double> v) => [
      for (final (i, a) in v.indexed) Offset(step * i, _y(a)),
    ];
    for (var i = 0; i < r.slots; i++) {
      _xLabel(canvas, step * i, width, i, i == (picked ?? -1));
    }

    canvas.save();
    // Drawn from the left as it comes in.
    canvas.clipRect(
      Rect.fromLTRB(-8, 0, (width + 16) * reveal, _bottom + 8),
    );
    final before = r.previous;
    if (before != null) {
      _dash(
        canvas,
        _smooth(points(before)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..color = colors.label3.withValues(alpha: 0.75),
      );
    }

    final now = points(r.current);
    if (now.isNotEmpty) {
      final line = _smooth(now);
      if (now.length > 1) {
        final area = Path.from(line)
          ..lineTo(now.last.dx, _bottom)
          ..lineTo(now.first.dx, _bottom)
          ..close();
        canvas.drawPath(
          area,
          Paint()
            ..shader = ui.Gradient.linear(
              const Offset(0, _plotTop),
              const Offset(0, _bottom),
              [
                CruBrand.white.withValues(alpha: 0.34),
                CruBrand.white.withValues(alpha: 0),
              ],
            ),
        );
        canvas.drawPath(
          line,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = CruBrand.white,
        );
      }
      final i = picked ?? now.length - 1;
      final at = now[i.clamp(0, now.length - 1)];
      if (picked != null) {
        canvas.drawLine(
          Offset(at.dx, _plotTop),
          Offset(at.dx, _bottom),
          Paint()
            ..color = CruBrand.white.withValues(alpha: 0.5)
            ..strokeWidth = 1,
        );
        if (before != null && i < before.length) {
          _dot(canvas, Offset(at.dx, _y(before[i])), 4, colors.label3);
        }
      }
      canvas.drawCircle(
        at,
        10,
        Paint()..color = CruBrand.white.withValues(alpha: 0.22),
      );
      _dot(canvas, at, 5, CruBrand.white);
    }
    canvas.restore();
  }

  /// A dot with an ink ring, so it stands clear of the lines.
  void _dot(Canvas canvas, Offset at, double radius, Color color) {
    canvas.drawCircle(at, radius + 2, Paint()..color = CruBrand.ink800);
    canvas.drawCircle(at, radius, Paint()..color = color);
  }

  void _dash(Canvas canvas, Path path, Paint paint) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), paint);
      }
    }
  }

  /// A curve through [p] that never dips below or rises above its points
  /// (monotone cubic), so a running total never looks like it fell.
  static Path _smooth(List<Offset> p) {
    final path = Path();
    if (p.isEmpty) return path;
    path.moveTo(p.first.dx, p.first.dy);
    if (p.length < 2) return path;
    final slope = [
      for (var i = 0; i < p.length - 1; i++)
        (p[i + 1].dy - p[i].dy) / (p[i + 1].dx - p[i].dx),
    ];
    double tangent(int i) {
      if (i == 0) return slope.first;
      if (i == p.length - 1) return slope.last;
      final a = slope[i - 1];
      final b = slope[i];
      return a * b <= 0 ? 0 : 2 * a * b / (a + b);
    }

    for (var i = 0; i < p.length - 1; i++) {
      final third = (p[i + 1].dx - p[i].dx) / 3;
      path.cubicTo(
        p[i].dx + third,
        p[i].dy + tangent(i) * third,
        p[i + 1].dx - third,
        p[i + 1].dy - tangent(i + 1) * third,
        p[i + 1].dx,
        p[i + 1].dy,
      );
    }
    return path;
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.bars != bars ||
      old.running != running ||
      old.high != high ||
      old.picked != picked ||
      old.reveal != reveal ||
      old.colors != colors ||
      old.scaler != scaler;
}

class _KeyPainter extends CustomPainter {
  _KeyPainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    if (!dashed) {
      canvas.drawLine(Offset(1, y), Offset(size.width - 1, y), paint);
      return;
    }
    for (var x = 1.0; x < size.width; x += 7) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + 2, size.width - 1), y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_KeyPainter old) =>
      old.color != color || old.dashed != dashed;
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_breakdown.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const double _cardHeight = 312;
const double _carouselViewport = 0.92;
const double _ringStroke = 7;

String _signedCompact(double amount) => amount < 0
    ? '−${DashFormat.rupeesCompact(amount.abs())}'
    : DashFormat.rupeesCompact(amount);

/// "Breakdown": horizontally swipeable cards for treatments, payment modes,
/// expenses (with recurring suggestions), and margin. Hides empty cards, and
/// collapses completely when no card has data.
class MobileRevenueBreakdown extends ConsumerWidget {
  const MobileRevenueBreakdown({
    super.key,
    required this.period,
    this.onAddRecurring,
    this.expenses = false,
  });

  final RevenuePeriod period;

  /// True on the Expenses tab: only the expense card. False (Insights):
  /// treatments, payment modes and margin.
  final bool expenses;
  final ValueChanged<RecurringSuggestion>? onAddRecurring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(recentRevenueEntriesProvider);
    final entries = async.hasError ? const <RevenueEntry>[] : async.value;
    if (entries == null) return const SizedBox.shrink();

    final now = ref.watch(dashboardNowProvider);
    final span = RevenueBuilder.window(period, now).toDate;

    final treatments = treatmentBreakdown(entries, span);
    final showTreatments =
        treatments.isNotEmpty &&
        !(treatments.length == 1 && treatments.first.name == 'Not tagged');

    final modes = paymentModeSplit(entries, span);
    final showModes = modes.isNotEmpty && !modes.every((m) => m.mode == null);

    final categories = expenseCategorySplit(entries, span);
    final suggestions = recurringSuggestions(entries, now);
    final showExpenses = categories.isNotEmpty || suggestions.isNotEmpty;

    final margin = marginSummary(entries, span);
    final showMargin = margin.collected > 0;

    final cards = <Widget>[
      if (!expenses && showTreatments)
        _TreatmentCard(rows: treatments.take(5).toList()),
      if (!expenses && showModes) _PaymentModeCard(rows: modes),
      if (expenses && showExpenses)
        _ExpenseCard(
          categories: categories,
          suggestions: suggestions,
          onAddRecurring: onAddRecurring,
        ),
      if (!expenses && showMargin) _MarginCard(summary: margin),
    ];

    if (cards.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MobileGroupTitle(
            expenses ? 'Where it went' : 'Breakdown',
            onBackground: true,
          ),
          const SizedBox(height: CruSpace.s4),
          _BreakdownCarousel(cards: cards),
        ],
      ),
    );
  }
}

class _BreakdownCarousel extends StatefulWidget {
  const _BreakdownCarousel({required this.cards});

  final List<Widget> cards;

  @override
  State<_BreakdownCarousel> createState() => _BreakdownCarouselState();
}

class _BreakdownCarouselState extends State<_BreakdownCarousel> {
  late final PageController _controller = PageController(
    viewportFraction: _carouselViewport,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.cards.length == 1) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          MobileMetrics.gutter,
          0,
          MobileMetrics.gutter,
          CruSpace.s16,
        ),
        child: SizedBox(height: _cardHeight, child: widget.cards.first),
      );
    }

    return SizedBox(
      height: _cardHeight + CruSpace.s16,
      child: Padding(
        padding: const EdgeInsets.only(left: MobileMetrics.gutter),
        child: PageView.builder(
          controller: _controller,
          padEnds: false,
          clipBehavior: Clip.none,
          itemCount: widget.cards.length,
          itemBuilder: (context, i) => Padding(
            padding: EdgeInsets.only(
              right: i == widget.cards.length - 1
                  ? MobileMetrics.gutter
                  : CruSpace.s12,
              bottom: CruSpace.s16,
            ),
            child: widget.cards[i],
          ),
        ),
      ),
    );
  }
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      height: _cardHeight,
      child: MobileCard(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: MobileType.groupLabel.tint(c.label)),
            const SizedBox(height: CruSpace.s12),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.share, required this.color});

  final double share;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final clamped = share.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(CruRadius.full),
      child: SizedBox(
        height: CruSpace.s4,
        child: DecoratedBox(
          decoration: BoxDecoration(color: c.inset),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: clamped),
              duration: CruMotion.of(context, CruMotion.standard),
              curve: CruMotion.curve,
              builder: (context, value, _) => FractionallySizedBox(
                widthFactor: value,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(CruRadius.full),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TreatmentCard extends StatelessWidget {
  const _TreatmentCard({required this.rows});

  final List<TreatmentBreakdown> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _BreakdownCard(
      title: 'By treatment',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: CruSpace.s10),
            _TreatmentRow(item: rows[i], colors: c),
          ],
        ],
      ),
    );
  }
}

class _TreatmentRow extends StatelessWidget {
  const _TreatmentRow({required this.item, required this.colors});

  final TreatmentBreakdown item;
  final CruColors colors;

  @override
  Widget build(BuildContext context) {
    final untagged = item.name == 'Not tagged';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileType.subhead.tint(
                  untagged ? colors.label2 : colors.label,
                ),
              ),
            ),
            const SizedBox(width: CruSpace.s8),
            Text(
              DashFormat.rupeesCompact(item.total),
              style: MobileType.subhead.w500.tabular.tint(colors.label),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s2),
        Row(
          children: [
            Expanded(
              child: _ShareBar(
                share: item.share,
                color: untagged ? colors.label3 : colors.accent,
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Text(
              '${item.count} · avg ${DashFormat.rupeesCompact(item.average)}',
              style: MobileType.micro.tabular.tint(colors.label3),
            ),
          ],
        ),
      ],
    );
  }
}

class _PaymentModeCard extends StatelessWidget {
  const _PaymentModeCard({required this.rows});

  final List<PaymentModeShare> rows;

  Color _colorFor(CruColors c, PaymentMode? mode) => switch (mode) {
    PaymentMode.upi ||
    PaymentMode.gpay ||
    PaymentMode.phonepe ||
    PaymentMode.paytm => mobileTone(c, MobileTone.teal).$2,
    PaymentMode.cash => mobileTone(c, MobileTone.green).$2,
    PaymentMode.card => mobileTone(c, MobileTone.indigo).$2,
    PaymentMode.bankTransfer => mobileTone(c, MobileTone.sky).$2,
    PaymentMode.cheque => mobileTone(c, MobileTone.slate).$2,
    PaymentMode.insurance => mobileTone(c, MobileTone.amber).$2,
    PaymentMode.other => mobileTone(c, MobileTone.sky).$2,
    null => c.label3,
  };

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _BreakdownCard(
      title: 'How they paid',
      // Scrolls: many modes can outgrow the fixed card height.
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                for (var i = 0; i < rows.length; i++)
                  Expanded(
                    flex: rows[i].total.round().clamp(1, 1 << 30),
                    child: Container(
                      height: CruSpace.s8,
                      margin: EdgeInsets.only(
                        right: i == rows.length - 1 ? 0 : CruSpace.s2,
                      ),
                      decoration: ShapeDecoration(
                        color: _colorFor(c, rows[i].mode),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: CruSpace.s16),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: CruSpace.s8),
              Row(
                children: [
                  Container(
                    width: CruSize.smallDot,
                    height: CruSize.smallDot,
                    decoration: BoxDecoration(
                      color: _colorFor(c, rows[i].mode),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Expanded(
                    child: Text(
                      rows[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MobileType.subhead.tint(
                        rows[i].mode == null ? c.label2 : c.label,
                      ),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Text(
                    '${DashFormat.rupeesCompact(rows[i].total)} · '
                    '${(rows[i].share * 100).round()}%',
                    style: MobileType.caption.tabular.tint(c.label2),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExpenseCard extends StatelessWidget {
  const _ExpenseCard({
    required this.categories,
    required this.suggestions,
    required this.onAddRecurring,
  });

  final List<ExpenseCategoryShare> categories;
  final List<RecurringSuggestion> suggestions;
  final ValueChanged<RecurringSuggestion>? onAddRecurring;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _BreakdownCard(
      title: 'Where it went',
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < categories.length; i++) ...[
              if (i > 0) const SizedBox(height: CruSpace.s8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      categories[i].label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MobileType.subhead.tint(
                        categories[i].category == null ? c.label2 : c.label,
                      ),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Text(
                    DashFormat.rupeesCompact(categories[i].total),
                    style: MobileType.caption.tabular.tint(c.label2),
                  ),
                ],
              ),
              const SizedBox(height: CruSpace.s4),
              _ShareBar(
                share: categories[i].share,
                color: categories[i].category == null ? c.label3 : c.label2,
              ),
            ],
            if (suggestions.isNotEmpty) ...[
              if (categories.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s12),
                const CruSeparator(),
                const SizedBox(height: CruSpace.s10),
              ],
              Text(
                'Repeat from recent months',
                style: MobileType.micro.tint(c.label3),
              ),
              const SizedBox(height: CruSpace.s6),
              for (var i = 0; i < suggestions.length; i++) ...[
                if (i > 0) const SizedBox(height: CruSpace.s6),
                _RecurringRow(
                  suggestion: suggestions[i],
                  onAdd: onAddRecurring == null
                      ? null
                      : () => onAddRecurring!(suggestions[i]),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _RecurringRow extends StatelessWidget {
  const _RecurringRow({required this.suggestion, required this.onAdd});

  final RecurringSuggestion suggestion;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                suggestion.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileType.caption.w500.tint(c.label),
              ),
              Text(
                '${suggestion.category.label} · '
                '${DashFormat.rupeesCompact(suggestion.amount)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileType.micro.tabular.tint(c.label2),
              ),
            ],
          ),
        ),
        if (onAdd != null) ...[
          const SizedBox(width: CruSpace.s8),
          _AddCapsule(onTap: onAdd!),
        ],
      ],
    );
  }
}

class _AddCapsule extends StatelessWidget {
  const _AddCapsule({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: () {
        MobileHaptics.tap();
        onTap();
      },
      semanticLabel: 'Add recurring expense',
      builder: (context, _) => Container(
        height: CruSize.rowCapsule,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: c.inset,
          shape: const StadiumBorder(),
        ),
        child: Text('Add', style: MobileType.micro.w600.tint(c.label)),
      ),
    );
  }
}

class _MarginCard extends StatelessWidget {
  const _MarginCard({required this.summary});

  final MarginSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final pct = summary.grossMarginPercent;
    final fraction = summary.collected <= 0
        ? 0.0
        : (summary.grossMargin / summary.collected).clamp(0.0, 1.0);
    return _BreakdownCard(
      title: 'Margin',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _MarginRing(
                fraction: fraction,
                label: pct == null ? '—' : '$pct%',
              ),
              const SizedBox(width: CruSpace.s14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Gross margin',
                      style: MobileType.subhead.w500.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      _signedCompact(summary.grossMargin),
                      style: MobileType.title2.tabular.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      'After lab & supplies',
                      style: MobileType.micro.tint(c.label3),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s14),
          const CruSeparator(),
          const SizedBox(height: CruSpace.s10),
          _MarginLine(
            label: 'Collected',
            value: DashFormat.rupeesCompact(summary.collected),
          ),
          const SizedBox(height: CruSpace.s6),
          _MarginLine(
            label: 'Lab and supplies',
            value: DashFormat.rupeesCompact(summary.costOfCare),
          ),
          const SizedBox(height: CruSpace.s6),
          _MarginLine(
            label: 'Gross margin',
            value: _signedCompact(summary.grossMargin),
          ),
          const SizedBox(height: CruSpace.s6),
          _MarginLine(
            label: 'Other expenses',
            value: DashFormat.rupeesCompact(summary.otherExpenses),
          ),
          const SizedBox(height: CruSpace.s6),
          _MarginLine(
            label: 'Net',
            value: _signedCompact(summary.netProfit),
            strong: true,
          ),
        ],
      ),
    );
  }
}

class _MarginLine extends StatelessWidget {
  const _MarginLine({
    required this.label,
    required this.value,
    this.strong = false,
  });

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final labelStyle = strong
        ? MobileType.caption.w600.tint(c.label)
        : MobileType.caption.tint(c.label2);
    final valueStyle = strong
        ? MobileType.caption.w600.tabular.tint(c.label)
        : MobileType.caption.tabular.tint(c.label);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle,
          ),
        ),
        const SizedBox(width: CruSpace.s8),
        Text(value, style: valueStyle),
      ],
    );
  }
}

class _MarginRing extends StatelessWidget {
  const _MarginRing({required this.fraction, required this.label});

  final double fraction;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      width: CruSize.progressRing,
      height: CruSize.progressRing,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
        duration: CruMotion.of(context, CruMotion.standard),
        curve: CruMotion.curve,
        builder: (context, value, _) => CustomPaint(
          painter: _MarginRingPainter(
            value: value,
            track: c.inset,
            color: c.accent,
            stroke: _ringStroke,
          ),
          child: Center(
            child: Text(
              label,
              style: MobileType.headline.tabular.tint(c.label),
            ),
          ),
        ),
      ),
    );
  }
}

class _MarginRingPainter extends CustomPainter {
  _MarginRingPainter({
    required this.value,
    required this.track,
    required this.color,
    required this.stroke,
  });

  final double value;
  final Color track;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final arc = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(arc, 0, math.pi * 2, false, paint..color = track);
    if (value > 0) {
      canvas.drawArc(
        arc,
        -math.pi / 2,
        math.pi * 2 * value,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_MarginRingPainter old) =>
      old.value != value || old.track != track || old.color != color;
}

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_insights.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const double _cardWidth = 288;
const double _cardHeight = 224;

/// "Insights": a swipeable row of cards under the period's hero card. Each
/// card hides itself when its data is missing; with none, the section
/// takes no space.
class RevenueInsightsSection extends ConsumerWidget {
  const RevenueInsightsSection({super.key, required this.overview});

  final RevenueOverview overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(recentRevenueEntriesProvider).value;
    if (entries == null) return const SizedBox.shrink();
    final invoices =
        ref.watch(invoicesStreamProvider).value ?? const <InvoiceModel>[];
    final patients =
        ref.watch(patientsStreamProvider).value ?? const <Patient>[];
    final pending =
        ref.watch(pendingPaymentsProvider).value ?? const <PendingPayment>[];
    final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];
    final canSeeRevenue = ref.watch(
      clinicCanProvider(ClinicPermission.revenue),
    );
    if (!canSeeRevenue) return const SizedBox.shrink();

    final w = overview.window;
    final cards = <Widget>[];

    final rate = RevenueInsights.collectionRate(
      invoices,
      w.toDate,
      overview.collected,
    );
    if (rate != null) cards.add(_CollectionCard(rate: rate));

    final proj = RevenueInsights.projection(
      entries: entries,
      window: w,
      collected: overview.collected,
      todayIn: overview.todayIn,
    );
    if (proj != null) cards.add(_ProjectionCard(p: proj, window: w));

    final byId = {for (final p in patients) p.id: p.fullName};
    final payers = RevenueInsights.payers(
      entries: entries,
      span: w.toDate,
      nameFor: (id) => byId[id],
    );
    if (payers != null) cards.add(_PayersCard(s: payers));

    if (doctors.length >= 2) {
      final r = RevenueInsights.byDoctor(
        entries: entries,
        span: w.toDate,
        doctorUids: [for (final d in doctors) d.uid],
        ownerUid: ClinicSession.instance.tenantId ?? '',
      );
      if (r.all > 0) {
        final rows = [
          for (final d in doctors)
            (name: d.name, amount: r.totals[d.uid] ?? 0.0),
        ]..sort((a, b) => b.amount.compareTo(a.amount));
        cards.add(_DoctorsCard(rows: rows, total: r.all));
      }
    }

    final lines = RevenueInsights.lines(
      entries: entries,
      pending: pending,
      overview: overview,
      now: ref.watch(dashboardNowProvider),
    );
    if (lines.isNotEmpty) cards.add(_LinesCard(lines: lines));

    if (cards.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MobileGroupTitle('Insights', onBackground: true),
          const SizedBox(height: CruSpace.s4),
          SizedBox(
            height: _cardHeight + CruSpace.s16,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.fromLTRB(
                MobileMetrics.gutter,
                0,
                MobileMetrics.gutter,
                CruSpace.s16,
              ),
              itemCount: cards.length,
              separatorBuilder: (_, _) => const SizedBox(width: CruSpace.s12),
              itemBuilder: (_, i) =>
                  SizedBox(width: _cardWidth, child: cards[i]),
            ),
          ),
        ],
      ),
    );
  }
}

/// The shell every card shares: fixed height, 16 padding, small title.
class _InsightCard extends StatelessWidget {
  const _InsightCard({required this.title, required this.child});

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

/// A progress ring in Ink Blue on an inset track.
class _Ring extends StatelessWidget {
  const _Ring({required this.fraction, required this.size, this.label});

  final double fraction;
  final double size;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
        duration: CruMotion.of(context, CruMotion.standard),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => CustomPaint(
          painter: _RingPainter(
            value: v,
            track: c.inset,
            color: c.accent,
            stroke: size >= 80 ? 8 : 5,
          ),
          child: label == null
              ? null
              : Center(
                  child: Text(
                    label!,
                    style: (size >= 80 ? MobileType.title2 : MobileType.micro)
                        .tabular
                        .tint(c.label),
                  ),
                ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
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
    final rect = Offset.zero & size;
    final arc = rect.deflate(stroke / 2);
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
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.track != track || old.color != color;
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({required this.rate});

  final CollectionRate rate;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _InsightCard(
      title: 'Collection rate',
      child: Row(
        children: [
          _Ring(fraction: rate.fraction, size: 96, label: '${rate.percent}%'),
          const SizedBox(width: CruSpace.s16),
          Expanded(
            child: Text(
              'Collected ${DashFormat.rupees(rate.collected)} of '
              '${DashFormat.rupees(rate.billed)} billed',
              style: MobileType.subhead.tabular.tint(c.label2),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProjectionCard extends StatelessWidget {
  const _ProjectionCard({required this.p, required this.window});

  final Projection p;
  final PeriodWindow window;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final target = p.targetPerDay;
    return _InsightCard(
      title: 'Pace',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "At this pace you'll close at",
            style: MobileType.subhead.tint(c.label2),
          ),
          Text(
            DashFormat.rupees(p.projected),
            style: MobileType.metric.tabular.tint(c.label),
          ),
          Text(
            '${p.ahead ? 'Ahead of' : 'Behind'} ${p.previousLabel} '
            '(${DashFormat.rupees(p.previousTotal)})',
            style: MobileType.caption.tabular.tint(c.label2),
          ),
          const Spacer(),
          if (target != null)
            Row(
              children: [
                _Ring(
                  fraction: p.todayCollected / target,
                  size: 44,
                  label: '${(p.todayCollected / target * 100).round()}%',
                ),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: Text(
                    '${DashFormat.rupees(target)} a day to match '
                    '${p.previousLabel}. Today ${DashFormat.rupees(p.todayCollected)}.',
                    style: MobileType.caption.tabular.tint(c.label2),
                  ),
                ),
              ],
            )
          else
            Text(
              'Already past ${p.previousLabel}.',
              style: MobileType.caption.tint(c.label2),
            ),
        ],
      ),
    );
  }
}

class _PayersCard extends StatelessWidget {
  const _PayersCard({required this.s});

  final PayerSummary s;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final split = [
      if (s.newCount > 0) '${s.newCount} new',
      if (s.returningCount > 0) '${s.returningCount} returning',
    ].join(', ');
    return _InsightCard(
      title: 'Top patients',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final p in s.top)
            SizedBox(
              height: 24,
              child: Row(
                children: [
                  CruMonogram(name: p.name, size: 20),
                  const SizedBox(width: CruSpace.s8),
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MobileType.subhead.tint(c.label),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Text(
                    '${DashFormat.rupeesCompact(p.amount)} · '
                    '${(p.share * 100).round()}%',
                    style: MobileType.caption.tabular.tint(c.label2),
                  ),
                ],
              ),
            ),
          const Spacer(),
          Text(
            'Top ${math.min(3, s.top.length)} = ${s.top3Percent}% of revenue',
            style: MobileType.caption.tabular.tint(c.label2),
          ),
          if (split.isNotEmpty)
            Text(
              'This period: $split',
              style: MobileType.caption.tabular.tint(c.label2),
            ),
        ],
      ),
    );
  }
}

class _DoctorsCard extends StatelessWidget {
  const _DoctorsCard({required this.rows, required this.total});

  final List<({String name, double amount})> rows;
  final double total;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _InsightCard(
      title: 'By doctor',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final r in rows.take(3))
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MobileType.subhead.tint(c.label),
                        ),
                      ),
                      Text(
                        '${DashFormat.rupeesCompact(r.amount)} · '
                        '${(r.amount / total * 100).round()}%',
                        style: MobileType.caption.tabular.tint(c.label2),
                      ),
                    ],
                  ),
                  const SizedBox(height: CruSpace.s4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(CruRadius.full),
                    child: SizedBox(
                      height: 4,
                      child: LinearProgressIndicator(
                        value: (r.amount / total).clamp(0.0, 1.0),
                        backgroundColor: c.inset,
                        valueColor: AlwaysStoppedAnimation<Color>(c.accent),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LinesCard extends StatelessWidget {
  const _LinesCard({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _InsightCard(
      title: 'In plain words',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: CruSpace.s8),
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.label3,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Expanded(
                    child: Text(
                      l,
                      style: MobileType.subhead.tabular.tint(c.label),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

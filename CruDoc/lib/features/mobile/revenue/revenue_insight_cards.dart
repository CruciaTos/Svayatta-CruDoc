import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_revenue.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_payment_mode_sheet.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_trend_card.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_weekday_card.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_insights.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/doctor_work_card.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// "-₹200" with a true minus, ₹0 and up as usual.
String _signed(double amount) => amount < 0
    ? '−${DashFormat.rupees(amount.abs())}'
    : DashFormat.rupees(amount);

/// The Insights screen above "Breakdown": what came in and its trend, four
/// key figures, what needs doing, then the cards behind them, one under
/// another. Each card hides itself when its data is missing.
class RevenueInsightsSection extends ConsumerWidget {
  const RevenueInsightsSection({super.key, required this.overview});

  final RevenueOverview overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(clinicCanProvider(ClinicPermission.revenue))) {
      return const SizedBox.shrink();
    }
    final async = ref.watch(recentRevenueEntriesProvider);
    final entries = async.value;
    if (entries == null) {
      if (!async.hasError) return const SizedBox.shrink();
      return MobileEmpty(
        icon: CruIcons.wallet,
        title: "Couldn't load revenue",
        body: 'Your records are safe. Try again in a moment.',
        action: 'Try again',
        actionIcon: null,
        onAction: () => ref.invalidate(recentRevenueEntriesProvider),
      );
    }
    final invoices =
        ref.watch(invoicesStreamProvider).value ?? const <InvoiceModel>[];
    final patients =
        ref.watch(patientsByIdProvider).value ?? const <String, Patient>{};
    final pending =
        ref.watch(pendingPaymentsProvider).value ?? const <PendingPayment>[];
    final dues = ref.watch(revenuePendingProvider);
    final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];

    final w = overview.window;
    final income = RevenueInsights.incomeIn(entries, w.toDate);
    final rate = RevenueInsights.collectionRate(invoices, w.toDate);

    if (overview.periodTransactionCount == 0 &&
        rate == null &&
        (dues == null || dues.isEmpty)) {
      return const MobileEmpty(
        icon: CruIcons.dashboard,
        title: 'Nothing to show yet',
        body: 'Insights appear once money is recorded in this period.',
      );
    }

    void openDues() => ref.read(revenueSectionProvider.notifier).state =
        RevenueSection.dues;

    final payers = RevenueInsights.payers(
      entries: entries,
      span: w.toDate,
      nameFor: (id) => patients[id]?.fullName,
    );

    final overdue = [
      for (final g in dues ?? const <PendingGroup>[])
        if (g.overdue) g,
    ];
    final noMode = RevenueInsights.withoutMode(entries, w.toDate);

    final cards = <Widget>[
      RevenueTrendCard(
        overview: overview,
        running: RevenueInsights.runningTotal(entries, w),
      ),
      _KeyFigures(
        overview: overview,
        paymentCount: income.length,
        payers: payers,
        dues: dues,
        onDues: openDues,
      ),
      if (overdue.isNotEmpty || noMode.isNotEmpty)
        _AttentionCard(
          overdue: overdue,
          noMode: noMode,
          onOverdue: openDues,
          onNoMode: () => showPaymentModeFixSheet(context, w.period),
        ),
      if (rate != null)
        _CollectionCard(rate: rate, collected: overview.collected),
    ];

    final proj = RevenueInsights.projection(
      entries: entries,
      window: w,
      collected: overview.collected,
      todayIn: overview.todayIn,
    );
    if (proj != null) cards.add(_ProjectionCard(p: proj));

    // A week has one of each day, which the chart above already shows.
    if (w.period == RevenuePeriod.month || w.period == RevenuePeriod.year) {
      final days = RevenueInsights.byWeekday(entries, w.toDate);
      if (days != null) cards.add(RevenueWeekdayCard(totals: days));
    }

    if (payers != null) {
      cards.add(
        _PayersCard(
          s: payers,
          collected: overview.collected,
          patients: patients,
        ),
      );
    }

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
      cards.add(const DoctorWorkCard(padding: CruSpace.s16));
    }

    final lines = RevenueInsights.lines(
      entries: entries,
      pending: pending,
      overview: overview,
      now: ref.watch(dashboardNowProvider),
    );
    if (lines.isNotEmpty) cards.add(_LinesCard(lines: lines));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, card) in cards.indexed) ...[
            if (i > 0) const SizedBox(height: CruSpace.s12),
            card,
          ],
        ],
      ),
    );
  }
}

/// The shell every card shares: 16 padding, a small title, and as tall as
/// what is in it.
class _InsightCard extends StatelessWidget {
  const _InsightCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MobileCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: MobileType.groupLabel.tint(c.label)),
          const SizedBox(height: CruSpace.s12),
          child,
        ],
      ),
    );
  }
}

/// To collect, average payment, patients who paid and net, two by two.
class _KeyFigures extends StatelessWidget {
  const _KeyFigures({
    required this.overview,
    required this.paymentCount,
    required this.payers,
    required this.dues,
    required this.onDues,
  });

  final RevenueOverview overview;
  final int paymentCount;
  final PayerSummary? payers;

  /// Null while loading.
  final List<PendingGroup>? dues;
  final VoidCallback onDues;

  @override
  Widget build(BuildContext context) {
    final d = dues;
    final owed = (d ?? const <PendingGroup>[]).fold(0.0, (s, g) => s + g.total);
    final p = payers;
    final paidBy = p == null ? 0 : p.newCount + p.returningCount;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _Figure(
                label: 'To collect',
                icon: CruIcons.clock,
                tone: MobileTone.amber,
                value: d == null ? '—' : DashFormat.rupees(owed),
                caption: d == null
                    ? 'Loading'
                    : d.isEmpty
                    ? 'No one owes you'
                    : 'From ${DashFormat.plural(d.length, 'patient')}',
                onTap: d == null || d.isEmpty ? null : onDues,
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: _Figure(
                label: 'Net',
                icon: CruIcons.wallet,
                value: _signed(overview.net),
                caption: overview.expenses > 0
                    ? 'After ${DashFormat.rupeesCompact(overview.expenses)} spent'
                    : 'No expenses yet',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _Figure(
                label: 'Average payment',
                icon: CruIcons.rupee,
                value: paymentCount == 0
                    ? '—'
                    : DashFormat.rupees(overview.collected / paymentCount),
                caption: paymentCount == 0
                    ? 'No payments yet'
                    : DashFormat.plural(paymentCount, 'payment'),
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: _Figure(
                label: 'Patients paid',
                icon: CruIcons.patients,
                value: '$paidBy',
                caption: p == null
                    ? 'No names recorded'
                    : [
                        if (p.newCount > 0) '${p.newCount} new',
                        if (p.returningCount > 0)
                          '${p.returningCount} returning',
                      ].join(', '),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.label,
    required this.icon,
    this.tone,
    required this.value,
    required this.caption,
    this.onTap,
  });

  final String label;
  final CruIconData icon;

  /// Only to say a state, such as waiting; else the icon's own colour.
  final MobileTone? tone;
  final String value;
  final String caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // One line each, so the two cards of a row are always the same height.
    return MobileCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MobileIconTile(icon: icon, tone: tone, size: 30),
              const Spacer(),
              if (onTap != null)
                CruIcon(
                  CruIcons.chevronRight,
                  size: 14,
                  strokeWidth: 2,
                  color: c.label3,
                ),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MobileType.subhead.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s2),
          SizedBox(
            // The line's height, held even when a long amount shrinks.
            height: MediaQuery.textScalerOf(context).scale(30),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: MobileType.metric.tint(c.label),
              ),
            ),
          ),
          const SizedBox(height: CruSpace.s2),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MobileType.caption.tabular.tint(c.label3),
          ),
        ],
      ),
    );
  }
}

/// What the doctor can act on now. Hidden when there is nothing.
class _AttentionCard extends StatelessWidget {
  const _AttentionCard({
    required this.overdue,
    required this.noMode,
    required this.onOverdue,
    required this.onNoMode,
  });

  final List<PendingGroup> overdue;
  final List<RevenueEntry> noMode;
  final VoidCallback onOverdue;
  final VoidCallback onNoMode;

  @override
  Widget build(BuildContext context) {
    final late = overdue.fold(0.0, (s, g) => s + g.total);
    final untagged = noMode.fold(0.0, (s, e) => s + e.amount);
    return MobileCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MobileGroupTitle('Needs attention'),
          if (overdue.isNotEmpty)
            MobileRow(
              leading: const MobileIconTile(
                icon: CruIcons.clock,
                tone: MobileTone.amber,
              ),
              title: '${DashFormat.rupees(late)} overdue',
              subtitle:
                  '${DashFormat.plural(overdue.length, 'patient')} '
                  'waiting over 14 days',
              chevron: true,
              onTap: onOverdue,
            ),
          if (overdue.isNotEmpty && noMode.isNotEmpty)
            const CruSeparator(indent: 64),
          if (noMode.isNotEmpty)
            MobileRow(
              leading: const MobileIconTile(icon: CruIcons.wallet),
              title: 'Add payment methods',
              subtitle:
                  'Missing on ${DashFormat.plural(noMode.length, 'payment')}, '
                  '${DashFormat.rupees(untagged)}',
              chevron: true,
              onTap: onNoMode,
            ),
        ],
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

/// A wide bar filling up to [fraction], on a lighter step of its own blue.
class _Meter extends StatelessWidget {
  const _Meter({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      height: 12,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: c.accentTint,
          shape: const StadiumBorder(),
        ),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
          duration: CruMotion.of(context),
          curve: CruMotion.curve,
          builder: (context, v, _) => FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: v,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: c.barActive,
                shape: const StadiumBorder(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How much of this period's bills is paid. Money that came in without a
/// bill is named apart, never counted against the bills.
class _CollectionCard extends StatelessWidget {
  const _CollectionCard({required this.rate, required this.collected});

  final CollectionRate rate;

  /// Everything that came in over the period.
  final double collected;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return _InsightCard(
      title: 'Bills paid',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${rate.percent}%',
                style: MobileType.metric
                    .copyWith(fontSize: 32, height: 38 / 32)
                    .tint(c.label),
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: CruSpace.s4),
                  child: Text(
                    '${DashFormat.rupees(rate.received)} of '
                    '${DashFormat.rupees(rate.billed)}',
                    textAlign: TextAlign.end,
                    style: MobileType.callout.tabular.tint(c.label),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s8),
          _Meter(fraction: rate.fraction),
          const SizedBox(height: CruSpace.s8),
          Text(
            rate.settled
                ? 'Every bill from this period is paid.'
                : '${DashFormat.rupees(rate.due)} still to come on bills '
                      'from this period.',
            style: MobileType.subhead.tabular.tint(c.label2),
          ),
          if (collected - rate.received >= 1) ...[
            const SizedBox(height: CruSpace.s12),
            const CruSeparator(),
            const SizedBox(height: CruSpace.s12),
            Text(
              '${DashFormat.rupees(collected)} came in altogether. That can '
              'include payments with no bill, or for older bills.',
              style: MobileType.caption.tabular.tint(c.label2),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProjectionCard extends StatelessWidget {
  const _ProjectionCard({required this.p});

  final Projection p;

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
          const SizedBox(height: CruSpace.s12),
          if (target != null)
            Row(
              children: [
                _Ring(
                  fraction: p.todayCollected / target,
                  size: 44,
                  // Past the day's target is still a full ring.
                  label:
                      '${math.min(100, (p.todayCollected / target * 100).floor())}%',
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

/// The five who paid most. A row opens the patient.
class _PayersCard extends StatelessWidget {
  const _PayersCard({
    required this.s,
    required this.collected,
    required this.patients,
  });

  final PayerSummary s;
  final double collected;
  final Map<String, Patient> patients;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MobileCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MobileGroupTitle('Top patients'),
          for (final (i, p) in s.top.indexed) ...[
            if (i > 0) const CruSeparator(indent: 68),
            _row(context, c, p, patients[p.patientId]),
          ],
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    CruColors c,
    PayerShare p,
    Patient? patient,
  ) => MobileRow(
    leading: MobileAvatar(name: p.name, size: 32, patientId: p.patientId),
    title: p.name,
    subtitle: collected <= 0
        ? null
        : '${(p.amount / collected * 100).round()}% of collections',
    trailing: Text(
      DashFormat.rupees(p.amount),
      style: MobileType.callout.tabular.tint(c.label),
    ),
    chevron: patient != null,
    onTap: patient == null ? null : () => openMobilePatient(context, patient),
  );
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
          for (final r in rows.take(5))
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

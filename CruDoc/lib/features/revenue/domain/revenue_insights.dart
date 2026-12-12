import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';

/// Pure figures behind the phone Revenue "Insights" cards. Every function
/// returns null (or an empty list) when the data cannot support an honest
/// answer, so the UI hides the card.
abstract final class RevenueInsights {
  // ---------------------------------------------------------------------
  // Collection rate
  // ---------------------------------------------------------------------

  /// Billed (non-cancelled invoices dated in [span]) against [collected].
  static CollectionRate? collectionRate(
    Iterable<InvoiceModel> invoices,
    DateSpan span,
    double collected,
  ) {
    var billed = 0.0;
    for (final i in invoices) {
      if (i.isCancelled || !span.contains(i.date)) continue;
      billed += i.amount;
    }
    if (billed <= 0) return null;
    return CollectionRate(billed: billed, collected: collected);
  }

  // ---------------------------------------------------------------------
  // Projection
  // ---------------------------------------------------------------------

  /// The whole previous period (all of August), unlike
  /// [PeriodWindow.previous] which stops at the same day.
  static DateSpan? previousFull(PeriodWindow w) {
    switch (w.period) {
      case RevenuePeriod.today:
        return null;
      case RevenuePeriod.week:
        return DateSpan(w.previous.start, RevenueBuilder.addDays(w.previous.start, 7));
      case RevenuePeriod.month:
        final s = w.previous.start;
        return DateSpan(s, DateTime(s.year, s.month + 1));
      case RevenuePeriod.year:
        final s = w.previous.start;
        return DateSpan(s, DateTime(s.year + 1));
    }
  }

  /// Where the period will close at the current pace, against the previous
  /// full period. Null on Today, when nothing is collected yet, or when the
  /// previous period had nothing to compare with.
  static Projection? projection({
    required List<RevenueEntry> entries,
    required PeriodWindow window,
    required double collected,
    required double todayIn,
  }) {
    final prevSpan = previousFull(window);
    if (prevSpan == null || collected <= 0) return null;
    final previousTotal = RevenueBuilder.sum(
      entries,
      prevSpan,
      TransactionKind.income,
    );
    if (previousTotal <= 0) return null;
    final totalDays = RevenueBuilder.daysBetween(
      window.full.start,
      window.full.end,
    );
    final elapsed =
        RevenueBuilder.daysBetween(window.full.start, window.today) + 1;
    if (elapsed <= 0 || totalDays <= 0) return null;
    final projected = collected / elapsed * totalDays;
    // Today counts as a day still to earn in; what came in before today is
    // what the target is measured from.
    final daysLeft = totalDays - elapsed + 1;
    final before = collected - todayIn;
    final gap = previousTotal - before;
    final target = gap > 0 && daysLeft > 0 ? gap / daysLeft : null;
    return Projection(
      projected: projected,
      previousTotal: previousTotal,
      previousLabel: switch (window.period) {
        RevenuePeriod.week => 'last week',
        RevenuePeriod.month => 'last month',
        _ => 'last year',
      },
      targetPerDay: target,
      todayCollected: todayIn,
      alreadyMatched: gap <= 0,
    );
  }

  // ---------------------------------------------------------------------
  // Top patients, new vs returning
  // ---------------------------------------------------------------------

  static String? _key(RevenueEntry e) {
    final id = e.patientId?.trim();
    if (id != null && id.isNotEmpty) return 'id:$id';
    final p = e.payer?.trim().toLowerCase();
    if (p != null && p.isNotEmpty) return 'name:$p';
    return null;
  }

  /// Top five payers of the period and the new/returning split. Entries
  /// with no patient or payer are left out. [nameFor] resolves a patient id
  /// to a name when the entry has no payer text.
  static PayerSummary? payers({
    required List<RevenueEntry> entries,
    required DateSpan span,
    required String? Function(String patientId) nameFor,
  }) {
    final totals = <String, double>{};
    final names = <String, String>{};
    final firstSeen = <String, DateTime>{};
    var keyedTotal = 0.0;
    for (final e in entries) {
      if (e.isDeleted || e.kind != TransactionKind.income) continue;
      final k = _key(e);
      if (k == null) continue;
      final t = RevenueBuilder.when(e);
      final seen = firstSeen[k];
      if (seen == null || t.isBefore(seen)) firstSeen[k] = t;
      if (!span.contains(t)) continue;
      totals[k] = (totals[k] ?? 0) + e.amount;
      keyedTotal += e.amount;
      final payer = e.payer?.trim();
      final id = e.patientId?.trim();
      final name = (payer != null && payer.isNotEmpty)
          ? payer
          : (id != null && id.isNotEmpty ? nameFor(id) : null);
      if (name != null && name.isNotEmpty) names[k] = name;
    }
    if (totals.isEmpty || keyedTotal <= 0) return null;
    final sorted = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = [
      for (final e in sorted.take(5))
        if (names[e.key] != null)
          PayerShare(
            name: names[e.key]!,
            amount: e.value,
            share: e.value / keyedTotal,
          ),
    ];
    if (top.isEmpty) return null;
    final top3 = top.take(3).fold(0.0, (s, p) => s + p.amount);
    var fresh = 0;
    for (final k in totals.keys) {
      if (span.contains(firstSeen[k]!)) fresh++;
    }
    return PayerSummary(
      top: top,
      top3Percent: (top3 / keyedTotal * 100).round(),
      newCount: fresh,
      returningCount: totals.length - fresh,
    );
  }

  // ---------------------------------------------------------------------
  // By doctor
  // ---------------------------------------------------------------------

  /// Income per doctor uid over [span]. Entries with no attending doctor
  /// belong to [ownerUid]; unknown doctors fall back to the owner too.
  static ({Map<String, double> totals, double all}) byDoctor({
    required List<RevenueEntry> entries,
    required DateSpan span,
    required Iterable<String> doctorUids,
    required String ownerUid,
  }) {
    final totals = <String, double>{for (final u in doctorUids) u: 0.0};
    var all = 0.0;
    for (final e in entries) {
      if (e.isDeleted || e.kind != TransactionKind.income) continue;
      if (!span.contains(RevenueBuilder.when(e))) continue;
      final uid = e.attendingDoctorUid.isEmpty ? ownerUid : e.attendingDoctorUid;
      if (totals.containsKey(uid)) {
        totals[uid] = totals[uid]! + e.amount;
      } else if (totals.containsKey(ownerUid)) {
        totals[ownerUid] = totals[ownerUid]! + e.amount;
      }
      all += e.amount;
    }
    return (totals: totals, all: all);
  }

  // ---------------------------------------------------------------------
  // Plain-language lines
  // ---------------------------------------------------------------------

  static const _dayNames = [
    'Mondays',
    'Tuesdays',
    'Wednesdays',
    'Thursdays',
    'Fridays',
    'Saturdays',
    'Sundays',
  ];

  /// Up to three short sentences, each only when the numbers support it.
  static List<String> lines({
    required List<RevenueEntry> entries,
    required List<PendingPayment> pending,
    required RevenueOverview overview,
    required DateTime now,
  }) {
    final out = <String>[];

    // 1. A weak weekday over the last 8 full weeks.
    final today = RevenueBuilder.day(now);
    final from = RevenueBuilder.addDays(today, -56);
    final perDay = <DateTime, double>{};
    for (final e in entries) {
      if (e.isDeleted || e.kind != TransactionKind.income) continue;
      final d = RevenueBuilder.day(RevenueBuilder.when(e));
      if (d.isBefore(from) || !d.isBefore(today)) continue;
      perDay[d] = (perDay[d] ?? 0) + e.amount;
    }
    final sums = List<double>.filled(7, 0);
    final counts = List<int>.filled(7, 0);
    perDay.forEach((d, v) {
      sums[d.weekday - 1] += v;
      counts[d.weekday - 1]++;
    });
    final avgs = <int, double>{
      for (var i = 0; i < 7; i++)
        if (counts[i] >= 4) i: sums[i] / counts[i],
    };
    if (avgs.length >= 3) {
      int? worst;
      var worstGap = 0.0;
      for (final i in avgs.keys) {
        final others = [
          for (final j in avgs.keys)
            if (j != i) avgs[j]!,
        ];
        final mean = others.fold(0.0, (s, v) => s + v) / others.length;
        if (mean <= 0) continue;
        final gap = (mean - avgs[i]!) / mean;
        if (gap >= 0.3 && gap > worstGap) {
          worstGap = gap;
          worst = i;
        }
      }
      if (worst != null) {
        out.add(
          '${_dayNames[worst]} bring in ${(worstGap * 100).round()}% less '
          'than your other days.',
        );
      }
    }

    // 2. Dues raised in the last week and still unpaid. The pending list
    // holds unpaid items only, so a fall in dues cannot be told from it.
    final weekAgo = RevenueBuilder.addDays(today, -6);
    var newDues = 0.0;
    for (final p in pending) {
      if (p.isPaid) continue;
      if (!RevenueBuilder.day(p.createdAt).isBefore(weekAgo)) {
        newDues += p.amount;
      }
    }
    if (newDues > 0) {
      out.add(
        '${DashFormat.rupees(newDues)} of dues added this week is still '
        'unpaid.',
      );
    }

    // 3. Collections against the same days of the last period.
    final pct = overview.comparison.percent;
    if (pct != null && pct.abs() >= 10) {
      out.add(
        'Collections are ${pct > 0 ? 'up' : 'down'} ${pct.abs()}% on '
        '${overview.comparisonLabel}.',
      );
    }
    return out.take(3).toList();
  }
}

class CollectionRate {
  const CollectionRate({required this.billed, required this.collected});

  final double billed;
  final double collected;

  /// 0 to 1, for the ring.
  double get fraction => (collected / billed).clamp(0.0, 1.0);

  int get percent => (collected / billed * 100).round();
}

class Projection {
  const Projection({
    required this.projected,
    required this.previousTotal,
    required this.previousLabel,
    required this.targetPerDay,
    required this.todayCollected,
    required this.alreadyMatched,
  });

  final double projected;
  final double previousTotal;

  /// "last month".
  final String previousLabel;

  /// Needed per remaining day (today included) to match the previous
  /// period, or null once it has been matched.
  final double? targetPerDay;
  final double todayCollected;
  final bool alreadyMatched;

  bool get ahead => projected >= previousTotal;
}

class PayerShare {
  const PayerShare({
    required this.name,
    required this.amount,
    required this.share,
  });

  final String name;
  final double amount;

  /// 0 to 1 of the period's collections from known payers.
  final double share;
}

class PayerSummary {
  const PayerSummary({
    required this.top,
    required this.top3Percent,
    required this.newCount,
    required this.returningCount,
  });

  final List<PayerShare> top;
  final int top3Percent;
  final int newCount;
  final int returningCount;
}

import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';

/// One procedure group in the income treatment breakdown.
class TreatmentBreakdown {
  const TreatmentBreakdown({
    required this.name,
    required this.total,
    required this.count,
    required this.average,
    required this.share,
  });

  final String name;
  final double total;
  final int count;
  final double average;
  final double share;
}

/// One payment mode's share of collected income.
class PaymentModeShare {
  const PaymentModeShare({
    required this.mode,
    required this.label,
    required this.total,
    required this.share,
  });

  final PaymentMode? mode;
  final String label;
  final double total;
  final double share;
}

/// One expense category's share of total expenses.
class ExpenseCategoryShare {
  const ExpenseCategoryShare({
    required this.category,
    required this.label,
    required this.total,
    required this.share,
  });

  final ExpenseCategory? category;
  final String label;
  final double total;
  final double share;
}

/// Clinic-wide gross margin (after lab and supplies) and net profit.
class MarginSummary {
  const MarginSummary({
    required this.collected,
    required this.costOfCare,
    required this.otherExpenses,
    required this.grossMargin,
    required this.grossMarginPercent,
    required this.netProfit,
  });

  final double collected;
  final double costOfCare;
  final double otherExpenses;
  final double grossMargin;
  final int? grossMarginPercent;
  final double netProfit;
}

/// A recurring monthly expense seen in the prior two months but not yet this month.
class RecurringSuggestion {
  const RecurringSuggestion({
    required this.category,
    required this.amount,
    required this.lastDate,
    required this.description,
  });

  final ExpenseCategory category;
  final double amount;
  final DateTime lastDate;
  final String description;
}

/// Groups income in [span] by trimmed, case-insensitive procedure; untagged rows go last.
List<TreatmentBreakdown> treatmentBreakdown(
  List<RevenueEntry> entries,
  DateSpan span,
) {
  final totals = <String, double>{};
  final counts = <String, int>{};
  final names = <String, String>{};
  var untaggedTotal = 0.0;
  var untaggedCount = 0;
  var grandTotal = 0.0;

  for (final e in RevenueBuilder.inSpan(entries, span)) {
    if (e.kind != TransactionKind.income) continue;
    grandTotal += e.amount;
    final trimmed = (e.procedure ?? '').trim();
    if (trimmed.isEmpty) {
      untaggedTotal += e.amount;
      untaggedCount++;
      continue;
    }
    final key = trimmed.toLowerCase();
    totals[key] = (totals[key] ?? 0) + e.amount;
    counts[key] = (counts[key] ?? 0) + 1;
    names.putIfAbsent(key, () => trimmed);
  }

  double shareOf(double total) =>
      grandTotal <= 0 ? 0.0 : (total / grandTotal).clamp(0.0, 1.0);

  final keys = totals.keys.toList()
    ..sort((a, b) {
      final byTotal = totals[b]!.compareTo(totals[a]!);
      return byTotal != 0 ? byTotal : a.compareTo(b);
    });

  return [
    for (final k in keys)
      TreatmentBreakdown(
        name: names[k]!,
        total: totals[k]!,
        count: counts[k]!,
        average: totals[k]! / counts[k]!,
        share: shareOf(totals[k]!),
      ),
    if (untaggedCount > 0)
      TreatmentBreakdown(
        name: 'Not tagged',
        total: untaggedTotal,
        count: untaggedCount,
        average: untaggedTotal / untaggedCount,
        share: shareOf(untaggedTotal),
      ),
  ];
}

/// Splits positive income in [span] by payment mode, with unrecorded entries last.
List<PaymentModeShare> paymentModeSplit(
  List<RevenueEntry> entries,
  DateSpan span,
) {
  final totals = <PaymentMode?, double>{};
  for (final e in RevenueBuilder.inSpan(entries, span)) {
    if (e.kind != TransactionKind.income) continue;
    final mode = PaymentMode.fromValue(e.paymentMode);
    totals[mode] = (totals[mode] ?? 0) + e.amount;
  }

  final active = [
    for (final entry in totals.entries)
      if (entry.value > 0) entry,
  ];
  if (active.isEmpty) return const [];

  final grandTotal = active.fold<double>(0, (sum, e) => sum + e.value);
  active.sort((a, b) {
    if (a.key == null) return 1;
    if (b.key == null) return -1;
    final byTotal = b.value.compareTo(a.value);
    return byTotal != 0 ? byTotal : a.key!.index.compareTo(b.key!.index);
  });

  return [
    for (final e in active)
      PaymentModeShare(
        mode: e.key,
        label: e.key?.label ?? 'Not recorded',
        total: e.value,
        share: (e.value / grandTotal).clamp(0.0, 1.0),
      ),
  ];
}

/// Splits expenses in [span] by category, with uncategorised expenses last.
List<ExpenseCategoryShare> expenseCategorySplit(
  List<RevenueEntry> entries,
  DateSpan span,
) {
  final totals = <ExpenseCategory?, double>{};
  for (final e in RevenueBuilder.inSpan(entries, span)) {
    if (e.kind != TransactionKind.expense) continue;
    final category = ExpenseCategory.fromValue(e.category);
    totals[category] = (totals[category] ?? 0) + e.amount;
  }

  final active = [
    for (final entry in totals.entries)
      if (entry.value > 0) entry,
  ];
  if (active.isEmpty) return const [];

  final grandTotal = active.fold<double>(0, (sum, e) => sum + e.value);
  active.sort((a, b) {
    if (a.key == null) return 1;
    if (b.key == null) return -1;
    final byTotal = b.value.compareTo(a.value);
    return byTotal != 0 ? byTotal : a.key!.index.compareTo(b.key!.index);
  });

  return [
    for (final e in active)
      ExpenseCategoryShare(
        category: e.key,
        label: e.key?.label ?? 'Uncategorised',
        total: e.value,
        share: (e.value / grandTotal).clamp(0.0, 1.0),
      ),
  ];
}

/// Computes collected income, direct lab/supply costs, other expenses, and margins for [span].
MarginSummary marginSummary(List<RevenueEntry> entries, DateSpan span) {
  var collected = 0.0;
  var costOfCare = 0.0;
  var otherExpenses = 0.0;

  for (final e in RevenueBuilder.inSpan(entries, span)) {
    if (e.kind == TransactionKind.income) {
      collected += e.amount;
    } else {
      final category = ExpenseCategory.fromValue(e.category);
      if (category == ExpenseCategory.lab ||
          category == ExpenseCategory.supplies) {
        costOfCare += e.amount;
      } else {
        otherExpenses += e.amount;
      }
    }
  }

  final grossMargin = collected - costOfCare;
  final grossMarginPercent = collected <= 0
      ? null
      : (grossMargin / collected * 100).round();
  final netProfit = grossMargin - otherExpenses;

  return MarginSummary(
    collected: collected,
    costOfCare: costOfCare,
    otherExpenses: otherExpenses,
    grossMargin: grossMargin,
    grossMarginPercent: grossMarginPercent,
    netProfit: netProfit,
  );
}

class _RecurringBucket {
  _RecurringBucket(this.category, this.amount);

  final ExpenseCategory category;
  final double amount;
  bool inThisMonth = false;
  bool inPrev1 = false;
  bool inPrev2 = false;
  DateTime? lastDate;
  String? description;

  void record(DateTime when, String rawDescription) {
    if (lastDate == null || when.isAfter(lastDate!)) {
      lastDate = when;
      final trimmed = rawDescription.trim();
      description = trimmed.isEmpty ? category.label : trimmed;
    }
  }
}

/// Returns up to three tagged expenses seen in both prior months but not yet in [now]'s month.
List<RecurringSuggestion> recurringSuggestions(
  List<RevenueEntry> entries,
  DateTime now,
) {
  final prev1 = DateTime(now.year, now.month - 1);
  final prev2 = DateTime(now.year, now.month - 2);
  final buckets = <(ExpenseCategory, int), _RecurringBucket>{};

  for (final e in entries) {
    if (e.isDeleted || e.kind != TransactionKind.expense || e.amount <= 0) {
      continue;
    }
    final category = ExpenseCategory.fromValue(e.category);
    if (category == null) continue;

    final when = RevenueBuilder.when(e);
    final isThisMonth = when.year == now.year && when.month == now.month;
    final isPrev1 = when.year == prev1.year && when.month == prev1.month;
    final isPrev2 = when.year == prev2.year && when.month == prev2.month;
    if (!isThisMonth && !isPrev1 && !isPrev2) continue;

    final key = (category, (e.amount * 100).round());
    final bucket = buckets.putIfAbsent(
      key,
      () => _RecurringBucket(category, e.amount),
    );
    if (isThisMonth) {
      bucket.inThisMonth = true;
    } else if (isPrev1) {
      bucket.inPrev1 = true;
      bucket.record(when, e.description);
    } else {
      bucket.inPrev2 = true;
      bucket.record(when, e.description);
    }
  }

  final out = [
    for (final b in buckets.values)
      if (!b.inThisMonth && b.inPrev1 && b.inPrev2 && b.lastDate != null)
        RecurringSuggestion(
          category: b.category,
          amount: b.amount,
          lastDate: b.lastDate!,
          description: b.description ?? b.category.label,
        ),
  ]..sort((a, b) {
      final byAmount = b.amount.compareTo(a.amount);
      if (byAmount != 0) return byAmount;
      final byDate = b.lastDate.compareTo(a.lastDate);
      return byDate != 0 ? byDate : a.category.index.compareTo(b.category.index);
    });

  return out.take(3).toList();
}

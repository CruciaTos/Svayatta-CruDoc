import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';

/// One slice of the "To collect" aging bar.
class AgingBucket {
  const AgingBucket({
    required this.label,
    required this.total,
    required this.count,
  });

  /// "0–14", "15–30", "31–60" or "60+" (days).
  final String label;

  /// Rupees still owed in this age range.
  final double total;

  /// How many unpaid entries fall in it.
  final int count;
}

/// A paid pending payment: when it fell due and when it was collected.
class PaidSample {
  const PaidSample({required this.due, required this.paid});

  final DateTime due;
  final DateTime paid;
}

/// Pure calculations behind the aging bar and collection speed.
abstract final class RevenueAging {
  static const labels = ['0–14', '15–30', '31–60', '60+'];

  /// Splits every unpaid entry of every group by how many days it has
  /// been owed, and totals the rupees in each range.
  static List<AgingBucket> buckets(List<PendingGroup> groups, DateTime now) {
    final totals = List<double>.filled(4, 0);
    final counts = List<int>.filled(4, 0);
    final today = DateTime(now.year, now.month, now.day);
    for (final g in groups) {
      for (final r in g.rows) {
        final due = DateTime(r.date.year, r.date.month, r.date.day);
        final days = today.difference(due).inDays;
        final i = days <= 14
            ? 0
            : days <= 30
            ? 1
            : days <= 60
            ? 2
            : 3;
        totals[i] += r.amount;
        counts[i] += 1;
      }
    }
    return [
      for (var i = 0; i < 4; i++)
        AgingBucket(label: labels[i], total: totals[i], count: counts[i]),
    ];
  }

  /// Average whole days from due date to collection, or null with no samples.
  static int? averageDaysToPay(List<PaidSample> samples) {
    if (samples.isEmpty) return null;
    var sum = 0;
    for (final s in samples) {
      final d = s.paid.difference(s.due).inDays;
      sum += d < 0 ? 0 : d;
    }
    return (sum / samples.length).round();
  }
}

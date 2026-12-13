import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';

/// Today's figures for closing the day. Nothing here is stored.
class DayClose {
  const DayClose({
    required this.collected,
    required this.expenses,
    required this.duesAdded,
    required this.expectedInHand,
  });

  final double collected;
  final double expenses;

  /// Still-unpaid amounts that became due today.
  final double duesAdded;

  double get net => collected - expenses;

  /// Today's cash in less cash out. Money with no mode recorded counts as
  /// cash, as older entries have none.
  final double expectedInHand;

  /// Counted minus expected: negative is short.
  double difference(double counted) => counted - expectedInHand;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

DayClose buildDayClose({
  required List<RevenueEntry> entries,
  required List<PendingPayment> pending,
  required DateTime now,
}) {
  var collected = 0.0;
  var expenses = 0.0;
  var cash = 0.0;
  for (final e in entries) {
    if (e.isDeleted || !_sameDay(e.date, now)) continue;
    if (e.kind == TransactionKind.expense) {
      expenses += e.amount;
    } else {
      collected += e.amount;
    }
    final mode = PaymentMode.fromValue(e.paymentMode);
    if (mode == null || mode == PaymentMode.cash) {
      cash += e.kind == TransactionKind.expense ? -e.amount : e.amount;
    }
  }
  var dues = 0.0;
  for (final p in pending) {
    if (!p.isPaid && _sameDay(p.date, now)) dues += p.amount;
  }
  return DayClose(
    collected: collected,
    expenses: expenses,
    duesAdded: dues,
    expectedInHand: cash,
  );
}

/// The plain-text note sent to the owner.
String dayCloseMessage({
  required String? clinic,
  required DateTime now,
  required DayClose close,
  required double counted,
}) {
  final diff = close.difference(counted);
  final result = diff.abs() < 0.5
      ? 'Matches'
      : diff < 0
      ? 'Short by ${DashFormat.rupees(-diff)}'
      : 'Over by ${DashFormat.rupees(diff)}';
  final name = clinic?.trim() ?? '';
  return [
    '${name.isEmpty ? '' : '$name · '}Day close',
    DateFormat('EEEE, d MMMM yyyy').format(now),
    '',
    'Collected: ${DashFormat.rupees(close.collected)}',
    'Expenses: ${DashFormat.rupees(close.expenses)}',
    'Net: ${DashFormat.rupees(close.net)}',
    'Expected in hand: ${DashFormat.rupees(close.expectedInHand)}',
    'Counted cash: ${DashFormat.rupees(counted)}',
    'Difference: $result',
    'Dues added today: ${DashFormat.rupees(close.duesAdded)}',
  ].join('\n');
}

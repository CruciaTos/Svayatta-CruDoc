import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/revenue/data/models/invoice_bill.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_breakdown.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_insights.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';

final _december = DateSpan(DateTime(2026, 12), DateTime(2026, 12, 27));

InvoiceModel _bill(
  double amount, {
  String status = 'Pending',
  double paid = 0,
  double refunded = 0,
  DateTime? date,
}) {
  final at = date ?? DateTime(2026, 12, 10);
  return InvoiceModel(
    id: 'i',
    doctorId: 'd',
    patientName: 'P',
    service: 'S',
    amount: amount,
    status: status,
    date: at,
    createdAt: at,
    updatedAt: at,
    billJson: paid == 0 && refunded == 0
        ? ''
        : InvoiceBill(
            paidPaise: (paid * 100).round(),
            refundedPaise: (refunded * 100).round(),
          ).toJson(),
  );
}

RevenueEntry _entry(
  double amount, {
  String? mode,
  String? patientId,
  DateTime? date,
  TransactionKind kind = TransactionKind.income,
}) {
  final at = date ?? DateTime(2026, 12, 10, 11);
  return RevenueEntry(
    id: 'e',
    date: at,
    description: 'Consultation',
    amount: amount,
    type: RevenueType.visit,
    kind: kind,
    paymentMode: mode,
    payer: patientId == null ? null : 'Name $patientId',
    patientId: patientId,
    createdAt: at,
    updatedAt: at,
  );
}

void main() {
  group('collection rate', () {
    test('counts only money on the bills, so it cannot pass 100%', () {
      // ₹4,502 came in overall; only ₹500 of it was for this bill.
      final r = RevenueInsights.collectionRate([
        _bill(950, paid: 500),
      ], _december)!;
      expect(r.billed, 950);
      expect(r.received, 500);
      expect(r.due, 450);
      expect(r.percent, 52);
    });

    test('an overpaid bill does not cover another one', () {
      final r = RevenueInsights.collectionRate([
        _bill(100, paid: 900),
        _bill(100),
      ], _december)!;
      expect(r.received, 100);
      expect(r.percent, 50);
    });

    test('a Paid bill with no paid figure counts in full', () {
      final r = RevenueInsights.collectionRate([
        _bill(950, status: 'Paid'),
      ], _december)!;
      expect(r.settled, isTrue);
      expect(r.percent, 100);
    });

    test('a part refund is not owed again', () {
      final r = RevenueInsights.collectionRate([
        _bill(1000, status: 'Paid', paid: 1000, refunded: 200),
      ], _december)!;
      expect(r.billed, 800);
      expect(r.received, 800);
      expect(r.settled, isTrue);
    });

    test('nearly paid never reads 100%', () {
      final r = RevenueInsights.collectionRate([
        _bill(1000, paid: 999),
      ], _december)!;
      expect(r.percent, 99);
    });

    test('is hidden with no bills, cancelled bills or older bills only', () {
      expect(RevenueInsights.collectionRate([], _december), isNull);
      expect(
        RevenueInsights.collectionRate([
          _bill(500, status: 'Cancelled'),
          _bill(500, date: DateTime(2026, 11, 30, 23, 59)),
        ], _december),
        isNull,
      );
    });
  });

  group('running total', () {
    final now = DateTime(2026, 12, 26, 1);
    final w = RevenueBuilder.window(RevenuePeriod.month, now);

    test('adds up to today and lines up with the whole last month', () {
      final r = RevenueInsights.runningTotal([
        _entry(100, date: DateTime(2026, 12, 1, 10)),
        _entry(200, date: DateTime(2026, 12, 10, 10)),
        _entry(50, date: DateTime(2026, 11, 30, 23, 59)),
        _entry(999, kind: TransactionKind.expense),
      ], w)!;
      expect(r.current, hasLength(26));
      expect(r.current.first, 100);
      expect(r.current[8], 100);
      expect(r.current[9], 300);
      expect(r.current.last, 300);
      expect(r.previous, hasLength(30));
      expect(r.previous!.last, 50);
      expect(r.slots, 31);
    });

    test('has no last line when nothing came in then, and none on Today', () {
      expect(RevenueInsights.runningTotal([_entry(100)], w)!.previous, isNull);
      expect(
        RevenueInsights.runningTotal([
          _entry(100),
        ], RevenueBuilder.window(RevenuePeriod.today, now)),
        isNull,
      );
    });

    test('a year runs by month', () {
      final r = RevenueInsights.runningTotal([
        _entry(100, date: DateTime(2026, 3, 31, 10)),
        _entry(70, date: DateTime(2025, 12, 31, 10)),
      ], RevenueBuilder.window(RevenuePeriod.year, now))!;
      expect(r.slots, 12);
      expect(r.current[1], 0);
      expect(r.current[2], 100);
      expect(r.previous!.last, 70);
    });
  });

  test('weekdays start on Monday and need two to compare', () {
    // 7 December 2026 is a Monday, the 13th a Sunday.
    final monday = _entry(100, date: DateTime(2026, 12, 7, 10));
    expect(RevenueInsights.byWeekday([monday], _december), isNull);
    final days = RevenueInsights.byWeekday([
      monday,
      _entry(40, date: DateTime(2026, 12, 13, 10)),
    ], _december)!;
    expect(days, [100, 0, 0, 0, 0, 0, 40]);
  });

  test('payments without a mode are income in the period only', () {
    final found = RevenueInsights.withoutMode([
      _entry(100),
      _entry(200, mode: 'unknown'),
      _entry(300, mode: 'cash'),
      _entry(400, kind: TransactionKind.expense),
      _entry(500, date: DateTime(2026, 11, 30)),
    ], _december);
    expect(found.map((e) => e.amount), unorderedEquals([100, 200]));
  });

  test('payment modes add up to everything collected', () {
    final entries = [_entry(1602, mode: 'cash'), _entry(2900)];
    final modes = paymentModeSplit(entries, _december);
    expect(modes.fold(0.0, (s, m) => s + m.total), 4502);
    expect(modes.last.label, 'Not recorded');
  });

  test('top patients keep the patient record they belong to', () {
    final p = RevenueInsights.payers(
      entries: [_entry(100, patientId: 'p1')],
      span: _december,
      nameFor: (_) => null,
    )!;
    expect(p.top.single.patientId, 'p1');
  });
}

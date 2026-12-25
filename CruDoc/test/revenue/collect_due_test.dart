import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/revenue/data/collect_later.dart';
import 'package:doctor_management_app/features/revenue/data/models/invoice_model.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/collect_due.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 12, 21, 11);
final _start = DateTime(2026, 12, 21, 10);

Visit _visit({
  VisitStatus status = VisitStatus.completed,
  bool isPaid = false,
  double? amount,
  String? packageId,
  String? invoiceId,
  bool isDeleted = false,
  DateTime? start,
}) => Visit(
  id: 'v1',
  patientId: 'p1',
  scheduledStart: start ?? _start,
  durationMinutes: 30,
  address: '',
  status: status,
  isPaid: isPaid,
  amountCharged: amount,
  packageId: packageId,
  invoiceId: invoiceId,
  isDeleted: isDeleted,
  createdAt: _start,
  updatedAt: _start,
);

SessionPackage _package({
  String patient = 'p1',
  int total = 10,
  List<DateTime> used = const [],
}) => SessionPackage.fromRecord(
  DentalRecord.create(patient, 'physioPackage', {
    'total': total,
    'used': [for (final u in used) u.millisecondsSinceEpoch],
  }, at: DateTime(2026, 12, 1)),
);

bool _owes(
  Visit? visit, {
  List<InvoiceModel> invoices = const [],
  List<RevenueEntry> entries = const [],
  List<SessionPackage> packages = const [],
}) => visitOwes(
  visit,
  invoices: invoices,
  entries: entries,
  packages: packages,
  now: _now,
);

class _Repo implements VisitRepository {
  final writes = <Map<String, dynamic>>[];

  @override
  Future<void> updateVisit(String visitId, Map<String, dynamic> data) async =>
      writes.add(data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a finished unpaid visit owes money, also before its booked time', () {
    expect(_owes(_visit()), isTrue);
    expect(_owes(_visit(start: _now.add(const Duration(hours: 2)))), isTrue);
  });

  test('nothing is owed when paid, no charge, billed, undone or gone', () {
    expect(_owes(null), isFalse);
    expect(_owes(_visit(isPaid: true, amount: 500)), isFalse);
    expect(_owes(_visit(isPaid: true, amount: 0)), isFalse);
    expect(_owes(_visit(packageId: 'k1')), isFalse);
    expect(_owes(_visit(invoiceId: 'i1')), isFalse);
    expect(_owes(_visit(status: VisitStatus.scheduled)), isFalse);
    expect(_owes(_visit(status: VisitStatus.cancelled)), isFalse);
    expect(_owes(_visit(isDeleted: true)), isFalse);
  });

  test('a payment or a bill for the visit settles it', () {
    final entry = RevenueEntry(
      id: 'r1',
      date: _now,
      description: 'Consultation',
      amount: 500,
      type: RevenueType.miscellaneous,
      patientId: 'p1',
      visitId: 'v1',
      createdAt: _now,
      updatedAt: _now,
    );
    expect(_owes(_visit(), entries: [entry]), isFalse);
    final invoice = InvoiceModel(
      id: 'i1',
      doctorId: 'd',
      patientId: 'p1',
      patientName: 'A',
      service: 'Consultation',
      amount: 500,
      status: 'Paid',
      date: _now,
      createdAt: _now,
      updatedAt: _now,
    );
    expect(_owes(_visit(), invoices: [invoice]), isFalse);
  });

  test("the patient's own session package covers the visit", () {
    expect(_owes(_visit(), packages: [_package()]), isFalse);
    // Used up, but one session was drawn for this visit.
    expect(
      packageCovers([
        _package(total: 1, used: [_start]),
      ], _start),
      isTrue,
    );
    expect(
      packageCovers([
        _package(total: 1, used: [DateTime(2026, 12, 2)]),
      ], _start),
      isFalse,
    );
    // Sold after the visit.
    expect(packageCovers([_package()], DateTime(2026, 11, 20)), isFalse);
    expect(collectableWith(_visit(), [_package(patient: 'other')]), isTrue);
    expect(collectableWith(_visit(), [_package()]), isFalse);
  });

  group('reminders', () {
    final due = CollectDue(
      visitId: 'v1',
      patientName: 'Kavya Iyer',
      finishedAt: _now,
    );

    test('the second one is 20 minutes after finishing, once', () {
      expect(
        collectReminderAt(due, _now),
        _now.add(const Duration(minutes: 20)),
      );
      expect(
        collectReminderAt(due, _now.add(const Duration(minutes: 20))),
        isNull,
      );
    });

    test('the first notification', () {
      final n = collectNotice(due);
      expect(n.title, 'Collect payment from Kavya Iyer');
      expect(n.actions.map((a) => a.label), ['Collect', 'No charge']);
    });

    test("WhatsApp and Don't send are offered only when it will go", () {
      final off = collectNotice(due, reminder: true);
      expect(off.body, isNot(contains('WhatsApp')));
      expect(off.actions.map((a) => a.label), ['Received', 'No charge']);
      final on = collectNotice(due, reminder: true, whatsApp: true);
      expect(on.body, 'They get a WhatsApp reminder in 10 minutes.');
      expect(on.actions.map((a) => a.id), [
        kCollectPayAction,
        kCollectNoChargeAction,
        kCollectOffAction,
      ]);
    });

    test('are remembered until removed, and not forever', () async {
      SharedPreferences.setMockInitialValues({});
      final recent = CollectDue(
        visitId: 'v1',
        patientName: 'A',
        finishedAt: DateTime.now(),
      );
      await CollectStore.put(recent);
      await CollectStore.put(recent);
      await CollectStore.put(
        CollectDue(
          visitId: 'old',
          patientName: 'B',
          finishedAt: DateTime.now().subtract(const Duration(days: 8)),
        ),
      );
      expect((await CollectStore.read()).map((d) => d.visitId), ['v1']);
      await CollectStore.remove('v1');
      expect(await CollectStore.read(), isEmpty);
    });
  });

  test('No charge is paid 0, and Undo puts the visit back', () async {
    final repo = _Repo();
    final undo = await noChargeVisit(repo, _visit());
    expect(repo.writes.single['isPaid'], isTrue);
    expect(repo.writes.single['amountCharged'], 0.0);
    await undo();
    expect(repo.writes.last['isPaid'], isFalse);
    expect(repo.writes.last['amountCharged'], isNull);
  });
}

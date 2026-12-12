import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 14, 11, 30); // Monday 11:30 AM
  DateTime at(int plus, int h, [int m = 0]) =>
      DateTime(now.year, now.month, now.day + plus, h, m);

  final hours = WorkingHours(
    clinic: {
      for (var d = DateTime.monday; d <= DateTime.saturday; d++)
        d: const [HoursSpan(10 * 60, 19 * 60)],
    },
    confirmed: true,
  );

  Visit visit(
    String id,
    DateTime start, {
    String doctor = '',
    String? patient,
    int minutes = 30,
    VisitType type = VisitType.clinic,
    VisitStatus status = VisitStatus.scheduled,
    String? treatment,
  }) => Visit(
    id: id,
    patientId: patient ?? 'p-$id',
    attendingDoctorUid: doctor,
    scheduledStart: start,
    durationMinutes: minutes,
    address: '',
    status: status,
    visitType: type,
    treatmentType: treatment,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
  );

  QueueEntry entry(
    String id,
    DateTime when, {
    int token = 1,
    QueueStatus status = QueueStatus.waiting,
    String? patientId,
    String? walkInName,
    String doctor = '',
    String? linkedVisitId,
    DateTime? startedAt,
    DateTime? completedAt,
    DateTime? updatedAt,
  }) => QueueEntry(
    id: id,
    patientId: patientId,
    walkInName: walkInName,
    tokenNumber: token,
    queueDate: queueDateKeyFor(when),
    status: status,
    checkedInAt: when,
    consultationStartedAt: startedAt,
    completedAt: completedAt,
    linkedVisitId: linkedVisitId,
    attendingDoctorUid: doctor,
    createdAt: when,
    updatedAt: updatedAt ?? when,
  );

  AdvisorSnapshot base({
    List<Visit> visits = const [],
    List<QueueEntry> queue = const [],
    Map<String, AdvisorPatient> patients = const {},
    Map<String, String> doctorNames = const {},
    List<AdvisorFact> followUps = const [],
    List<AdvisorFact> stalledPackages = const [],
    List<AdvisorFact> expiringPackages = const [],
    Set<String>? notedVisitIds,
    List<AdvisorFact> overduePendingPayments = const [],
    List<AdvisorFact> unpaidInvoices = const [],
    List<AdvisorMoneyFact> moneyEntries = const [],
    bool? sterilizationLoggedToday,
    List<AdvisorFact> runningOutStock = const [],
    List<AdvisorFact> overdueTasks = const [],
    int? subscriptionDaysRemaining,
    int? scanCreditsBalance,
    bool documentsMissingRegNo = false,
    bool documentsMissingLetterhead = false,
  }) => AdvisorSnapshot(
    now: now,
    hours: hours,
    visits: visits,
    queue: queue,
    patients: patients,
    doctorNames: doctorNames,
    followUps: followUps,
    stalledPackages: stalledPackages,
    expiringPackages: expiringPackages,
    notedVisitIds: notedVisitIds,
    overduePendingPayments: overduePendingPayments,
    unpaidInvoices: unpaidInvoices,
    moneyEntries: moneyEntries,
    sterilizationLoggedToday: sterilizationLoggedToday,
    runningOutStock: runningOutStock,
    overdueTasks: overdueTasks,
    subscriptionDaysRemaining: subscriptionDaysRemaining,
    scanCreditsBalance: scanCreditsBalance,
    documentsMissingRegNo: documentsMissingRegNo,
    documentsMissingLetterhead: documentsMissingLetterhead,
  );

  Advice? byKind(AdvisorSnapshot s, AdviceKind k) =>
      advise(s).where((a) => a.kind == k).firstOrNull;

  test('1. consultationRunningLong fires when >2x usual and someone waiting', () {
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Riya')},
      visits: [visit('v1', at(0, 10, 0), patient: 'p1', minutes: 20)],
      queue: [
        entry(
          'q1',
          at(0, 10, 0),
          patientId: 'p1',
          linkedVisitId: 'v1',
          status: QueueStatus.inConsultation,
          startedAt: at(0, 10, 40), // 50 min elapsed vs 20 min usual (> 2x)
        ),
        entry('q2', at(0, 11, 0), token: 2, walkInName: 'Amit'),
      ],
    );
    final a = byKind(s, AdviceKind.consultationRunningLong);
    expect(a, isNotNull);
    expect(a!.urgency, AdviceUrgency.now);
    expect(a.rows.single.title, 'Riya');
  });

  test('2. skippedTokenForgotten fires 20+ min after skip', () {
    final s = base(
      queue: [
        entry(
          'q1',
          at(0, 10, 0),
          token: 4,
          walkInName: 'Kiran',
          status: QueueStatus.skipped,
          updatedAt: at(0, 11, 5), // 25 min before 11:30
        ),
        entry(
          'q2',
          at(0, 10, 5),
          token: 5,
          walkInName: 'Fresh',
          status: QueueStatus.skipped,
          updatedAt: at(0, 11, 20), // only 10 min ago
        ),
      ],
    );
    final a = byKind(s, AdviceKind.skippedTokenForgotten);
    expect(a, isNotNull);
    expect(a!.rows, hasLength(1));
    expect(a.rows.single.title, contains('#4'));
  });

  test('3. noBreak fires when 4+ hours are booked back to back', () {
    final s = base(
      patients: {
        for (var i = 0; i < 4; i++) 'p$i': AdvisorPatient(name: 'P$i'),
      },
      visits: [
        for (var i = 0; i < 4; i++)
          visit('b$i', at(1, 10 + i), patient: 'p$i', minutes: 60),
      ],
    );
    final a = byKind(s, AdviceKind.noBreak);
    expect(a, isNotNull);
    expect(a!.rows.single.action, AdviceDo.openDay);
  });

  test('4. noTravelTime fires when a home visit touches another booking', () {
    final s = base(
      patients: {
        'p1': const AdvisorPatient(name: 'Home Pat'),
        'p2': const AdvisorPatient(name: 'Clinic Pat'),
      },
      visits: [
        visit(
          'v1',
          at(1, 10, 0),
          patient: 'p1',
          minutes: 30,
          type: VisitType.home,
        ),
        visit('v2', at(1, 10, 30), patient: 'p2', minutes: 30),
      ],
    );
    final a = byKind(s, AdviceKind.noTravelTime);
    expect(a, isNotNull);
    expect(a!.rows.single.title, contains('Home Pat'));
  });

  test('5. oneDoctorOverloaded fires when one doctor is full and another free', () {
    final s = base(
      doctorNames: {'': 'Dr. Owner', 'd2': 'Dr. Two'},
      patients: {
        for (var i = 0; i < 8; i++) 'p$i': AdvisorPatient(name: 'P$i'),
        'q1': const AdvisorPatient(name: 'Free'),
      },
      visits: [
        for (var i = 0; i < 8; i++)
          visit('f$i', at(2, 10 + i), doctor: '', patient: 'p$i', minutes: 60),
        visit('d2-1', at(2, 10), doctor: 'd2', patient: 'q1', minutes: 30),
      ],
    );
    final a = byKind(s, AdviceKind.oneDoctorOverloaded);
    expect(a, isNotNull);
    expect(a!.rows.single.title, contains('Dr. Owner'));
    expect(a.rows.single.subtitle, contains('Dr. Two'));
  });

  test('6. weekdayRunsLate fires when weekday runs 20+ min over in 4/6 weeks', () {
    // 4 past Mondays running 25 min over.
    final weeks = [7, 14, 21, 28];
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Regular')},
      visits: [
        for (final w in weeks)
          visit('m$w', at(-w, 10, 0), patient: 'p1', minutes: 30),
      ],
      queue: [
        for (final w in weeks)
          entry(
            'qm$w',
            at(-w, 10, 0),
            patientId: 'p1',
            linkedVisitId: 'm$w',
            status: QueueStatus.completed,
            startedAt: at(-w, 10, 5),
            completedAt: at(-w, 10, 55), // booked end 10:30 -> 25 min over
          ),
      ],
    );
    final a = byKind(s, AdviceKind.weekdayRunsLate);
    expect(a, isNotNull);
    expect(a!.confidence, 0.5);
    expect(a.rows.single.title, contains('Monday'));
  });

  test('7. repeatCanceller fires with 3+ cancellations in 90d and new booking', () {
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Flaky')},
      visits: [
        visit('c1', at(-40, 10), patient: 'p1', status: VisitStatus.cancelled),
        visit('c2', at(-25, 10), patient: 'p1', status: VisitStatus.cancelled),
        visit('c3', at(-10, 10), patient: 'p1', status: VisitStatus.cancelled),
        visit('next', at(2, 11), patient: 'p1', status: VisitStatus.scheduled),
      ],
    );
    final a = byKind(s, AdviceKind.repeatCanceller);
    expect(a, isNotNull);
    expect(a!.confidence, 0.5);
    expect(a.rows.single.action, AdviceDo.message);
  });

  test('8. packageExpiring fires within 14 days when sessions left', () {
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Meera')},
      expiringPackages: [
        AdvisorFact(
          patientId: 'p1',
          label: '10-session physio',
          date: at(5, 0),
          value: 3,
        ),
      ],
    );
    final a = byKind(s, AdviceKind.packageExpiring);
    expect(a, isNotNull);
    expect(a!.rows.single.subtitle, contains('3 sessions left'));
  });

  test('9. notSeenIn6Months fires for 3+ visits, 6+ mo gap, nothing booked, and skips patients on other follow-through cards', () {
    final s = base(
      patients: {
        'p1': const AdvisorPatient(name: 'Long Lost'),
        'p2': const AdvisorPatient(name: 'Already Followed'),
      },
      visits: [
        visit('a1', at(-300, 10), patient: 'p1', status: VisitStatus.completed),
        visit('a2', at(-250, 10), patient: 'p1', status: VisitStatus.completed),
        visit('a3', at(-190, 10), patient: 'p1', status: VisitStatus.completed),
        visit('b1', at(-300, 11), patient: 'p2', status: VisitStatus.completed),
        visit('b2', at(-250, 11), patient: 'p2', status: VisitStatus.completed),
        visit('b3', at(-190, 11), patient: 'p2', status: VisitStatus.completed),
      ],
      followUps: [
        AdvisorFact(patientId: 'p2', label: 'Review', date: at(-5, 0)),
      ],
    );
    final a = byKind(s, AdviceKind.notSeenIn6Months);
    expect(a, isNotNull);
    expect(a!.rows, hasLength(1));
    expect(a.rows.single.patientId, 'p1');
  });

  test('10. notesUnfinished fires for completed visit 2+ days ago with no note', () {
    final s = base(
      patients: {
        'p1': const AdvisorPatient(name: 'Missing Note'),
        'p2': const AdvisorPatient(name: 'Has Note'),
      },
      visits: [
        visit('v1', at(-3, 10), patient: 'p1', status: VisitStatus.completed),
        visit('v2', at(-3, 11), patient: 'p2', status: VisitStatus.completed),
      ],
      notedVisitIds: {'v2'},
    );
    final a = byKind(s, AdviceKind.notesUnfinished);
    expect(a, isNotNull);
    expect(a!.rows, hasLength(1));
    expect(a.rows.single.patientId, 'p1');
  });

  test('11. duesOver30 fires for pending payments older than 30 days', () {
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Due Patient')},
      overduePendingPayments: [
        AdvisorFact(patientId: 'p1', label: 'Crown balance', date: at(-45, 0), value: 3500),
        AdvisorFact(patientId: 'p1', label: 'Recent', date: at(-10, 0), value: 500),
      ],
    );
    final a = byKind(s, AdviceKind.duesOver30);
    expect(a, isNotNull);
    expect(a!.rows.single.subtitle, contains('3,500'));
  });

  test('12. invoicesUnpaid fires for invoices unpaid 30+ days', () {
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Invoice Pat')},
      unpaidInvoices: [
        AdvisorFact(patientId: 'p1', label: 'INV-101', date: at(-35, 0), value: 4200),
      ],
    );
    final a = byKind(s, AdviceKind.invoicesUnpaid);
    expect(a, isNotNull);
    expect(a!.rows.single.subtitle, contains('4,200'));
  });

  test('13. collectionLow fires when last 7 days are well below 8-week usual', () {
    final s = base(
      moneyEntries: [
        for (var w = 1; w <= 5; w++)
          AdvisorMoneyFact(
            date: at(-7 * w - 2, 12),
            amount: 20000,
            isExpense: false,
          ),
        AdvisorMoneyFact(date: at(-1, 12), amount: 5000, isExpense: false),
      ],
    );
    final a = byKind(s, AdviceKind.collectionLow);
    expect(a, isNotNull);
    expect(a!.confidence, closeTo(0.6, 0.001)); // 5 weeks -> 0.5 + 0.1
  });

  test('14. expenseHigh fires when a category spikes above usual', () {
    final s = base(
      moneyEntries: [
        for (var w = 1; w <= 4; w++)
          AdvisorMoneyFact(
            date: at(-7 * w - 1, 12),
            amount: 2000,
            isExpense: true,
            category: 'Supplies',
          ),
        AdvisorMoneyFact(
          date: at(-1, 12),
          amount: 7000,
          isExpense: true,
          category: 'Supplies',
        ),
      ],
    );
    final a = byKind(s, AdviceKind.expenseHigh);
    expect(a, isNotNull);
    expect(a!.rows.single.title, 'Supplies');
  });

  test('15. sterilisationNotLogged fires when visits exist today and no cycle logged', () {
    final s = base(
      patients: {'p1': const AdvisorPatient(name: 'Patient')},
      visits: [visit('v1', at(0, 12), patient: 'p1')],
      sterilizationLoggedToday: false,
    );
    final a = byKind(s, AdviceKind.sterilisationNotLogged);
    expect(a, isNotNull);
    expect(a!.rows.single.target, AdviceTarget.sterilization);
  });

  test('16. stockRunningOut fires when an item will run out in 7 days', () {
    final s = base(
      runningOutStock: [
        const AdvisorFact(patientId: 'm1', label: 'Gloves Box', value: 2),
      ],
    );
    final a = byKind(s, AdviceKind.stockRunningOut);
    expect(a, isNotNull);
    expect(a!.urgency, AdviceUrgency.now);
    expect(a.rows.single.title, 'Gloves Box');
  });

  test('17. staffTasksOverdue fires when assigned tasks are past due', () {
    final s = base(
      overdueTasks: [
        AdvisorFact(
          patientId: 't1',
          label: 'Check oxygen tank',
          date: at(-2, 10),
        ),
      ],
    );
    final a = byKind(s, AdviceKind.staffTasksOverdue);
    expect(a, isNotNull);
    expect(a!.rows.single.target, AdviceTarget.todos);
  });

  test('18. subscriptionExpiring fires within 7 days', () {
    final s = base(subscriptionDaysRemaining: 4);
    final a = byKind(s, AdviceKind.subscriptionExpiring);
    expect(a, isNotNull);
    expect(a!.reason, contains('4 days'));
    expect(a.rows.single.target, AdviceTarget.subscription);
  });

  test('19. creditsLow fires below existing scanCreditsLow mark (10)', () {
    final s = base(scanCreditsBalance: 6);
    final a = byKind(s, AdviceKind.creditsLow);
    expect(a, isNotNull);
    expect(a!.reason, contains('6 scan credits'));
  });

  test('20. documentsIncomplete fires when registration number or letterhead missing', () {
    final s = base(
      documentsMissingRegNo: true,
      documentsMissingLetterhead: true,
    );
    final a = byKind(s, AdviceKind.documentsIncomplete);
    expect(a, isNotNull);
    expect(a!.rows, hasLength(2));
    expect(a.rows.first.target, AdviceTarget.documents);
  });

  test('role visibility filters Part 4 kinds cleanly', () {
    final s = base(
      overdueTasks: [AdvisorFact(patientId: 't1', label: 'Task', date: at(-1, 9))],
      subscriptionDaysRemaining: 3,
      scanCreditsBalance: 5,
      documentsMissingRegNo: true,
      runningOutStock: [const AdvisorFact(patientId: 'm1', label: 'Cotton', value: 3)],
      overduePendingPayments: [AdvisorFact(patientId: 'p1', label: 'Fee', date: at(-40, 0), value: 1000)],
      patients: {'p1': const AdvisorPatient(name: 'Pat')},
    );
    const admin = AdvisorViewer(isOwner: false, roles: {AdvisorRole.admin});
    const assistant = AdvisorViewer(isOwner: false, roles: {AdvisorRole.assistant});
    const accountant = AdvisorViewer(isOwner: false, roles: {AdvisorRole.accountant});

    expect(
      adviseForViewer(s, admin).map((a) => a.kind),
      containsAll([
        AdviceKind.staffTasksOverdue,
        AdviceKind.subscriptionExpiring,
        AdviceKind.creditsLow,
        AdviceKind.documentsIncomplete,
      ]),
    );
    expect(
      adviseForViewer(s, assistant).map((a) => a.kind),
      contains(AdviceKind.stockRunningOut),
    );
    expect(
      adviseForViewer(s, accountant).map((a) => a.kind),
      contains(AdviceKind.duesOver30),
    );
    expect(
      adviseForViewer(s, assistant).map((a) => a.kind),
      isNot(contains(AdviceKind.subscriptionExpiring)),
    );
    expect(
      const ClinicAccess(
        clinicId: 'u1',
        uid: 'u1',
        roleId: 'owner',
        roleName: 'Owner',
        kind: MemberKind.doctor,
        perms: {},
      ).isOwner,
      isTrue,
    );
  });
}

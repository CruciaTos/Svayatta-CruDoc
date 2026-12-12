import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 12, 14, 11);
  DateTime at(int plus, int h, [int m = 0]) =>
      DateTime(now.year, now.month, now.day + plus, h, m);

  final confirmedHours = WorkingHours(
    clinic: {
      for (var d = DateTime.monday; d <= DateTime.saturday; d++)
        d: const [HoursSpan(10 * 60, 19 * 60)],
    },
    confirmed: true,
  );

  Visit visit(
    String id,
    DateTime start, {
    String? patient,
    int minutes = 30,
    VisitStatus status = VisitStatus.scheduled,
    VisitType type = VisitType.clinic,
    String? treatment,
  }) => Visit(
    id: id,
    patientId: patient ?? 'p-$id',
    scheduledStart: start,
    durationMinutes: minutes,
    address: '',
    status: status,
    visitType: type,
    treatmentType: treatment,
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 1),
  );

  QueueEntry token(
    String id, {
    required DateTime checkedIn,
    String? visitId,
    QueueStatus status = QueueStatus.completed,
    DateTime? started,
    DateTime? completed,
  }) => QueueEntry(
    id: id,
    tokenNumber: 1,
    queueDate: queueDateKeyFor(checkedIn),
    status: status,
    checkedInAt: checkedIn,
    consultationStartedAt: started,
    completedAt: completed,
    linkedVisitId: visitId,
    createdAt: checkedIn,
    updatedAt: checkedIn,
  );

  test('ConfidenceLevel bands match thresholds', () {
    expect(ConfidenceLevel.of(0.1), ConfidenceLevel.earlyGuess);
    expect(ConfidenceLevel.of(0.49), ConfidenceLevel.earlyGuess);
    expect(ConfidenceLevel.of(0.5), ConfidenceLevel.likely);
    expect(ConfidenceLevel.of(0.79), ConfidenceLevel.likely);
    expect(ConfidenceLevel.of(0.8), ConfidenceLevel.sure);
    expect(ConfidenceLevel.of(0.95), ConfidenceLevel.sure);
  });

  test('recorded facts carry 0.95 confidence', () {
    final advice = advise(
      AdvisorSnapshot(
        now: now,
        hours: confirmedHours,
        patients: const {'p': AdvisorPatient(name: 'Asha')},
        visits: [visit('a', at(0, 14), patient: 'p')],
        dues: const {'p': 500},
        remindersOff: true,
        storageUsed: 950,
        storageLimit: 1000,
      ),
    );
    final byKind = {for (final a in advice) a.kind: a};
    expect(byKind[AdviceKind.oldDues]!.confidence, 0.95);
    expect(byKind[AdviceKind.noPhone]!.confidence, 0.95);
    expect(byKind[AdviceKind.storageFull]!.confidence, 0.95);
  });

  test('forecast confidence sums confirmed hours, learned length, and queue', () {
    // Base 0.5: unconfirmed hours, no learned lengths, no queue today.
    final unconfirmed = confirmedHours.copyWith(confirmed: false);
    final baseSnapshot = AdvisorSnapshot(
      now: DateTime(2026, 12, 14, 8),
      hours: unconfirmed,
      visits: [
        for (var i = 0; i < 3; i++)
          visit('c$i', at(0, 11), minutes: 40, type: VisitType.home),
      ],
    );
    final baseCongestion = advise(
      baseSnapshot,
    ).firstWhere((a) => a.kind == AdviceKind.congestion);
    expect(baseCongestion.confidence, closeTo(0.5, 1e-9));
    expect(baseCongestion.confidenceLevel, ConfidenceLevel.likely);

    // +0.2 confirmed hours -> 0.7.
    final withHours = advise(
      AdvisorSnapshot(
        now: baseSnapshot.now,
        hours: confirmedHours,
        visits: baseSnapshot.visits,
      ),
    ).firstWhere((a) => a.kind == AdviceKind.congestion);
    expect(withHours.confidence, closeTo(0.7, 1e-9));

    // +0.2 learned lengths (10+ timed visits) +0.1 queue today -> clamped 0.95.
    final full = advise(
      AdvisorSnapshot(
        now: now,
        hours: confirmedHours,
        visits: [
          for (var i = 0; i < 10; i++)
            visit(
              'h$i',
              at(-i - 1, 10),
              status: VisitStatus.completed,
              treatment: 'Filling',
            ),
          visit('a', at(0, 10), minutes: 90, treatment: 'Filling'),
          visit('b', at(0, 11), treatment: 'Filling'),
        ],
        queue: [
          for (var i = 0; i < 10; i++)
            token(
              'qh$i',
              checkedIn: at(-i - 1, 10),
              visitId: 'h$i',
              started: at(-i - 1, 10),
              completed: at(-i - 1, 10, 90),
            ),
          token(
            'qt',
            checkedIn: at(0, 10),
            visitId: 'a',
            status: QueueStatus.inConsultation,
            started: at(0, 10),
          ),
        ],
      ),
    ).firstWhere((a) => a.kind == AdviceKind.runningLate);
    expect(full.confidence, closeTo(0.95, 1e-9));
    expect(full.confidenceLevel, ConfidenceLevel.sure);
  });

  test('pattern rules start at 0.5 at minimum sample and grow with count', () {
    AdvisorSnapshot missedSlot(int total) => AdvisorSnapshot(
      now: DateTime(2026, 12, 14, 8),
      hours: confirmedHours,
      patients: const {'p': AdvisorPatient(name: 'Asha', phone: '1')},
      visits: [
        for (var i = 1; i <= total; i++)
          visit(
            'm$i',
            at(-7 * i, 11),
            status: i <= 4 ? VisitStatus.missed : VisitStatus.completed,
          ),
        visit('next', at(0, 11), patient: 'p'),
      ],
    );

    final minSample = advise(
      missedSlot(8),
    ).firstWhere((a) => a.kind == AdviceKind.oftenMissedSlot);
    final largerSample = advise(
      missedSlot(12),
    ).firstWhere((a) => a.kind == AdviceKind.oftenMissedSlot);
    expect(minSample.confidence, closeTo(0.5, 1e-9));
    expect(largerSample.confidence, greaterThan(minSample.confidence));
    expect(largerSample.confidence, lessThanOrEqualTo(0.95));
  });

  test('3 dismissals lower confidence by 0.1 and acting gives it back', () async {
    final s = AdvisorSnapshot(
      now: DateTime(2026, 12, 14, 8),
      hours: confirmedHours.copyWith(confirmed: false),
      visits: [
        for (var i = 0; i < 3; i++)
          visit('c$i', at(0, 11), minutes: 40, type: VisitType.home),
      ],
    );
    // Base is 0.5. 2 dismissals -> still 0.5; 3 dismissals -> 0.4 (Early guess).
    final two = advise(
      AdvisorSnapshot(
        now: s.now,
        hours: s.hours,
        visits: s.visits,
        dismissStreaks: const {AdviceKind.congestion: 2},
      ),
    ).firstWhere((a) => a.kind == AdviceKind.congestion);
    expect(two.confidence, closeTo(0.5, 1e-9));

    final three = advise(
      AdvisorSnapshot(
        now: s.now,
        hours: s.hours,
        visits: s.visits,
        dismissStreaks: const {AdviceKind.congestion: 3},
      ),
    ).firstWhere((a) => a.kind == AdviceKind.congestion);
    expect(three.confidence, closeTo(0.4, 1e-9));
    expect(three.confidenceLevel, ConfidenceLevel.earlyGuess);

    // Clamps at 0.1 even with many dismissals.
    final many = advise(
      AdvisorSnapshot(
        now: s.now,
        hours: s.hours,
        visits: s.visits,
        dismissStreaks: const {AdviceKind.congestion: 30},
      ),
    ).firstWhere((a) => a.kind == AdviceKind.congestion);
    expect(many.confidence, closeTo(0.1, 1e-9));

    // Device persistence via AdviceConfidenceFeedback.
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(adviceConfidenceFeedbackProvider.future);
    final notifier = container.read(adviceConfidenceFeedbackProvider.notifier);
    await notifier.recordDismiss(AdviceKind.congestion);
    await notifier.recordDismiss(AdviceKind.congestion);
    await notifier.recordDismiss(AdviceKind.congestion);
    expect(
      container.read(adviceConfidenceFeedbackProvider).value?[AdviceKind.congestion],
      3,
    );
    await notifier.recordActed(AdviceKind.congestion);
    expect(
      container.read(adviceConfidenceFeedbackProvider).value?[AdviceKind.congestion],
      isNull,
    );
  });
}

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notifications.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final hours = WorkingHours(
    clinic: {
      for (var d = DateTime.monday; d <= DateTime.saturday; d++)
        d: const [HoursSpan(10 * 60, 19 * 60)],
    },
    confirmed: true,
  );

  Advice item(
    String id, {
    AdviceKind kind = AdviceKind.oldDues,
    AdviceUrgency urgency = AdviceUrgency.now,
    double confidence = 0.95,
  }) => Advice(
    id: id,
    kind: kind,
    urgency: urgency,
    title: id,
    reason: 'reason',
    rows: const [AdviceRow(title: 'Row', action: AdviceDo.openHours)],
    confidence: confidence,
  );

  test('selectBackgroundNotification enforces Sure + now, hours, day and 30m', () {
    final openTime = DateTime(2026, 12, 14, 11, 0); // Monday 11 am
    final closedTime = DateTime(2026, 12, 14, 21, 0); // Monday 9 pm

    final candidates = [
      item('likely', confidence: 0.7),
      item('soon', urgency: AdviceUrgency.soon, confidence: 0.95),
      item('seen', confidence: 0.95),
      item('pick', confidence: 0.95),
    ];

    expect(
      selectBackgroundNotification(
        advice: candidates,
        hours: hours,
        now: closedTime,
        notifiedToday: const {'seen'},
      ),
      isNull,
    );

    expect(
      selectBackgroundNotification(
        advice: candidates,
        hours: hours,
        now: openTime,
        notifiedToday: const {'seen'},
        lastNotifiedAt: openTime.subtract(const Duration(minutes: 29)),
      ),
      isNull,
    );

    final chosen = selectBackgroundNotification(
      advice: candidates,
      hours: hours,
      now: openTime,
      notifiedToday: const {'seen'},
      lastNotifiedAt: openTime.subtract(const Duration(minutes: 30)),
    );
    expect(chosen?.id, 'pick');
  });

  test('planMorningNotifications schedules predictable items at 08:30', () {
    final afternoon = DateTime(2026, 12, 14, 15, 0);
    final tomorrowKey = '2026-12-15';
    final advice = [
      item('runningLate:2026-12-14,', kind: AdviceKind.runningLate),
      item('congestion:$tomorrowKey,', kind: AdviceKind.congestion, urgency: AdviceUrgency.soon),
      item('confirmHours:', kind: AdviceKind.confirmHours, urgency: AdviceUrgency.soon),
      item('followUpOverdue:p1', kind: AdviceKind.followUpOverdue, urgency: AdviceUrgency.later),
      item('busyDay:2026-12-16,2026-12-17,', kind: AdviceKind.busyDay, urgency: AdviceUrgency.later),
      item('early:follow', kind: AdviceKind.followUpOverdue, confidence: 0.4),
    ];

    final planned = planMorningNotifications(advice: advice, now: afternoon);
    expect(
      planned.map((p) => p.advice.kind),
      [
        AdviceKind.congestion,
        AdviceKind.confirmHours,
        AdviceKind.followUpOverdue,
      ],
    );
    expect(planned[0].when, DateTime(2026, 12, 15, 8, 30));
    expect(planned[1].when, DateTime(2026, 12, 15, 9, 0));
    expect(planned[2].when, DateTime(2026, 12, 15, 9, 30));

    // Before 08:30 today schedules for today 08:30 unless already notified.
    final earlyMorning = DateTime(2026, 12, 14, 7, 15);
    final todayPlan = planMorningNotifications(
      advice: advice,
      now: earlyMorning,
      notifiedToday: const {'confirmHours:'},
    );
    expect(todayPlan.map((p) => p.advice.kind), [
      AdviceKind.congestion,
      AdviceKind.followUpOverdue,
    ]);
    expect(todayPlan[0].when, DateTime(2026, 12, 14, 8, 30));
  });
}

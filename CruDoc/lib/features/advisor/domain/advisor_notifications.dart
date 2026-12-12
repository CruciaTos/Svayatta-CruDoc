/// Pure rules for when advisor suggestions become phone notifications.
library;

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';

const Duration kAdvisorNotificationCooldown = Duration(minutes: 30);
const int kAdvisorMorningHour = 8;
const int kAdvisorMorningMinute = 30;
const int _kNoticeIdBase = 7500000;
const int _kNoticeIdSpan = 90000;

/// Stable positive 32-bit-safe notification id across app restarts/isolates.
int stableAdvisorNoticeId(String key) {
  var hash = 0x811c9dc5;
  for (final code in key.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return _kNoticeIdBase + (hash % _kNoticeIdSpan);
}

/// Whether [now] falls inside open clinic hours (or [doctorUid]'s hours).
bool isWithinClinicHours(
  WorkingHours hours,
  DateTime now, {
  String? doctorUid,
}) {
  final day = DateTime(now.year, now.month, now.day);
  if (doctorUid != null) {
    return hours
        .sessions(doctorUid, day)
        .any((s) => !now.isBefore(s.start) && !now.isAfter(s.end));
  }
  final minute = now.hour * 60 + now.minute;
  bool inWeek(WeekHours week) => (week[day.weekday] ?? const <HoursSpan>[]).any(
    (s) => s.end > s.start && minute >= s.start && minute <= s.end,
  );
  if (inWeek(hours.clinic)) return true;
  return hours.doctors.values.any(inWeek);
}

/// Picks at most one urgent, high-confidence suggestion to notify right now.
///
/// Enforces:
/// - Only [ConfidenceLevel.sure] + [AdviceUrgency.now]
/// - Only within clinic hours
/// - Once per card per day ([notifiedToday])
/// - At most one notification per 30 minutes ([lastNotifiedAt])
Advice? selectBackgroundNotification({
  required List<Advice> advice,
  required WorkingHours hours,
  required DateTime now,
  required Set<String> notifiedToday,
  DateTime? lastNotifiedAt,
  String? doctorUid,
}) {
  if (!isWithinClinicHours(hours, now, doctorUid: doctorUid)) return null;
  if (lastNotifiedAt != null &&
      now.difference(lastNotifiedAt) < kAdvisorNotificationCooldown) {
    return null;
  }
  for (final a in advice) {
    if (a.urgency != AdviceUrgency.now) continue;
    if (a.confidenceLevel != ConfidenceLevel.sure) continue;
    if (notifiedToday.contains(a.id)) continue;
    return a;
  }
  return null;
}

class ScheduledAdvisorNotice {
  const ScheduledAdvisorNotice({
    required this.id,
    required this.advice,
    required this.when,
  });

  final int id;
  final Advice advice;
  final DateTime when;
}

/// Plans morning `zonedSchedule` notifications for predictable items:
/// - tomorrow (or today before morning) too full (`congestion`, `busyDay`)
/// - clinic hours unconfirmed (`confirmHours`)
/// - follow-ups overdue (`followUpOverdue`)
List<ScheduledAdvisorNotice> planMorningNotifications({
  required List<Advice> advice,
  required DateTime now,
  Set<String> notifiedToday = const {},
  int morningHour = kAdvisorMorningHour,
  int morningMinute = kAdvisorMorningMinute,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final todayMorning = DateTime(
    today.year,
    today.month,
    today.day,
    morningHour,
    morningMinute,
  );
  final isTodaySlot = now.isBefore(todayMorning);
  final slotDay = isTodaySlot ? today : tomorrow;
  final targetWhen = DateTime(
    slotDay.year,
    slotDay.month,
    slotDay.day,
    morningHour,
    morningMinute,
  );
  final todayKey = queueDateKeyFor(today);
  final tomorrowKey = queueDateKeyFor(tomorrow);

  bool isPredictable(Advice a) {
    if (a.confidenceLevel == ConfidenceLevel.earlyGuess) return false;
    switch (a.kind) {
      case AdviceKind.confirmHours:
      case AdviceKind.followUpOverdue:
        return true;
      case AdviceKind.congestion:
      case AdviceKind.busyDay:
        final prefixTomorrow = '${a.kind.name}:$tomorrowKey,';
        final prefixToday = '${a.kind.name}:$todayKey,';
        return a.id.startsWith(prefixTomorrow) ||
            (isTodaySlot && a.id.startsWith(prefixToday));
      default:
        return false;
    }
  }

  final picked = <Advice>[];
  final seenKinds = <AdviceKind>{};
  for (final a in advice) {
    if (!isPredictable(a)) continue;
    if (isTodaySlot && notifiedToday.contains(a.id)) continue;
    if (seenKinds.add(a.kind)) picked.add(a);
  }

  final slotKey = queueDateKeyFor(slotDay);
  return [
    for (var i = 0; i < picked.length; i++)
      ScheduledAdvisorNotice(
        id: stableAdvisorNoticeId('morning:$slotKey:${picked[i].kind.name}'),
        advice: picked[i],
        when: targetWhen.add(Duration(minutes: i * 30)),
      ),
  ];
}

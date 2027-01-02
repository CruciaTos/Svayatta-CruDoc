import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';

/// Turns repository data into the dashboard's view models.
///
/// Pure: everything it knows comes from its arguments, so it's unit
/// tested directly and the widgets never compute anything themselves.
/// A null source means "still loading"; the sections that need it come
/// back null too.
DashboardData buildDashboard({
  required DateTime now,
  List<QueueEntry>? queue,
  List<Visit>? visits,
  List<Patient>? patients,
  List<RevenueEntry>? revenue,
  List<MedicineModel>? medicines,
  int maxAttentionItems = 3,
}) {
  final today = DateTime(now.year, now.month, now.day);

  List<ScheduleItem>? schedule;
  GlanceData? glance;
  List<UpNextData> line = const [];
  DateTime? nextBooking;
  ScheduleItem? serving;

  if (queue != null && visits != null && patients != null) {
    final byId = {for (final p in patients) p.id: p};
    final result = _buildSchedule(
      now: now,
      today: today,
      queue: queue,
      visits: visits,
      patientsById: byId,
    );
    schedule = result.items;
    line = result.line;
    nextBooking = result.nextBooking;
    serving = result.serving;

    final seen = schedule.where((i) => i.status == ScheduleStatus.done).length;
    final open = schedule.where((i) => i.status.isOpen).length;
    final waiting = schedule
        .where((i) => i.status == ScheduleStatus.waiting)
        .toList();
    glance = GlanceData(
      seen: seen,
      total: seen + open,
      waiting: waiting.length,
      averageWaitMinutes: waiting.isEmpty
          ? null
          : (waiting.fold<int>(0, (s, i) => s + (i.waitMinutes ?? 0)) /
                    waiting.length)
                .round(),
    );
  }

  CollectedToday? collected;
  CollectionsData? collections;
  if (revenue != null) {
    final income = revenue.where(
      (e) => !e.isDeleted && e.kind == TransactionKind.income,
    );
    double on(DateTime day) => income
        .where((e) => _sameDay(e.date, day))
        .fold(0.0, (s, e) => s + e.amount);
    final lastWeek = DateTime(today.year, today.month, today.day - 7);
    collected = CollectedToday(
      today: on(today),
      sameDayLastWeek: on(lastWeek),
      weekdayName: DashFormat.weekday(today),
    );
    collections = CollectionsData(
      days: [
        for (var i = 6; i >= 0; i--)
          () {
            final day = DateTime(today.year, today.month, today.day - i);
            return CollectionDay(date: day, amount: on(day), isToday: i == 0);
          }(),
      ],
    );
  }

  List<AttentionItem>? attention;
  if (medicines != null) {
    attention = _buildAttention(
      now,
      medicines,
    ).take(maxAttentionItems).toList();
  }

  return DashboardData(
    now: now,
    glance: glance,
    collected: collected,
    upNext: line.firstOrNull,
    line: line,
    nextBooking: nextBooking,
    serving: serving,
    schedule: schedule,
    collections: collections,
    attention: attention,
  );
}

class _ScheduleResult {
  _ScheduleResult(this.items, this.line, this.nextBooking, this.serving);
  final List<ScheduleItem> items;
  final List<UpNextData> line;
  final DateTime? nextBooking;
  final ScheduleItem? serving;
}

_ScheduleResult _buildSchedule({
  required DateTime now,
  required DateTime today,
  required List<QueueEntry> queue,
  required List<Visit> visits,
  required Map<String, Patient> patientsById,
}) {
  final todayKey = queueDateKeyFor(now);
  final todaysEntries = queue
      .where(
        (e) =>
            !e.isDeleted &&
            e.queueDate == todayKey &&
            e.status != QueueStatus.cancelled,
      )
      .toList();
  final activeVisits = visits.where((v) => !v.isDeleted).toList();
  final visitsById = {for (final v in activeVisits) v.id: v};
  final todaysVisits = activeVisits
      .where(
        (v) =>
            _sameDay(v.scheduledStart, today) &&
            v.status != VisitStatus.cancelled,
      )
      .toList();
  final queuedVisitIds = todaysEntries
      .map((e) => e.linkedVisitId)
      .whereType<String>()
      .toSet();

  // Earlier visits per patient, for "Returning" and "Last visit".
  final earlier = <String, Visit>{};
  for (final v in activeVisits) {
    if (!v.scheduledStart.isBefore(today)) continue;
    if (v.status == VisitStatus.cancelled) continue;
    final prev = earlier[v.patientId];
    if (prev == null || v.scheduledStart.isAfter(prev.scheduledStart)) {
      earlier[v.patientId] = v;
    }
  }

  String? kindFor(Patient? p, Visit? visit) {
    if (visit?.visitType == VisitType.home) return 'Home visit';
    if (p == null) return 'Walk-in';
    return earlier.containsKey(p.id) ? 'Returning' : 'New patient';
  }

  final items = <ScheduleItem>[];
  // Row id -> group id, for patients seen together.
  final groupOf = <String, String>{};

  for (final e in todaysEntries) {
    final visit = e.linkedVisitId == null ? null : visitsById[e.linkedVisitId];
    final patient = e.patientId == null ? null : patientsById[e.patientId];
    final name = _displayName(patient, e.walkInName);
    // The token, unless its visit was already finished, cancelled or missed.
    final status = switch (effectiveTokenStatus(e, visit?.status)) {
      QueueStatus.inConsultation => ScheduleStatus.inConsultation,
      QueueStatus.called => ScheduleStatus.called,
      QueueStatus.completed => ScheduleStatus.done,
      QueueStatus.skipped => ScheduleStatus.skipped,
      QueueStatus.waiting =>
        hasArrived(e) ? ScheduleStatus.waiting : ScheduleStatus.booked,
      QueueStatus.cancelled => ScheduleStatus.missed, // filtered above
    };
    final group = e.groupId ?? visit?.groupId;
    if (group != null && group.isNotEmpty) groupOf['q_${e.id}'] = group;
    items.add(
      ScheduleItem(
        id: 'q_${e.id}',
        time: visit?.scheduledStart ?? e.checkedInAt,
        name: name,
        firstName: _firstName(patient, name),
        status: status,
        ageSex: _ageSex(patient, now),
        reason: _clean(e.reason) ?? _clean(visit?.treatmentType),
        kindLabel: kindFor(patient, visit),
        waitMinutes: status == ScheduleStatus.waiting
            ? _minutesBetween(e.checkedInAt, now)
            : null,
        late:
            status == ScheduleStatus.booked &&
            e.travelStartedAt == null &&
            visit != null &&
            visit.scheduledStart.isBefore(now),
        tokenNumber: e.tokenNumber > 0 ? e.tokenNumber : null,
        patient: patient,
        queueEntryId: e.id,
        visitId: visit?.id ?? e.linkedVisitId,
        mapsUrl: _mapsUrl(visit),
        homeVisit: visit?.visitType == VisitType.home ? visit : null,
        travelStartedAt: status == ScheduleStatus.booked
            ? e.travelStartedAt
            : null,
      ),
    );
  }

  for (final v in todaysVisits) {
    if (queuedVisitIds.contains(v.id)) continue;
    final patient = patientsById[v.patientId];
    final name = _displayName(patient, null);
    final group = v.groupId;
    if (group != null && group.isNotEmpty) groupOf['v_${v.id}'] = group;
    items.add(
      ScheduleItem(
        id: 'v_${v.id}',
        time: v.scheduledStart,
        name: name,
        firstName: _firstName(patient, name),
        status: switch (v.status) {
          VisitStatus.completed => ScheduleStatus.done,
          VisitStatus.missed => ScheduleStatus.missed,
          _ => ScheduleStatus.booked,
        },
        ageSex: _ageSex(patient, now),
        reason: _clean(v.treatmentType),
        kindLabel: kindFor(patient, v),
        patient: patient,
        visitId: v.id,
        mapsUrl: _mapsUrl(v),
        homeVisit: v.visitType == VisitType.home ? v : null,
      ),
    );
  }

  // List.sort is not stable past a few dozen items, so equal rows (same time,
  // same token) are kept in arrival order by their position.
  final position = {for (var i = 0; i < items.length; i++) items[i]: i};
  items.sort((a, b) {
    final t = a.time.compareTo(b.time);
    if (t != 0) return t;
    final n = (a.tokenNumber ?? 0).compareTo(b.tokenNumber ?? 0);
    return n != 0 ? n : position[a]!.compareTo(position[b]!);
  });
  _groupSchedule(items, groupOf);

  // Everyone on a shared token, for the Up next and serving names.
  String tokenName(QueueEntry e) {
    final g = e.groupId;
    final mates = g == null || g.isEmpty
        ? [e]
        : todaysEntries.where((x) => x.groupId == g).toList();
    final names = [
      for (final m in mates)
        _displayName(
          m.patientId == null ? null : patientsById[m.patientId],
          m.walkInName,
        ),
    ];
    return _joinNames(names);
  }

  // Up next: the first of the one shared call order (`callOrder`), the very
  // list QueueRepository.callNext takes its token from, so "Start
  // consultation" calls the patient shown.
  final waiting = callOrder(
    todaysEntries,
    visitStatuses: {for (final v in activeVisits) v.id: v.status},
  );
  // Should two be active at once (physio runs them side by side), name one
  // deterministically, whatever order the rows arrive in: the consultation
  // in progress over a mere call, then the first in call order.
  final servers = todaysEntries.where((e) => e.isActiveServing).toList()
    ..sort((a, b) {
      final s = (a.status == QueueStatus.inConsultation ? 0 : 1).compareTo(
        b.status == QueueStatus.inConsultation ? 0 : 1,
      );
      return s != 0 ? s : compareCallOrder(a, b);
    });
  final serving = servers.firstOrNull;

  final line = <UpNextData>[];
  final groups = <String>{};
  for (final e in waiting) {
    final group = e.groupId;
    if (group != null && group.isNotEmpty && !groups.add(group)) continue;
    final patient = e.patientId == null ? null : patientsById[e.patientId];
    final visit = e.linkedVisitId == null ? null : visitsById[e.linkedVisitId];
    final name = tokenName(e);
    line.add(
      UpNextData(
        entryId: e.id,
        name: name,
        tokenNumber: e.tokenNumber > 0 ? e.tokenNumber : null,
        waitMinutes: _minutesBetween(e.checkedInAt, now),
        details: _details(patient, now),
        reason: _clean(e.reason) ?? _clean(visit?.treatmentType),
        patient: patient,
        isNextInCallOrder: waiting.first.id == e.id,
        servingName: serving == null ? null : tokenName(serving),
        servingEntryId: serving?.id,
        servingCalledOnly: serving?.status == QueueStatus.called,
        isHomeVisit: visit?.visitType == VisitType.home,
        homeAddress: visit?.visitType == VisitType.home
            ? _clean(visit!.address)
            : null,
        homeVisit: visit?.visitType == VisitType.home ? visit : null,
        bookedFor: visit?.scheduledStart,
      ),
    );
  }

  final nextBooking = items
      .where((i) => i.status == ScheduleStatus.booked && !i.time.isBefore(now))
      .map((i) => i.time)
      .firstOrNull;

  final servingItem = serving == null
      ? null
      : items.where((i) => i.queueEntryId == serving.id).firstOrNull;
  return _ScheduleResult(items, line, nextBooking, servingItem);
}

Iterable<AttentionItem> _buildAttention(
  DateTime now,
  List<MedicineModel> medicines,
) sync* {
  final active = medicines.where((m) => m.isActive).toList();
  final low = active.where((m) => m.isLowStock).toList()
    ..sort((a, b) {
      double ratio(MedicineModel m) =>
          m.reorderThreshold <= 0 ? 0 : m.currentStock / m.reorderThreshold;
      return ratio(a).compareTo(ratio(b));
    });
  for (final m in low) {
    final unit = m.unit.trim();
    final stock = unit.isEmpty
        ? '${m.currentStock} left'
        : '${m.currentStock} $unit';
    yield AttentionItem(
      kind: AttentionKind.lowStock,
      title: m.currentStock <= 0
          ? '${m.name} is out of stock'
          : '${m.name} is low',
      subtitle: '$stock · reorder level ${m.reorderThreshold}',
      actionLabel: 'Reorder',
    );
  }

  // Same 30-day window as MedicineModel.isExpiringSoon, measured from
  // `now` rather than the wall clock so the builder stays pure.
  final lowIds = low.map((m) => m.id).toSet();
  final expiring =
      active
          .where(
            (m) =>
                m.expiryDate != null &&
                m.expiryDate!.difference(now).inDays <= 30 &&
                !lowIds.contains(m.id),
          )
          .toList()
        ..sort((a, b) => a.expiryDate!.compareTo(b.expiryDate!));
  for (final m in expiring) {
    final days = _calendarDaysBetween(now, m.expiryDate!);
    final unit = m.unit.trim();
    final stock = unit.isEmpty
        ? '${m.currentStock} in stock'
        : '${m.currentStock} $unit in stock';
    // Short titles: the right column is 384 px wide.
    final (title, timing) = days < 0
        ? ('${m.name} expired', '${DashFormat.plural(-days, 'day')} ago · ')
        : days == 0
        ? ('${m.name} expires today', '')
        : ('${m.name} expiring', 'In ${DashFormat.plural(days, 'day')} · ');
    yield AttentionItem(
      kind: AttentionKind.expiring,
      title: title,
      subtitle: '$timing$stock',
      actionLabel: 'Review',
    );
  }
}

String _details(Patient? p, DateTime now) {
  if (p == null) return 'Walk-in · not registered';
  final parts = <String>[
    if (p.knownDateOfBirth case final born?) '${_age(born, now)} y',
    if (_sexWord(p.gender) != null) _sexWord(p.gender)!,
  ];
  return parts.join(' · ');
}

String _displayName(Patient? p, String? walkInName) {
  final name = p?.fullName.trim() ?? '';
  if (name.isNotEmpty) return name;
  final walkIn = walkInName?.trim() ?? '';
  return walkIn.isNotEmpty ? walkIn : 'Walk-in';
}

String _firstName(Patient? p, String displayName) {
  final first = p?.firstName.trim() ?? '';
  if (first.isNotEmpty) return first;
  return displayName.split(RegExp(r'\s+')).first;
}

String? _ageSex(Patient? p, DateTime now) {
  if (p == null) return null;
  final sex = _sexLetter(p.gender);
  final born = p.knownDateOfBirth;
  if (born == null) return sex;
  final age = _age(born, now);
  return sex == null ? '$age' : '$age $sex';
}

int _age(DateTime dob, DateTime now) {
  var age = now.year - dob.year;
  if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) {
    age--;
  }
  return age < 0 ? 0 : age;
}

String? _sexWord(String gender) {
  final g = gender.trim().toLowerCase();
  if (g.isEmpty) return null;
  if (g.startsWith('m')) return 'Male';
  if (g.startsWith('f')) return 'Female';
  return gender.trim();
}

String? _sexLetter(String gender) {
  final word = _sexWord(gender);
  return word == null ? null : word[0].toUpperCase();
}

String? _clean(String? s) {
  final t = s?.trim() ?? '';
  return t.isEmpty ? null : t;
}

/// A Google Maps link for a home visit: the saved maps link, else the
/// geocoded point, else a search for the address. Null otherwise.
String? _mapsUrl(Visit? v) {
  if (v == null || v.visitType != VisitType.home) return null;
  final link = v.mapsLink?.trim();
  if (link != null && link.isNotEmpty) {
    return link.startsWith('http://') || link.startsWith('https://')
        ? link
        : 'https://$link';
  }
  final String query;
  if (v.latitude != null && v.longitude != null) {
    query = '${v.latitude},${v.longitude}';
  } else {
    final address = v.address.trim();
    if (address.isEmpty) return null;
    query = address;
  }
  return 'https://www.google.com/maps/search/?api=1'
      '&query=${Uri.encodeComponent(query)}';
}

/// The same link for a visit on another day (the home-screen widgets).
String? homeVisitMapsUrl(Visit v) => _mapsUrl(v);

int _minutesBetween(DateTime from, DateTime to) {
  final m = to.difference(from).inMinutes;
  return m < 0 ? 0 : m;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Whole calendar days from [from] to [to], immune to daylight-saving
/// shifts (compared as UTC dates).
int _calendarDaysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// "Rahul Verma & Priya Verma"; three or more: "Rahul Verma + 2".
String _joinNames(List<String> n) => n.length == 1
    ? n.first
    : n.length == 2
    ? '${n[0]} & ${n[1]}'
    : '${n.first} + ${n.length - 1}';

/// Patients seen together (one group) become one schedule row: both
/// names, their reasons joined. [items] is sorted; the group keeps its
/// first row's place.
void _groupSchedule(List<ScheduleItem> items, Map<String, String> groupOf) {
  if (groupOf.isEmpty) return;
  final members = <String, List<ScheduleItem>>{};
  for (final i in items) {
    final g = groupOf[i.id];
    if (g != null) members.putIfAbsent(g, () => []).add(i);
  }
  if (members.values.every((m) => m.length < 2)) return;
  final out = <ScheduleItem>[];
  for (final i in items) {
    final g = groupOf[i.id];
    final group = g == null ? null : members[g];
    if (group == null || group.length < 2) {
      out.add(i);
      continue;
    }
    if (!identical(group.first, i)) continue;
    final reasons = {for (final m in group) ?m.reason};
    out.add(
      ScheduleItem(
        id: i.id,
        time: i.time,
        name: _joinNames([for (final m in group) m.name]),
        firstName: _joinNames([for (final m in group) m.firstName]),
        status: i.status,
        ageSex: i.ageSex,
        reason: reasons.isEmpty ? null : reasons.join(' · '),
        kindLabel: i.kindLabel,
        waitMinutes: i.waitMinutes,
        late: i.late,
        tokenNumber: i.tokenNumber,
        patient: i.patient,
        queueEntryId: i.queueEntryId,
        visitId: i.visitId,
        mapsUrl: i.mapsUrl,
        homeVisit: i.homeVisit,
        travelStartedAt: i.travelStartedAt,
        members: group,
      ),
    );
  }
  items
    ..clear()
    ..addAll(out);
}

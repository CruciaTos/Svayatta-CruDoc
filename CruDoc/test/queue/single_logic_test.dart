// One logic for "who is next" and "how many are waiting": the same scenarios
// go through every place that decides it, and all must agree.
//
//   dashboard Up next        buildDashboard (upNext, glance.waiting)
//   Schedule                 ApptsBuilder (status, default selection)
//   Queue screen             waiting / callable / next-up providers
//   assistant                queueListing (list_queue, waitingInQueue)
//   call order               callOrder, what QueueRepository.callNext uses

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_builder.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_builder.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';

final DateTime _now = DateTime(2026, 9, 23, 11, 0);
final DateTime _created = DateTime(2026, 1, 1);
DateTime _at(int h, [int m = 0]) => DateTime(2026, 9, 23, h, m);

Patient _pat(String id) => Patient(
  id: id,
  firstName: 'P$id',
  lastName: 'Test',
  phone: '9800000000',
  gender: 'Female',
  dateOfBirth: DateTime(1990),
  diagnosis: const [],
  packageBalance: 0,
  isArchived: false,
  createdAt: _created,
  updatedAt: _created,
);

Visit _visit(
  String id, {
  required int hour,
  int minute = 0,
  VisitStatus status = VisitStatus.scheduled,
}) => Visit(
  id: id,
  patientId: 'p-$id',
  scheduledStart: _at(hour, minute),
  durationMinutes: 30,
  address: '',
  status: status,
  createdAt: _created,
  updatedAt: _created,
);

/// A token. [visit] links it to a booked visit (and so to its patient);
/// without it the token is a walk-in. A booked patient whose [checkedIn] has
/// come was checked in then, unless [late].
QueueEntry _token(
  String id, {
  required int token,
  QueueStatus status = QueueStatus.waiting,
  QueuePriority priority = QueuePriority.normal,
  String? visit,
  DateTime? checkedIn,
  bool deleted = false,
  bool late = false,
}) => QueueEntry(
  id: id,
  patientId: visit == null ? null : 'p-$visit',
  walkInName: visit == null ? 'Walk $id' : null,
  tokenNumber: token,
  queueDate: '2026-09-23',
  status: status,
  priority: priority,
  linkedVisitId: visit,
  checkedInAt: checkedIn ?? _at(9),
  arrivedAt: visit == null || late || (checkedIn ?? _at(9)).isAfter(_now)
      ? null
      : checkedIn ?? _at(9),
  isDeleted: deleted,
  createdAt: _created,
  updatedAt: _created,
);

class _Scenario {
  _Scenario(
    this.name, {
    required this.entries,
    this.visits = const [],
    required this.nextEntry,
    required this.waiting,
    this.apptStatus = const {},
    this.selectedVisit,
  });

  final String name;
  final List<QueueEntry> entries;
  final List<Visit> visits;

  /// The token every place must name as next, or null for nobody.
  final String? nextEntry;

  /// How many are waiting and here, everywhere.
  final int waiting;

  /// What the Schedule must show for these visits.
  final Map<String, ApptStatus> apptStatus;

  /// The visit the Schedule opens by default (the first callable booked
  /// one), or null for none.
  final String? selectedVisit;
}

final _scenarios = <_Scenario>[
  _Scenario(
    'two walk-ins: the lower token',
    entries: [_token('a', token: 1), _token('b', token: 2)],
    nextEntry: 'a',
    waiting: 2,
  ),
  _Scenario(
    'an urgent token jumps the line',
    entries: [
      _token('a', token: 1),
      _token('b', token: 2, priority: QueuePriority.urgent),
    ],
    nextEntry: 'b',
    waiting: 2,
  ),
  _Scenario(
    'an arrived booking with no token number is still next',
    entries: [_token('a', token: 0, visit: 'v1', checkedIn: _at(9))],
    visits: [_visit('v1', hour: 9)],
    nextEntry: 'a',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.waiting},
    selectedVisit: 'v1',
  ),
  _Scenario(
    'numbered tokens come before an unnumbered one',
    entries: [
      _token('a', token: 0, visit: 'v1', checkedIn: _at(8)),
      _token('b', token: 5),
    ],
    visits: [_visit('v1', hour: 8)],
    nextEntry: 'b',
    waiting: 2,
    apptStatus: {'v1': ApptStatus.waiting},
    selectedVisit: 'v1',
  ),
  _Scenario(
    'a booking whose slot has not come is not next, nor waiting',
    entries: [
      _token('a', token: 1, visit: 'v1', checkedIn: _at(15)),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 15)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.booked},
    // Nobody booked is callable, so the Schedule opens the next upcoming one.
    selectedVisit: 'v1',
  ),
  _Scenario(
    'a booking past its time, not checked in, is late: not next, nor waiting',
    entries: [
      _token('a', token: 1, visit: 'v1', checkedIn: _at(9), late: true),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 9)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.booked},
  ),
  _Scenario(
    'only a future booking: nobody is next',
    entries: [_token('a', token: 1, visit: 'v1', checkedIn: _at(15))],
    visits: [_visit('v1', hour: 15)],
    nextEntry: null,
    waiting: 0,
    apptStatus: {'v1': ApptStatus.booked},
    selectedVisit: 'v1',
  ),
  _Scenario(
    'visit missed, token still waiting: never next, shown missed',
    entries: [
      _token('a', token: 1, visit: 'v1', checkedIn: _at(9)),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 9, status: VisitStatus.missed)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.missed},
  ),
  _Scenario(
    'visit completed, token still waiting: counts as done, not waiting',
    entries: [
      _token('a', token: 1, visit: 'v1', checkedIn: _at(9)),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 9, status: VisitStatus.completed)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.done},
  ),
  _Scenario(
    'visit cancelled, token still waiting: the live token stays in line '
    '(the write paths cancel both together; a lone one is the patient here)',
    entries: [
      _token('a', token: 1, visit: 'v1', checkedIn: _at(9)),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 9, status: VisitStatus.cancelled)],
    nextEntry: 'a',
    waiting: 2,
  ),
  _Scenario(
    'a deleted token is ignored everywhere',
    entries: [_token('a', token: 1, deleted: true), _token('b', token: 2)],
    nextEntry: 'b',
    waiting: 1,
  ),
  _Scenario(
    'someone is with the doctor: the next waiting is still the first waiting',
    entries: [
      _token('a', token: 1, status: QueueStatus.inConsultation, visit: 'v1'),
      _token('b', token: 2),
      _token('c', token: 3),
    ],
    visits: [_visit('v1', hour: 9)],
    nextEntry: 'b',
    waiting: 2,
    apptStatus: {'v1': ApptStatus.inConsultation},
  ),
  _Scenario(
    'in consultation stays so even if its visit says missed',
    entries: [
      _token('a', token: 1, status: QueueStatus.inConsultation, visit: 'v1'),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 9, status: VisitStatus.missed)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.inConsultation},
  ),
  _Scenario(
    'a skipped token is not waiting; its visit shows booked',
    entries: [
      _token('a', token: 1, status: QueueStatus.skipped, visit: 'v1'),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 9)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.booked},
  ),
  _Scenario(
    'two arrived bookings: the lower token, not the earlier time',
    entries: [
      _token('a', token: 3, visit: 'v1', checkedIn: _at(8)),
      _token('b', token: 2, visit: 'v2', checkedIn: _at(10)),
    ],
    visits: [_visit('v1', hour: 8), _visit('v2', hour: 10)],
    nextEntry: 'b',
    waiting: 2,
    apptStatus: {'v1': ApptStatus.waiting, 'v2': ApptStatus.waiting},
    selectedVisit: 'v2',
  ),
  _Scenario(
    'an urgent token that has not arrived does not jump the line',
    entries: [
      _token(
        'a',
        token: 1,
        priority: QueuePriority.urgent,
        visit: 'v1',
        checkedIn: _at(16),
      ),
      _token('b', token: 2),
    ],
    visits: [_visit('v1', hour: 16)],
    nextEntry: 'b',
    waiting: 1,
    apptStatus: {'v1': ApptStatus.booked},
    selectedVisit: 'v1',
  ),
  _Scenario(
    'a walk-in is next while a booked patient behind is selected in Schedule',
    entries: [
      _token('a', token: 1),
      _token('b', token: 2, visit: 'v1', checkedIn: _at(9)),
    ],
    visits: [_visit('v1', hour: 9)],
    nextEntry: 'a',
    waiting: 2,
    apptStatus: {'v1': ApptStatus.waiting},
    selectedVisit: 'v1',
  ),
];

Map<String, VisitStatus> _statuses(List<Visit> v) => {
  for (final x in v) x.id: x.status,
};

QueueEntryWithPatient _item(QueueEntry e, List<Visit> visits) =>
    QueueEntryWithPatient(
      entry: e,
      patient: null,
      linkedVisit: visits.where((v) => v.id == e.linkedVisitId).firstOrNull,
    );

ProviderContainer _queueContainer(
  List<QueueEntry> entries,
  List<Visit> visits,
) {
  final c = ProviderContainer(
    overrides: [
      dashboardNowProvider.overrideWithValue(_now),
      periodQueueUnfilteredProvider.overrideWithValue(
        AsyncValue.data([
          for (final e in entries)
            if (!e.isDeleted) _item(e, visits),
        ]),
      ),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  for (final s in _scenarios) {
    group(s.name, () {
      final live = [
        for (final e in s.entries)
          if (!e.isDeleted) e,
      ];

      test('callOrder (what callNext calls)', () {
        final order = callOrder(
          s.entries,
          visitStatuses: _statuses(s.visits),
        );
        expect(order.firstOrNull?.id, s.nextEntry);
        expect(order, hasLength(s.waiting));
      });

      test('dashboard Up next and waiting count', () {
        final data = buildDashboard(
          now: _now,
          queue: s.entries,
          visits: s.visits,
          patients: [for (final v in s.visits) _pat(v.patientId)],
        );
        expect(data.upNext?.entryId, s.nextEntry);
        expect(data.glance!.waiting, s.waiting);
      });

      test('Schedule status and selection', () {
        final items = ApptsBuilder.items(
          visits: s.visits,
          patients: [for (final v in s.visits) _pat(v.patientId)],
          todaysQueue: s.entries,
          now: _now,
        );
        for (final want in s.apptStatus.entries) {
          final item = items.firstWhere((i) => i.visit.id == want.key);
          expect(item.status, want.value, reason: want.key);
        }
        expect(
          ApptsBuilder.defaultSelection(items, _now)?.visit.id,
          s.selectedVisit,
        );
        // Whoever the Schedule selects as waiting is next in the same
        // call order: no item outranks the token the queue calls first.
        final waitingItems = items.where((i) => i.callRank != null).toList();
        expect(
          waitingItems.length,
          callOrder(live, visitStatuses: _statuses(s.visits))
              .where((e) => items.any((i) => i.visit.id == e.linkedVisitId))
              .length,
        );
      });

      test('Queue screen providers', () {
        final c = _queueContainer(s.entries, s.visits);
        final callable = c.read(callableQueueProvider);
        expect(callable.map((i) => i.entry.id).firstOrNull, s.nextEntry);
        expect(callable, hasLength(s.waiting));
        expect(c.read(nextUpQueueProvider)?.entry.id, s.nextEntry);
        // The Waiting list leads with exactly the callable tokens, in order.
        final waiting = c.read(waitingQueueProvider);
        expect(
          waiting.take(s.waiting).map((i) => i.entry.id).toList(),
          callable.map((i) => i.entry.id).toList(),
        );
      });

      test('assistant listing and waiting count', () {
        final listing = queueListing(
          s.entries,
          visitStatuses: _statuses(s.visits),
          waitingOnly: true,
        );
        final ready = [
          for (final l in listing)
            if (!l.expected) l.entry,
        ];
        expect(ready.firstOrNull?.id, s.nextEntry);
        expect(ready, hasLength(s.waiting));
        // "Expected" ones are only bookings that have not arrived.
        for (final l in listing.where((l) => l.expected)) {
          expect(hasArrived(l.entry), isFalse);
        }
      });
    });
  }

  group('a filter never changes who is next', () {
    // The next token is at 9:00 (morning); the afternoon filter hides it.
    final entries = [
      _token('a', token: 1, visit: 'v1', checkedIn: _at(9)),
      _token(
        'b',
        token: 2,
        visit: 'v2',
        checkedIn: _at(13),
      ).copyWith(checkedInAt: _at(10), arrivedAt: _at(10)),
    ];
    final visits = [_visit('v1', hour: 9), _visit('v2', hour: 13)];

    test('Queue screen: display is filtered, next and ready are not', () {
      final c = _queueContainer(entries, visits);
      c.read(queueSessionFilterProvider.notifier).state =
          QueueSessionFilter.afternoon;
      final shown = c.read(waitingQueueProvider).map((i) => i.entry.id);
      expect(shown, ['b'], reason: 'v2 is the afternoon one');
      expect(c.read(nextUpQueueProvider)?.entry.id, 'a');
      expect(c.read(callableQueueProvider), hasLength(2));
    });

    test('Schedule: hiding a patient keeps everyone else\'s call rank', () {
      final all = ApptsBuilder.items(
        visits: visits,
        patients: [_pat('p-v1'), _pat('p-v2')],
        todaysQueue: entries,
        now: _now,
      );
      final filtered = ApptsBuilder.items(
        visits: visits,
        patients: [_pat('p-v1'), _pat('p-v2')],
        todaysQueue: entries,
        now: _now,
        visible: (v) => v.id == 'v2',
      );
      expect(filtered, hasLength(1));
      expect(
        filtered.single.callRank,
        all.firstWhere((i) => i.visit.id == 'v2').callRank,
      );
      expect(all.firstWhere((i) => i.visit.id == 'v1').callRank, 0);
      expect(
        filtered.single.callRank,
        1,
        reason: 'still second in line, not promoted to next',
      );
    });
  });

  group('one status for a visit and its token', () {
    final visit = _visit('v1', hour: 9);
    ApptStatus statusOf(Visit v, QueueEntry? t) =>
        ApptsBuilder.statusFor(v, t, _now);

    test('a deleted token counts as no token', () {
      final t = _token('a', token: 1, visit: 'v1', deleted: true);
      expect(statusOf(visit, t), ApptStatus.booked);
      final items = ApptsBuilder.items(
        visits: [visit],
        patients: [_pat('p-v1')],
        todaysQueue: [t],
        now: _now,
      );
      expect(items.single.status, ApptStatus.booked);
      expect(items.single.tokenNumber, isNull);
    });

    test('a finished token never reads booked', () {
      final t = _token(
        'a',
        token: 1,
        visit: 'v1',
        status: QueueStatus.completed,
      );
      expect(statusOf(visit, t), ApptStatus.done);
    });

    test('called reads as in consultation, like the card', () {
      final t = _token('a', token: 1, visit: 'v1', status: QueueStatus.called);
      expect(statusOf(visit, t), ApptStatus.inConsultation);
    });

    test('with no token the visit alone decides', () {
      expect(statusOf(visit, null), ApptStatus.booked);
      expect(
        statusOf(visit.copyWith(status: VisitStatus.completed), null),
        ApptStatus.done,
      );
      expect(
        statusOf(visit.copyWith(status: VisitStatus.missed), null),
        ApptStatus.missed,
      );
    });

    test('a missed visit marked as a token is skipped, never waiting', () {
      expect(tokenStatusForVisit(VisitStatus.missed), QueueStatus.skipped);
      expect(tokenStatusForVisit(VisitStatus.scheduled), QueueStatus.waiting);
      expect(tokenStatusForVisit(VisitStatus.completed), QueueStatus.completed);
      expect(tokenStatusForVisit(VisitStatus.cancelled), QueueStatus.cancelled);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';

final DateTime _now = DateTime(2026, 9, 23, 12);

QueueEntry _e(
  String id, {
  int token = 1,
  DateTime? checkedIn,
  QueueStatus status = QueueStatus.waiting,
  QueuePriority priority = QueuePriority.normal,
  String? visitId,
}) {
  final t = checkedIn ?? DateTime(2026, 9, 23, 11);
  return QueueEntry(
    id: id,
    tokenNumber: token,
    queueDate: '2026-09-23',
    status: status,
    priority: priority,
    checkedInAt: t,
    linkedVisitId: visitId,
    createdAt: t,
    updatedAt: t,
  );
}

List<String> _ids(Iterable<QueueEntry> list) => [for (final e in list) e.id];

void main() {
  group('callOrder', () {
    test('urgent first, then token number', () {
      final order = callOrder([
        _e('a', token: 3),
        _e('b', token: 5, priority: QueuePriority.urgent),
        _e('c', token: 2),
        _e('d', token: 4, priority: QueuePriority.urgent),
      ]);
      expect(_ids(order), ['d', 'b', 'c', 'a']);
    });

    test('only waiting tokens that are not deleted', () {
      final order = callOrder([
        _e('w', token: 2),
        _e('called', token: 1, status: QueueStatus.called),
        _e('done', token: 3, status: QueueStatus.completed),
      ]);
      expect(_ids(order), ['w']);
    });

    test('a pre-booked token before its slot has not arrived', () {
      final order = callOrder([
        _e('future',
            token: 1, checkedIn: DateTime(2026, 9, 23, 12, 30), visitId: 'v'),
        _e('here', token: 2),
      ]);
      expect(_ids(order), ['here']);
    });

    test('a booking is callable once checked in, not once its time comes', () {
      final order = callOrder([
        _e('late', token: 1, visitId: 'v'),
        _e('here', token: 2, visitId: 'w').copyWith(arrivedAt: _now),
      ]);
      expect(_ids(order), ['here']);
    });

    test('a walk-in is always here', () {
      final order = callOrder([
        _e('w', token: 1, checkedIn: DateTime(2026, 9, 23, 12, 5)),
      ]);
      expect(_ids(order), ['w']);
    });

    test('a token without a number comes after numbered ones, by check-in', () {
      final order = callOrder([
        _e('late', token: 0, checkedIn: DateTime(2026, 9, 23, 11, 30)),
        _e('early', token: 0, checkedIn: DateTime(2026, 9, 23, 10, 30)),
        _e('n9', token: 9),
      ]);
      expect(_ids(order), ['n9', 'early', 'late']);
    });

    test('same token and time falls back to id, stably', () {
      final entries = [_e('b'), _e('a'), _e('c')];
      expect(_ids(callOrder(entries)), ['a', 'b', 'c']);
      expect(_ids(callOrder(entries.reversed)), ['a', 'b', 'c']);
    });

    test('empty when nobody has arrived', () {
      expect(callOrder(const <QueueEntry>[]), isEmpty);
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/up_next_card.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import 'dashboard_fixtures.dart';

/// Records what the card asks of the queue; never touches a database.
class _FakeQueue implements QueueRepository {
  /// Runs the action as the real one does; nothing here to take back.
  @override
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async => (await action(), null);

  final List<String> calls = [];
  Completer<void>? hold;
  Object? failWith;

  Future<void> _act(String call) async {
    calls.add(call);
    final h = hold;
    if (h != null) await h.future;
    if (failWith != null) throw failWith!;
  }

  @override
  Future<QueueEntry> callAndStart({
    String? entryId,
    bool allowConcurrent = false,
    bool announce = true,
  }) async {
    await _act('callAndStart:$entryId:concurrent=$allowConcurrent');
    return _entry;
  }

  @override
  Future<QueueEntry> complete(String entryId) async {
    await _act('complete:$entryId');
    return _entry;
  }

  @override
  Future<void> releaseCalled(String entryId) => _act('release:$entryId');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _entry = QueueEntry(
  id: 'x',
  tokenNumber: 1,
  queueDate: '2026-09-23',
  status: QueueStatus.waiting,
  checkedInAt: DateTime(2026, 9, 23, 11),
  createdAt: DateTime(2026, 9, 23, 11),
  updatedAt: DateTime(2026, 9, 23, 11),
);

UpNextData _data({
  String? serving,
  bool servingCalledOnly = false,
  bool isNext = true,
}) => UpNextData(
  entryId: 'e-next',
  name: 'Kavya Iyer',
  waitMinutes: 12,
  details: '34 y · Female',
  isNextInCallOrder: isNext,
  tokenNumber: 4,
  servingName: serving,
  servingEntryId: serving == null ? null : 'e-serving',
  servingCalledOnly: servingCalledOnly,
);

Future<_FakeQueue> _pump(
  WidgetTester tester,
  Widget card, {
  bool physio = false,
}) async {
  final queue = _FakeQueue();
  tester.view.physicalSize = const Size(600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        queueRepositoryProvider.overrideWithValue(queue),
        isPhysiotherapyProvider.overrideWithValue(physio),
      ],
      child: MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(
          body: Center(child: SizedBox(width: 380, child: card)),
        ),
      ),
    ),
  );
  await tester.pump();
  return queue;
}

Widget _upNext(UpNextData d, [List<int>? navigated]) =>
    UpNextCard(data: d, navigate: (i) => navigated?.add(i));

void main() {
  setUpAll(loadGeist);

  group('waiting patient', () {
    testWidgets('shows the name, token and a Start button, nothing blocking', (
      tester,
    ) async {
      await _pump(tester, _upNext(_data()));
      expect(find.text('Kavya Iyer'), findsOneWidget);
      expect(find.text('# 4'), findsOneWidget);
      expect(find.text('Start consultation'), findsOneWidget);
      expect(find.textContaining('now'), findsNothing);
      expect(find.text('Finish'), findsNothing);
      expect(find.text('Not started'), findsNothing);
    });

    testWidgets('Start calls callAndStart with the entry id shown', (
      tester,
    ) async {
      final q = await _pump(tester, _upNext(_data()));
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, ['callAndStart:e-next:concurrent=false']);
    });
  });

  group('someone is being served', () {
    testWidgets('called only: Open, Finish and Not started', (tester) async {
      await _pump(
        tester,
        _upNext(_data(serving: 'Ravi Kumar', servingCalledOnly: true)),
      );
      expect(find.text('With Ravi Kumar now'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Finish'), findsOneWidget);
      expect(find.text('Not started'), findsOneWidget);
    });

    testWidgets('in consultation: Open and Finish, never Not started', (
      tester,
    ) async {
      await _pump(tester, _upNext(_data(serving: 'Ravi Kumar')));
      expect(find.text('With Ravi Kumar now'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Finish'), findsOneWidget);
      expect(find.text('Not started'), findsNothing);
    });

    testWidgets('Finish completes the serving token', (tester) async {
      final q = await _pump(
        tester,
        _upNext(_data(serving: 'Ravi Kumar', servingCalledOnly: true)),
      );
      await tester.tap(find.text('Finish'));
      await tester.pump();
      expect(q.calls, ['complete:e-serving']);
    });

    testWidgets('Not started puts the serving token back in line', (
      tester,
    ) async {
      final q = await _pump(
        tester,
        _upNext(_data(serving: 'Ravi Kumar', servingCalledOnly: true)),
      );
      await tester.tap(find.text('Not started'));
      await tester.pump();
      expect(q.calls, ['release:e-serving']);
    });

    testWidgets('Open goes to the Queue tab', (tester) async {
      final nav = <int>[];
      await _pump(tester, _upNext(_data(serving: 'Ravi Kumar'), nav));
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(nav, [DesktopTab.queue]);
    });

    testWidgets('Start is disabled while someone is being served', (
      tester,
    ) async {
      final nav = <int>[];
      final q = await _pump(tester, _upNext(_data(serving: 'Ravi Kumar'), nav));
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      // Nothing is called and nobody is sent anywhere: the actions under it
      // (Open, Finish) are the way forward.
      expect(q.calls, isEmpty);
      expect(nav, isEmpty);
      expect(find.text('Finish'), findsOneWidget);
    });

    testWidgets('physiotherapy: no block, Start works beside the first', (
      tester,
    ) async {
      final q = await _pump(
        tester,
        _upNext(_data(serving: 'Ravi Kumar')),
        physio: true,
      );
      expect(find.text('With Ravi Kumar now'), findsNothing);
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, ['callAndStart:e-next:concurrent=true']);
    });

    testWidgets('a token that is not first in call order is not started here', (
      tester,
    ) async {
      final nav = <int>[];
      final q = await _pump(tester, _upNext(_data(isNext: false), nav));
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, isEmpty);
      expect(nav, [DesktopTab.queue]);
    });
  });

  group('no one waiting', () {
    testWidgets('shows the next booking', (tester) async {
      await _pump(
        tester,
        NoOneWaitingCard(nextBooking: DateTime(2026, 9, 23, 14, 30)),
      );
      expect(find.text('No one waiting'), findsOneWidget);
      expect(find.textContaining('Next booking at'), findsOneWidget);
      expect(find.text('Start consultation'), findsNothing);
    });

    testWidgets('or says there is none today', (tester) async {
      await _pump(tester, const NoOneWaitingCard(nextBooking: null));
      expect(find.text('No more bookings today'), findsOneWidget);
    });
  });

  group('taps while a call is in flight', () {
    testWidgets('a double tap on Start calls once', (tester) async {
      final q = await _pump(tester, _upNext(_data()));
      q.hold = Completer<void>();
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, hasLength(1));
      q.hold!.complete();
      await tester.pump();
      // Once it is over the card is usable again.
      q.hold = null;
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, hasLength(2));
    });

    testWidgets('a double tap on Finish completes once', (tester) async {
      final q = await _pump(tester, _upNext(_data(serving: 'Ravi Kumar')));
      q.hold = Completer<void>();
      await tester.tap(find.text('Finish'));
      await tester.pump();
      await tester.tap(find.text('Finish'));
      await tester.pump();
      expect(q.calls, ['complete:e-serving']);
      q.hold!.complete();
      await tester.pump();
    });
  });

  group('failures', () {
    testWidgets('a queue refusal is shown and the card stays usable', (
      tester,
    ) async {
      final q = await _pump(tester, _upNext(_data()));
      q.failWith = const QueueEmptyException();
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('There is no one waiting in the queue.'),
        findsOneWidget,
      );
      q.failWith = null;
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, hasLength(2));
    });

    testWidgets('an unexpected error says so and leaves nothing stuck', (
      tester,
    ) async {
      final q = await _pump(tester, _upNext(_data()));
      q.failWith = StateError('disk full');
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text("Couldn't start the consultation. Try again."),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      q.failWith = null;
      await tester.tap(find.text('Start consultation'));
      await tester.pump();
      expect(q.calls, hasLength(2));
    });

    testWidgets('a failing Finish shows the error and can be tried again', (
      tester,
    ) async {
      final q = await _pump(tester, _upNext(_data(serving: 'Ravi Kumar')));
      q.failWith = StateError('boom');
      await tester.tap(find.text('Finish'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text("Couldn't update the queue. Try again."),
        findsOneWidget,
      );
      q.failWith = null;
      await tester.tap(find.text('Finish'));
      await tester.pump();
      expect(q.calls, hasLength(2));
    });
  });
}

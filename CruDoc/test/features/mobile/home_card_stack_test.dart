import 'dart:io';
import 'dart:ui' as ui;

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_screen.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/wrap_up_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart'
    show activityUnreadProvider;
import 'package:doctor_management_app/features/mobile/card_stack.dart';
import 'package:doctor_management_app/features/mobile/mobile_home.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard/dashboard_fixtures.dart' as f;
import '../../patients/patients_fixtures.dart' show loadGoldenFonts;

/// Home's Up next as a stack of today's visits. With
/// `--dart-define=OUT=dir` it also photographs it.
const _out = String.fromEnvironment('OUT');

class _Queue extends Fake implements QueueRepository {
  _Queue(this.queue);

  final ValueNotifier<List<QueueEntry>> queue;

  QueueEntry _to(String id, QueueStatus status) {
    queue.value = [
      for (final e in queue.value) e.id == id ? e.copyWith(status: status) : e,
    ];
    return queue.value.firstWhere((e) => e.id == id);
  }

  @override
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async => (await action(), null);

  @override
  Future<QueueEntry> complete(String entryId) async =>
      _to(entryId, QueueStatus.completed);

  @override
  Future<QueueEntry> callAndStart({
    String? entryId,
    bool allowConcurrent = false,
    bool announce = true,
  }) async => _to(entryId!, QueueStatus.inConsultation);
}

void main() {
  for (final evening in [false, true]) {
    testWidgets('swipes through today, evening $evening', (t) async {
      await loadGoldenFonts();
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(822, 1826);
      addTearDown(t.view.reset);
      final now = DateTime(2026, 9, 23, 12);
      // Vikram is with the doctor, Kavya and Mohammed wait, the rest are
      // booked; Sneha's is at her home.
      final visits = [
        for (final v in f.dayVisits)
          v.id == 'v_sneha'
              ? v.copyWith(
                  visitType: VisitType.home,
                  address: '14, Palm Grove Society, Mira Road East',
                )
              : v,
      ];
      final queue = ValueNotifier<List<QueueEntry>>(f.dayQueue);
      Stream<List<QueueEntry>> tokens() async* {
        yield queue.value;
        yield* Stream.periodic(
          const Duration(milliseconds: 20),
          (_) => queue.value,
        );
      }

      final edge = GlobalKey();
      Future<void> shot(String name) async {
        if (_out.isEmpty) return;
        await t.runAsync(() async {
          final img =
              await (edge.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1.5);
          final b = await img.toByteData(format: ui.ImageByteFormat.png);
          Directory(_out).createSync(recursive: true);
          File(
            '$_out/${evening ? 'eve' : 'day'}_$name.png',
          ).writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dashboardNowProvider.overrideWithValue(now),
            recentRevenueEntriesProvider.overrideWith((_) => Stream.value([])),
            medicinesStreamProvider.overrideWith((_) => Stream.value([])),
            doctorIdentityProvider.overrideWithValue(f.fixtureIdentity),
            todaysScribeNotesProvider.overrideWithValue([]),
            subscriptionInfoProvider.overrideWith(
              (_) => Stream.value(f.fixturePlan),
            ),
            clinicAccessProvider.overrideWith(
              (_) => Stream.value(ClinicAccess.owner('dr-deshpande')),
            ),
            activityUnreadProvider.overrideWithValue(false),
            adviceProvider.overrideWithValue(const []),
            isPhysiotherapyProvider.overrideWithValue(false),
            isDentistProvider.overrideWithValue(false),
            queueRepositoryProvider.overrideWithValue(_Queue(queue)),
            patientRecordsProvider.overrideWith((_, _) async => []),
            patientFilesProvider.overrideWith((_, _) async => []),
            allVisitsProvider.overrideWith((_) => Stream.value(visits)),
            patientsStreamProvider.overrideWith(
              (_) => Stream.value(f.fixturePatients),
            ),
            todaysQueueProvider.overrideWith((_) => tokens()),
            allQueueProvider.overrideWith((_) => tokens()),
          ],
          child: RepaintBoundary(
            key: edge,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: evening ? CruTheme.evening() : CruTheme.day(),
              home: Scaffold(
                backgroundColor: evening
                    ? CruColors.evening.canvas
                    : const Color(0xFFDCE8FF),
                body: const MobileHomeScreen(enabledModules: ['appointments']),
              ),
            ),
          ),
        ),
      );
      await settle();
      if (find.text('Not now').evaluate().isNotEmpty) {
        await t.tap(find.text('Not now'));
        await settle();
      }
      await t.drag(find.byType(ListView).first, const Offset(0, -500));
      await settle();

      final stack = find.byType(CardStack);
      List<String> ids() => [
        for (final c in t.widget<CardStack>(stack).cards) c.id,
      ];
      String front() =>
          t.getSemantics(find.bySemanticsLabel(RegExp('^Card '))).label;
      Future<void> swipe(double dx) async {
        await t.fling(stack, Offset(dx, 0), 900);
        await settle();
      }

      expect(ids(), [
        'q_q_kavya',
        'q_q_mohammed',
        'v_v_lakshmi',
        'v_v_rohan',
        'v_v_sneha',
        'v_v_anil',
        'v_v_farah',
      ]);
      expect(front(), 'Card 1 of 7');
      expect(find.textContaining('Next, after Vikram'), findsOneWidget);
      await shot('1_rest');

      // Pulled the wrong way, the first card shows the whole one behind it.
      final pull = await t.startGesture(t.getCenter(stack));
      await pull.moveBy(const Offset(30, 0));
      await pull.moveBy(const Offset(150, 0));
      await t.pump();
      await shot('1_pull');
      await pull.up();
      await settle();
      expect(front(), 'Card 1 of 7');

      // Photographs half-way through a slow swipe, then lets go.
      final finger = await t.startGesture(t.getCenter(stack));
      await finger.moveBy(const Offset(-30, 0));
      for (var i = 0; i < 3; i++) {
        await finger.moveBy(const Offset(-80, 0));
        await t.pump();
        await shot('2_swipe_$i');
      }
      await finger.up();
      await settle();
      expect(front(), 'Card 2 of 7');
      expect(find.textContaining('2nd in line'), findsOneWidget);
      await shot('3_second');

      await swipe(-200);
      expect(front(), 'Card 3 of 7');
      // The button of the card in front is the one that is tapped.
      expect(find.text('Check in Lakshmi').hitTestable(), findsOneWidget);
      await shot('4_booked');

      // A tap on the card opens the session and starts nothing; the dots
      // show what can be done with the visit.
      Future<void> opens(String name) async {
        await t.tap(find.text(name).hitTestable());
        await settle();
        expect(find.byType(ConsultScreen), findsOneWidget);
        await shot('session_$name');
        await t.binding.handlePopRoute();
        await settle();
        expect(find.byType(ConsultScreen), findsNothing);
        await t.tap(find.bySemanticsLabel('More for $name').hitTestable());
        await settle();
        for (final option in const [
          'Visit details',
          'Change stage',
          'Reschedule',
          'Cancel appointment',
        ]) {
          expect(find.text(option), findsOneWidget, reason: option);
        }
        expect(find.text('Open patient'), findsNothing);
        expect(find.text('Call'), findsNothing);
        await shot('menu_$name');
        await t.tap(find.text('Change stage'));
        await settle();
        expect(find.textContaining('Now: '), findsOneWidget);
        await t.binding.handlePopRoute();
        await settle();
      }

      String nameOf(String id) => t
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(ValueKey(id)),
              matching: find.byType(Text),
            ),
          )
          .map((w) => w.data ?? '')
          .firstWhere((w) => w.startsWith(RegExp('Lakshmi|Kavya|Sneha')));
      await opens(nameOf('v_v_lakshmi'));
      expect(front(), 'Card 3 of 7');
      await swipe(200);
      await swipe(200);
      await opens(nameOf('q_q_kavya'));
      expect(
        [for (final e in queue.value) e.status],
        [for (final e in f.dayQueue) e.status],
      );
      await swipe(-200);
      await swipe(-200);
      expect(front(), 'Card 3 of 7');
      await swipe(-200);
      await swipe(-200);
      expect(front(), 'Card 5 of 7');
      await shot('5_home');
      await opens(nameOf('v_v_sneha'));
      expect(front(), 'Card 5 of 7');

      // Someone ahead leaves: the card being looked at stays.
      queue.value = [f.dayQueue[0], f.dayQueue[2]];
      await settle();
      expect(front(), contains(RegExp('Card [45] of')));
      expect(find.text('Start visit').hitTestable(), findsOneWidget);
      queue.value = f.dayQueue;
      await settle();

      await swipe(-200);
      await swipe(-200);
      await swipe(-200);
      expect(front(), 'Card 7 of 7');
      await shot('6_last');

      // Left alone, it goes back to who is next.
      await t.pump(const Duration(seconds: 20));
      await settle();
      expect(front(), 'Card 1 of 7');
      await shot('7_back');
      await swipe(200);
      expect(front(), 'Card 1 of 7');

      // Someone further down the line is started: that patient, not the one
      // who is next, out of their own card.
      await swipe(-200);
      await t.tap(find.text('Finish & start Mohammed').hitTestable());
      await t.pump();
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 60));
        await shot('9_grow_$i');
      }
      await settle();
      expect(find.byType(ConsultScreen), findsOneWidget);
      expect(
        {for (final e in queue.value) e.id: e.status},
        {
          'q_vikram': QueueStatus.completed,
          'q_kavya': QueueStatus.waiting,
          'q_mohammed': QueueStatus.inConsultation,
        },
      );
      await t.binding.handlePopRoute();
      await t.pump();
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 90));
        await shot('9_shrink_$i');
      }
      await settle();
      expect(front(), 'Card 1 of 6');
      expect(find.textContaining('Next, after Mohammed'), findsOneWidget);
      queue.value = f.dayQueue;
      await settle();

      // Who was next has gone: the one behind comes forward.
      queue.value = [
        f.dayQueue[0],
        f.dayQueue[1].copyWith(status: QueueStatus.completed),
        f.dayQueue[2],
      ];
      await t.pump(const Duration(milliseconds: 20));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 30));
        await shot('8_rise_$i');
      }
      await settle();
      expect(ids().first, 'q_q_mohammed');
      expect(find.text('Finish & start Mohammed'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }
}

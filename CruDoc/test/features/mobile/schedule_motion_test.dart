import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../../dashboard/dashboard_fixtures.dart' show fixturePatients;
import '../../golden_fonts.dart';

/// Changes to the day play on Schedule when it is next seen. Frames with
/// --dart-define=OUT=dir.
const _out = String.fromEnvironment('OUT');

/// 10:00 on a fixed day; nothing here reads the real clock.
final _now = DateTime(2027, 1, 4, 10);
DateTime _at(int h, [int m = 0]) => DateTime(2027, 1, 4, h, m);

Visit _visit(int patient, DateTime start, {String? id, DateTime? made}) =>
    Visit(
      id: id ?? 'v$patient',
      doctorId: 'dr',
      patientId: fixturePatients[patient].id,
      scheduledStart: start,
      durationMinutes: 30,
      address: '',
      status: VisitStatus.scheduled,
      visitType: VisitType.clinic,
      createdAt: made ?? DateTime(2026, 12),
      updatedAt: DateTime(2026, 12),
    );

void main() {
  late StreamController<List<Visit>> visits;
  late ProviderContainer container;
  final edge = GlobalKey();

  Future<void> shot(WidgetTester t, String name) async {
    if (_out.isEmpty) return;
    await t.runAsync(() async {
      final box =
          edge.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await (await box.toImage(
        pixelRatio: 1,
      )).toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> run(WidgetTester t, int ms) async {
    for (var left = ms; left > 0; left -= 20) {
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> open(
    WidgetTester t,
    List<Visit> first, {
    bool still = false,
    bool evening = false,
  }) async {
    await loadGoldenFonts();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    visits = StreamController<List<Visit>>.broadcast();
    addTearDown(visits.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          patientsStreamProvider.overrideWith(
            (_) => Stream.value(fixturePatients),
          ),
          allVisitsProvider.overrideWith((_) async* {
            yield first;
            yield* visits.stream;
          }),
          todaysVisitsProvider.overrideWith((_) => Stream.value(first)),
          todaysQueueProvider.overrideWith(
            (_) => Stream.value(const <QueueEntry>[]),
          ),
          allQueueProvider.overrideWith(
            (_) => Stream.value(const <QueueEntry>[]),
          ),
          isQueueFeatureEnabledProvider.overrideWithValue(true),
          clinicCanProvider.overrideWith((_, _) => true),
          apptsNowProvider.overrideWithValue(_now),
        ],
        child: RepaintBoundary(
          key: edge,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: evening ? CruTheme.evening() : CruTheme.day(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: child!,
            ),
            home: const Scaffold(
              backgroundColor: Color(0xFF1B3B8F),
              body: MobileScheduleScreen(enabledModules: ['appointments']),
            ),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(
      t.element(find.byType(MobileScheduleScreen)),
    );
    container.read(mobileScheduleDayProvider.notifier).select(_now);
    await run(t, 400);
  }

  void look() => container.read(mobileCurrentTabProvider.notifier).state =
      MobileTab.schedule;

  double top(WidgetTester t, int patient) =>
      t.getTopLeft(find.text(fixturePatients[patient].fullName)).dy;
  Finder name(int patient) => find.text(fixturePatients[patient].fullName);

  final day = [
    _visit(1, _at(10, 30)),
    _visit(2, _at(11)),
    _visit(3, _at(11, 30)),
  ];
  List<Visit> later(int minutes) => [
    for (final v in day)
      v.copyWith(
        scheduledStart: v.scheduledStart.add(Duration(minutes: minutes)),
      ),
  ];

  for (final evening in [false, true]) {
    testWidgets('a walk-in and its delays, evening $evening', (t) async {
      final e = evening ? '_eve' : '';
      await open(t, day, evening: evening);
      final was = [for (var i = 1; i <= 3; i++) top(t, i)];
      // Changed while on another tab: the old day waits.
      visits.add([...later(45), _visit(0, _at(10, 5), made: _now)]);
      await run(t, 600);
      expect(name(0), findsNothing);
      expect(find.textContaining('min', findRichText: true), findsWidgets);
      expect(find.text('+45 min'), findsNothing);
      expect([for (var i = 1; i <= 3; i++) top(t, i)], was);
      await shot(t, 'motion${e}_0');

      look();
      await run(t, 400);
      for (var i = 1; i <= 24; i++) {
        await run(t, 40);
        await shot(t, 'motion${e}_$i');
      }
      await run(t, 400);
      expect(name(0), findsOneWidget);
      expect(find.text('+45 min'), findsNWidgets(3));
      // Everyone made room for the new one, and kept their order.
      expect(top(t, 1), greaterThan(was[0]));
      expect(top(t, 0), lessThan(top(t, 1)));
      expect(top(t, 1), lessThan(top(t, 2)));
      await shot(t, 'motion${e}_end');
      await run(t, 5600);
      expect(find.text('+45 min'), findsNothing);
      await shot(t, 'motion${e}_rest');

      // Seen: looking away and back plays nothing.
      container.read(mobileCurrentTabProvider.notifier).state = MobileTab.home;
      await run(t, 100);
      look();
      await run(t, 1000);
      expect(find.text('+45 min'), findsNothing);
    });
  }

  testWidgets('a booked patient made urgent goes to the top', (t) async {
    await open(t, day);
    await shot(t, 'urgent_0');
    final first = top(t, 1);
    visits.add([
      day[0].copyWith(scheduledStart: _at(10, 45)),
      day[1].copyWith(scheduledStart: _at(11, 15)),
      day[2].copyWith(scheduledStart: _at(10, 5)),
    ]);
    look();
    await run(t, 380);
    var last = top(t, 3);
    for (var i = 1; i <= 24; i++) {
      await run(t, 40);
      await shot(t, 'urgent_$i');
      // One way up, in steps the eye can follow.
      if (i < 10) {
        expect(top(t, 3), lessThanOrEqualTo(last + 1));
        expect(last - top(t, 3), lessThan(40));
      }
      last = top(t, 3);
    }
    expect(top(t, 3), closeTo(first, 0.5));
    expect(find.text('+15 min'), findsNWidgets(2));
    await shot(t, 'urgent_end');
    await run(t, 6000);
  });

  testWidgets('cancelled: says so, slides out, and Undo brings it back', (
    t,
  ) async {
    await open(t, day);
    look();
    await run(t, 600);
    final was = [for (var i = 1; i <= 3; i++) top(t, i)];
    visits.add([
      day[0],
      day[1].copyWith(status: VisitStatus.cancelled),
      day[2],
    ]);
    await run(t, 20);
    expect(top(t, 2), was[1]);
    await run(t, 340);
    await shot(t, 'cancel_0');
    for (var i = 1; i <= 36; i++) {
      await run(t, 40);
      await shot(t, 'cancel_$i');
      if (i == 10) expect(find.text('Cancelled'), findsOneWidget);
    }
    expect(name(2), findsNothing);
    expect(top(t, 1), was[0]);
    await shot(t, 'cancel_end');
    await run(t, 500);

    visits.add(day);
    await run(t, 20);
    expect(name(2), findsNothing);
    await run(t, 1400);
    expect([for (var i = 1; i <= 3; i++) top(t, i)], was);
    await run(t, 6000);
  });

  testWidgets('to another day: leaves this one, arrives on that', (t) async {
    await open(t, day);
    look();
    await run(t, 600);
    visits.add([
      day[0],
      day[1],
      day[2].copyWith(scheduledStart: DateTime(2027, 1, 6, 9)),
    ]);
    await run(t, 800);
    expect(find.text('To 6 Jan'), findsOneWidget);
    await shot(t, 'otherday');
    await run(t, 1400);
    expect(name(3), findsNothing);
    container
        .read(mobileScheduleDayProvider.notifier)
        .select(DateTime(2027, 1, 6));
    await run(t, 200);
    expect(name(3), findsNothing);
    await run(t, 1200);
    expect(name(3), findsOneWidget);
    await run(t, 6000);
  });

  testWidgets('the last one of the day leaves an empty day', (t) async {
    await open(t, [day[0]]);
    look();
    await run(t, 600);
    visits.add([day[0].copyWith(status: VisitStatus.cancelled)]);
    await run(t, 800);
    expect(name(1), findsOneWidget);
    expect(find.text('Nothing booked'), findsNothing);
    await run(t, 1600);
    expect(find.text('Nothing booked'), findsOneWidget);
    await run(t, 6000);
  });

  testWidgets('another account: the day is just replaced', (t) async {
    await open(t, day);
    look();
    await run(t, 600);
    visits.add([_visit(0, _at(12), id: 'other')]);
    await run(t, 20);
    expect(find.text('Removed'), findsNothing);
    expect(name(1), findsNothing);
    expect(name(0), findsOneWidget);
  });

  testWidgets('rescheduled past others while in view', (t) async {
    await open(t, day);
    look();
    await run(t, 600);
    final was = top(t, 1);
    visits.add([day[1], day[2], day[0].copyWith(scheduledStart: _at(13))]);
    await run(t, 20);
    // No jump before it plays.
    expect(top(t, 1), was);
    await run(t, 330 + 240);
    await shot(t, 'reorder_mid');
    expect(top(t, 1), greaterThan(was));
    await run(t, 1200);
    expect(top(t, 1), greaterThan(top(t, 3)));
    expect(find.text('+2 h 30 min'), findsOneWidget);
    await shot(t, 'reorder_end');
    await run(t, 6000);
  });

  testWidgets('several writes one after another play once', (t) async {
    await open(t, day);
    look();
    await run(t, 600);
    final moved = later(15);
    visits.add([moved[0], day[1], day[2]]);
    await run(t, 200);
    visits.add([moved[0], moved[1], day[2]]);
    await run(t, 200);
    expect(find.text('+15 min'), findsNothing);
    visits.add(moved);
    await run(t, 1500);
    expect(find.text('+15 min'), findsNWidgets(3));
    // Undone: back the same way.
    visits.add(day);
    await run(t, 1500);
    expect(find.text('\u221215 min'), findsNWidgets(3));
    await run(t, 6000);
  });

  testWidgets('a change off the screen is scrolled to', (t) async {
    final long = [
      for (var i = 0; i < 12; i++)
        _visit(i % 3 + 1, _at(8, i * 30), id: 'x$i'),
    ];
    await open(t, long);
    look();
    await run(t, 600);
    visits.add([
      ...long.take(11),
      long[11].copyWith(scheduledStart: _at(14)),
    ]);
    await run(t, 2000);
    final tag = t.getRect(find.text('+30 min'));
    expect(tag.bottom, lessThan(844));
    expect(tag.top, greaterThan(0));
    await run(t, 6000);
  });

  testWidgets('reduced motion: no movement, still says how far', (t) async {
    await open(t, day, still: true);
    look();
    await run(t, 600);
    visits.add(later(15));
    await run(t, 460);
    expect(find.text('+15 min'), findsNWidgets(3));
    await run(t, 6000);
    expect(find.text('+15 min'), findsNothing);
  });

  testWidgets('old visits that a sync brings in just appear', (t) async {
    await open(t, day);
    look();
    await run(t, 600);
    visits.add([...day, _visit(0, _at(12))]);
    await run(t, 20);
    expect(name(0), findsOneWidget);
  });
}

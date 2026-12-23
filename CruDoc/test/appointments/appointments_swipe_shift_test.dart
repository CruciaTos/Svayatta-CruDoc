import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/appointments_screen.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';

import '../patients/patients_fixtures.dart' show loadGeist;
import 'appointments_fixtures.dart';
import 'appointments_harness.dart';

void main() {
  setUpAll(loadGeist);
  group('Schedule views', () {
    test('availableApptsViewsProvider respects feature toggles', () {
      final container = ProviderContainer(
        overrides: [
          isQueueFeatureEnabledProvider.overrideWithValue(true),
          isAppointmentsFeatureEnabledProvider.overrideWithValue(true),
          isPhysiotherapyProvider.overrideWithValue(true),
          // Said out loud now. It used to come free: with no plan loaded
          // the app handed out every module, so Visits turned up without
          // anyone asking for home visits. A plan we have not heard is no
          // longer read as every feature.
          isHomeVisitsFeatureEnabledProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      final views = container.read(availableApptsViewsProvider);
      expect(views, [
        ApptsView.live,
        ApptsView.week,
        ApptsView.month,
        ApptsView.agenda,
        ApptsView.visits,
      ]);
    });
  });

  group('Schedule horizontal swipe widget tests', () {
    testWidgets('Day swipes as Week: one page, remembered', (tester) async {
      await pumpAppointments(
        tester,
        visits: apptsVisits,
        patients: apptsPatients,
        queue: apptsQueue,
        now: apptsNow,
        view: ApptsView.day,
      );

      final container = appointmentsContainer(tester);
      ApptsView view() => container.read(apptsControllerProvider).view;
      Future<void> swipe(double dx) async {
        await tester.fling(
          find.byType(AppointmentsScreen),
          Offset(dx, 0),
          1000,
        );
        await tester.pumpAndSettle();
      }

      expect(view(), ApptsView.day);

      // Day sits on Week's page, so the next page is Month.
      await swipe(-400);
      expect(view(), ApptsView.month);

      await swipe(-400);
      expect(view(), ApptsView.agenda);

      await swipe(400);
      expect(view(), ApptsView.month);

      // Back onto Week's page: it still shows the day.
      await swipe(400);
      expect(view(), ApptsView.day);

      // From Week itself, the next page is Month too.
      container.read(apptsControllerProvider.notifier).setView(ApptsView.week);
      await tester.pumpAndSettle();
      await swipe(-400);
      expect(view(), ApptsView.month);
    });

    testWidgets(
      'ScheduleViewSwitcher shows Day when day is open and toggles back to Week',
      (tester) async {
        await pumpAppointments(
          tester,
          visits: apptsVisits,
          patients: apptsPatients,
          queue: apptsQueue,
          now: apptsNow,
          view: ApptsView.week,
        );

        final container = appointmentsContainer(tester);
        expect(find.text('Week'), findsWidgets);
        expect(find.text('Day'), findsNothing);

        // Open Day view
        container.read(apptsControllerProvider.notifier).openDay(apptsNow);
        await tester.pumpAndSettle();

        // The Week segment in the filter bar should change to Day
        expect(find.text('Day'), findsWidgets);
        expect(find.text('Week'), findsNothing);

        // Tapping Day should toggle back to Week
        await tester.tap(find.text('Day').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        expect(container.read(apptsControllerProvider).view, ApptsView.week);
        expect(find.text('Week'), findsWidgets);
        expect(find.text('Day'), findsNothing);
      },
    );
  });
}

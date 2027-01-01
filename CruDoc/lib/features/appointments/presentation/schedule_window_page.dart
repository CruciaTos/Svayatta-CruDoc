import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/appointments/presentation/appointments_screen.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/shell/schedule_morph.dart';
import 'package:doctor_management_app/features/shell/components/screen_page.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';

/// Schedule on another monitor, beside the one in the main window. The view
/// and date are the same in both; what holds widget keys is its own here, as
/// one key can't be on screen twice.
class ScheduleWindowPage extends StatelessWidget {
  const ScheduleWindowPage({super.key});

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      scheduleMorphProvider.overrideWith((ref) {
        final morph = ScheduleMorph();
        ref.onDispose(morph.dispose);
        return morph;
      }),
      // The first-run tour points into the main window only.
      tutorialAnchorsProvider.overrideWith((_) => TutorialAnchors()),
    ],
    child: const ShellScreenPage(child: AppointmentsScreen()),
  );
}

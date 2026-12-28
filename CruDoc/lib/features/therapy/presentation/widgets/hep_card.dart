import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';
import 'package:doctor_management_app/features/therapy/domain/hep_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/exercise_library_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/exercise_player_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/hep_builder_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Patient Details card for physiotherapists: the latest home exercise
/// program, with the exercise library one tap away.
class HepCard extends ConsumerWidget {
  const HepCard({super.key, required this.patient});

  final Patient patient;

  void _push(BuildContext context, Widget screen) => Navigator.of(
    context,
    rootNavigator: true,
  ).push(CruPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final recs = ref.watch(
      patientRecordsProvider((patientId: patient.id, kind: RecKind.physioHep)),
    );
    final programs = [
      for (final r in recs.value ?? const <DentalRecord>[])
        HepProgram.fromRecord(r),
    ]..sort((a, b) => b.date.compareTo(a.date));
    final latest = programs.firstOrNull;
    final playable = ExercisePlayerScreen.playable(latest);
    final home = ref.watch(homeProgressProvider(patient.id));

    return CruCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhysioCardHead(
            icon: const CruIconData.glyph(PhosphorIconsRegular.barbell),
            title: 'Home exercises',
            line: latest == null
                ? 'Build a program from the library'
                : '${latest.items.length} exercise${latest.items.length == 1 ? '' : 's'}, ${DentalFormat.date(latest.date)}',
            actions: [
              // A phone has no room for all three; Records there has a Library
              // tile of its own.
              if (playable.isEmpty || usesDesktopLayout(context)) ...[
                CruCapsuleButton(
                  label: 'Library',
                  icon: CruIcons.search,
                  onPressed: () =>
                      _push(context, const ExerciseLibraryScreen()),
                ),
              ],
              if (playable.isNotEmpty) ...[
                CruCapsuleButton(
                  label: 'Show',
                  semanticLabel: 'Show the patient these exercises',
                  onPressed: () =>
                      _push(context, ExercisePlayerScreen(items: playable)),
                ),
              ],
              CruCapsuleButton(
                label: latest == null ? 'Program' : 'Open',
                icon: latest == null ? CruIcons.plus : null,
                onPressed: () => _push(
                  context,
                  HepBuilderScreen(patient: patient, program: latest),
                ),
              ),
            ],
          ),
          if (latest != null && latest.items.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s12),
            Text(
              latest.items.take(3).map((i) => i.name).join(' · ') +
                  (latest.items.length > 3
                      ? ' · +${latest.items.length - 3} more'
                      : ''),
              style: CruType.caption.tint(c.label2),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (home != null) ...[
            const SizedBox(height: CruSpace.s12),
            Text(
              home.line,
              style: CruType.subhead.w500.tabular.tint(
                home.painUp || home.stoppedDays != null
                    ? c.amberText
                    : c.label,
              ),
            ),
            Text(
              [
                if (home.stoppedDays case final days?) 'Nothing for $days days',
                'Reported by the patient',
              ].join(' · '),
              style: CruType.caption.tabular.tint(c.label2),
            ),
          ],
        ],
      ),
    );
  }
}

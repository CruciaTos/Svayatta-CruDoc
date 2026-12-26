import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/domain/neuro_screen_models.dart';
import 'package:doctor_management_app/features/therapy/data/opinion.dart';
import 'package:doctor_management_app/features/therapy/data/physio_flags.dart';
import 'package:doctor_management_app/features/therapy/data/special_tests.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_assess_models.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/body_studio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_icons.dart';
import 'package:doctor_management_app/features/therapy/presentation/posture_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/rom_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/first_assessment_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/neuro_screen_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/opinion_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/rom_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/screening_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/special_tests_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The visit in the order it goes: ask, examine, decide, treat. One line
/// each, with what was found; the details are behind it. Only the step that
/// comes next carries a button.
class VisitSteps extends ConsumerWidget {
  const VisitSteps({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    List<DentalRecord>? of(String kind) => ref
        .watch(patientRecordsProvider((patientId: patient.id, kind: kind)))
        .value;
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final intake = of(RecKind.physioIntake),
        healthRecs = of(RecKind.physioHealth),
        sentRecs = of(RecKind.healthForm),
        flags = of(RecKind.physioScreening),
        romRecs = of(RecKind.physioRom),
        neuroRecs = of(RecKind.physioNeuroScreen),
        testRecs = of(RecKind.physioTestResult),
        photoRecs = of(RecKind.physioPhotoSet),
        opinions = of(RecKind.physioOpinion),
        sessions = of(RecKind.physioSession);
    // Nothing is called "not done" before it has been looked up.
    final loaded = ![
      intake,
      healthRecs,
      sentRecs,
      flags,
      romRecs,
      neuroRecs,
      testRecs,
      photoRecs,
      opinions,
      sessions,
    ].contains(null);

    final story = firstAssessments(intake ?? const []).firstOrNull;
    final health = watchHealthCheck(ref, patient);
    final screening = screeningOf(flags ?? const []);
    final rom = latestRom(romRecs ?? const []);
    final neuro = latestNeuro(neuroRecs ?? const []);
    final tests = testResults(testRecs ?? const []);
    final opinion =
        ([...?opinions]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)))
            .where((r) => r.str('intakeId') == (story?.record.id ?? ''))
            .firstOrNull;
    final facts = CaseFacts(
      story: story,
      health: health,
      tests: testRecs ?? const [],
      rom: romRecs ?? const [],
      neuro: neuroRecs ?? const [],
      photos: photoRecs ?? const [],
      now: DateTime.now(),
    );
    final refer = ruleOutFirst(facts);
    final posture = latestPosture(photoRecs ?? const []);
    final stands = postureNotes(posture.values);
    final said = opinion?.str('text') ?? '';
    final fits = said.isNotEmpty
        ? const <OpinionSuggestion>[]
        : suggestOpinions(
            facts,
            dismissed: {
              for (final e in opinion?.data['dismissed'] as List? ?? const [])
                '$e',
            },
          );

    final n = DateTime.now();
    final checked = health.confirmedAt;
    final today = [...?sessions]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final session = today
        .where((r) => DateUtils.isSameDay(r.recordedAt, n))
        .map(
          (r) => BodySession(
            visitId: r.str('visitId'),
            at: r.recordedAt,
            label: '',
            record: r,
          ),
        )
        .where((s) => !s.isEmpty)
        .firstOrNull;
    final ask =
        health.started &&
        checked != null &&
        checked.isBefore(DateTime(n.year, n.month, n.day));
    final unasked = screening
        .unaskedOf(physioFlagsFor(story?.places ?? const []))
        .length;
    final red = screening.presentOf(FlagKind.red).length;
    final yellow = screening.presentOf(FlagKind.yellow).length;
    String count(int n, String w) => '$n $w${n == 1 ? '' : 's'}';

    void sheet(Widget child, PhysioTone tone) =>
        showPhysioForm<void>(context, child, tone: tone);

    final steps = [
      _Step(
        group: 'Ask',
        title: 'First assessment',
        icon: CruIcons.patients,
        done: story != null,
        line: story == null
            ? 'What brings them in'
            : story.problem.isNotEmpty
            ? story.problem
            : [for (final p in story.places) p.label].join('; '),
        onTap: story != null
            ? () => sheet(
                FirstAssessmentSheet(patient: patient),
                PhysioTone.people,
              )
            : canEdit
            ? () => showFirstAssessment(context, patient, null)
            : null,
      ),
      _Step(
        group: 'Ask',
        title: 'Health check',
        icon: const CruIconData.glyph(PhosphorIconsRegular.heartbeat),
        done: health.started && !ask && !health.toReview,
        line: !health.started && health.present.isEmpty
            ? 'Conditions, medicines, allergies'
            : [
                if (health.present.isNotEmpty)
                  [for (final i in health.present) health.line(i)].join(', ')
                else
                  'No health problems',
                if (health.medicines.isNotEmpty && !ask)
                  'Medicines: ${health.medicines}',
              ].join('. '),
        note: health.toReview
            ? 'Filled in by the patient, not checked yet'
            : health.form?.waiting ?? false
            ? 'Sent to the patient'
            : ask
            ? 'Any change since ${DentalFormat.shortDate(checked)}?'
            : null,
        color: health.toReview ? c.amberText : null,
        action: ask && !health.toReview ? 'No change' : null,
        onAction: () => confirmHealthCheck(ref, health),
        onTap: canEdit ? () => showHealthCheck(context, ref, patient) : null,
      ),
      _Step(
        group: 'Ask',
        title: 'Screening',
        icon: const CruIconData.glyph(
          PhosphorIconsRegular.shieldCheck,
          subject: TileTone.attention,
        ),
        done: screening.started,
        line: !screening.started
            ? 'Is it safe to treat?'
            : red + yellow == 0
            ? 'No flags found'
            : [
                if (red > 0) count(red, 'red flag'),
                if (yellow > 0) count(yellow, 'yellow flag'),
              ].join(', '),
        lineColor: red > 0
            ? c.redText
            : yellow > 0
            ? c.amberText
            : null,
        note: screening.started && unasked > 0 ? '$unasked not asked' : null,
        color: c.amberText,
        onTap: canEdit ? () => showScreeningSheet(context, ref, patient) : null,
      ),
      _Step(
        group: 'Examine',
        title: 'Posture',
        icon: PhysioIcons.physio,
        done: posture.isNotEmpty,
        optional: true,
        line: posture.isEmpty
            ? 'How they stand, measured on a photo'
            : stands.isEmpty
            ? 'Nothing stands out'
            : stands.join(', '),
        onTap: () => openPosture(context, patient),
      ),
      _Step(
        group: 'Examine',
        title: 'Range and strength',
        icon: const CruIconData.glyph(
          PhosphorIconsRegular.ruler,
          subject: TileTone.body,
        ),
        done: rom.isNotEmpty,
        line: rom.isEmpty
            ? 'How far it moves, and how strong'
            : [
                for (final r in kRomRegions)
                  if (rom.containsKey(r.id)) r.label,
              ].join(', '),
        onTap: rom.isNotEmpty
            ? () => sheet(RomSheet(patient: patient), PhysioTone.body)
            : canEdit
            ? () => pickRomRegion(context, patient)
            : null,
      ),
      _Step(
        group: 'Examine',
        title: 'Neuro screen',
        icon: const CruIconData.glyph(PhosphorIconsRegular.lightning),
        done: neuro.isNotEmpty,
        optional: true,
        line: neuro.isEmpty
            ? 'If they have tingling, numbness or weakness'
            : [for (final s in neuro.values) neuroScreenSummary(s)].join('. '),
        lineColor: neuro.values.any((s) => s.hasUpperMotorConcern)
            ? c.amberText
            : null,
        onTap: neuro.isNotEmpty
            ? () => sheet(NeuroSheet(patient: patient), PhysioTone.body)
            : canEdit
            ? () => pickNeuroRegion(context, ref, patient)
            : null,
      ),
      _Step(
        group: 'Examine',
        title: 'Special tests',
        icon: const CruIconData.glyph(
          PhosphorIconsRegular.listChecks,
          subject: TileTone.body,
        ),
        done: tests.isNotEmpty,
        optional: true,
        line: tests.isEmpty
            ? 'To confirm what you suspect'
            : [
                for (final r in tests.take(2))
                  if (specialTestById(r.testId) case final t?)
                    '${t.name} ${TestResult.resultLabel(r.result).toLowerCase()}',
                if (tests.length > 2) '${tests.length - 2} more',
              ].join(', '),
        onTap: tests.isNotEmpty
            ? () => sheet(SpecialTestsSheet(patient: patient), PhysioTone.body)
            : () => openSpecialTests(context, patient),
      ),
      _Step(
        group: 'Decide',
        title: 'Your opinion',
        icon: const CruIconData.glyph(
          PhosphorIconsRegular.pencilSimple,
          subject: TileTone.treatment,
        ),
        done: said.isNotEmpty,
        line: said.isNotEmpty
            ? said
            : fits.isEmpty
            ? 'What you think it is'
            : 'Could fit: ${[for (final s in fits.take(2)) s.pattern.name].join(', ')}',
        note: refer.isEmpty ? null : 'Rule out first: ${refer.join(', ')}',
        color: c.redText,
        start: fits.isEmpty ? 'Start' : 'See why',
        onTap: () =>
            sheet(OpinionSheet(patient: patient), PhysioTone.treatment),
      ),
      _Step(
        group: 'Treat',
        title: 'Today\'s session',
        icon: const CruIconData.glyph(PhosphorIconsRegular.barbell),
        done: session != null,
        line: session?.summary ?? 'Exercises and treatments, shown in 3D',
        // Exercises are for home, so they are only half done here.
        note: session == null || session.exercises.isEmpty
            ? null
            : session.sentAt == null
            ? 'Not sent to the patient yet'
            : 'Sent to the patient',
        onTap: () => openBodyStudio(context, patient),
      ),
    ];

    final next = !loaded || !canEdit
        ? null
        : steps.where((s) => !s.done && !s.optional).firstOrNull;
    final groups = <String, List<_Step>>{};
    for (final s in steps) {
      (groups[s.group] ??= []).add(s);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, g) in groups.entries.indexed)
          _Rise(
            order: i,
            show: loaded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (i > 0) const SizedBox(height: CruSpace.s24),
                Padding(
                  padding: const EdgeInsets.only(
                    left: CruSpace.s4,
                    bottom: CruSpace.s10,
                  ),
                  child: Semantics(
                    header: true,
                    child: Text(g.key, style: CruType.title2.tint(c.label)),
                  ),
                ),
                CruCard(
                  semanticLabel: g.key,
                  padding: EdgeInsets.zero,
                  child: ClipPath(
                    clipper: ShapeBorderClipper(
                      shape: cruShape(CruRadius.card),
                    ),
                    child: Column(
                      children: [
                        for (final (j, s) in g.value.indexed) ...[
                          if (j > 0)
                            const CruSeparator(
                              indent:
                                  CruSpace.s16 +
                                  CruSize.iconTile +
                                  CruSpace.s12,
                            ),
                          _StepRow(step: s, next: s == next),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Fades and lifts into place, a moment after the one before it.
class _Rise extends StatelessWidget {
  const _Rise({required this.order, required this.show, required this.child});

  final int order;
  final bool show;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: show ? 1 : 0),
    duration:
        CruMotion.of(context) +
        CruMotion.of(context, CruMotion.fast) * (order * 0.3),
    curve: Interval(
      order * 0.3 / (1.25 + order * 0.3),
      1,
      curve: CruMotion.curve,
    ),
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, CruSpace.s16 * (1 - t)),
        child: child,
      ),
    ),
    child: child,
  );
}

class _Step {
  const _Step({
    required this.group,
    required this.title,
    required this.icon,
    required this.done,
    required this.line,
    required this.onTap,
    this.lineColor,
    this.note,
    this.color,
    this.optional = false,
    this.start = 'Start',
    this.action,
    this.onAction,
  });

  final String group;
  final String title;
  final CruIconData icon;
  final bool done;

  /// What was found, or what the step is about.
  final String line;
  final Color? lineColor;

  /// What still needs a look, in [color].
  final String? note;
  final Color? color;

  /// Only done when the case asks for it, so never "next".
  final bool optional;

  /// The button's words when this is next.
  final String start;

  /// A one-tap answer that settles the step without opening it.
  final String? action;
  final VoidCallback? onAction;
  final VoidCallback? onTap;
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, required this.next});

  final _Step step;
  final bool next;

  @override
  Widget build(BuildContext context) {
    final c = context.cru, s = step;
    return CruPressable(
      onTap: s.onTap,
      semanticLabel: [
        s.title,
        s.line,
        ?s.note,
        if (s.done) 'done' else if (next) 'next',
      ].join(', '),
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context),
        curve: CruMotion.curve,
        // The next step is lit in its own colour.
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              next
                  ? s.icon.tone.wash(c)
                  : hovered
                  ? cruHoverShade(c.surface, c)
                  : c.surface,
              hovered ? cruHoverShade(c.surface, c) : c.surface,
            ],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s14,
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  PhysioTile(icon: s.icon),
                  Positioned(
                    right: -CruSpace.s4,
                    bottom: -CruSpace.s4,
                    child: AnimatedScale(
                      scale: s.done ? 1 : 0,
                      duration: CruMotion.of(context),
                      curve: CruMotion.curve,
                      // Ringed in the card's colour, to sit off the tile.
                      child: Container(
                        padding: const EdgeInsets.all(CruSpace.s2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.surface,
                        ),
                        child: const CruDoneBadge(size: 14),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, style: CruType.body.w600.tint(c.label)),
                    if (s.line.isNotEmpty)
                      Text(
                        s.line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: CruType.text.tint(s.lineColor ?? c.label2),
                      ),
                    if (s.note != null)
                      Text(
                        s.note!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: CruType.text.w500.tabular.tint(
                          s.color ?? c.label2,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.s12),
              if (next)
                CruButton(
                  label: s.action ?? s.start,
                  semanticLabel: '${s.action ?? s.start}: ${s.title}',
                  onPressed: s.action == null ? s.onTap : s.onAction,
                )
              else if (s.action != null && s.onTap != null)
                CruCapsuleButton(label: s.action!, onPressed: s.onAction)
              else if (s.onTap != null)
                CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
            ],
          ),
        ),
      ),
    );
  }
}

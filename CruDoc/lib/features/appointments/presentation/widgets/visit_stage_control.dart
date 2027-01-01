import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart' show RecKind;
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/tell_patient.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';
import 'package:doctor_management_app/features/therapy/presentation/package_no_show.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Moves a patient to [stage], forward or back, from any screen: by their
/// [visit], or by the token [entry] of a walk-in who has no visit yet. Says
/// so with Undo, or why when it can't. True once moved.
Future<bool> changeVisitStage(
  BuildContext context,
  WidgetRef ref, {
  Visit? visit,
  QueueEntry? entry,
  required VisitStage stage,
}) async {
  assert(visit != null || entry != null);
  // Read before waiting: the caller may be gone when the write returns.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final repo = ref.read(queueRepositoryProvider);
  final concurrent = ref.read(isPhysiotherapyProvider);
  // Cancelling a visit still to come: the patient should hear of it.
  final today = DateUtils.dateOnly(ref.read(dashboardNowProvider));
  final tell =
      stage == VisitStage.cancelled &&
      visit != null &&
      visit.status == VisitStatus.scheduled &&
      !visit.scheduledStart.isBefore(today);
  final patient = (ref.read(patientsByIdProvider).value ??
      const {})[visit?.patientId ?? entry?.patientId];
  final name = patient?.fullName.trim() ?? entry?.walkInName?.trim() ?? '';
  final tellAction = tell
      ? tellCancelledAction(ref, visit: visit, patient: patient)
      : null;
  final home = visit?.visitType == VisitType.home;
  void say(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showIsland(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  RowUndo? undo;
  try {
    (_, undo) = await repo.undoable(
      () => visit != null
          ? repo.moveVisitToStage(visit, stage, allowConcurrent: concurrent)
          : repo.moveToStage(entry!.id, stage, allowConcurrent: concurrent),
      entryIds: [?entry?.id],
      visitIds: [?visit?.id],
    );
  } on QueueException catch (e) {
    say(e.message);
    return false;
  } on VisitException catch (e) {
    say(e.message);
    return false;
  } catch (e, st) {
    debugPrint('changeVisitStage failed: $e\n$st');
    say("Couldn't change the visit. Try again.");
    return false;
  }
  RowUndo? package;
  if (stage == VisitStage.missed && visit != null && context.mounted) {
    // Does nothing unless this patient has a live session package.
    package = await RowUndo.record(
      {
        'dental_records': (
          'patientId = ? AND kind = ?',
          [visit.patientId, RecKind.physioPackage],
        ),
      },
      () => askPackageDeduction(
        context,
        ref,
        patientId: visit.patientId,
        at: visit.scheduledStart,
      ),
    );
  }
  AppNotices.undo(
    stage == VisitStage.cancelled && visit != null && name.isNotEmpty
        ? "Cancelled $name's appointment"
        : name.isEmpty
        ? 'Moved to ${stage.labelFor(home: home)}'
        : '$name: ${stage.labelFor(home: home)}',
    undo == null
        ? null
        : () async {
            await undo!.apply();
            await package?.apply();
          },
    messenger: messenger,
    also: tellAction,
  );
  return true;
}

/// Today's live token of [visit], if it has one.
QueueEntry? _tokenOf(List<QueueEntry>? today, Visit visit) {
  for (final e in today ?? const <QueueEntry>[]) {
    if (!e.isDeleted && e.linkedVisitId == visit.id) return e;
  }
  return null;
}

/// Every stage a visit can be at, the current one filled. Tapping any other
/// moves the visit there, forward or back. Follows changes made elsewhere.
class VisitStageControl extends ConsumerStatefulWidget {
  const VisitStageControl({
    super.key,
    required this.visit,
    this.without = const {},
    this.outer,
  });

  final Visit visit;

  /// Stages the screen offers in another way; still shown when current.
  final Set<VisitStage> without;

  /// Where a question is asked from, on a page with colours of its own: what
  /// opens over it keeps the app's.
  final BuildContext? outer;

  @override
  ConsumerState<VisitStageControl> createState() => _VisitStageControlState();
}

class _VisitStageControlState extends ConsumerState<VisitStageControl> {
  /// The stage being saved: shown as chosen at once.
  VisitStage? _moving;

  Future<void> _move(VisitStage stage) async {
    setState(() => _moving = stage);
    await changeVisitStage(
      widget.outer ?? context,
      ref,
      visit: widget.visit,
      stage: stage,
    );
    if (mounted) setState(() => _moving = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final now = ref.watch(dashboardNowProvider);
    // Kept loaded: changeVisitStage reads it when a stage is tapped.
    ref.watch(isPhysiotherapyProvider);
    final token = _tokenOf(ref.watch(todaysQueueProvider).value, widget.visit);
    final current = _moving ?? visitStageOf(widget.visit, token);
    final home = widget.visit.visitType == VisitType.home;
    final canChange = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final stages = [
      for (final s in visitStagesFor(
        widget.visit.scheduledStart,
        now,
        queueOn: ref.watch(isQueueFeatureEnabledProvider),
        home: home,
      ))
        if (s == current || !widget.without.contains(s)) s,
    ];
    final chips = Wrap(
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      children: [
        for (final s in stages)
          Semantics(
            selected: s == current,
            child: CruPressable(
              onTap: !canChange || _moving != null || s == current
                  ? null
                  : () => _move(s),
              semanticLabel: 'Visit stage: ${s.labelFor(home: home)}',
              builder: (context, hovered) => AnimatedContainer(
                duration: CruMotion.of(context, CruMotion.fast),
                curve: CruMotion.curve,
                height: CruSize.control,
                padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
                decoration: ShapeDecoration(
                  color: s == current
                      ? _fill(s, c).$1
                      : (hovered
                            ? c.hoverFill
                            : widget.outer != null
                            ? c.surface.withValues(alpha: 0)
                            : c.surface),
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: s == current ? _fill(s, c).$2 : c.track,
                    ),
                  ),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    s.labelFor(home: home),
                    style: (s == current ? CruType.chip.w600 : CruType.chip)
                        .tint(s == current ? _fill(s, c).$2 : c.label2),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    final times = visitTimes(
      _tokenOf(ref.watch(allQueueProvider).value, widget.visit),
    );
    String minutes(Duration d) =>
        DashFormat.minutes(d.inMinutes < 1 ? 1 : d.inMinutes);
    final took = [
      if (times.travel case final d?) 'Travel ${minutes(d)}',
      if (home)
        if (times.treatment case final d?) 'Treatment ${minutes(d)}',
    ];
    if (took.isEmpty) return chips;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        chips,
        const SizedBox(height: CruSpace.s8),
        Text(took.join(' · '), style: CruType.caption.tabular.tint(c.label2)),
      ],
    );
  }

  /// Amber waits, blue is now, green is done; the rest stay neutral.
  static (Color, Color) _fill(VisitStage s, CruColors c) => switch (s) {
    VisitStage.waiting => (c.amberTint, c.amberText),
    VisitStage.onTheWay ||
    VisitStage.inConsultation => (c.accentTint, c.accentText),
    VisitStage.done => (c.greenTint, c.greenText),
    VisitStage.booked ||
    VisitStage.missed ||
    VisitStage.cancelled => (c.track, c.label),
  };
}

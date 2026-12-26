import 'dart:async';

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_solutions.dart';
import 'package:doctor_management_app/features/advisor/presentation/hours_editor.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/appointment_actions.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_chat_panel.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_controller.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_launcher.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/collect_later.dart';
import 'package:doctor_management_app/features/revenue/domain/collect_due.dart';
import 'package:doctor_management_app/features/revenue/presentation/session_collect_screen.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/todos/data/todo_repository.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One suggestion with its rows and their actions. A one-off suggestion isn't
/// [dismissible].
Future<void> showAdviceSheet(
  BuildContext context,
  Advice advice, {
  bool dismissible = true,
  AdviceDo? run,
}) => showAdvisorPanel(
  context,
  _AdviceBody(advice, dismissible: dismissible, run: run),
);

/// Every suggestion, when more than fit in the box.
Future<void> showAllAdvice(BuildContext context) =>
    showAdvisorPanel(context, const _AllBody());

/// A dialog on the PC, a bottom sheet on the phone.
Future<void> showAdvisorPanel(BuildContext context, Widget child) {
  final c = context.cru;
  if (usesDesktopLayout(context)) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface.withValues(alpha: 0),
        shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: CruSize.formDialog,
            maxHeight: 640,
          ),
          child: child,
        ),
      ),
    );
  }
  return showCruSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: c.surface,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    ),
    builder: (_) => SafeArea(top: false, child: child),
  );
}

class _AllBody extends ConsumerStatefulWidget {
  const _AllBody();

  @override
  ConsumerState<_AllBody> createState() => _AllBodyState();
}

class _AllBodyState extends ConsumerState<_AllBody> {
  AdvisorRole? _roleFilter;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final all = ref.watch(adviceProvider);
    final isOwner = ref.watch(advisorViewerProvider.select((v) => v.isOwner));
    final filter = isOwner ? _roleFilter : null;
    final shown = filter == null
        ? all
        : [
            for (final a in all)
              if (adviceMatchesRoles(a, {filter})) a,
          ];
    return Padding(
      padding: const EdgeInsets.all(CruSpace.s20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Suggestions', style: CruType.title2.tint(c.label)),
          if (isOwner) ...[
            const SizedBox(height: CruSpace.s12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _RoleFilterChip(
                    label: 'All',
                    selected: _roleFilter == null,
                    onTap: () => setState(() => _roleFilter = null),
                  ),
                  for (final role in AdvisorRole.values) ...[
                    const SizedBox(width: CruSpace.s8),
                    _RoleFilterChip(
                      label: role.label,
                      selected: _roleFilter == role,
                      onTap: () => setState(() => _roleFilter = role),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: CruSpace.s8),
          if (shown.isEmpty)
            Text('Nothing to suggest.', style: CruType.text.tint(c.label2)),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: shown.length,
              separatorBuilder: (_, _) => const CruSeparator(),
              itemBuilder: (context, i) => AdviceLine(shown[i]),
            ),
          ),
        ],
      ),
    );
  }
}

class _RoleFilterChip extends StatelessWidget {
  const _RoleFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: selected,
      button: true,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        scaleOnPress: false,
        builder: (context, hovered) => Container(
          height: CruSize.chip,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected
                ? c.label
                : hovered
                ? cruHoverShade(c.inset, c)
                : c.inset,
            shape: const StadiumBorder(),
          ),
          child: Text(
            label,
            style: (selected ? CruType.subhead.w600 : CruType.subhead.w500)
                .tint(selected ? c.surface : c.label2),
          ),
        ),
      ),
    );
  }
}

/// Small pill showing the suggestion's confidence band (no percentages).
class ConfidenceChip extends StatelessWidget {
  const ConfidenceChip(this.level, {super.key});

  final ConfidenceLevel level;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fg = switch (level) {
      ConfidenceLevel.sure => c.label,
      ConfidenceLevel.likely => c.label2,
      ConfidenceLevel.earlyGuess => c.label3,
    };
    return CruPill(
      text: level.label,
      background: c.inset,
      foreground: fg,
      borderColor: level == ConfidenceLevel.sure ? c.cardBorder : null,
    );
  }
}

/// A suggestion's title and reason; a tap opens it.
class AdviceLine extends StatelessWidget {
  const AdviceLine(this.advice, {super.key});

  final Advice advice;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final phone = !usesDesktopLayout(context);
    final title = phone ? MobileType.row : CruType.callout;
    final reason = phone ? MobileType.subhead : CruType.caption;
    return CruPressable(
      onTap: () => showAdviceSheet(context, advice),
      scaleOnPress: false,
      semanticLabel:
          '${advice.title}. ${advice.confidenceLevel.label}. ${advice.reason}',
      builder: (context, hovered) => Container(
        color: hovered ? c.hoverFill : c.hoverFill.withValues(alpha: 0),
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          advice.title,
                          style: title.tabular.tint(c.label),
                        ),
                      ),
                      const SizedBox(width: CruSpace.s8),
                      ConfidenceChip(advice.confidenceLevel),
                    ],
                  ),
                  const SizedBox(height: CruSpace.s2),
                  Text(advice.reason, style: reason.tabular.tint(c.label2)),
                ],
              ),
            ),
            const SizedBox(width: CruSpace.s8),
            CruIcon(CruIcons.chevronRight, size: 14, color: c.label3),
          ],
        ),
      ),
    );
  }
}

class _AdviceBody extends ConsumerStatefulWidget {
  const _AdviceBody(this.advice, {this.dismissible = true, this.run});

  final bool dismissible;

  /// A notification button already tapped: done as soon as the sheet opens.
  final AdviceDo? run;

  /// Kept as opened: moving the visits changes what the engine says next,
  /// and the moved rows still offer their messages.
  final Advice advice;

  @override
  ConsumerState<_AdviceBody> createState() => _AdviceBodyState();
}

class _AdviceBodyState extends ConsumerState<_AdviceBody> {
  late final List<AdviceRow> _rows = widget.advice.rows;

  /// Move rows still to apply.
  late final Set<int> _ticked = {
    for (var i = 0; i < _rows.length; i++)
      if (_rows[i].action == AdviceDo.move) i,
  };
  final Set<int> _done = {};

  /// Rows dealt with by a second solution, and what to say for each.
  final Map<int, String> _solved = {};
  String? _notice;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.run != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runTapped());
    }
  }

  /// Runs the notification's button on the only row, once the lists it needs
  /// have loaded (the app may have just started).
  Future<void> _runTapped() async {
    final run = widget.run;
    if (run == null || _rows.length != 1) return;
    try {
      await ref.read(patientsStreamProvider.future);
      await ref.read(allVisitsProvider.future);
    } catch (e) {
      debugPrint('advisor notification action: $e');
    }
    if (!mounted || !solutionsFor(widget.advice.kind, _rows[0]).contains(run)) {
      return;
    }
    await _act(0, run);
  }

  Visit? _visit(String? id) {
    for (final v in ref.read(allVisitsProvider).value ?? const <Visit>[]) {
      if (v.id == id) return v;
    }
    return null;
  }

  Patient? _patient(AdviceRow row) {
    final id = row.patientId ?? _visit(row.visitId)?.patientId;
    for (final p in ref.read(patientsStreamProvider).value ?? const []) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _apply() async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    final beforeDone = _done.length;
    final failed = <String>[];
    for (final i in _ticked.toList()..sort()) {
      final error = await _move(i);
      if (error != null) failed.add(error);
      if (!mounted) return;
    }
    if (_done.length > beforeDone) {
      await ref
          .read(adviceConfidenceFeedbackProvider.notifier)
          .recordActed(widget.advice.kind);
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _notice = failed.isEmpty ? null : failed.join('\n');
    });
  }

  /// Moves one row's visit; returns what went wrong, if anything.
  Future<String?> _move(int i) async {
    final row = _rows[i];
    final visitId = row.visitId;
    final to = row.moveTo;
    if (visitId == null || to == null) return null;
    try {
      // The engine already found this doctor free; another doctor or chair
      // being busy then is not a reason to refuse.
      await ref
          .read(visitRepositoryProvider)
          .rescheduleVisit(visitId, newStart: to, acknowledgeOverlap: true);
      _done.add(i);
      _ticked.remove(i);
      return null;
    } on SamePatientDoubleBookingException {
      return '${row.title}: this patient is already booked then.';
    } on VisitException catch (e) {
      return '${row.title}: ${e.message}';
    } catch (e) {
      debugPrint('advisor move failed: $e');
      return "${row.title}: couldn't move the visit. Try again.";
    }
  }

  /// A freed slot: the rows are alternatives, so only one patient moves.
  bool get _oneSlot => widget.advice.kind == AdviceKind.freedSlot;

  Future<void> _moveOne(int i) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    final error = await _move(i);
    if (error == null) {
      await ref
          .read(adviceConfidenceFeedbackProvider.notifier)
          .recordActed(widget.advice.kind);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = error;
    });
  }

  /// Closes this panel first, then goes somewhere else in the app.
  void _leave(void Function(BuildContext root, ProviderContainer c) go) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final container = ProviderScope.containerOf(context, listen: false);
    final root = navigator.context;
    navigator.pop();
    go(root, container);
  }

  Future<void> _act(int i, AdviceDo solution) async {
    final row = _rows[i];
    final desktop = usesDesktopLayout(context);
    final patient = _patient(row);
    final needsPatient = const {
      AdviceDo.move,
      AdviceDo.message,
      AdviceDo.book,
      AdviceDo.openPatient,
      AdviceDo.reschedule,
      AdviceDo.editPatient,
      AdviceDo.askCuro,
      AdviceDo.collect,
    }.contains(solution);
    if (needsPatient && patient == null) {
      setState(() => _notice = "Couldn't find this patient.");
      return;
    }
    final feedback = ref.read(adviceConfidenceFeedbackProvider.notifier);
    switch (solution) {
      case AdviceDo.move || AdviceDo.message:
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        await PatientActions.whatsApp(context, patient!, message: row.message);
      case AdviceDo.book:
        final booked = await showScheduleVisitSheet(
          context,
          patient: patient!,
          visitRepository: ref.read(visitRepositoryProvider),
          // Elsewhere the row's day is a deadline, not a day to book.
          initialDate:
              row.action == AdviceDo.book ||
                  widget.advice.kind == AdviceKind.quietDay
              ? row.day
              : null,
        );
        if (booked) {
          await feedback.recordActed(widget.advice.kind);
          if (mounted) setState(() => _done.add(i));
        }
      case AdviceDo.openPatient:
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        _leave((root, _) {
          desktop
              ? DashboardActions.openPatient(root, patient!)
              : openMobilePatient(root, patient!);
        });
      case AdviceDo.openDay:
        final day =
            row.day ?? _visit(row.visitId)?.scheduledStart ?? row.moveTo;
        if (day == null) return;
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        _leave((root, container) {
          Navigator.of(root).popUntil((r) => r.isFirst);
          if (desktop) {
            container.read(apptsControllerProvider.notifier).openDay(day);
            container
                .read(shellNavigatorProvider)
                ?.call(DesktopTab.appointments);
          } else {
            container.read(mobileScheduleDayProvider.notifier).select(day);
            container.read(mobileTabSwitcherProvider)?.call(MobileTab.schedule);
          }
        });
      case AdviceDo.setLength:
        final treatment = row.treatment?.trim().toLowerCase();
        final minutes = row.minutes;
        final hours = ref.read(workingHoursProvider);
        if (treatment == null || minutes == null || hours == null) return;
        try {
          await saveWorkingHours(
            ProviderScope.containerOf(context, listen: false),
            hours.copyWith(lengths: {...hours.lengths, treatment: minutes}),
          );
          await feedback.recordActed(widget.advice.kind);
          if (mounted) setState(() => _done.add(i));
        } catch (e) {
          debugPrint('visit length not saved: $e');
          if (mounted) {
            setState(() => _notice = "Couldn't save the length. Try again.");
          }
        }
      case AdviceDo.openHours:
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        await showHoursEditor(context);
      case AdviceDo.openTab:
        final target = row.target;
        if (target == null) return;
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        _leave((root, container) {
          Navigator.of(root).popUntil((r) => r.isFirst);
          switch (target) {
            case AdviceTarget.reminders:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.reminders;
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.settings,
              );
            case AdviceTarget.storage:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.storage;
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.settings,
              );
            case AdviceTarget.subscription:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.plan;
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.settings,
              );
            case AdviceTarget.documents:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.clinic;
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.settings,
              );
            case AdviceTarget.sterilization:
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.sterilization,
              );
            case AdviceTarget.untreated:
              container.read(openUntreatedProvider.notifier).state = true;
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.treatmentPlans,
              );
            case AdviceTarget.inventory:
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.inventory,
              );
            case AdviceTarget.queue:
              if (desktop) {
                container.read(shellNavigatorProvider)?.call(DesktopTab.queue);
              } else {
                container
                    .read(mobileTabSwitcherProvider)
                    ?.call(MobileTab.schedule);
              }
            case AdviceTarget.revenue:
              if (desktop) {
                container
                    .read(shellNavigatorProvider)
                    ?.call(DesktopTab.revenue);
              } else {
                container.read(mobileRevenueOpenProvider.notifier).state = true;
                container.read(mobileTabSwitcherProvider)?.call(MobileTab.more);
              }
            case AdviceTarget.todos:
              if (desktop) {
                container.read(shellNavigatorProvider)?.call(DesktopTab.todos);
              } else {
                container
                    .read(mobileTabSwitcherProvider)
                    ?.call(MobileTab.tasks);
              }
          }
        });
      case AdviceDo.openQueue:
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        _leave((root, container) {
          Navigator.of(root).popUntil((r) => r.isFirst);
          if (desktop) {
            container.read(shellNavigatorProvider)?.call(DesktopTab.queue);
          } else {
            container.read(mobileTabSwitcherProvider)?.call(MobileTab.schedule);
          }
        });
      case AdviceDo.markDone:
        await _markDone(i, patient);
      case AdviceDo.collect:
        final visit = await ref
            .read(visitRepositoryProvider)
            .getVisit(row.visitId ?? '');
        if (!mounted) return;
        if (visit == null || !stillCollectable(visit)) {
          setState(() => _notice = '${row.title}: nothing left to collect.');
          return;
        }
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        await openSessionCollect(
          context,
          patientName: patient!.fullName,
          visits: [visit],
        );
        final after = await ref
            .read(visitRepositoryProvider)
            .getVisit(visit.id);
        if (mounted && (after?.isPaid ?? false)) {
          setState(() => _solved[i] = 'Collected');
        }
      case AdviceDo.noCharge:
        final repo = ref.read(visitRepositoryProvider);
        final visit = await repo.getVisit(row.visitId ?? '');
        if (!mounted) return;
        if (visit == null || !stillCollectable(visit)) {
          setState(() => _notice = '${row.title}: nothing left to collect.');
          return;
        }
        await _solve(i, 'No charge', () => noChargeVisit(repo, visit));
      case AdviceDo.reschedule:
        await _reschedule(i, patient!);
      case AdviceDo.editPatient:
        await PatientActions.edit(context, ref, patient!);
      case AdviceDo.requeue:
        final queue = ref.read(queueRepositoryProvider);
        await _solve(i, 'Back in queue', () async {
          final (_, undo) = await queue.undoable(
            () => queue.requeue(row.refId!),
            entryIds: [row.refId!],
          );
          return undo?.apply;
        });
      case AdviceDo.finishTask:
        final todo = (ref.read(myTodosProvider).value ?? const [])
            .where((t) => t.id == row.refId)
            .firstOrNull;
        final todos = ref.read(todoRepositoryProvider);
        if (todo == null || todos == null) {
          setState(() => _notice = "Couldn't find this task.");
          return;
        }
        await _solve(i, 'Done', () async {
          await todos.complete(todo);
          return () => todo.repeat == TodoRepeat.none
              ? todos.reopen(todo)
              : todos.undoRepeat(todo);
        });
      case AdviceDo.askCuro:
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        _askCuro(
          widget.advice.kind == AdviceKind.painNotImproving ||
                  widget.advice.kind == AdviceKind.referralSilent
              ? "Summarise ${patient!.fullName}'s recent session notes and "
                    'visits.'
              : 'Find a free time and book a visit for ${patient!.fullName}.'
                    '${row.subtitle.isEmpty ? '' : ' Reason: ${row.subtitle}.'}',
        );
    }
  }

  /// Runs one change and marks the row with [label]. [run] returns how to
  /// take it back, if it can be.
  Future<void> _solve(
    int i,
    String label,
    Future<Future<void> Function()?> Function() run,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final title = _rows[i].title;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final undo = await run();
      if (undo != null) {
        AppNotices.undo('$title: $label', () async {
          await undo();
          if (mounted) setState(() => _solved.remove(i));
        }, messenger: messenger);
      }
      if (!mounted) return;
      await ref
          .read(adviceConfidenceFeedbackProvider.notifier)
          .recordActed(widget.advice.kind);
      if (mounted) setState(() => _solved[i] = label);
    } catch (e) {
      debugPrint('advisor action failed: $e');
      if (mounted) {
        setState(() => _notice = "${_rows[i].title}: that didn't work.");
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Completing a visit also books its money, so that is said first.
  Future<void> _markDone(int i, Patient? patient) async {
    final row = _rows[i];
    final repo = ref.read(visitRepositoryProvider);
    final visit = await repo.getVisit(row.visitId ?? '');
    if (!mounted) return;
    if (visit == null || visit.status != VisitStatus.scheduled) {
      setState(() => _notice = '${row.title}: this visit is already closed.');
      return;
    }
    if (autoMoneyTracking && !visit.isPaid) {
      final money = visit.visitType == VisitType.clinic
          ? '₹${kAppointmentCompletionFee.round()} is recorded as paid.'
          : '₹${kVisitationPendingPaymentAmount.round()} is added as a '
                'pending payment.';
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => PatientDialog(
          title: 'Mark as done?',
          body: Text(
            '${patient?.fullName ?? row.title}, ${row.subtitle}. $money',
            style: CruType.text.tabular.tint(ctx.cru.label2),
          ),
          cancelLabel: 'Cancel',
          confirmLabel: 'Mark as done',
          onConfirm: () => Navigator.of(ctx).pop(true),
        ),
      );
      if (ok != true || !mounted) return;
    }
    final queue = ref.read(queueRepositoryProvider);
    await _solve(i, 'Done', () async {
      final (_, undo) = await queue.undoable(
        () => repo.updateStatus(visit.id, VisitStatus.completed),
        visitIds: [visit.id],
      );
      return undo?.apply;
    });
  }

  Future<void> _reschedule(int i, Patient patient) async {
    final row = _rows[i];
    final visit = _visit(row.visitId);
    if (visit == null || visit.status != VisitStatus.scheduled) {
      setState(() => _notice = "${row.title}: this visit can't be moved.");
      return;
    }
    ApptItem item(Visit v, Patient p) => ApptItem(
      visit: v,
      patient: p,
      status: ApptStatus.booked,
      name: p.fullName,
      firstName: p.fullName.split(' ').first,
      shortName: p.fullName,
      isNewPatient: false,
    );
    final group = visit.groupId;
    final others = [
      if (group != null && group.isNotEmpty)
        for (final v in ref.read(allVisitsProvider).value ?? const <Visit>[])
          if (v.id != visit.id && v.groupId == group && !v.isDeleted) v,
    ];
    final lead = item(visit, patient);
    final repo = ref.read(visitRepositoryProvider);
    await ApptActions.reschedule(
      context,
      ref,
      others.isEmpty
          ? lead
          : ApptItem.group([lead, for (final v in others) item(v, patient)]),
    );
    final after = await repo.getVisit(visit.id);
    if (after == null || after.scheduledStart == visit.scheduledStart) return;
    await ref
        .read(adviceConfidenceFeedbackProvider.notifier)
        .recordActed(widget.advice.kind);
    if (!mounted) return;
    setState(() {
      _solved[i] = 'Moved';
      _ticked.remove(i);
    });
  }

  /// Closes this panel and asks Curo; anything Curo would change still asks.
  void _askCuro(String message) {
    _leave((root, container) {
      unawaited(container.read(curoChatProvider.notifier).send(message));
      if (usesDesktopLayout(root)) {
        unawaited(
          showAdvisorPanel(
            root,
            Builder(
              builder: (context) => SizedBox(
                height: CuroLauncher.panelMaxHeight,
                child: CuroChatPanel(
                  onClose: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),
        );
      } else {
        unawaited(showCuroSheet(root));
      }
    });
  }

  void _openDesktopOrMobileTab(
    BuildContext root,
    ProviderContainer container,
    bool desktop,
    int tab,
  ) {
    if (desktop) {
      container.read(shellNavigatorProvider)?.call(tab);
    } else {
      openMobileDestination(root, tab, backLabel: 'Home');
    }
  }

  /// The row's buttons and "done" marks, for what this person may do.
  List<Widget> _buttons(
    int i, {
    required bool canSchedule,
    required bool canSettings,
    required bool canEditPatients,
    required bool canAsk,
  }) {
    final c = context.cru;
    final row = _rows[i];
    Widget done(String label) =>
        Text(label, style: CruType.subhead.w600.tint(c.greenText));
    Widget button(String label, AdviceDo solution) => CruCapsuleButton(
      label: label,
      onPressed: _busy ? null : () => _act(i, solution),
    );
    final canCollect = ref.read(clinicCanProvider(ClinicPermission.revenue));
    final solved = _solved[i];
    if (solved != null) return [done(solved)];

    final out = <Widget>[];
    for (final solution in solutionsFor(widget.advice.kind, row)) {
      switch (solution) {
        case AdviceDo.move when _oneSlot:
          if (_done.contains(i)) return [done('Moved')];
          if (_done.isNotEmpty) return const [];
          out.add(button('Ask', AdviceDo.move));
          if (canSchedule) {
            out.add(
              CruCapsuleButton(
                label: 'Move',
                onPressed: _busy ? null : () => _moveOne(i),
              ),
            );
          }
        case AdviceDo.move:
          if (!_done.contains(i)) continue;
          out.add(
            row.message == null
                ? done('Moved')
                : button('Send WhatsApp', AdviceDo.move),
          );
        case AdviceDo.message:
          out.add(button('WhatsApp', solution));
        case AdviceDo.book:
          if (_done.contains(i)) return [done('Booked')];
          if (canSchedule) out.add(button('Book', solution));
        case AdviceDo.askCuro:
          if (canAsk && !_done.contains(i)) {
            out.add(button('Ask Curo', solution));
          }
        case AdviceDo.openPatient:
          out.add(button('Open', solution));
        case AdviceDo.openDay:
          out.add(button('Open day', solution));
        case AdviceDo.openQueue:
          out.add(button('Open queue', solution));
        case AdviceDo.setLength:
          if (_done.contains(i)) return [done('Saved')];
          if (canSettings) {
            out.add(button('Use ${row.minutes ?? ''} min', solution));
          }
        case AdviceDo.openHours:
          out.add(button('Set hours', solution));
        case AdviceDo.openTab:
          out.add(button('Open', solution));
        case AdviceDo.markDone:
          if (canSchedule) out.add(button('Mark as done', solution));
        case AdviceDo.reschedule:
          if (canSchedule) out.add(button('Reschedule', solution));
        case AdviceDo.editPatient:
          if (canEditPatients) out.add(button('Add number', solution));
        case AdviceDo.requeue:
          if (canSchedule) out.add(button('Call again', solution));
        case AdviceDo.finishTask:
          out.add(button('Mark as done', solution));
        case AdviceDo.collect:
          if (canCollect) out.add(button('Collect', solution));
        case AdviceDo.noCharge:
          if (canCollect) out.add(button('No charge', solution));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final canSchedule = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final canSettings = ref.watch(clinicCanProvider(ClinicPermission.settings));
    final canEditPatients = ref.watch(
      clinicCanProvider(ClinicPermission.patientsEdit),
    );
    final canAsk =
        ref.watch(clinicAccessProvider).value?.allowsModule('ai_assistant') ??
        false;
    // Keep the lookups the row actions read alive while open.
    ref.listen(patientsStreamProvider, (_, _) {});
    ref.watch(workingHoursProvider);
    final moves =
        canSchedule &&
        !_oneSlot &&
        [
          for (var i = 0; i < _rows.length; i++) i,
        ].any((i) => _rows[i].action == AdviceDo.move && !_done.contains(i));
    return Padding(
      padding: const EdgeInsets.all(CruSpace.s20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.advice.title,
                  style: CruType.title2.tabular.tint(c.label),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              ConfidenceChip(widget.advice.confidenceLevel),
            ],
          ),
          const SizedBox(height: CruSpace.s4),
          Text(
            widget.advice.reason,
            style: CruType.text.tabular.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s8),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _rows.length,
              separatorBuilder: (_, _) => const CruSeparator(),
              itemBuilder: (context, i) {
                final row = _rows[i];
                final tick =
                    canSchedule &&
                    !_oneSlot &&
                    row.action == AdviceDo.move &&
                    !_done.contains(i);
                final buttons = _buttons(
                  i,
                  canSchedule: canSchedule,
                  canSettings: canSettings,
                  canEditPatients: canEditPatients,
                  canAsk: canAsk,
                );
                // One button sits beside the text; more go under it.
                final beside = buttons.length == 1;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
                  child: Row(
                    children: [
                      if (tick) ...[
                        Checkbox(
                          value: _ticked.contains(i),
                          activeColor: c.accent,
                          semanticLabel: 'Move ${row.title}',
                          onChanged: _busy
                              ? null
                              : (v) => setState(
                                  () => v == true
                                      ? _ticked.add(i)
                                      : _ticked.remove(i),
                                ),
                        ),
                        const SizedBox(width: CruSpace.s8),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              row.title,
                              style: CruType.callout.tabular.tint(c.label),
                            ),
                            if (row.subtitle.isNotEmpty) ...[
                              const SizedBox(height: CruSpace.s2),
                              Text(
                                row.subtitle,
                                style: CruType.caption.tabular.tint(c.label2),
                              ),
                            ],
                            if (buttons.length > 1) ...[
                              const SizedBox(height: CruSpace.s8),
                              Wrap(
                                spacing: CruSpace.s8,
                                runSpacing: CruSpace.s8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: buttons,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (beside) ...[
                        const SizedBox(width: CruSpace.s12),
                        buttons.single,
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          if (_notice != null) ...[
            const SizedBox(height: CruSpace.s8),
            Text(_notice!, style: CruType.subhead.tabular.tint(c.amberText)),
          ],
          const SizedBox(height: CruSpace.s16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (widget.dismissible)
                CruButton(
                  label: 'Dismiss',
                  kind: CruButtonKind.secondary,
                  onPressed: () {
                    ref
                        .read(dismissedAdviceProvider.notifier)
                        .dismiss(widget.advice.id);
                    ref
                        .read(adviceConfidenceFeedbackProvider.notifier)
                        .recordDismiss(widget.advice.kind);
                    Navigator.of(context).pop();
                  },
                )
              else
                CruButton(
                  label: 'Close',
                  kind: CruButtonKind.secondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              if (moves) ...[
                const SizedBox(width: CruSpace.s10),
                CruButton(
                  label: _busy ? 'Moving…' : 'Apply',
                  onPressed: _busy || _ticked.isEmpty ? null : _apply,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart' hide showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/presentation/hours_editor.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One suggestion with its rows and their actions. A one-off suggestion isn't
/// [dismissible].
Future<void> showAdviceSheet(
  BuildContext context,
  Advice advice, {
  bool dismissible = true,
}) => showAdvisorPanel(context, _AdviceBody(advice, dismissible: dismissible));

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
  return showModalBottomSheet<void>(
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
  const _AdviceBody(this.advice, {this.dismissible = true});

  final bool dismissible;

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
  String? _notice;
  bool _busy = false;

  Patient? _patient(AdviceRow row) {
    var id = row.patientId;
    if (id == null) {
      for (final v in ref.read(allVisitsProvider).value ?? const []) {
        if (v.id == row.visitId) id = v.patientId;
      }
    }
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

  Future<void> _act(int i) async {
    final row = _rows[i];
    final desktop = usesDesktopLayout(context);
    final patient = _patient(row);
    final needsPatient =
        row.action == AdviceDo.move ||
        row.action == AdviceDo.message ||
        row.action == AdviceDo.book ||
        row.action == AdviceDo.openPatient;
    if (needsPatient && patient == null) {
      setState(() => _notice = "Couldn't find this patient.");
      return;
    }
    final feedback = ref.read(adviceConfidenceFeedbackProvider.notifier);
    switch (row.action) {
      case AdviceDo.move || AdviceDo.message:
        await feedback.recordActed(widget.advice.kind);
        if (!mounted) return;
        await PatientActions.whatsApp(context, patient!, message: row.message);
      case AdviceDo.book:
        final booked = await showScheduleVisitSheet(
          context,
          patient: patient!,
          visitRepository: ref.read(visitRepositoryProvider),
          initialDate: row.day,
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
        final day = row.day ?? row.moveTo;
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
              container.read(campaignRemindersViewProvider.notifier).state =
                  true;
              _openDesktopOrMobileTab(root, container, desktop, DesktopTab.campaigns);
            case AdviceTarget.storage:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.storage;
              _openDesktopOrMobileTab(root, container, desktop, DesktopTab.settings);
            case AdviceTarget.subscription:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.plan;
              _openDesktopOrMobileTab(root, container, desktop, DesktopTab.settings);
            case AdviceTarget.documents:
              container.read(settingsSectionProvider.notifier).state =
                  SettingsSection.clinic;
              _openDesktopOrMobileTab(root, container, desktop, DesktopTab.settings);
            case AdviceTarget.sterilization:
              _openDesktopOrMobileTab(
                root,
                container,
                desktop,
                DesktopTab.sterilization,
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
                container
                    .read(shellNavigatorProvider)
                    ?.call(DesktopTab.queue);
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
                container
                    .read(mobileTabSwitcherProvider)
                    ?.call(MobileTab.more);
              }
            case AdviceTarget.todos:
              if (desktop) {
                container
                    .read(shellNavigatorProvider)
                    ?.call(DesktopTab.todos);
              } else {
                container
                    .read(mobileTabSwitcherProvider)
                    ?.call(MobileTab.tasks);
              }
          }
        });
    }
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

  Widget? _trailing(int i, bool canSchedule, bool canSettings) {
    final c = context.cru;
    final row = _rows[i];
    Widget button(String label) =>
        CruCapsuleButton(label: label, onPressed: () => _act(i));
    Widget done(String label) =>
        Text(label, style: CruType.subhead.w600.tint(c.greenText));
    if (row.action == AdviceDo.move && _oneSlot) {
      if (_done.contains(i)) return done('Moved');
      if (_done.isNotEmpty) return null;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button('Ask'),
          if (canSchedule) ...[
            const SizedBox(width: CruSpace.s8),
            CruCapsuleButton(
              label: 'Move',
              onPressed: _busy ? null : () => _moveOne(i),
            ),
          ],
        ],
      );
    }
    return switch (row.action) {
      AdviceDo.move when !_done.contains(i) => null,
      AdviceDo.move when row.message == null => done('Moved'),
      AdviceDo.move => button('Send WhatsApp'),
      AdviceDo.message => button('WhatsApp'),
      AdviceDo.book when _done.contains(i) => done('Booked'),
      AdviceDo.book => canSchedule ? button('Book') : null,
      AdviceDo.openPatient => button('Open'),
      AdviceDo.openDay => button('Open day'),
      AdviceDo.setLength when _done.contains(i) => done('Saved'),
      AdviceDo.setLength =>
        canSettings ? button('Use ${row.minutes ?? ''} min') : null,
      AdviceDo.openHours => button('Set hours'),
      AdviceDo.openTab => button('Open'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final canSchedule = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final canSettings = ref.watch(clinicCanProvider(ClinicPermission.settings));
    // Keep the lookups the row actions read alive while open.
    ref.watch(patientsStreamProvider);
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
                final trailing = _trailing(i, canSchedule, canSettings);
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
                          ],
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: CruSpace.s12),
                        trailing,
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

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/domain/quick_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/shell/components/cru_sidebar.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_icons.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_screen.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/lazy_rows.dart';

/// Patients: search, the same filters as the desktop, and one row per
/// patient. On a row:
/// - tap opens the record;
/// - long press: call, WhatsApp, reminders, book, payment, dictate,
///   edit, delete;
/// - swipe right calls, swipe left books a visit.
class MobilePatientsScreen extends ConsumerStatefulWidget {
  const MobilePatientsScreen({super.key});

  @override
  ConsumerState<MobilePatientsScreen> createState() =>
      _MobilePatientsScreenState();
}

class _MobilePatientsScreenState extends ConsumerState<MobilePatientsScreen> {
  late final _search = TextEditingController(
    text: ref.read(patientsListControllerProvider).query,
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n, PatientsListView view) {
    // Reveal the next page before the end comes into view.
    if (n.metrics.extentAfter < 600 && view.visible.length < view.rows.length) {
      ref.read(patientsListControllerProvider.notifier).showMore();
    }
    return false;
  }

  bool _can(ClinicPermission p) => ref.read(clinicCanProvider(p));

  String _who(PatientSummary s) {
    final p = s.patient;
    return [
      PatientFormat.ageSex(p),
      if (p.phone.trim().isNotEmpty) PatientFormat.phone(p.phone),
    ].where((t) => t.isNotEmpty).join(' · ');
  }

  /// Long press: get in touch, then everything that can be done to the
  /// record. Each choice shows only when it applies and the role allows it.
  void _actionsSheet(PatientSummary s) {
    final p = s.patient;
    final now = ref.read(dashboardNowProvider);
    final clinic = ref.read(doctorIdentityProvider).clinicName;
    final hasPhone = p.phone.trim().isNotEmpty;
    final canMessage = hasPhone && _can(ClinicPermission.messaging);
    final canEdit = _can(ClinicPermission.patientsEdit);
    final canBook = _can(ClinicPermission.schedule);
    final canBill = _can(ClinicPermission.billing);
    final canDictate =
        _can(ClinicPermission.clinicalEdit) &&
        _can(ClinicPermission.ai) &&
        PatientActions.todaysVisit(s, now) != null;
    final next = s.nextVisit;
    showMobileActionSheet(
      context,
      title: s.name,
      subtitle: [
        _who(s),
        if (next != null)
          'Next ${PatientFormat.dayTimeInline(next.scheduledStart, now)}',
      ].where((t) => t.isNotEmpty).join(' · '),
      leading: MobileAvatar(
        name: s.name,
        size: 34,
        pending: patientDetailsPending(s.patient),
        patientId: s.id,
      ),
      actions: [
        if (hasPhone) ...[
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            onTap: () => PatientActions.call(context, p),
          ),
          MobileSheetAction(
            label: 'WhatsApp',
            icon: CruIcons.whatsapp,
            onTap: () => PatientActions.whatsApp(context, p),
          ),
        ],
        if (canMessage && s.hasBalance)
          MobileSheetAction(
            label: 'Send payment reminder',
            detail: '${PatientFormat.rupees(s.balance)} due',
            icon: CruIcons.megaphone,
            onTap: () =>
                PatientActions.paymentReminder(context, s, clinicName: clinic),
          ),
        if (canMessage && s.followUpOverdue)
          MobileSheetAction(
            label: 'Send follow-up reminder',
            icon: CruIcons.megaphone,
            onTap: () => PatientActions.whatsApp(
              context,
              p,
              message: PatientActions.followUpReminderText(
                s,
                clinicName: clinic,
              ),
            ),
          ),
        if (canBook)
          MobileSheetAction(
            label: 'Book a visit',
            icon: CruIcons.calendar,
            onTap: () => PatientActions.newVisit(mobileRoot(context), ref, p),
          ),
        if (canBill && s.hasBalance)
          MobileSheetAction(
            label: 'Record payment',
            detail: '${PatientFormat.rupees(s.balance)} due',
            icon: CruIcons.rupee,
            onTap: () =>
                PatientActions.recordPayment(mobileRoot(context), ref, s),
          ),
        if (canDictate)
          MobileSheetAction(
            label: 'Dictate a note',
            detail: "For today's visit",
            icon: CruIcons.mic,
            onTap: () => PatientActions.dictate(mobileRoot(context), s, now),
          ),
        if (_can(ClinicPermission.clinicalView))
          MobileSheetAction(
            label: ref.read(isPhysiotherapyProvider) ? 'Body chart' : 'Physio',
            icon: PhysioIcons.physio,
            onTap: () => openPhysio(mobileRoot(context), p),
          ),
        MobileSheetAction(
          label: 'Open record',
          icon: CruIcons.fileText,
          onTap: () => openMobilePatient(context, p),
        ),
        if (canEdit) ...[
          MobileSheetAction(
            label: 'Edit details',
            detail: hasPhone ? null : 'No phone number yet',
            icon: CruIcons.pen,
            onTap: () => PatientActions.edit(mobileRoot(context), ref, p),
          ),
          MobileSheetAction(
            label: 'Delete patient',
            icon: CruIcons.close,
            destructive: true,
            onTap: () => PatientActions.delete(mobileRoot(context), ref, p),
          ),
        ],
      ],
    );
  }

  /// Right swipe: the front desk rings the patient; dentists with clinical
  /// access open the tooth chart; physiotherapists with clinical access open
  /// Physio. Left swipe: book a visit.
  ///
  /// [toothChart] and [physio] gate on clinical access as well as specialty
  /// so non-clinical staff never swipe into clinical workspaces.
  MobileSwipeAction? _rightSwipe(
    PatientSummary s, {
    required bool toothChart,
    required bool physio,
  }) {
    if (toothChart) {
      return MobileSwipeAction(
        label: 'Tooth chart',
        icon: DentalIcons.tooth,
        tone: MobileTone.blue,
        onCommit: () => openCharting(mobileRoot(context), s.patient),
      );
    }
    if (physio) {
      return MobileSwipeAction(
        label: 'Body chart',
        icon: PhysioIcons.physio,
        tone: MobileTone.teal,
        onCommit: () => openPhysio(mobileRoot(context), s.patient),
      );
    }
    if (s.patient.phone.trim().isEmpty) return null;
    return MobileSwipeAction(
      label: 'Call',
      icon: CruIcons.phone,
      tone: MobileTone.green,
      onCommit: () => PatientActions.call(context, s.patient),
    );
  }

  MobileSwipeAction? _bookSwipe(PatientSummary s, {required bool canBook}) {
    if (!canBook) return null;
    return MobileSwipeAction(
      label: 'Book visit',
      icon: CruIcons.calendar,
      tone: MobileTone.blue,
      onCommit: () =>
          PatientActions.newVisit(mobileRoot(context), ref, s.patient),
    );
  }

  void _openFilterSheet(PatientsListState state, PatientsListView? view) {
    final root = mobileRoot(context);
    showCruSheet<void>(
      context: root,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      builder: (sheetContext) {
        final c = sheetContext.cru;
        return Consumer(
          builder: (context, ref, _) {
            final currentState = ref.watch(patientsListControllerProvider);
            final currentView = ref.watch(patientsListViewProvider).value;
            final counts = currentView?.counts ?? const {};

            return SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.fromLTRB(
                  CruSpace.s8,
                  0,
                  CruSpace.s8,
                  CruSpace.s8,
                ),
                decoration: ShapeDecoration(
                  color: c.surface,
                  shape: cruShape(28),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: CruSpace.s8),
                    Center(
                      child: Container(
                        width: 36,
                        height: 5,
                        decoration: ShapeDecoration(
                          color: c.track,
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Filter Patients',
                                style: MobileType.headline.tint(c.label),
                              ),
                              const SizedBox(height: CruSpace.s2),
                              Text(
                                'Narrow down patient list',
                                style: MobileType.subhead.tint(c.label2),
                              ),
                            ],
                          ),
                          if (currentState.filter != PatientFilter.all)
                            CruPressable(
                              onTap: () {
                                ref
                                    .read(
                                      patientsListControllerProvider.notifier,
                                    )
                                    .setFilter(PatientFilter.all);
                              },
                              semanticLabel: 'Reset filters',
                              builder: (context, _) => Text(
                                'Reset',
                                style: MobileType.callout.w600.tint(
                                  c.accentText,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const CruSeparator(),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: CruSpace.s12,
                          vertical: CruSpace.s8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                              child: Text(
                                'FILTERS',
                                style: MobileType.caption.w600.tint(c.label3),
                              ),
                            ),
                            for (final f in PatientFilter.values)
                              if (f == PatientFilter.all ||
                                  (counts[f] ?? 0) > 0)
                                CruPressable(
                                  onTap: () {
                                    ref
                                        .read(
                                          patientsListControllerProvider
                                              .notifier,
                                        )
                                        .setFilter(f);
                                    Navigator.of(sheetContext).pop();
                                  },
                                  semanticLabel: f.label,
                                  builder: (context, hovered) {
                                    final isSelected = currentState.filter == f;
                                    final count = f == PatientFilter.all
                                        ? currentView?.total
                                        : counts[f];
                                    return Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: CruSpace.s12,
                                        vertical: CruSpace.s12,
                                      ),
                                      decoration: ShapeDecoration(
                                        color: isSelected
                                            ? c.accentTint
                                            : (hovered
                                                  ? c.hoverFill
                                                  : c.surface),
                                        shape: cruShape(CruRadius.control),
                                      ),
                                      child: Row(
                                        children: [
                                          if (f.attention) ...[
                                            Container(
                                              width: 7,
                                              height: 7,
                                              decoration: BoxDecoration(
                                                color: c.amberText,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: CruSpace.s8),
                                          ],
                                          Expanded(
                                            child: Text(
                                              f.label,
                                              style:
                                                  (isSelected
                                                          ? MobileType.row.w600
                                                          : MobileType.row)
                                                      .tint(
                                                        isSelected
                                                            ? c.accentText
                                                            : c.label,
                                                      ),
                                            ),
                                          ),
                                          if (count != null) ...[
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 2,
                                                  ),
                                              decoration: ShapeDecoration(
                                                color: isSelected
                                                    ? c.accent.withValues(
                                                        alpha: 0.15,
                                                      )
                                                    : c.inset,
                                                shape: const StadiumBorder(),
                                              ),
                                              child: Text(
                                                '$count',
                                                style: MobileType
                                                    .caption
                                                    .tabular
                                                    .tint(
                                                      isSelected
                                                          ? c.accentText
                                                          : c.label2,
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: CruSpace.s8),
                                          ],
                                          if (isSelected)
                                            CruIcon(
                                              CruIcons.check,
                                              size: 18,
                                              strokeWidth: 2.2,
                                              color: c.accentText,
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                            const SizedBox(height: CruSpace.s12),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                              child: Text(
                                'SORT BY',
                                style: MobileType.caption.w600.tint(c.label3),
                              ),
                            ),
                            for (final s in PatientSort.values)
                              CruPressable(
                                onTap: () {
                                  ref
                                      .read(
                                        patientsListControllerProvider.notifier,
                                      )
                                      .setSort(s);
                                  Navigator.of(sheetContext).pop();
                                },
                                semanticLabel: s.label,
                                builder: (context, hovered) {
                                  final isSelected = currentState.sort == s;
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: CruSpace.s12,
                                      vertical: CruSpace.s12,
                                    ),
                                    decoration: ShapeDecoration(
                                      color: isSelected
                                          ? c.accentTint
                                          : (hovered ? c.hoverFill : c.surface),
                                      shape: cruShape(CruRadius.control),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            s.label,
                                            style:
                                                (isSelected
                                                        ? MobileType.row.w600
                                                        : MobileType.row)
                                                    .tint(
                                                      isSelected
                                                          ? c.accentText
                                                          : c.label,
                                                    ),
                                          ),
                                        ),
                                        if (isSelected)
                                          CruIcon(
                                            CruIcons.check,
                                            size: 18,
                                            strokeWidth: 2.2,
                                            color: c.accentText,
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            const SizedBox(height: CruSpace.s8),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(patientsListControllerProvider);
    final async = ref.watch(patientsListViewProvider);
    final now = ref.watch(dashboardNowProvider);
    final view = async.value;
    final canBook = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final clinical = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalView),
    );
    final canChart = ref.watch(isDentalProvider) && clinical;
    final canPhysioSwipe = ref.watch(isPhysiotherapyProvider) && clinical;
    // Recalls left More for an icon here, for those whose sidebar has it.
    final recalls = sidebarTabs(
      dental: ref.watch(dentalFeaturesProvider),
      access: ref.watch(clinicAccessProvider).value,
    ).any((t) => t.tab == DesktopTab.recalls);

    return Column(
      children: [
        MobileHeader(
          title: 'Patients',
          subtitle: view == null
              ? null
              : PatientFormat.headerLine(view.total, view.newThisMonth),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (recalls) ...[
                MobileCircleButton(
                  icon: RecIcons.recall,
                  filled: false,
                  semanticLabel: 'Recalls',
                  onPressed: () => openMobileDestination(
                    context,
                    DesktopTab.recalls,
                    backLabel: 'Patients',
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
              ],
              TutorialAnchor(
                target: TutorialTarget.mobileAddPatient,
                shape: TutorialShape.circle,
                child: MobileCircleButton(
                  primary: true,
                  icon: CruIcons.userPlus,
                  semanticLabel: 'Add patient',
                  onPressed: () => DashboardActions.addPatient(context),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            MobileMetrics.gutter,
            CruSpace.s16,
            MobileMetrics.gutter,
            CruSpace.s12,
          ),
          child: Row(
            children: [
              Expanded(
                child: MobileSearchField(
                  controller: _search,
                  hint: 'Name or phone number',
                  onChanged: (q) => ref
                      .read(patientsListControllerProvider.notifier)
                      .setQuery(q),
                  trailing: MobileSearchTool(
                    icon: CruIcons.settings,
                    semanticLabel: 'Filter patients',
                    active: state.filter != PatientFilter.all,
                    onTap: () => _openFilterSheet(state, view),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) => view == null ? false : _onScroll(n, view),
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                if (view?.balanceStrip case final b?)
                  _strip(
                    context,
                    '${PatientFormat.rupees(b.total)} outstanding · '
                    '${b.patients} ${b.patients == 1 ? 'patient' : 'patients'}',
                  ),
                if (view?.followUpStrip case final f?)
                  _strip(
                    context,
                    '${f.patients} ${f.patients == 1 ? 'patient' : 'patients'} · '
                    'longest overdue ${PatientFormat.days(f.longestDays)}',
                  ),
                ...switch (async) {
                  AsyncData(:final value) when value.total == 0 => [
                    SliverToBoxAdapter(
                      child: MobileEmpty(
                        icon: CruIcons.patients,
                        title: 'No patients yet',
                        body: 'Add your first patient to start their record.',
                        action: 'Add patient',
                        onAction: () => DashboardActions.addPatient(context),
                      ),
                    ),
                  ],
                  AsyncData(:final value) when value.rows.isEmpty => [
                    SliverToBoxAdapter(
                      child: MobileEmpty(
                        icon: CruIcons.search,
                        title: 'No matches',
                        body: state.query.isEmpty
                            ? 'No one fits this filter right now.'
                            : 'No patient matches "${state.query}".',
                      ),
                    ),
                  ],
                  AsyncData(:final value) => [
                    const SliverToBoxAdapter(
                      child: SizedBox(height: CruSpace.s16),
                    ),
                    for (final (i, g) in value.groups.indexed) ...[
                      if (i > 0)
                        const SliverToBoxAdapter(
                          child: SizedBox(height: CruSpace.s12),
                        ),
                      SliverToBoxAdapter(
                        child: MobileRowGroup(
                          title: g.title,
                          // Rows and their separators take turns, so only the
                          // rows near the screen are built.
                          children: [
                            LazyRows(
                              count: math.max(0, g.rows.length * 2 - 1),
                              first: 23,
                              builder: (_, i) {
                                if (i.isOdd) {
                                  return const CruSeparator(indent: 64);
                                }
                                final s = g.rows[i ~/ 2];
                                return MobileSwipeRow(
                                  key: ValueKey(s.id),
                                  action: _rightSwipe(
                                    s,
                                    toothChart: canChart,
                                    physio: canPhysioSwipe,
                                  ),
                                  leftAction: _bookSwipe(s, canBook: canBook),
                                  // Only the outer fifths swipe the row; the
                                  // middle 60% changes tabs as usual.
                                  edgeFraction: 0.2,
                                  child: _PatientRow(
                                    summary: s,
                                    now: now,
                                    onTap: () =>
                                        openMobilePatient(context, s.patient),
                                    onLongPress: () => _actionsSheet(s),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (value.visible.length < value.rows.length)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(CruSpace.s16),
                          child: Center(
                            child: Text(
                              'Showing ${value.visible.length} of ${value.rows.length}',
                              style: MobileType.caption.tint(
                                // On the Day cobalt field, light; else as before.
                                !context.cru.isEvening &&
                                        kMobileDayLook == MobileDayLook.cobalt
                                    ? Colors.white.withValues(alpha: 0.7)
                                    : context.cru.label3,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                  AsyncError(:final error) => [
                    SliverToBoxAdapter(
                      child: MobileEmpty(
                        icon: CruIcons.warning,
                        title: 'Could not load patients',
                        body: '$error',
                      ),
                    ),
                  ],
                  _ => [
                    const SliverToBoxAdapter(
                      child: SizedBox(height: CruSpace.s16),
                    ),
                    const SliverToBoxAdapter(
                      child: MobileRowGroup(
                        children: [
                          MobileLoading('Loading patients…', height: 160),
                        ],
                      ),
                    ),
                  ],
                },
                SliverToBoxAdapter(
                  child: SizedBox(height: MobileMetrics.bottom(context)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _strip(BuildContext context, String text) {
    final (bg, fg) = mobileTone(context.cru, MobileTone.amber);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          MobileMetrics.gutter,
          CruSpace.s12,
          MobileMetrics.gutter,
          0,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s14,
            vertical: CruSpace.s10,
          ),
          decoration: ShapeDecoration(
            color: bg,
            shape: cruShape(CruRadius.control),
          ),
          child: Text(text, style: MobileType.subhead.w600.tabular.tint(fg)),
        ),
      ),
    );
  }
}

class _PatientRow extends StatelessWidget {
  const _PatientRow({
    required this.summary,
    required this.now,
    required this.onTap,
    required this.onLongPress,
  });

  final PatientSummary summary;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final s = summary;
    final last = s.lastVisit;
    final next = s.nextVisit;
    String? seen;
    if (last != null) {
      final d = PatientFormat.day(last.scheduledStart, now);
      seen = d == 'Today' || d == 'Yesterday'
          ? 'Seen ${d.toLowerCase()}'
          : 'Last seen $d';
    }
    final sub = seen ?? '';

    Widget? trailing;
    if (s.hasBalance) {
      trailing = Text(
        PatientFormat.rupees(s.balance),
        style: MobileType.subhead.w600.tabular.tint(
          mobileTone(c, MobileTone.amber).$2,
        ),
      );
    } else if (s.followUpOverdue) {
      trailing = const MobilePill('Overdue', tone: MobileTone.amber);
    } else if (next != null) {
      trailing = MobilePill(
        PatientFormat.day(next.scheduledStart, now),
        tone: MobileTone.blue,
        icon: CruIcons.calendar,
      );
    }

    return MobileRow(
      leading: MobileAvatar(
        name: s.name,
        size: 34,
        pending: patientDetailsPending(s.patient),
        patientId: s.id,
      ),
      title: s.name,
      subtitle: sub.isEmpty ? null : sub,
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

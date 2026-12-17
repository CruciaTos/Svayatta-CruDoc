import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/presentation/suggestions_box.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_cards.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/wrap_up_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/wrap_up_card.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/dashboard_header.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/glance_card.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/schedule_card.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/side_cards.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/skeleton.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/up_next_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/dental/dental_features.dart';
import 'package:doctor_management_app/features/dental/specialties/perio/perio_today_card.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_launcher.dart';

/// The Calm Clinical desktop dashboard: "Who's next, and what must I
/// know before they walk in?"
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({
    super.key,
    required this.onNavigateToTab,
    this.searchFocusNode,
  });

  final ValueChanged<int> onNavigateToTab;

  /// Focused by Ctrl/⌘ K (handled by the shell).
  final FocusNode? searchFocusNode;

  @override
  ConsumerState<DashboardScreen> createState() => DashboardScreenState();
}

class DashboardScreenState extends ConsumerState<DashboardScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAiConsent());
  }

  Future<void> _checkAiConsent() async {
    if (!mounted) return;
    final consent = await AiConsent.read();
    if (consent == null && mounted) {
      final allowed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PatientDialog(
          title: 'Use AI features?',
          cancelLabel: 'Not now',
          confirmLabel: 'Allow',
          onConfirm: () => Navigator.of(ctx).pop(true),
          body: Text(
            'To write session notes, take voice commands and read scans, '
            'CruDoc sends what you give it (audio, text or images, which can '
            'include patient details) to Google Gemini. Google does not train '
            'its models on it. Change this in Settings > AI assistance.',
            style: CruType.text.tint(ctx.cru.label2),
          ),
        ),
      );
      await AiConsent.set(allowed ?? false);
    }
  }

  /// Enter on the dashboard starts the Up next consultation.
  void startUpNext() {
    final upNext = ref.read(dashboardDataProvider).upNext;
    if (upNext == null) return;
    DashboardActions.startConsultation(
      context,
      ref,
      upNext,
      navigate: widget.onNavigateToTab,
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(dashboardDataProvider);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= CruBreakpoint.wide;
    final compact = width < CruBreakpoint.compact;
    final theme = Theme.of(context);
    final dashboardColors = context.cru.copyWith(
      cardShadow: const [],
      segmentShadow: const [],
      inkShadow: const [],
      paneShadow: const [],
      hairline: Colors.transparent,
      separator: Colors.transparent,
    );
    final dashboardTheme = theme.copyWith(
      extensions: theme.extensions.values
          .map(
            (extension) => extension is CruColors ? dashboardColors : extension,
          )
          .toList(),
      popupMenuTheme: theme.popupMenuTheme.copyWith(
        elevation: 0,
        shadowColor: Colors.transparent,
      ),
    );

    final features = ref.watch(dentalFeaturesProvider);
    final left = <Widget>[
      data.schedule == null
          ? const SkeletonCard(rows: 5)
          : ScheduleCard(items: data.schedule!, now: data.now),
      if (features.contains(DentalFeature.perio))
        PerioTodayCard(onNavigate: widget.onNavigateToTab),
      if (features.contains(DentalFeature.radiology))
        RadiologyTodayCard(onNavigate: widget.onNavigateToTab),
    ];

    final upNext = !data.scheduleReady
        ? const SkeletonCard(rows: 2, rowHeight: 48)
        : data.upNext != null
        ? TutorialAnchor(
            target: TutorialTarget.upNext,
            radius: CruRadius.card,
            child: UpNextCard(
              data: data.upNext!,
              navigate: widget.onNavigateToTab,
            ),
          )
        : NoOneWaitingCard(nextBooking: data.nextBooking);

    // Money is for people whose role includes revenue.
    final seesRevenue = ref.watch(clinicCanProvider(ClinicPermission.revenue));
    final right = <Widget>[
      upNext,
      if (ref.watch(adviceProvider.select((a) => a.isNotEmpty)))
        const SuggestionsBox(),
      ..._rightColumnTop(context, data),
      if (seesRevenue)
        data.collections == null
            ? const SkeletonCard(rows: 1, rowHeight: 140)
            : CollectionsCard(data: data.collections!),
    ];

    Widget body;
    if (wide) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _stack(left)),
          const SizedBox(width: CruSpace.cardGap),
          SizedBox(width: CruSize.rightColumn, child: _stack(right)),
        ],
      );
    } else {
      // Right column drops below the main column, two-up while there's
      // room for it.
      body = LayoutBuilder(
        builder: (context, constraints) {
          final twoUp = constraints.maxWidth >= 720 && right.length > 1;
          return _stack([
            ...left,
            if (twoUp)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _stack(right.sublist(0, right.length - 1))),
                  const SizedBox(width: CruSpace.cardGap),
                  Expanded(child: right.last),
                ],
              )
            else
              ...right,
          ]);
        },
      );
    }

    return Stack(
      children: [
        Theme(
          data: dashboardTheme,
          child: SingleChildScrollView(
            // Room at the end so the Curo button never covers the last card.
            padding:
                (compact
                        ? const EdgeInsets.fromLTRB(12, 24, 24, 24)
                        : CruSpace.mainPadding)
                    .add(
                      const EdgeInsets.only(
                        bottom: CuroLauncher.buttonHeight + CruSpace.s16,
                      ),
                    ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DashboardHeader(searchFocusNode: widget.searchFocusNode),
                const SizedBox(height: CruSpace.stackGap),
                GlanceCard(
                  glance: data.glance,
                  collected: data.collected,
                  showCollected: seesRevenue,
                ),
                const SizedBox(height: CruSpace.stackGap),
                body,
              ],
            ),
          ),
        ),
        // Outside the dashboard's flat theme, so the panel keeps its shadow.
        const Positioned.fill(child: CuroLauncher()),
      ],
    );
  }

  /// Cards above Collections in the right column. Content follows the live
  /// records, not the selected light/dark appearance.
  List<Widget> _rightColumnTop(BuildContext context, DashboardData data) {
    final cards = <Widget>[];
    final attention = data.attention;
    if (attention != null && attention.isNotEmpty) {
      cards.add(
        NeedsAttentionCard(
          items: attention,
          onOpenInventory: () => widget.onNavigateToTab(DesktopTab.inventory),
        ),
      );
    }
    final wrapUp = ref.watch(wrapUpProvider);
    if (wrapUp != null && wrapUp.hasRows) {
      cards.add(WrapUpCard(data: wrapUp, navigate: widget.onNavigateToTab));
    }
    return cards;
  }

  static Widget _stack(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(height: CruSpace.cardGap),
        children[i],
      ],
    ],
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/auth_service.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_providers.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_service.dart';
import 'package:doctor_management_app/features/calendar_sync/connect_calendar_sheet.dart';
import 'package:doctor_management_app/core/widgets/legal_links_row.dart';
import 'package:doctor_management_app/features/settings/presentation/delete_account_dialog.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/procedures_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/sterilization_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/treatment_plans_screen.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/dental/referrals/referrals_screen.dart';
import 'package:doctor_management_app/features/dental/specialties/anaesthesia/emergency_protocols.dart';
import 'package:doctor_management_app/features/dental/specialties/forms/forms_screen.dart';
import 'package:doctor_management_app/features/dental/specialties/perio/perio_patients_screen.dart';
import 'package:doctor_management_app/features/dental/specialties/prostho/lab_cases_screen.dart';
import 'package:doctor_management_app/features/inventory/presentation/inventory_screen.dart';
import 'package:doctor_management_app/features/mobile/home_desk_scene.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_campaigns.dart';
import 'package:doctor_management_app/features/mobile/mobile_invoices.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_revenue.dart';
import 'package:doctor_management_app/features/mobile/mobile_wave.dart';
import 'package:doctor_management_app/features/mobile/plant/cat_cup.dart';
import 'package:doctor_management_app/features/mobile/plant/gold_shine.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_collection_page.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/settings/presentation/documents/templates_tab.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/subscription/presentation/plan_upgrade_card.dart';
import 'package:doctor_management_app/features/subscription/presentation/subscription_billing_page.dart';
import 'package:doctor_management_app/shared/widgets/page_tabs_scope.dart';
import 'package:doctor_management_app/shared/widgets/swipe_pages.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_details_view.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/dental/referrals/referrers_screen.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/reports_screen.dart';
import 'package:doctor_management_app/features/radiology/presentation/worklist_screen.dart';
import 'package:doctor_management_app/features/scribe/presentation/desktop_scribe_screen.dart';
import 'package:doctor_management_app/features/support/presentation/feedback_dialog.dart';
import 'package:doctor_management_app/features/settings/data/appearance_preferences.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/shell/components/cru_sidebar.dart';
import 'package:doctor_management_app/features/files/presentation/files_screen.dart';
import 'package:doctor_management_app/features/settings/presentation/documents/documents_screen.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/files_style.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/tutorial/domain/tutorial_step.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_controller.dart';

/// A patient's record over the phone screen (swipe back to return).
void openMobilePatient(BuildContext context, Patient patient) => pushMobile(
  context,
  MobileBackdropPage(child: PatientDetailsScreen(patientId: patient.id)),
);

void openMobileInvoices(BuildContext context, {String backLabel = 'Revenue'}) =>
    pushMobile(
      context,
      MobileHostPage(
        backLabel: backLabel,
        tone: TileTone.treat,
        child: const MobileInvoicesScreen(),
      ),
    );

/// One Settings section on its own page.
void openMobileSettings(
  BuildContext context,
  WidgetRef ref,
  SettingsSection section, {
  String backLabel = 'Settings',
}) {
  ref.read(settingsSectionProvider.notifier).state = section;
  pushMobile(
    context,
    MobileHostPage(
      backLabel: backLabel,
      wash: section.tone,
      child: const DesktopSettingsScreen(),
    ),
  );
}

/// Opens a screen that lives in More (or a specialty page) by its
/// desktop tab, so phone and desktop share one list of places.
void openMobileDestination(
  BuildContext context,
  int tab, {
  String backLabel = 'Back',
}) {
  final screen = mobileDestinationScreen(tab);
  if (screen == null) return;
  pushMobile(
    context,
    MobileHostPage(backLabel: backLabel, tone: toneOfTab(tab), child: screen),
  );
}

/// A place's own colour: its tile in More and the tiles on its page.
TileTone toneOfTab(int tab) => switch (tab) {
  DesktopTab.inventory || DesktopTab.sterilization => TileTone.range,
  DesktopTab.campaigns || DesktopTab.emergency => TileTone.safety,
  DesktopTab.scribe => TileTone.ai,
  DesktopTab.treatmentPlans || DesktopTab.recalls => TileTone.treat,
  DesktopTab.procedures || DesktopTab.oralMedForms => TileTone.opinion,
  DesktopTab.perioPatients || DesktopTab.referrers => TileTone.health,
  DesktopTab.labCases || DesktopTab.files => TileTone.nerves,
  DesktopTab.documents => TileTone.opinion,
  _ => TileTone.story,
};

Widget? mobileDestinationScreen(int tab) => switch (tab) {
  DesktopTab.inventory => const InventoryScreen(),
  DesktopTab.campaigns => const MobileCampaignsPage(),
  DesktopTab.scribe => const DesktopScribeScreen(),
  DesktopTab.settings => const DesktopSettingsScreen(),
  DesktopTab.treatmentPlans => const TreatmentPlansScreen(),
  DesktopTab.sterilization => const SterilizationScreen(),
  DesktopTab.procedures => const ProceduresScreen(),
  DesktopTab.worklist => const RadWorklistScreen(),
  DesktopTab.reports => const RadReportsScreen(),
  DesktopTab.referrers => const ReferrersScreen(),
  DesktopTab.recalls => const RecallsScreen(),
  DesktopTab.perioPatients => const PerioPatientsScreen(),
  DesktopTab.dentalReferrals => const ReferralsScreen(),
  DesktopTab.oralMedForms => const FormsScreen(),
  DesktopTab.labCases => const LabCasesScreen(),
  DesktopTab.emergency => const EmergencyProtocolsScreen(),
  DesktopTab.files => const FilesScreen(),
  DesktopTab.documents => const DocumentsScreen(),
  _ => null,
};

CruIconData _iconFor(int tab) => switch (tab) {
  DesktopTab.inventory => CruIcons.box,
  DesktopTab.campaigns => CruIcons.megaphone,
  DesktopTab.scribe => CruIcons.mic,
  DesktopTab.treatmentPlans => DentalIcons.plan,
  DesktopTab.sterilization => DentalIcons.shield,
  DesktopTab.procedures || DesktopTab.surgeries => DentalIcons.procedures,
  DesktopTab.worklist => RadIcons.worklist,
  DesktopTab.reports => RadIcons.report,
  DesktopTab.referrers => RadIcons.referrer,
  DesktopTab.recalls => RecIcons.recall,
  DesktopTab.perioPatients => RecIcons.perio,
  DesktopTab.rootCanals => RecIcons.endo,
  DesktopTab.dentalReferrals => CruIcons.arrowUpRight,
  DesktopTab.oralMedLesions => RecIcons.pain,
  DesktopTab.oralMedForms => RecIcons.checklist,
  DesktopTab.labCases => CruIcons.box,
  DesktopTab.biopsies || DesktopTab.sedationCases => CruIcons.flask,
  DesktopTab.healthCamps => CruIcons.megaphone,
  DesktopTab.implants => DentalIcons.tooth,
  DesktopTab.emergency => CruIcons.warning,
  DesktopTab.files => FileIcons.folder,
  DesktopTab.documents => CruIcons.fileText,
  _ => CruIcons.patients,
};

/// More: everything that isn't one of the four main tabs, grouped the
/// way the desktop sidebar groups it, plus appearance, help and sign-out.
class MobileMoreScreen extends ConsumerWidget {
  const MobileMoreScreen({super.key, this.enabledModules});

  final List<String>? enabledModules;

  /// The phone's own tabs (and Settings, which has its own row).
  static const _onTabs = {
    DesktopTab.dashboard,
    DesktopTab.appointments,
    DesktopTab.patients,
    DesktopTab.revenue,
    DesktopTab.inventory,
    DesktopTab.campaigns,
    DesktopTab.scribe,
  };

  /// Pages that moved: Recalls to the Patients header; the radiology
  /// worklist and reports, treatment plans and lab cases into Tasks;
  /// Perio to a Patients filter; Sterilization beside Inventory;
  /// Procedures and form templates to Settings › Dental.
  static const _elsewhere = {
    DesktopTab.recalls,
    DesktopTab.worklist,
    DesktopTab.reports,
    DesktopTab.treatmentPlans,
    DesktopTab.labCases,
    DesktopTab.perioPatients,
    DesktopTab.sterilization,
    DesktopTab.procedures,
    DesktopTab.oralMedForms,
    // Charting and Physio are patient screens.
    DesktopTab.charting,
    DesktopTab.physio,
    // To-dos are a source on the Tasks tab.
    DesktopTab.todos,
    // The phone's Tasks tab is already the combined list.
    DesktopTab.allTasks,
  };

  void _open(BuildContext context, int tab) =>
      openMobileDestination(context, tab, backLabel: 'More');

  void _locked(BuildContext context, String what) => mobileSay(
    context,
    '$what is not part of your plan. Ask us to switch it on.',
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final revenueOpen = ref.watch(mobileRevenueOpenProvider);
    void showRevenue(bool open) =>
        ref.read(mobileRevenueOpenProvider.notifier).state = open;
    final modules = enabledModules ?? DoctorFeatureGuard.offlineFallback;
    bool on(String m) => DoctorFeatureGuard.isEnabled(modules, m);
    final specialty = [
      for (final t in sidebarTabs(
        dental: ref.watch(dentalFeaturesProvider),
        access: ref.watch(clinicAccessProvider).value,
      ))
        if (!_onTabs.contains(t.tab) && !_elsewhere.contains(t.tab)) t,
    ];

    Widget tile(
      String label,
      CruIconData icon,
      TileTone tone,
      VoidCallback onTap,
    ) => _MoreTile(label: label, icon: icon, tone: tone, onTap: onTap);

    // Consults always opens Referrals and Referrers together.
    final bothReferrals = specialty.any(
      (t) => t.tab == DesktopTab.dentalReferrals,
    );
    final revenueCard =
        on('revenue') && ref.watch(clinicCanProvider(ClinicPermission.revenue));
    // The plan is the clinic owner's; the team doesn't see or upgrade it.
    final clinicAccess = ref.watch(clinicAccessProvider).value;
    final planInfo = clinicAccess == null || clinicAccess.isOwner
        ? ref.watch(subscriptionInfoProvider).value
        : null;

    // Revenue opens in place of More's list (Back returns).
    return _RevenueInPlace(
      open: revenueOpen,
      onClose: () => showRevenue(false),
      more: (cardKey) => [
        MobileHeader(
          title: 'More',
          trailing: MobileCircleButton(
            icon: CruIcons.settings,
            semanticLabel: 'Settings',
            onPressed: () => pushMobile(
              context,
              const MobileHostPage(
                backLabel: 'More',
                wash: TileTone.story,
                child: _MobileSettingsList(),
              ),
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        if (revenueCard) ...[
          // As wide as a card on Revenue's strip, so it glides
          // straight into place.
          _RevenueSlot(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MobileMetrics.gutter,
              ),
              child: MobileWaveCard(
                key: cardKey,
                child: MobileRevenueCard(onTap: () => showRevenue(true)),
              ),
            ),
          ),
          const SizedBox(height: CruSpace.s16),
        ],
        // Nothing until the plan has loaded, so no wrong text flashes.
        if (planInfo != null) ...[
          PlanUpgradeCard(
            info: planInfo,
            onOpen: () => pushMobile(context, const SubscriptionBillingPage()),
          ),
          const SizedBox(height: CruSpace.s16),
        ],
        // One section for every place: the clinic's own and the specialty's.
        _MoreGrid(
          title: 'Clinical',
          tiles: [
            tile(
              'Inventory',
              CruIcons.box,
              toneOfTab(DesktopTab.inventory),
              () => on('inventory')
                  ? _open(context, DesktopTab.inventory)
                  : _locked(context, 'Inventory'),
            ),
            tile(
              'Invoices',
              CruIcons.fileText,
              TileTone.treat,
              () => on('revenue')
                  ? openMobileInvoices(context, backLabel: 'More')
                  : _locked(context, 'Invoices'),
            ),
            tile(
              'Campaigns',
              CruIcons.megaphone,
              toneOfTab(DesktopTab.campaigns),
              () => on('campaigns')
                  ? _open(context, DesktopTab.campaigns)
                  : _locked(context, 'Campaigns'),
            ),
            for (final t in specialty)
              // Referrals (sent) and referrers (who send) are one page.
              if (!(t.tab == DesktopTab.referrers && bothReferrals))
                tile(
                  bothReferrals && t.tab == DesktopTab.dentalReferrals
                      ? 'Consults'
                      : t.label,
                  _iconFor(t.tab),
                  toneOfTab(t.tab),
                  () => bothReferrals && t.tab == DesktopTab.dentalReferrals
                      ? pushMobile(
                          context,
                          const MobileHostPage(
                            backLabel: 'More',
                            child: _PageHub(
                              title: 'Consults',
                              pages: [
                                ('Referrals', ReferralsScreen()),
                                ('Referrers', ReferrersScreen()),
                              ],
                            ),
                          ),
                        )
                      : _open(context, t.tab),
                ),
          ],
        ),
      ],
    );
  }
}

/// A heading on the page with its places laid out two to a row, like
/// Explore in YouTube Music.
class _MoreGrid extends StatelessWidget {
  const _MoreGrid({required this.title, required this.tiles});

  final String title;
  final List<Widget> tiles;

  /// Section titles, a touch larger than a card heading.
  static final _titleStyle = MobileType.groupLabel.copyWith(
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w600,
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: CruSpace.s12),
            child: Text(title, style: _titleStyle.tint(mobileInk(context))),
          ),
          for (var i = 0; i < tiles.length; i += 2) ...[
            if (i > 0) const SizedBox(height: CruSpace.s12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: tiles[i]),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: i + 1 < tiles.length
                        ? tiles[i + 1]
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One place in More: its icon over its name, in a card.
class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.label,
    required this.icon,
    required this.tone,
    required this.onTap,
  });

  final String label;
  final CruIconData icon;
  final TileTone tone;
  final VoidCallback onTap;

  /// A modest icon tile with a light glyph: the label is what you read.
  static const double _iconTile = 40;

  /// Content height of a one-line tile, so the box keeps its size.
  static const double _minContent = 72;

  static final _labelStyle = MobileType.row.copyWith(
    fontSize: 16,
    height: 21 / 16,
    fontWeight: FontWeight.w500,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MobileCard(
      onTap: onTap,
      padding: const EdgeInsets.all(CruSpace.s16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _minContent),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            ToneTile(icon: icon, tone: tone, size: _iconTile),
            const SizedBox(height: CruSpace.s8),
            // Two lines at most; the box (and its row-mate) grows with
            // larger system text instead of clipping.
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _labelStyle.tint(c.label),
            ),
          ],
        ),
      ),
    );
  }
}

/// More's list and Revenue, one in place of the other. The revenue card
/// stays on screen and glides between its two places while the page it is
/// joining ripples in around it (see MobileWave); the page it leaves goes
/// at once.
class _RevenueInPlace extends StatefulWidget {
  const _RevenueInPlace({
    required this.open,
    required this.onClose,
    required this.more,
  });

  final bool open;
  final VoidCallback onClose;

  /// More's list, with [cardKey] on the revenue card (if shown).
  final List<Widget> Function(GlobalKey cardKey) more;

  @override
  State<_RevenueInPlace> createState() => _RevenueInPlaceState();
}

class _RevenueInPlaceState extends State<_RevenueInPlace>
    with SingleTickerProviderStateMixin {
  final _moreCard = GlobalKey();
  final _revenueCard = GlobalKey();
  final _revenueScroll = ScrollController();
  late final AnimationController _t =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1000),
        value: 1,
      )..addStatusListener((status) {
        // The page that left goes offstage once the waves end.
        if (status == AnimationStatus.completed && mounted) setState(() {});
      });
  late bool _showing = widget.open;
  Rect? _from;

  @override
  void didUpdateWidget(_RevenueInPlace old) {
    super.didUpdateWidget(old);
    if (widget.open == _showing) return;
    final open = widget.open;
    _from = mobileGlobalRect(_showing ? _revenueCard : _moreCard);
    _showing = open;
    if (MediaQuery.disableAnimationsOf(context)) {
      _t.value = 1;
    } else {
      _t.forward(from: 0);
    }
    // Revenue opens at its top next time.
    if (!open) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_revenueScroll.hasClients) _revenueScroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _revenueScroll.dispose();
    super.dispose();
  }

  Widget _layer({required bool revenue, required Widget child}) {
    final on = _showing == revenue;
    final leaving = !on && _t.isAnimating;
    return Offstage(
      offstage: !on && !leaving,
      child: IgnorePointer(
        ignoring: leaving,
        child: TickerMode(
          enabled: on || leaving,
          child: MobileWave(
            t: on || leaving ? _t : kAlwaysCompleteAnimation,
            leaving: leaving,
            from: on ? _from : null,
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final more = widget.more(_moreCard);
    final card = more.indexWhere((w) => w is _RevenueSlot);
    return Stack(
      fit: StackFit.expand,
      children: [
        _layer(
          revenue: false,
          child: ListView(
            padding: EdgeInsets.only(bottom: MobileMetrics.bottom(context)),
            children: mobileWaveChildren(more, origin: card < 0 ? 0 : card),
          ),
        ),
        _layer(
          revenue: true,
          child: MobileRevenueScreen(
            onBack: widget.onClose,
            scrollController: _revenueScroll,
            cardKey: _revenueCard,
          ),
        ),
      ],
    );
  }
}

/// Auto / Day / Evening in one row, applied at once.
class _AppearanceRow extends ConsumerWidget {
  const _AppearanceRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      SettingsChoice<AppearanceMode>(
        title: 'Look',
        icon: context.cru.isEvening ? CruIcons.moon : CruIcons.sun,
        tone: TileTone.opinion,
        values: AppearanceMode.values,
        labelOf: (m) => m.label,
        selected: ref.watch(appearanceModeProvider),
        onChanged: ref.read(appearanceModeProvider.notifier).select,
      );
}

/// Low-end mode: the switch shows what is in effect; flipping it stores an
/// explicit On or Off (without a stored choice, the phone decides).
class _LowEndRow extends StatelessWidget {
  const _LowEndRow();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([LowEndMode.enabled, LowEndMode.mode]),
    builder: (context, _) {
      final on = LowEndMode.enabled.value;
      final auto = on && LowEndMode.mode.value == null;
      return SettingsRow(
        icon: const CruIconData.glyph(PhosphorIconsRegular.lightning),
        tone: TileTone.nerves,
        title: 'Low-end mode',
        detail: auto
            ? 'On automatically for this phone'
            : 'Fewer animations, less memory',
        on: on,
        onTap: () => LowEndMode.setMode(on ? 'off' : 'on'),
      );
    },
  );
}

/// Every shortcut the phone has, in one place.
Future<void> showMobileGestureGuide(BuildContext context) =>
    showMobileActionSheet(
      context,
      title: 'Shortcuts on the phone',
      subtitle: 'Everything also works with plain taps.',
      actions: [
        MobileSheetAction(
          label: 'Swipe left or right',
          detail: 'Move between Home, Schedule, Patients, Tasks, More',
          icon: CruIcons.importExport,
          tone: MobileTone.blue,
          onTap: () {},
        ),
        MobileSheetAction(
          label: 'Drag along the tab bar',
          detail: 'Slide your thumb to any tab',
          icon: CruIcons.dashboard,
          tone: MobileTone.blue,
          onTap: () {},
        ),
        MobileSheetAction(
          label: 'Swipe a Schedule row right',
          detail: "Today's next step: check in, call in, done",
          icon: CruIcons.userCheck,
          tone: MobileTone.amber,
          onTap: () {},
        ),
        MobileSheetAction(
          label: 'Hold any person',
          detail: 'Call, WhatsApp, book, pay, reschedule',
          icon: CruIcons.more,
          tone: MobileTone.green,
          onTap: () {},
        ),
        MobileSheetAction(
          label: 'Tap the black pill at the top',
          detail: "Who's next and the live queue",
          icon: CruIcons.mic,
          tone: MobileTone.violet,
          onTap: () {},
        ),
      ],
    );

/// "Take a tour": the walk-around, the voice tour, or the shortcuts list.
void _showTourChooser(BuildContext context, WidgetRef ref) {
  void start(TutorialTour tour) {
    // Back to the tabs; the tour starts from Home.
    Navigator.of(context, rootNavigator: true).pop();
    ref
        .read(tutorialControllerProvider.notifier)
        .requestReplay(TutorialPlatform.mobile, tour: tour);
  }

  showMobileActionSheet(
    context,
    title: 'Take a tour',
    subtitle: 'Pick one. Each takes about a minute.',
    actions: [
      MobileSheetAction(
        label: 'Walk around the app',
        detail: 'Home, Curo, Schedule, Patients and the gestures',
        icon: const CruIconData.glyph(PhosphorIconsRegular.compass),
        tone: MobileTone.blue,
        onTap: () => start(TutorialTour.app),
      ),
      MobileSheetAction(
        label: 'Voice',
        detail: 'Talk to CruDoc to add patients and book visits',
        icon: CruIcons.mic,
        tone: MobileTone.violet,
        onTap: () => start(TutorialTour.voice),
      ),
      MobileSheetAction(
        label: 'Shortcuts',
        detail: 'Every swipe and hold, on one page',
        icon: const CruIconData.glyph(PhosphorIconsRegular.handPointing),
        tone: MobileTone.slate,
        onTap: () => showMobileGestureGuide(context),
      ),
    ],
  );
}

/// Settings on the phone: the sections as a list, each on its own page.
class _MobileSettingsList extends ConsumerWidget {
  const _MobileSettingsList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final access = ref.watch(clinicAccessProvider).value;
    final canEditClinic =
        access == null || access.can(ClinicPermission.settings);
    final isDoctor = access == null || access.kind == MemberKind.doctor;
    final user = ref.watch(authStateProvider).value;
    final name = DoctorProfileHelper.formatDoctorName(
      user,
      ref.watch(doctorProfileProvider).value,
    );
    final specialty = ref.watch(activeDoctorSpecialtyProvider).value?.label;

    Widget? section(SettingsSection s) => !showSettingsSection(ref, s)
        ? null
        : SettingsRow(
            icon: s.icon,
            tone: s.tone,
            title: s.label,
            chevron: true,
            onTap: () => openMobileSettings(context, ref, s),
          );
    Widget group(String? title, List<Widget?> rows) {
      final shown = rows.nonNulls.toList();
      return shown.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s24),
              child: SettingsGroup(title: title, children: shown),
            );
    }

    final calendar = CalendarSync.supported
        ? ref.watch(calendarSyncSettingsProvider)
        : null;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        MobileMetrics.gutter,
        0,
        MobileMetrics.gutter,
        MobileMetrics.bottom(context),
      ),
      children: [
        Semantics(
          header: true,
          child: Text('Settings', style: CruType.largeTitle.tint(c.label)),
        ),
        const SizedBox(height: CruSpace.s16),
        Padding(
          padding: const EdgeInsets.only(bottom: CruSpace.s24),
          child: _ProfileCard(
            name: name,
            line: [
              ?specialty,
              if (user?.email case final email? when email.isNotEmpty) email,
            ].join(' · '),
            onTap: () =>
                openMobileSettings(context, ref, SettingsSection.profile),
          ),
        ),
        group('Clinic', [
          section(SettingsSection.plan),
          section(SettingsSection.onlinePayments),
          section(SettingsSection.receiveMoney),
          section(SettingsSection.workingHours),
          section(SettingsSection.team),
          section(SettingsSection.myFeatures),
        ]),
        group('Patients', [
          section(SettingsSection.dental),
          section(SettingsSection.radiology),
          section(SettingsSection.noteHeadings),
          if (isDoctor || canEditClinic)
            SettingsRow(
              icon: CruIcons.fileText,
              tone: TileTone.nerves,
              title: 'Default templates',
              chevron: true,
              onTap: () => pushMobile(
                context,
                const MobileHostPage(
                  backLabel: 'Settings',
                  wash: TileTone.nerves,
                  child: _DefaultTemplatesSettingsPage(),
                ),
              ),
            ),
          section(SettingsSection.reminders),
          section(SettingsSection.importExport),
        ]),
        group('AI and accounts', [
          section(SettingsSection.aiAssistance),
          section(SettingsSection.callForwarding),
          if (calendar != null)
            SettingsRow(
              icon: CruIcons.calendar,
              tone: TileTone.safety,
              title: 'Calendar',
              value: calendar.connected
                  ? calendar.calendarName
                  : 'Not connected',
              chevron: true,
              onTap: () => ConnectCalendarSheet.show(context),
            ),
          section(SettingsSection.accounts),
        ]),
        group('This phone', [
          const _AppearanceRow(),
          const _LowEndRow(),
          section(SettingsSection.storage),
        ]),
        const _PlantGroup(),
        group('Help', [
          SettingsRow(
            icon: const CruIconData.glyph(PhosphorIconsRegular.compass),
            tone: TileTone.range,
            title: 'Take a tour',
            chevron: true,
            onTap: () => _showTourChooser(context, ref),
          ),
          SettingsRow(
            icon: CruIcons.megaphone,
            tone: TileTone.safety,
            title: 'Report a bug or send feedback',
            chevron: true,
            onTap: () => showFeedbackDialog(context),
          ),
          section(SettingsSection.about),
        ]),
        group(null, [
          SettingsRow(
            icon: CruIcons.logout,
            tone: TileTone.tests,
            title: 'Sign out',
            onTap: () async {
              try {
                await AuthService().signOut();
              } catch (_) {}
              if (context.mounted) context.go('/auth');
            },
          ),
          SettingsRow(
            icon: const CruIconData.glyph(PhosphorIconsRegular.trash),
            tone: TileTone.allergy,
            title: 'Delete account',
            titleColor: c.redText,
            onTap: () async {
              final deleted = await showDeleteAccountDialog(context, ref);
              if (deleted && context.mounted) {
                context.go('/auth');
              }
            },
          ),
        ]),
        const Center(child: LegalLinksRow()),
        const SizedBox(height: CruSpace.s24),
      ],
    );
  }
}

/// Who is signed in, at the top of Settings; opens Profile.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.name,
    required this.line,
    required this.onTap,
  });

  final String name;
  final String line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: 'Profile, $name',
      builder: (context, _) => CruCard(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Row(
          children: [
            MobileAvatar(name: name, size: 52),
            const SizedBox(width: CruSpace.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.title2.tint(c.label),
                  ),
                  if (line.isNotEmpty) ...[
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CruType.text.tint(c.label2),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: CruSpace.s8),
            CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
          ],
        ),
      ),
    );
  }
}

/// The money plant on Home: what it looks like and what was dealt to this
/// phone.
class _PlantGroup extends ConsumerWidget {
  const _PlantGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final plant = ref.watch(moneyPlantProvider).value?.checkedAt(now);
    if (plant == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s24),
      child: SettingsGroup(
        title: 'Your bowl plant',
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s12,
              CruSpace.s8,
              CruSpace.s12,
              CruSpace.s12,
            ),
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(CruRadius.control),
              child: DeskPlantPicture(plant: plant, now: now),
            ),
          ),
          SettingsRow(title: 'Plant', value: plant.variety.label),
          SettingsRow(title: 'Rarity', value: plant.variety.rarity.label),
          SettingsRow(title: 'Growth', value: plant.conditionAt(now).label),
          SettingsRow(title: 'Bowl', value: PlantBed.of(plant.seed).label),
          SettingsRow(title: 'Cup', value: '${CatCup.of(plant.seed).name} cat'),
          if (plant.fish) _FishRow(FishLook.of(plant.seed)),
          SettingsRow(
            title: 'See every kind',
            chevron: true,
            onTap: () => pushMobile(
              context,
              MobileHostPage(
                backLabel: 'Settings',
                child: PlantCollectionPage(plant: plant),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Few people get a fish, so it is written in gold.
class _FishRow extends StatelessWidget {
  const _FishRow(this.look);

  final FishLook look;

  @override
  Widget build(BuildContext context) {
    final style = MobileType.row.copyWith(fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s14,
      ),
      child: GoldShine(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Fish', style: style),
            Text(look.label, style: style),
          ],
        ),
      ),
    );
  }
}

/// Phone Settings page for choosing default document templates.
class _DefaultTemplatesSettingsPage extends StatelessWidget {
  const _DefaultTemplatesSettingsPage();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SingleChildScrollView(
      padding: CruSpace.mainPaddingPhone,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Default templates',
              style: CruType.largeTitle.copyWith(fontSize: 28).tint(c.label),
            ),
          ),
          const SizedBox(height: CruSpace.s16),
          const DefaultTemplatesCard(titled: false),
          const SizedBox(height: CruSpace.s24),
          const Center(child: LegalLinksRow()),
          const SizedBox(height: CruSpace.s16),
        ],
      ),
    );
  }
}

/// Marks the revenue card's place in More's list.
class _RevenueSlot extends StatelessWidget {
  const _RevenueSlot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Several pages on one, with a segmented control on top: referrals
/// sent out and the people who refer patients in.
class _PageHub extends StatefulWidget {
  const _PageHub({required this.title, required this.pages});

  /// The one heading over every page.
  final String title;

  /// (label, page), in order.
  final List<(String, Widget)> pages;

  @override
  State<_PageHub> createState() => _PageHubState();
}

class _PageHubState extends State<_PageHub> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    // One pinned title and switch; each page's own screen header shows only
    // its subtitle (faded in place) and buttons while the pages slide.
    final switcher = Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s4),
      child: MobileSegmented<int>(
        values: [for (var i = 0; i < widget.pages.length; i++) i],
        label: (i) => widget.pages[i].$1,
        selected: _tab,
        onChanged: (i) => setState(() => _tab = i),
      ),
    );
    return SwipePages<int>(
      values: [for (var i = 0; i < widget.pages.length; i++) i],
      value: _tab,
      keepAlive: true,
      onChanged: (i) => setState(() => _tab = i),
      builder: (context, i) => PageTabsScope(
        title: widget.title,
        tabs: switcher,
        child: widget.pages[i].$2,
      ),
    );
  }
}

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_records.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/oralmed_history.dart';
import 'package:doctor_management_app/features/files/presentation/patient_files_card.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_nav_bar.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_top_bar.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/payments_block.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visit_session_dialog.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visits_card.dart';
import 'package:doctor_management_app/features/reports/presentation/certificate_dialog.dart';
import 'package:doctor_management_app/features/reports/presentation/medical_report_generation_sheet.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/scribe/presentation/prescription_generation_sheet.dart';
import 'package:doctor_management_app/features/therapy/presentation/exercise_library_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_icons.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_photos_dialog.dart';
import 'package:doctor_management_app/features/therapy/presentation/progress_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/rom_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/special_tests_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/goals_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/first_assessment_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/hep_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/modality_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/neuro_screen_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/body_chart_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/opinion_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/outcome_scales_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_photos_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/progress_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/rom_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/screening_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/sessions_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/special_tests_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/swipe_pages.dart';

enum PhysioTab {
  assess('Assess'),
  progress('Progress'),
  treat('Treat'),
  records('Records'),
  wrapUp('Wrap-up');

  const PhysioTab(this.label);
  final String label;
}

enum _PhonePhysioTab {
  chart('Chart'),
  plan('Plan'),
  records('Records'),
  wrapUp('Wrap-up');

  const _PhonePhysioTab(this.label);
  final String label;

  static _PhonePhysioTab fromPhysioTab(PhysioTab tab) => switch (tab) {
    PhysioTab.assess => chart,
    PhysioTab.treat => plan,
    PhysioTab.records => records,
    PhysioTab.progress || PhysioTab.wrapUp => wrapUp,
  };
}

/// Opens [patient]'s Physio workspace on [tab].
Future<void> openPhysio(
  BuildContext context,
  Patient patient, {
  PhysioTab tab = PhysioTab.assess,
}) => Navigator.of(context, rootNavigator: true).push<void>(
  MaterialPageRoute(
    builder: (_) => Theme(
      data: Theme.of(context),
      child: PhysioScreen(patient: patient, initialTab: tab),
    ),
  ),
);

/// Full-screen physiotherapy workspace (Assess, Progress, Treat, Records,
/// Wrap-up),
/// usable from any specialty with clinical view access.
class PhysioScreen extends ConsumerStatefulWidget {
  const PhysioScreen({
    super.key,
    required this.patient,
    this.initialTab = PhysioTab.assess,
    this.embedded = false,
    this.picker,
  });

  final Patient patient;
  final PhysioTab initialTab;

  /// Inside the sidebar's Physio page: no Scaffold or padding of its own.
  final bool embedded;

  /// The patient search beside the title (the sidebar page), in place of
  /// back.
  final Widget? picker;

  @override
  ConsumerState<PhysioScreen> createState() => _PhysioScreenState();
}

class _PhysioScreenState extends ConsumerState<PhysioScreen> {
  late PhysioTab _tab = widget.initialTab;
  late _PhonePhysioTab _phoneTab = _PhonePhysioTab.fromPhysioTab(
    widget.initialTab,
  );

  void _go(PhysioTab tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
  }

  void _goPhone(_PhonePhysioTab tab) {
    if (_phoneTab == tab) return;
    setState(() => _phoneTab = tab);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final phone = !usesDesktopLayout(context);
    final summary = ref.watch(patientSummaryProvider(widget.patient.id)).value;
    final p = summary?.patient ?? widget.patient;
    final now = ref.watch(dashboardNowProvider);

    final clinical = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalView),
    );
    final canBook = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final canBill = ref.watch(clinicCanProvider(ClinicPermission.billing));
    final showImaging = ref.watch(hasDentalRadiologyProvider);
    final specialty = ref.watch(activeDoctorSpecialtyProvider).value?.type;
    final isDentist = clinical && ref.watch(isDentistProvider);
    final isHomeopath = clinical && specialty == DoctorSpecialtyType.homeopathy;

    final caseSheet = isHomeopath
        ? ref.watch(homeopathyCaseSheetProvider(p.id)).value
        : null;
    final omHistory = isDentist
        ? omHistoryOf(
            ref
                    .watch(
                      patientRecordsProvider((
                        patientId: p.id,
                        kind: RecKind.omHistory,
                      )),
                    )
                    .value ??
                const [],
          )
        : null;
    final allergies = KnownAllergies.parse(
      isHomeopath
          ? caseSheet?.medicalHistory.allergies
          // Whoever asked: the dentist's history, else the physio's check.
          : (isDentist ? omAllergyText(omHistory) : null) ??
                watchHealthCheck(ref, p).allergyText,
    );

    final allergyPill = allergies == null
        ? null
        : allergies.none
        ? const CruInfoPill(
            text: 'No known allergies',
            icon: CruIcons.check,
            tone: CruInfoPillTone.outlined,
          )
        : CruInfoPill(
            text: 'Allergic to ${allergies.text}',
            icon: CruIcons.warning,
            tone: CruInfoPillTone.allergy,
          );

    final restLabel = widget.picker == null ? 'Back' : 'Patients';
    void restBack() {
      if (widget.picker == null) {
        Navigator.of(context).maybePop();
      } else {
        ref.read(shellNavigatorProvider)?.call(DesktopTab.patients);
      }
    }

    final backLink = DetailsBackLink(label: restLabel, onBack: restBack);

    final Widget topRow;
    if (phone) {
      final phoneMenu = ChartPhoneMenu(
        items: [
          (
            label: 'Health check',
            onPressed: () => showHealthCheck(context, ref, p),
          ),
          (
            label: 'Red & yellow flags',
            onPressed: () => showScreeningSheet(context, ref, p),
          ),
          if (widget.picker != null)
            (
              label: 'Switch patient',
              onPressed: () =>
                  showChartSwitchPatientSheet(context, widget.picker!),
            ),
        ],
      );
      topRow = ChartPhoneHeader(
        onBack: restBack,
        patient: p,
        allergic: allergies != null && !allergies.none,
        menu: phoneMenu,
        pills: [?allergyPill],
      );
    } else {
      topRow = Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                backLink,
                // Physios call it what dentists call theirs.
                ref.watch(isPhysiotherapyProvider)
                    ? chartingTitle(context)
                    : physioTitle(context),
                const SizedBox(height: CruSpace.s2),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: p.fullName,
                        style: CruType.text.w600.tint(c.label),
                      ),
                      TextSpan(
                        text: '  ·  ${PatientFormat.ageSexLong(p)}',
                        style: CruType.text.tabular.tint(c.label2),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (allergyPill != null) ...[
                  const SizedBox(width: CruSpace.s20),
                  Flexible(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: allergyPill,
                    ),
                  ),
                ],
                if (widget.picker != null) ...[
                  const SizedBox(width: CruSpace.s12),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 300),
                      child: widget.picker,
                    ),
                  ),
                ],
                const SizedBox(width: CruSpace.s10),
                ChartRecallChip(patient: p),
              ],
            ),
          ),
        ],
      );
    }

    final switcher = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: CruSegmentedControl<PhysioTab>(
        semanticLabel: 'Physio',
        segments: [for (final t in PhysioTab.values) CruSegment(t, t.label)],
        selected: _tab,
        onChanged: _go,
      ),
    );

    final phoneBottomInset = phone ? MobileMetrics.bottom(context) : 0.0;
    final fullBleedPhone = phone && !widget.embedded;
    final stripInset = fullBleedPhone ? CruSpace.s16 : 0.0;
    Widget phonePad(Widget child) => fullBleedPhone
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
            child: child,
          )
        : child;
    Widget scroll(Widget child) => SingleChildScrollView(
      padding: EdgeInsets.only(bottom: phoneBottomInset),
      child: child,
    );

    DoctorLetterheadConfig letterhead() =>
        DoctorLetterheadConfig.fromProfileData(
          ref.read(doctorProfileProvider).value,
          FirebaseAuth.instance.currentUser,
        );
    void sheet(Widget child) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => child,
    );
    void newVisit() => PatientActions.newVisit(context, ref, p);

    final content = LayoutBuilder(
      builder: (context, box) {
        final wide = !phone && box.maxWidth >= CruBreakpoint.detailsTwoColumn;

        final recordTiles = [
          ActionTile(
            'Photos',
            RecIcons.camera,
            'Posture and movement photos.',
            () => showDialog<void>(
              context: context,
              builder: (_) => PhysioPhotosDialog(patient: p),
            ),
          ).asRecord(),
          ActionTile(
            'ROM',
            CruIcons.queue,
            'Joint range and muscle grades.',
            () => pickRomRegion(context, p),
          ).asRecord(),
          ActionTile(
            'Neuro',
            CruIcons.scan,
            'Power, sensation and reflexes.',
            () => pickNeuroRegion(context, ref, p),
          ).asRecord(),
          ActionTile(
            'Tests',
            CruIcons.check,
            'Orthopaedic special tests.',
            () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                builder: (_) => SpecialTestsScreen(patient: p),
              ),
            ),
          ).asRecord(),
          ActionTile(
            'Measures',
            CruIcons.arrowDown,
            'Scored outcome measures.',
            () => pickOutcomeScale(context, ref, p),
          ).asRecord(),
          ActionTile(
            'Library',
            CruIcons.search,
            'Browse exercise library.',
            () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                builder: (_) => const ExerciseLibraryScreen(),
              ),
            ),
          ).asRecord(),
          ActionTile(
            'Scan',
            CruIcons.scan,
            'Scan a paper into records or files.',
            () => startScanFlow(
              context,
              patient: p,
              clinical: true,
              inventory: false,
              revenue: false,
            ),
          ).asRecord(),
        ];

        final wrapUpTiles = [
          if (canEdit)
            ActionTile(
              'Prescription',
              CruIcons.fileText,
              'Write and print a prescription.',
              () => sheet(
                PrescriptionGenerationSheet(
                  letterheadConfig: letterhead(),
                  initialPatient: p,
                ),
              ),
            ).asRecord(),
          if (canBill)
            ActionTile(
              'Bill',
              CruIcons.rupee,
              'Bill today\'s work.',
              () => showDesktopCreateInvoiceDialog(context, initialPatient: p),
            ).asRecord(),
          if (canEdit) ...[
            ActionTile(
              'Certificate',
              RecIcons.consent,
              'Fitness or leave certificate.',
              () => showCertificateDialog(context, patient: p),
            ).asRecord(),
            ActionTile(
              'Report',
              RecIcons.form,
              'A report for the patient or another doctor.',
              () => sheet(
                MedicalReportGenerationSheet(
                  letterheadConfig: letterhead(),
                  initialPatient: p,
                ),
              ),
            ).asRecord(),
          ],
          ActionTile(
            'Progress',
            CruIcons.arrowUpRight,
            'Pain and daily function over time.',
            () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                builder: (_) => ProgressScreen(patient: p),
              ),
            ),
          ).asRecord(),
        ];

        if (phone) {
          Widget phoneWorkspace(_PhonePhysioTab t) => switch (t) {
            _PhonePhysioTab.chart => scroll(
              DetailsStack([
                phonePad(BodyChartCard(patient: p)),
                phonePad(FirstAssessmentCard(patient: p)),
                phonePad(HealthCheckCard(patient: p)),
                phonePad(ScreeningCard(patient: p)),
                phonePad(RomCard(patient: p)),
                phonePad(NeuroScreenCard(patient: p)),
                phonePad(SpecialTestsCard(patient: p)),
                phonePad(OpinionCard(patient: p)),
              ]),
            ),
            _PhonePhysioTab.plan => scroll(
              DetailsStack([
                phonePad(GoalsCard(patient: p)),
                phonePad(HepCard(patient: p)),
                phonePad(ModalityCard(patient: p)),
                phonePad(SessionsCard(patient: p)),
                phonePad(
                  PatientFilesCard(
                    patient: p,
                    showImaging: showImaging,
                    full: true,
                    visits: summary?.visits ?? const [],
                  ),
                ),
              ]),
            ),
            _PhonePhysioTab.records => scroll(
              DetailsStack([
                RecordTileStrip(
                  horizontalInset: stripInset,
                  records: recordTiles,
                ),
                if (summary != null)
                  phonePad(
                    PatientPaymentsCard(
                      summary: summary,
                      onRecordPayment: () =>
                          PatientActions.recordPayment(context, ref, summary),
                      onNewBill: canBill
                          ? () => showDesktopCreateInvoiceDialog(
                              context,
                              initialPatient: p,
                            )
                          : null,
                      showRecords: canBill,
                    ),
                  ),
                phonePad(OutcomeScalesCard(patient: p)),
                phonePad(PhysioPhotosCard(patient: p)),
              ]),
            ),
            _PhonePhysioTab.wrapUp => scroll(
              DetailsStack([
                if (summary != null)
                  phonePad(
                    VisitsList(
                      summary: summary,
                      now: now,
                      showClinical: true,
                      title: 'Visits',
                      onNew: canBook ? newVisit : null,
                      showFilter: false,
                      onOpen: (v) =>
                          showVisitSessionDialog(context, visit: v, patient: p),
                    ),
                  ),
                RecordTileStrip(
                  horizontalInset: stripInset,
                  records: wrapUpTiles,
                ),
                phonePad(ProgressCard(patient: p)),
              ]),
            ),
          };

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The header bar runs edge to edge.
              topRow,
              const SizedBox(height: CruSpace.s12),
              phonePad(ScreeningBanner(patient: p)),
              Expanded(
                child: SwipePages<_PhonePhysioTab>(
                  values: _PhonePhysioTab.values,
                  value: _phoneTab,
                  onChanged: _goPhone,
                  keepAlive: true,
                  builder: (context, t) => ExcludeFocus(
                    excluding: t != _phoneTab,
                    child: phoneWorkspace(t),
                  ),
                ),
              ),
            ],
          );
        }

        Widget workspace(PhysioTab t) => switch (t) {
          PhysioTab.assess => scroll(
            DetailsColumns(
              wide: wide,
              left: [BodyChartCard(patient: p)],
              right: [
                FirstAssessmentCard(patient: p),
                HealthCheckCard(patient: p),
                ScreeningCard(patient: p),
                RomCard(patient: p),
                // Beside range and strength: whether the loss is
                // neurological, and at which level.
                NeuroScreenCard(patient: p),
                SpecialTestsCard(patient: p),
                OpinionCard(patient: p),
              ],
              narrow: [
                FirstAssessmentCard(patient: p),
                HealthCheckCard(patient: p),
                ScreeningCard(patient: p),
                BodyChartCard(patient: p),
                RomCard(patient: p),
                NeuroScreenCard(patient: p),
                SpecialTestsCard(patient: p),
                OpinionCard(patient: p),
              ],
            ),
          ),
          PhysioTab.progress => scroll(
            DetailsStack([
              GoalsCard(patient: p),
              ProgressCard(patient: p),
              OutcomeScalesCard(patient: p),
            ]),
          ),
          PhysioTab.treat => scroll(
            DetailsStack([
              HepCard(patient: p),
              ModalityCard(patient: p),
              SessionsCard(patient: p),
            ]),
          ),
          PhysioTab.records => scroll(
            DetailsStack([
              // The rest have their own cards on Assess and Progress.
              RecordIconGrid(
                records: [
                  for (final r in recordTiles)
                    if (r.label == 'Library' || r.label == 'Scan') r,
                ],
              ),
              PhysioPhotosCard(patient: p),
            ]),
          ),
          PhysioTab.wrapUp => scroll(
            DetailsStack([
              if (summary != null)
                VisitsList(
                  summary: summary,
                  now: now,
                  showClinical: true,
                  title: 'Visits',
                  onNew: canBook ? newVisit : null,
                  showFilter: false,
                  onOpen: (v) =>
                      showVisitSessionDialog(context, visit: v, patient: p),
                ),
              // Progress has its own tab here.
              RecordIconGrid(
                records: [
                  for (final r in wrapUpTiles)
                    if (r.label != 'Progress') r,
                ],
              ),
            ]),
          ),
        };

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            topRow,
            const SizedBox(height: CruSpace.s12),
            if (!phone) ...[switcher, const SizedBox(height: CruSpace.s16)],
            // Safety flags sit above the tabs' content on every tab, outside
            // the swiping area.
            ScreeningBanner(patient: p),
            Expanded(
              child: SwipePages<PhysioTab>(
                values: PhysioTab.values,
                value: _tab,
                onChanged: _go,
                keepAlive: true,
                builder: (context, t) =>
                    ExcludeFocus(excluding: t != _tab, child: workspace(t)),
              ),
            ),
          ],
        );
      },
    );

    Widget page = widget.embedded
        ? content
        : Scaffold(
            backgroundColor: c.canvas,
            body: Stack(
              children: [
                if (phone) const Positioned.fill(child: MobileBackdrop()),
                SafeArea(
                  // The phone's header bar paints under the status bar.
                  top: !phone,
                  bottom: false,
                  child: Padding(
                    padding: phone
                        ? EdgeInsets.zero
                        : const EdgeInsets.fromLTRB(
                            CruSpace.s24,
                            CruSpace.s20,
                            CruSpace.s24,
                            CruSpace.s24,
                          ),
                    child: content,
                  ),
                ),
              ],
            ),
          );

    if (phone) {
      page = Stack(
        children: [
          page,
          const MobileNavBlur(),
          Positioned(
            left: MobileMetrics.gutter,
            right: MobileMetrics.gutter,
            bottom: MobileMetrics.navBottom(context),
            child: _PhysioBottomBar(selected: _phoneTab, onSelect: _goPhone),
          ),
        ],
      );
    }

    return page;
  }
}

/// "Physio", in the page-title style every desktop page uses.
Widget physioTitle(BuildContext context, {bool phone = false}) => Semantics(
  header: true,
  child: Text(
    'Physio',
    style: (phone ? CruType.title2 : CruType.largeTitle).tint(
      context.cru.label,
    ),
  ),
);

/// The phone's floating tab bar for Physio (Chart, Plan, Records, Wrap-up).
class _PhysioBottomBar extends StatelessWidget {
  const _PhysioBottomBar({required this.selected, required this.onSelect});

  final _PhonePhysioTab selected;
  final ValueChanged<_PhonePhysioTab> onSelect;

  static const _items = [
    MobileNavItem('Chart', PhysioIcons.physio),
    MobileNavItem('Plan', DentalIcons.plan),
    MobileNavItem('Records', CruIcons.fileText),
    MobileNavItem('Wrap-up', CruIcons.check),
  ];

  @override
  Widget build(BuildContext context) => MobileNavBar.selection(
    showLabels: true,
    items: _items,
    selected: _PhonePhysioTab.values
        .indexOf(selected)
        .clamp(0, _items.length - 1),
    onSelect: (i) => onSelect(_PhonePhysioTab.values[i]),
  );
}

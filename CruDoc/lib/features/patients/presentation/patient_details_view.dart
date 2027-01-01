import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as pkg_path;
import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_actions.dart';
import 'package:doctor_management_app/core/services/access_audit_service.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/file_types.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/progressive_picture.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/oralmed_history.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';

import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/skeleton.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/homeopathy_case_taking_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/homeopathy_patient_details_screen.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/glance_row.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_top_bar.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/identity_header.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_form.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/chart_dock.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/patient_pinned_bar.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/poster_hero.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_records.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/medical_history_card.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/patient_note_tab.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart'
    show PhysioRoundButton, PhysioTile, PhysioTone;
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';
import 'package:doctor_management_app/shared/widgets/morph_tag.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/payments_block.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/session_history_card.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visit_session_dialog.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visits_card.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/assigned_doctors_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_icons.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_page.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/untreated_list.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/screening_card.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_page.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/swipe_pages.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/files/presentation/patient_files_card.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/scribe/presentation/prescription_generation_sheet.dart';
import 'package:doctor_management_app/features/reports/presentation/medical_report_generation_sheet.dart';
import 'package:doctor_management_app/features/reports/presentation/certificate_dialog.dart';

/// Main-area padding for Patient details (the dashboard's, 24 on top).
final EdgeInsets _padding = CruSpace.mainPadding.copyWith(top: CruSpace.s24);

/// Phones: even 16 px sides (the desktop's padding is lopsided for the
/// sidebar), 8 on top under the safe area.
const EdgeInsets _phonePadding = EdgeInsets.fromLTRB(16, 8, 16, 32);

/// Narrower than this, Patient details uses [_phonePadding].
const double _phoneWidth = PatientDetailsHeader.phoneBelow;

/// Patient details content (no Scaffold): a pinned header (the patient
/// and their actions, with the Overview / Clinical switch) over those two
/// pages. Overview's Visits, Files and Payments cards open sub-screens.
///
/// Every visit number comes from `patientSummaryProvider`, the same
/// summary the Patients list and preview pane read.
class PatientDetailsView extends ConsumerWidget {
  const PatientDetailsView({
    super.key,
    required this.patientId,
    required this.onBack,
  });

  final String patientId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Deduplicated by the service, so rebuilds don't add log entries.
    AccessAuditService.instance.patientViewed(patientId);
    final summary = ref.watch(patientSummaryProvider(patientId));
    return summary.when(
      loading: () => SafeArea(child: _DetailsSkeleton(onBack: onBack)),
      error: (_, _) => _Missing(
        onBack: onBack,
        message: "This patient couldn't be loaded. Try again in a moment.",
      ),
      data: (s) => s == null
          ? _Missing(
              onBack: onBack,
              message: "This patient isn't in your records any more.",
            )
          : _DetailsBody(summary: s, onBack: onBack),
    );
  }
}

/// Patient details as a pushed route (canvas background). Follows Day /
/// Evening like the shell: routes sit under the app's Day theme otherwise.
class PatientDetailsScreen extends ConsumerWidget {
  const PatientDetailsScreen({super.key, required this.patientId});

  final String patientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Theme(
      data: CruTheme.of(ref.watch(resolvedAppearanceProvider)),
      child: Builder(
        builder: (context) {
          final phone = MediaQuery.sizeOf(context).width < _phoneWidth;
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                // Phones: the same background as the main screens.
                if (phone &&
                    context
                            .findAncestorWidgetOfExactType<
                              MobileBackdropPage
                            >() ==
                        null)
                  const Positioned.fill(child: MobileBackdrop()),
                SafeArea(
                  // Phone: the poster runs under the status bar, and the
                  // floating action bar handles the bottom inset itself.
                  top: !phone,
                  bottom: !phone,
                  child: PatientDetailsView(
                    patientId: patientId,
                    onBack: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The pages the header's switch moves between (they slide sideways).
enum _Tab {
  overview('Overview'),
  clinical('Clinical');

  const _Tab(this.label);
  final String label;
}

/// Patient details' sub-screens, each opened from its Overview card.
enum _Sub {
  visits('Visits'),
  files('Files'),
  payments('Payments');

  const _Sub(this.label);
  final String label;
}

class _DetailsBody extends ConsumerStatefulWidget {
  const _DetailsBody({required this.summary, required this.onBack});

  final PatientSummary summary;
  final VoidCallback onBack;

  @override
  ConsumerState<_DetailsBody> createState() => _DetailsBodyState();
}

/// Overview and Clinical are pages under the header's switch. A
/// sub-screen (Visits, Files, Payments) opens as the same box: its card
/// grows on all four sides to the area under the header while the card's
/// contents fade out and the sub-screen (scaled with the box) fades in.
/// Back folds it into the card again. Elements both show (visit and file
/// rows, the title) move from the card's place to the sub-screen's
/// instead of fading ([MorphTag]). See design/motion-transitions.md.
class _DetailsBodyState extends ConsumerState<_DetailsBody>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(vsync: this);
  late final CurvedAnimation _t = CurvedAnimation(
    parent: _morph,
    curve: CruMotion.curve,
    reverseCurve: CruMotion.curve.flipped,
  );

  /// The area under the header, which the sub-screens fill.
  final GlobalKey _area = GlobalKey();
  final Map<_Sub, GlobalKey> _cards = {
    for (final s in _Sub.values) s: GlobalKey(debugLabel: '${s.name} card'),
  };

  /// Phone: the Overview page's scroll, and how much of the pinned bar's
  /// mini identity shows (0 to 1) once the poster's name scrolls under it.
  final ScrollController _overviewScroll = ScrollController();
  final ValueNotifier<double> _identity = ValueNotifier<double>(0);
  final GlobalKey _posterKey = GlobalKey(debugLabel: 'poster hero');
  final _photoSection = GlobalKey<_PatientPosterSectionState>();

  /// The poster's picture, for the glow behind the pinned bar.
  final ValueNotifier<ImageProvider?> _photo = ValueNotifier(null);

  _Tab _tab = _Tab.overview;
  _Sub? _open;

  /// The card's rectangle in [_area] when it opened.
  Rect? _from;

  /// Elements both the card and its sub-screen show, and their trips.
  final MorphRegistry _registry = MorphRegistry();
  List<MorphFlight> _flights = const [];

  /// The open sub-screen's root, as it lies at rest.
  final GlobalKey _page = GlobalKey(debugLabel: 'sub-screen');

  @override
  void initState() {
    super.initState();
    _overviewScroll.addListener(_onOverviewScroll);
    // Open, settled, folding, closed: what is hidden and what flies.
    _morph.addStatusListener((_) {
      if (mounted) setState(() {});
    });
  }

  void _onOverviewScroll() {
    if (!_overviewScroll.hasClients) return;
    final px = _overviewScroll.positions.last.pixels;
    final box = _posterKey.currentContext?.findRenderObject();
    final h = box is RenderBox && box.hasSize ? box.size.height : 360.0;
    final start = (h - 168).clamp(80.0, 440.0);
    _identity.value = ((px - start) / 40).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _overviewScroll.removeListener(_onOverviewScroll);
    _overviewScroll.dispose();
    _identity.dispose();
    _photo.dispose();
    _t.dispose();
    _morph.dispose();
    super.dispose();
  }

  Rect? _cardRect(_Sub sub) {
    final card = _cards[sub]!.currentContext?.findRenderObject();
    final area = _area.currentContext?.findRenderObject();
    if (card is! RenderBox || area is! RenderBox || !card.hasSize) return null;
    return card.localToGlobal(Offset.zero, ancestor: area) & card.size;
  }

  /// Where each shared element is in the card and in the sub-screen.
  List<MorphFlight> _measure(_Sub sub) {
    final card = _cards[sub]!.currentContext?.findRenderObject();
    final page = _page.currentContext?.findRenderObject();
    final area = _area.currentContext?.findRenderObject();
    final from = _from;
    if (card is! RenderBox ||
        page is! RenderBox ||
        area is! RenderBox ||
        from == null) {
      return const [];
    }
    return measureMorphFlights(
      registry: _registry,
      group: sub.name,
      sourceRoot: card,
      sourceOrigin: from.topLeft,
      destinationRoot: page,
      area: Offset.zero & area.size,
    );
  }

  void _openSub(_Sub sub) {
    if (_open != null) return;
    setState(() {
      _open = sub;
      _from = _cardRect(sub);
      _flights = const [];
    });
    // The sub-screen is laid out (unseen) first, so its elements can be
    // measured before anything moves.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _open != sub) return;
      setState(() => _flights = _measure(sub));
      _morph.duration = CruMotion.of(context);
      _morph.forward(from: 0);
    });
  }

  Future<void> _close() async {
    final sub = _open;
    if (sub == null || _morph.status == AnimationStatus.reverse) return;
    // Overview kept its scroll, so the card is where it was; the
    // sub-screen may have scrolled, so measure again.
    _from = _cardRect(sub) ?? _from;
    setState(() => _flights = _measure(sub));
    _morph.duration = CruMotion.of(context);
    await _morph.reverse();
    if (mounted) {
      setState(() {
        _open = null;
        _flights = const [];
      });
    }
  }

  /// The patient whose note is pulled up (phone).
  String? _noteOpenFor;

  /// The switch: a sub-screen open over Overview folds first.
  void _go(_Tab tab) {
    if (_open != null) _close();
    if (tab != _tab) setState(() => _tab = tab);
  }

  Widget _moveToScreen(Patient patient) {
    final id = patient.id;
    return MoveToScreenButton(
      id: 'patient:$id',
      title: 'Patient: ${patient.fullName}',
      page: (_) => PatientDetailsScreen(patientId: id),
      leave: () async {
        widget.onBack();
        return true;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final s = widget.summary;
    final p = s.patient;
    final now = ref.watch(dashboardNowProvider);
    final specialty = ref.watch(activeDoctorSpecialtyProvider).value?.type;
    // Clinical parts are for people whose role includes clinical records.
    final clinical = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalView),
    );
    final isDentist = clinical && ref.watch(isDentistProvider);
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.patientsEdit));
    final canBook = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final canClinicalEdit = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalEdit),
    );
    final canBill = ref.watch(clinicCanProvider(ClinicPermission.billing));
    final canPhysio = clinical;
    final isPhysio = clinical && ref.watch(isPhysiotherapyProvider);
    final isHomeopath = clinical && specialty == DoctorSpecialtyType.homeopathy;
    // Imaging studies show with the files: one place for everything filed
    // to the patient.
    final showImaging = ref.watch(hasDentalRadiologyProvider);
    final hasClinical = isHomeopath;
    final hasFiles = clinical || showImaging;

    // Homeopathy case sheet (homeopaths only): allergies and history.
    final caseSheet = isHomeopath
        ? ref.watch(homeopathyCaseSheetProvider(s.id)).value
        : null;
    // Dentists: allergies from the oral medicine history.
    final omHistory = isDentist
        ? omHistoryOf(
            ref
                    .watch(
                      patientRecordsProvider((
                        patientId: s.id,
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
          // One history for the clinic, whoever asked.
          : isPhysio || isDentist
          ? watchHealthCheck(ref, p, dentist: isDentist).allergyText
          : null,
    );

    void newVisit() => PatientActions.newVisit(context, ref, p);
    void edit() => PatientActions.edit(context, ref, p);
    void recordPayment() => PatientActions.recordPayment(context, ref, s);
    void newBill() =>
        showDesktopCreateInvoiceDialog(context, initialPatient: p);
    void openVisit(Visit v) =>
        showVisitSessionDialog(context, visit: v, patient: p);
    void openChart() {
      final goToTab = ref.read(shellNavigatorProvider);
      if (goToTab == null) {
        openCharting(context, p);
        return;
      }
      ref.read(chartingPatientIdProvider.notifier).state = p.id;
      goToTab(DesktopTab.charting);
    }

    void openPhysioScreen() {
      final goToTab = ref.read(shellNavigatorProvider);
      if (goToTab == null) {
        openPhysio(context, p);
        return;
      }
      ref.read(physioPatientIdProvider.notifier).state = p.id;
      goToTab(DesktopTab.physio);
    }

    // Dentists: the chart dock's records. Read here, not in the layout
    // builder: ref.watch is for build only.
    final billing = ref.watch(patientBillingProvider(s.id));
    final due = patientDueTotal(s, billing, canBill);
    final dueCount = patientDueCount(s, billing, canBill);
    final dockClusters = isDentist
        ? chartRecords(
            context,
            ref,
            p,
            go: (tab) => openCharting(context, p, tab: tab),
            onPerio: () => openCharting(context, p, tab: ChartingTab.perio),
          )
        : null;

    DoctorLetterheadConfig letterhead() =>
        DoctorLetterheadConfig.fromProfileData(
          ref.read(doctorProfileProvider).value,
          FirebaseAuth.instance.currentUser,
        );
    void sheet(Widget child) => showCruSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => child,
    );

    final menu = DetailsMoreMenu(
      patientName: p.fullName,
      floating: MediaQuery.sizeOf(context).width < _phoneWidth,
      create: [
        if (canBill)
          (label: 'New bill', icon: CruIcons.rupee, onPressed: newBill),
        if (canClinicalEdit) ...[
          (
            label: 'Prescription',
            icon: const CruIconData.glyph(PhosphorIconsRegular.prescription),
            onPressed: () => sheet(
              PrescriptionGenerationSheet(
                letterheadConfig: letterhead(),
                initialPatient: p,
              ),
            ),
          ),
          (
            label: 'Medical report',
            icon: CruIcons.fileText,
            onPressed: () => sheet(
              MedicalReportGenerationSheet(
                letterheadConfig: letterhead(),
                initialPatient: p,
              ),
            ),
          ),
          (
            label: 'Medical certificate',
            icon: const CruIconData.glyph(PhosphorIconsRegular.certificate),
            onPressed: () => showCertificateDialog(context, patient: p),
          ),
        ],
      ],
      manage: [
        // On PC the header's pill does this.
        if (MediaQuery.sizeOf(context).width < _phoneWidth)
          if (patientAbhaAction(context, p) case final abha?)
            (label: abha.label, icon: abha.icon, onPressed: abha.onTap),
        if (canEdit) ...[
          (label: 'Edit details', icon: CruIcons.pen, onPressed: edit),
          (
            label: 'Delete patient',
            icon: const CruIconData.glyph(PhosphorIconsRegular.trash),
            onPressed: () async {
              final deleted = await PatientActions.delete(context, ref, p);
              if (deleted) widget.onBack();
            },
          ),
        ],
      ],
    );

    // Who treats this patient. Hides itself unless the clinic scopes its
    // doctors to the patients they treat.
    final assignedDoctors =
        ref.watch(clinicAccessProvider).value?.clinicalAccessScope == 'assigned'
        ? AssignedDoctorsCard(
            patientId: s.id,
            assignedDoctorUids: p.assignedDoctorUids,
          )
        : null;
    // Scribe notes open from their visit. Only notes whose visit isn't in
    // the list (removed, or from another device's queue) keep a card.
    final visitIds = {for (final v in s.visits) v.id};
    final orphanSessions = clinical
        ? <ConsultationNote>[
            for (final n
                in ref.watch(sessionHistoryProvider(s.id)).value ?? const [])
              if (!visitIds.contains(n.visitId)) n,
          ]
        : const <ConsultationNote>[];
    // The scribe's unreviewed drafts aren't in the record, so they wait at
    // the top of the Overview until a clinician adds or discards them.
    final drafts = clinical
        ? ref.watch(sessionDraftsProvider(s.id)).value ??
              const <ConsultationNote>[]
        : const <ConsultationNote>[];
    final draftsCard = drafts.isEmpty
        ? null
        : SessionDraftsCard(patient: p, drafts: drafts);

    // The Overview cards that open a sub-screen.
    final sources = <_Sub, Widget>{
      _Sub.visits: VisitsCard(
        summary: s,
        now: now,
        showClinical: clinical,
        onOpen: openVisit,
        onSeeAll: () => _openSub(_Sub.visits),
      ),
      if (hasFiles)
        _Sub.files: PatientFilesCard(
          patient: p,
          showImaging: showImaging,
          onSeeAll: () => _openSub(_Sub.files),
        ),
      _Sub.payments: PaymentsSummaryCard(
        summary: s,
        onRecordPayment: recordPayment,
        onSeeAll: () => _openSub(_Sub.payments),
        showBills: canBill,
      ),
    };
    final open = sources.containsKey(_open) ? _open : null;
    // Dentists chart in Charting (the header's button), so they have no
    // Clinical page; homeopathy keeps theirs.
    final tabs = [_Tab.overview, if (hasClinical) _Tab.clinical];
    final tab = tabs.contains(_tab) ? _tab : _Tab.overview;

    return PopScope(
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final phone = constraints.maxWidth < _phoneWidth;
          final padding = phone ? _phonePadding : _padding;
          final showBottomBar =
              phone && open == null && (isDentist || isPhysio || canBook);
          final wide =
              constraints.maxWidth - padding.horizontal >=
              CruBreakpoint.detailsTwoColumn;

          // A source card in place on Overview. It hides while it is the
          // box, which stands in its place.
          Widget? card(_Sub sub) {
            final w = sources[sub];
            if (w == null) return null;
            return KeyedSubtree(
              key: _cards[sub],
              child: MorphScope(
                side: MorphSide.source,
                group: sub.name,
                registry: _registry,
                child: Opacity(opacity: open == sub ? 0 : 1, child: w),
              ),
            );
          }

          void openCaseSheet() => HomeopathyCaseTakingSheet.show(
            context,
            patient: p,
            initialCaseSheet: caseSheet,
          );

          // Phone has the pull-up note instead of this card.
          final history = clinical && !phone
              ? MedicalHistoryCard(
                  summary: s,
                  caseSheet: caseSheet,
                  allergies: allergies,
                  onEdit: edit,
                  dental: isDentist
                      ? (
                          line: omCardLine(omHistory),
                          onOpen: () => showOmHistoryDialog(
                            context,
                            p,
                            existing: omHistory,
                          ),
                        )
                      : null,
                )
              : null;

          final showNote = phone && clinical;
          // The resting note starts where it overlaps the poster's bottom, so
          // no background ever shows between the two.
          final posterBottom =
              PatientPosterHero.heightFor(MediaQuery.sizeOf(context).height) -
              PatientPosterHero.overlap;
          final noteClosed = (constraints.maxHeight - posterBottom).clamp(
            240.0,
            double.infinity,
          );
          final medical = caseSheet?.medicalHistory;
          final VoidCallback? editCaseSheet = canClinicalEdit && isHomeopath
              ? openCaseSheet
              : null;
          final noteFacts = <NoteFact>[
            if (s.condition != null)
              (
                label: 'Condition',
                icon: const CruIconData.glyph(PhosphorIconsRegular.heartbeat),
                tone: null,
                value: s.condition!,
                onTap: canClinicalEdit
                    ? () => _editConditionSheet(context, ref, p)
                    : null,
              ),
            if (allergies != null)
              (
                label: 'Allergies',
                icon: allergies.none ? CruIcons.check : CruIcons.warning,
                tone: allergies.none ? PhysioTone.done : PhysioTone.allergy,
                value: allergies.none ? 'None known' : allergies.text,
                onTap: canClinicalEdit && isDentist
                    ? () => showDentalAllergiesSheet(
                        context,
                        p,
                        existing: omHistory,
                      )
                    : editCaseSheet,
              ),
            if (medical != null && medical.pastMedications.trim().isNotEmpty)
              (
                label: 'Medications',
                icon: const CruIconData.glyph(PhosphorIconsRegular.pill),
                tone: null,
                value: medical.pastMedications.trim(),
                onTap: editCaseSheet,
              ),
            if (medical != null && medical.pastIllnesses.trim().isNotEmpty)
              (
                label: 'Past illnesses',
                icon: CruIcons.clock,
                tone: null,
                value: medical.pastIllnesses.trim(),
                onTap: editCaseSheet,
              ),
            // Dentists' note is their dental history; this is the other one,
            // on the patient record.
            if (isDentist && p.notes.trim().isNotEmpty)
              (
                label: 'Notes',
                icon: CruIcons.fileText,
                tone: null,
                value: p.notes.trim(),
                onTap: canClinicalEdit
                    ? () => _editNotesSheet(context, ref, p)
                    : null,
              ),
          ];
          final overviewColumns = DetailsColumns(
            wide: wide,
            left: [history, card(_Sub.files)],
            right: [
              draftsCard,
              assignedDoctors,
              card(_Sub.visits),
              card(_Sub.payments),
            ],
            narrow: [
              draftsCard,
              history,
              card(_Sub.visits),
              card(_Sub.payments),
              card(_Sub.files),
              assignedDoctors,
            ],
          );
          final overview = canPhysio || isDentist
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (canPhysio) ScreeningBanner(patient: p),
                    if (isDentist) UntreatedBanner(patient: p),
                    overviewColumns,
                  ],
                )
              : overviewColumns;

          // Phone Overview: the poster card, red-flag banner (clinical),
          // quiet glance lines, the chart dock (dentists, once a record has
          // data), and medical history. Visits, Payments and Files live on
          // the chart tabs.
          // Phone: what covers the top of the page (status bar, pinned bar,
          // and the Overview | Clinical switch where there is one).
          final barBottom = phone
              ? MediaQuery.paddingOf(context).top + PatientPinnedBar.height
              : 0.0;
          final topChrome = !phone
              ? 0.0
              : barBottom +
                    (tabs.length < 2
                        ? 0.0
                        : CruSize.segmentHeight + CruSpace.s12);

          final dock =
              dockClusters != null && PatientChartDock.hasData(dockClusters)
              ? PatientChartDock(clusters: dockClusters)
              : null;
          final phoneOverview = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KeyedSubtree(
                key: _posterKey,
                child: _PatientPosterSection(
                  key: _photoSection,
                  top: topChrome,
                  onPhoto: (photo) => _photo.value = photo,
                  summary: s,
                  canEdit: canEdit,
                  glance: PatientGlanceCard(
                    summary: s,
                    now: now,
                    due: due,
                    dueCount: dueCount,
                    isDentist: isDentist,
                    onOpenVisit: openVisit,
                    onNewVisit: canBook ? newVisit : null,
                    onRecordPayment: canBill ? recordPayment : null,
                    showDue: canBill,
                    showClinical: clinical,
                  ),
                  onEditDetails: canEdit
                      ? () => showEditPatientSheet(context, patient: p)
                      : null,
                ),
              ),
              // The first of these rides up over the poster's bottom.
              Padding(
                padding: EdgeInsets.symmetric(horizontal: padding.left),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (canPhysio) ScreeningBanner(patient: p),
                    if (isDentist) UntreatedBanner(patient: p),
                    // Unreviewed scribe drafts wait at the top.
                    if (draftsCard != null) ...[
                      draftsCard,
                      if (dock != null)
                        const SizedBox(height: CruSpace.cardGap),
                    ],
                    ?dock,
                  ],
                ),
              ),
              if (assignedDoctors != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    padding.left,
                    CruSpace.cardGap,
                    padding.right,
                    0,
                  ),
                  child: assignedDoctors,
                ),
            ],
          );

          Widget clinicalScreen() {
            return _CaseSheetCard(
              onOpen: () => Navigator.of(context, rootNavigator: true).push(
                CruPageRoute<void>(
                  builder: (_) => HomeopathyPatientDetailsScreen(patient: p),
                ),
              ),
            );
          }

          Widget screen(_Sub sub) => SingleChildScrollView(
            key: PageStorageKey<String>('patient-${s.id}-${sub.name}'),
            padding: padding.copyWith(top: topChrome),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: CruSpace.s16),
                  child: Semantics(
                    header: true,
                    child: MorphTag.text(
                      id: 'title',
                      text: sub.label,
                      style: CruType.title2.tint(c.label),
                    ),
                  ),
                ),
                switch (sub) {
                  _Sub.visits => DetailsStack([
                    VisitsList(
                      summary: s,
                      now: now,
                      showClinical: clinical,
                      onOpen: openVisit,
                    ),
                    if (orphanSessions.isNotEmpty)
                      SessionHistoryCard(patient: p, sessions: orphanSessions),
                  ]),
                  _Sub.files => PatientFilesCard(
                    patient: p,
                    showImaging: showImaging,
                    full: true,
                    visits: s.visits,
                  ),
                  _Sub.payments => PaymentsTab(
                    summary: s,
                    wide: wide,
                    onRecordPayment: recordPayment,
                    onNewBill: canBill ? newBill : null,
                    showRecords: canBill,
                  ),
                },
              ],
            ),
          );

          final tabsControl = tabs.length < 2
              ? null
              : CruSegmentedControl<_Tab>(
                  semanticLabel: 'Patient details',
                  segments: [for (final t in tabs) CruSegment(t, t.label)],
                  selected: tab,
                  onChanged: _go,
                );

          final page = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!phone)
                Padding(
                  padding: padding.copyWith(bottom: CruSpace.s16),
                  child: PatientDetailsHeader(
                    summary: s,
                    allergies: allergies,
                    onBack: open == null ? widget.onBack : _close,
                    // In its own window Back closes it; it goes to no tab.
                    backLabel: open != null
                        ? 'Overview'
                        : ScreenWindowScope.has(context)
                        ? 'Back'
                        : null,
                    menu: menu,
                    onNewVisit: canBook ? newVisit : null,
                    actions: (compact) => [
                      if (isDentist) ...[
                        _ChartingButton(patient: p, compact: compact),
                        _RecallButton(patient: p, compact: compact),
                      ],
                      if (canPhysio)
                        _PhysioButton(patient: p, compact: compact),
                      if (isPhysio) _RecallButton(patient: p, compact: compact),
                      if (open == null && MoveToScreenButton.shownIn(context))
                        _moveToScreen(p),
                    ],
                    tabs: tabsControl,
                  ),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final area = Offset.zero & box.biggest;
                    final flying = {for (final f in _flights) f.id};
                    return Stack(
                      key: _area,
                      children: [
                        // The pages stay laid out under a sub-screen, so
                        // Overview keeps its scroll; they fade away as the
                        // box grows.
                        IgnorePointer(
                          ignoring: open != null,
                          child: FadeTransition(
                            opacity: open == null
                                ? const AlwaysStoppedAnimation<double>(1)
                                : Tween<double>(begin: 1, end: 0)
                                      .chain(
                                        CurveTween(
                                          curve: const Interval(0, 0.5),
                                        ),
                                      )
                                      .animate(_t),
                            child: SwipePages<_Tab>(
                              values: tabs,
                              value: tab,
                              onChanged: _go,
                              builder: (context, t) => SingleChildScrollView(
                                key: PageStorageKey<String>(
                                  'patient-${s.id}-${t.name}',
                                ),
                                // Only the phone's Overview drives the pinned
                                // bar's mini identity.
                                controller: phone && t == _Tab.overview
                                    ? _overviewScroll
                                    : null,
                                padding: padding.copyWith(
                                  left: phone && t == _Tab.overview ? 0 : null,
                                  right: phone && t == _Tab.overview ? 0 : null,
                                  top: phone && t == _Tab.clinical
                                      ? topChrome
                                      : 0,
                                  // bar: large button + 2 x 12 padding, plus
                                  // the phone's gesture/nav bar inset
                                  // clears the floating action bar, like
                                  // the main screens clear their nav bar
                                  bottom: showNote && t == _Tab.overview
                                      ? noteClosed + CruSpace.cardGap
                                      : showBottomBar
                                      ? MobileMetrics.bottom(context)
                                      : padding.bottom,
                                ),
                                child: t == _Tab.overview
                                    ? (phone ? phoneOverview : overview)
                                    : clinicalScreen(),
                              ),
                            ),
                          ),
                        ),
                        if (open != null)
                          AnimatedBuilder(
                            animation: _t,
                            builder: (context, child) => MorphBox(
                              t: _t.value,
                              from: _from,
                              area: area,
                              settled: _morph.isCompleted,
                              // The card's copy in the box, without what
                              // flies.
                              source: MorphScope(
                                side: MorphSide.source,
                                group: 'copy',
                                registry: null,
                                hidden: flying,
                                child: sources[open]!,
                              ),
                              child: child!,
                            ),
                            child: MorphScope(
                              side: MorphSide.destination,
                              group: open.name,
                              registry: _registry,
                              hidden: _morph.isCompleted ? const {} : flying,
                              child: KeyedSubtree(
                                key: ValueKey(open),
                                child: RepaintBoundary(
                                  key: _page,
                                  child: screen(open),
                                ),
                              ),
                            ),
                          ),
                        // Shared elements on their way between the card
                        // and the sub-screen.
                        if (open != null && _flights.isNotEmpty)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: ClipRect(
                                child: Offstage(
                                  offstage: _morph.isCompleted,
                                  child: AnimatedBuilder(
                                    animation: _t,
                                    builder: (context, _) => MorphFlights(
                                      t: _t.value,
                                      flights: _flights,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          );

          final body = !phone
              ? page
              : Stack(
                  children: [
                    page,
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: barBottom + PatientPinnedBar.glowFade,
                      child: ValueListenableBuilder<ImageProvider?>(
                        valueListenable: _photo,
                        builder: (context, photo, _) =>
                            PatientPinnedBar.glow(context, photo),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: MediaQuery.paddingOf(context).top,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Phone: a pinned bar (back, mini identity, menu) over the
                          // Overview | Clinical switch; the poster scrolls below.
                          PatientPinnedBar(
                            summary: s,
                            allergic: allergies != null && !allergies.none,
                            onBack: open == null ? widget.onBack : _close,
                            backLabel: open == null
                                ? DesktopTab.label(
                                    ref.watch(
                                          patientDetailsReturnTabProvider,
                                        ) ??
                                        DesktopTab.patients,
                                  )
                                : 'Overview',
                            menu: menu,
                            onPhoto:
                                canEdit && open == null && tab == _Tab.overview
                                ? () => _photoSection.currentState
                                      ?.openPhotoSheet()
                                : null,
                            identity: _identity,
                            identityShown:
                                _tab == _Tab.clinical || open != null,
                          ),
                          if (tabsControl != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                MobileMetrics.gutter,
                                0,
                                MobileMetrics.gutter,
                                CruSpace.s12,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: tabsControl,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );

          if (!showBottomBar && !showNote) return body;

          return Stack(
            children: [
              body,
              if (showNote)
                Positioned(
                  key: ValueKey('note-${p.id}'),
                  left: 0,
                  right: 0,
                  top: barBottom,
                  bottom: 0,
                  // Kept alive under a sub-screen or the Clinical page.
                  child: Visibility(
                    visible: open == null && tab == _Tab.overview,
                    maintainState: true,
                    child: PatientNoteTab(
                      patient: p,
                      dental: isDentist,
                      canEdit: canClinicalEdit,
                      closedHeight: noteClosed,
                      facts: noteFacts,
                      onOpenChanged: (value) =>
                          setState(() => _noteOpenFor = value ? p.id : null),
                    ),
                  ),
                ),
              // Floats where the app's nav bar sits on the main screens.
              if (showBottomBar) const MobileNavBlur(),
              if (showBottomBar)
                Positioned(
                  left: MobileMetrics.gutter,
                  right: MobileMetrics.gutter,
                  bottom: MobileMetrics.navBottom(context),
                  child: _PatientDetailsBottomBar(
                    isDentist: isDentist,
                    canPhysio: canPhysio,
                    isPhysio: isPhysio,
                    canBook: canBook,
                    onNewVisit: newVisit,
                    onOpenChart: openChart,
                    onOpenPhysio: openPhysioScreen,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Dentists: the patient's next recall, set or changed from the header.
/// Opens the patient's Charting: in the shell (the sidebar stays) on
/// desktop, as its own screen where there is no shell. An icon button
/// when the header is short of room.
class _ChartingButton extends ConsumerWidget {
  const _ChartingButton({required this.patient, required this.compact});

  final Patient patient;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open() {
      final goToTab = ref.read(shellNavigatorProvider);
      if (goToTab == null) {
        openCharting(context, patient);
        return;
      }
      ref.read(chartingPatientIdProvider.notifier).state = patient.id;
      goToTab(DesktopTab.charting);
    }

    final semantic = 'Open charting for ${patient.fullName}';
    if (compact) {
      return CruSquareButton(
        icon: DentalIcons.tooth,
        secondary: true,
        semanticLabel: semantic,
        tooltip: 'Charting',
        onPressed: open,
      );
    }
    return CruButton(
      label: 'Charting',
      kind: CruButtonKind.secondary,
      icon: DentalIcons.tooth,
      semanticLabel: semantic,
      onPressed: open,
    );
  }
}

/// Opens the patient's Physio workspace: in the shell (the sidebar stays) on
/// desktop, as its own screen where there is no shell. An icon button when
/// the header is short of room.
class _PhysioButton extends ConsumerWidget {
  const _PhysioButton({required this.patient, required this.compact});

  final Patient patient;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open() {
      final goToTab = ref.read(shellNavigatorProvider);
      if (goToTab == null) {
        openPhysio(context, patient);
        return;
      }
      ref.read(physioPatientIdProvider.notifier).state = patient.id;
      goToTab(DesktopTab.physio);
    }

    // For a physio this is their charting, named like a dentist's.
    final label = ref.watch(isPhysiotherapyProvider) ? 'Charting' : 'Physio';
    final semantic = 'Open ${label.toLowerCase()} for ${patient.fullName}';
    if (compact) {
      return CruSquareButton(
        icon: PhysioIcons.physio,
        secondary: true,
        semanticLabel: semantic,
        tooltip: label,
        onPressed: open,
      );
    }
    return CruButton(
      label: label,
      kind: CruButtonKind.secondary,
      icon: PhysioIcons.physio,
      semanticLabel: semantic,
      onPressed: open,
    );
  }
}

/// "Recall · 12 Apr" ("Recall overdue · 12 Apr" once past); an icon
/// button when the header is short of room.
class _RecallButton extends ConsumerWidget {
  const _RecallButton({required this.patient, required this.compact});

  final Patient patient;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recall = patientRecallInfo(
      ref
          .watch(
            patientRecordsProvider((
              patientId: patient.id,
              kind: RecKind.recall,
            )),
          )
          .value,
    );
    final next = recall.existing;
    final due = recall.due;
    final label = due == null ? 'Recall' : recall.label;
    void edit() =>
        showSetRecallDialog(context, patient: patient, existing: next);
    if (compact) {
      return CruSquareButton(
        icon: RecIcons.recall,
        secondary: true,
        semanticLabel: due == null ? 'Set a recall' : '$label, change it',
        tooltip: label,
        onPressed: edit,
      );
    }
    return CruCapsuleButton(
      label: label,
      icon: RecIcons.recall,
      height: CruSize.control,
      semanticLabel: due == null ? 'Set a recall' : '$label, change it',
      onPressed: edit,
    );
  }
}

/// Floating on phone, in the nav bar's place: the one thing to do next as a
/// blue capsule, and a round New visit beside it. Dentists get a round New visit button and the Open chart capsule;
/// physio logins get a round New visit button and the Open chart (body-figure)
/// capsule; other logins get a single New visit capsule.
class _PatientDetailsBottomBar extends StatelessWidget {
  const _PatientDetailsBottomBar({
    required this.isDentist,
    required this.canPhysio,
    required this.isPhysio,
    required this.canBook,
    required this.onNewVisit,
    required this.onOpenChart,
    required this.onOpenPhysio,
  });

  final bool isDentist;
  final bool canPhysio;
  final bool isPhysio;
  final bool canBook;
  final VoidCallback onNewVisit;
  final VoidCallback onOpenChart;
  final VoidCallback onOpenPhysio;

  static const double _button = 56;

  @override
  Widget build(BuildContext context) {
    final newVisitCircle = FloatingRound(
      icon: CruIcons.plus,
      label: 'New visit',
      size: _button,
      onTap: () {
        MobileHaptics.tap();
        onNewVisit();
      },
    );

    final Widget content;
    if (isDentist) {
      final chart = _MainCapsule(
        label: 'Open chart',
        icon: DentalIcons.tooth,
        onTap: onOpenChart,
      );
      content = canBook
          ? Row(
              children: [
                Expanded(child: chart),
                const SizedBox(width: CruSpace.s12),
                newVisitCircle,
              ],
            )
          : chart;
    } else if (isPhysio) {
      final chart = _MainCapsule(
        label: 'Open chart',
        icon: PhysioIcons.physio,
        onTap: onOpenPhysio,
      );
      content = canBook
          ? Row(
              children: [
                Expanded(child: chart),
                const SizedBox(width: CruSpace.s12),
                newVisitCircle,
              ],
            )
          : chart;
    } else {
      content = _MainCapsule(
        label: 'New visit',
        icon: CruIcons.plus,
        onTap: onNewVisit,
      );
    }
    // Held down, it listens, as the nav bar does.
    return SizedBox(
      height: _button,
      child: VoiceHoldBar(child: content),
    );
  }
}

/// The page's one primary action.
class _MainCapsule extends StatelessWidget {
  const _MainCapsule({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final CruIconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: () {
        MobileHaptics.tap();
        onTap();
      },
      semanticLabel: label,
      builder: (context, hovered) => Container(
        height: _PatientDetailsBottomBar._button,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [CruBrand.ink500, CruBrand.ink600],
          ),
          shape: const StadiumBorder(),
          shadows: [
            BoxShadow(
              color: CruBrand.ink600.withValues(alpha: 0.32),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(icon, size: 22, strokeWidth: 2, color: CruBrand.white),
            const SizedBox(width: CruSpace.s8),
            Text(label, style: CruType.headline.tint(CruBrand.white)),
          ],
        ),
      ),
    );
  }
}

/// Homeopaths: the case sheet, which opens full screen.
class _CaseSheetCard extends StatelessWidget {
  const _CaseSheetCard({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruCard(
      semanticLabel: 'Case sheet',
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text('Case sheet', style: CruType.headline.tint(c.label)),
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          CruCapsuleButton(label: 'Open case sheet', onPressed: onOpen),
        ],
      ),
    );
  }
}

class _DetailsSkeleton extends StatelessWidget {
  const _DetailsSkeleton({required this.onBack});
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < _phoneWidth;
    if (phone) {
      // The poster's shape: a centred monogram, name and meta lines, the
      // glance card, then the cards.
      return SingleChildScrollView(
        padding: _phonePadding,
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: FloatingRound(
                icon: CruIcons.chevronLeft,
                label: 'Back',
                onTap: onBack,
              ),
            ),
            const SizedBox(height: CruSpace.s12),
            const SkeletonBox(width: double.infinity, height: 320),
            const SizedBox(height: CruSpace.s16),
            const SkeletonCard(rows: 3),
            const SizedBox(height: CruSpace.cardGap),
            const SkeletonCard(rows: 2),
          ],
        ),
      );
    }
    final padding = _padding;
    const textWidth = 220.0;
    const metaWidth = 280.0;
    return SingleChildScrollView(
      padding: padding,
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [DetailsBackLink(onBack: onBack)]),
          const SizedBox(height: CruSpace.s12),
          Row(
            children: [
              SkeletonBox(
                width: CruSize.monogramPreview,
                height: CruSize.monogramPreview,
                circle: true,
              ),
              const SizedBox(width: CruSpace.s16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(width: textWidth, height: 24),
                  const SizedBox(height: CruSpace.s8),
                  SkeletonBox(width: metaWidth, height: 14),
                ],
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          Align(
            alignment: Alignment.centerLeft,
            child: SkeletonBox(width: 380, height: CruSize.segmentHeight),
          ),
          const SizedBox(height: CruSpace.s16),
          const SkeletonCard(rows: 3),
          const SizedBox(height: CruSpace.cardGap),
          const SkeletonCard(rows: 2),
        ],
      ),
    );
  }
}

/// Not found / couldn't load: a calm line and the way back.
class _Missing extends StatelessWidget {
  const _Missing({required this.onBack, required this.message});
  final VoidCallback onBack;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SafeArea(
      child: Padding(
        padding: _padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DetailsBackLink(onBack: onBack),
            const SizedBox(height: CruSpace.s32),
            Text(message, style: CruType.body.tint(c.label2)),
            const SizedBox(height: CruSpace.s12),
            CruLink(label: 'Back to patients', onPressed: onBack),
          ],
        ),
      ),
    );
  }
}

Future<void> _showFieldSheet(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext ctx) builder,
}) {
  final c = context.cru;
  return showCruSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(CruRadius.card),
      ),
      child: Container(
        color: c.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              CruSpace.s20,
              CruSpace.s16,
              CruSpace.s20,
              MediaQuery.viewInsetsOf(ctx).bottom + CruSpace.s20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title, style: CruType.title2.tint(c.label)),
                    ),
                    PhysioRoundButton(
                      icon: CruIcons.close,
                      label: 'Close',
                      onTap: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s12),
                builder(ctx),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _editConditionSheet(
  BuildContext context,
  WidgetRef ref,
  Patient p,
) async {
  final controllers = p.diagnosis.isEmpty
      ? [TextEditingController()]
      : [for (final d in p.diagnosis) TextEditingController(text: d)];
  var saving = false;
  await _showFieldSheet(
    context,
    title: 'Condition',
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        Future<void> save() async {
          setSheetState(() => saving = true);
          final list = controllers
              .map((c) => c.text.trim())
              .where((t) => t.isNotEmpty)
              .take(Patient.maxDiagnoses)
              .toList();
          await ref.read(patientRepositoryProvider).updatePatient(p.id, {
            'diagnosis': list,
          });
          if (ctx.mounted) Navigator.of(ctx).pop();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < controllers.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: CruSpace.s8),
                child: Row(
                  children: [
                    Expanded(
                      child: CruTextField(
                        label: 'Condition ${i + 1}',
                        controller: controllers[i],
                        autofocus: i == 0,
                        textCapitalization: TextCapitalization.sentences,
                        onSubmitted: (_) => save(),
                      ),
                    ),
                    if (controllers.length > 1) ...[
                      const SizedBox(width: CruSpace.s8),
                      CruIconButton(
                        icon: CruIcons.close,
                        semanticLabel: 'Remove',
                        onPressed: () => setSheetState(() {
                          final removed = controllers.removeAt(i);
                          removed.dispose();
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            if (controllers.length < Patient.maxDiagnoses)
              Align(
                alignment: Alignment.centerLeft,
                child: CruCapsuleButton(
                  label: 'Add condition',
                  icon: CruIcons.plus,
                  onPressed: () => setSheetState(
                    () => controllers.add(TextEditingController()),
                  ),
                ),
              ),
            const SizedBox(height: CruSpace.s16),
            CruButton(
              label: saving ? 'Saving…' : 'Save',
              large: true,
              expand: true,
              onPressed: saving ? null : save,
            ),
          ],
        );
      },
    ),
  );
  for (final c in controllers) {
    c.dispose();
  }
}

Future<void> _editNotesSheet(
  BuildContext context,
  WidgetRef ref,
  Patient p,
) async {
  final ctrl = TextEditingController(text: p.notes);
  var saving = false;
  await _showFieldSheet(
    context,
    title: 'Notes',
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        Future<void> save() async {
          setSheetState(() => saving = true);
          await ref
              .read(patientRepositoryProvider)
              .updateDoctorsNote(p.id, ctrl.text);
          if (ctx.mounted) Navigator.of(ctx).pop();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CruTextField(
              label: 'Notes',
              controller: ctrl,
              autofocus: true,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: CruSpace.s16),
            CruButton(
              label: saving ? 'Saving…' : 'Save',
              large: true,
              expand: true,
              onPressed: saving ? null : save,
            ),
          ],
        );
      },
    ),
  );
  ctrl.dispose();
}

enum _PhotoAction { camera, gallery, remove }

class _PatientPosterSection extends ConsumerStatefulWidget {
  const _PatientPosterSection({
    super.key,
    required this.summary,
    required this.canEdit,
    required this.glance,
    this.onEditDetails,
    this.top = 0,
    this.onPhoto,
  });

  final double top;

  /// Told the picture shown, whenever it changes.
  final ValueChanged<ImageProvider?>? onPhoto;
  final PatientSummary summary;
  final bool canEdit;
  final Widget glance;
  final VoidCallback? onEditDetails;

  @override
  ConsumerState<_PatientPosterSection> createState() =>
      _PatientPosterSectionState();
}

class _PatientPosterSectionState extends ConsumerState<_PatientPosterSection> {
  static const _cameraIcon = CruIconData.glyph(PhosphorIconsRegular.camera);
  static const _galleryIcon = CruIconData.glyph(PhosphorIconsRegular.image);
  static const _trashIcon = CruIconData.glyph(PhosphorIconsRegular.trash);

  PatientFile? _lastFile;
  String? _resolvedForId;
  String? _downloadingFileId;
  String? _pendingSavedId;

  /// As sharp as the poster can show and no larger: a phone's photo is
  /// several times its own screen.
  ImageProvider _forPoster(File file) {
    final view = View.of(context);
    final edge = (view.physicalSize.shortestSide * 1.6).round();
    if (edge <= 0) return FileImage(file);
    return ResizeImage(
      FileImage(file),
      width: edge,
      height: edge,
      policy: ResizeImagePolicy.fit,
    );
  }

  ImageProvider? _resolvedPhoto;
  ImageProvider? _optimisticPhoto;
  bool _optimisticRemoved = false;

  /// Puts the thumbnail up if the sharp copy is slow. Cancelled the moment
  /// the sharp one lands, so a quick download never shows a soft picture.
  Timer? _thumbFallback;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onFileChanged(
        ref.read(patientProfilePhotoProvider(widget.summary.id)).value,
      );
    });
  }

  @override
  void dispose() {
    _thumbFallback?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _PatientPosterSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.id != widget.summary.id) {
      // The pending one is for the patient we just left.
      _thumbFallback?.cancel();
      _thumbFallback = null;
      _lastFile = null;
      _resolvedForId = null;
      _downloadingFileId = null;
      _pendingSavedId = null;
      _resolvedPhoto = null;
      _optimisticPhoto = null;
      _optimisticRemoved = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _onFileChanged(
          ref.read(patientProfilePhotoProvider(widget.summary.id)).value,
        );
      });
    }
  }

  Future<void> _onFileChanged(PatientFile? file) async {
    _lastFile = file;
    final patientId = widget.summary.id;
    if (file == null) {
      if (!mounted) return;
      setState(() {
        _resolvedPhoto = null;
        _resolvedForId = null;
      });
      return;
    }

    final repo = FilesRepository.instance;
    final local = await repo.existingLocalCopy(file);
    if (!mounted ||
        widget.summary.id != patientId ||
        _lastFile?.id != file.id) {
      return;
    }
    if (local != null) {
      setState(() {
        _resolvedPhoto = _forPoster(local);
        _resolvedForId = file.id;
        if (_pendingSavedId == file.id) {
          _optimisticPhoto = null;
          _pendingSavedId = null;
        }
      });
      return;
    }

    // The record carries a tiny inline thumbnail. Blown up to the poster it
    // reads as a blurred photo, so it only goes on screen when nothing
    // sharper is coming: the patient's face should never sharpen up in
    // front of whoever opened the page.
    final fullCopyComing = file.storagePath.isNotEmpty;
    if (_resolvedForId != file.id || _resolvedPhoto == null) {
      final thumb = fullCopyComing ? null : fileThumbBytes(file);
      setState(() {
        _resolvedPhoto = thumb != null ? MemoryImage(thumb) : null;
        _resolvedForId = file.id;
      });
    }

    if (!fullCopyComing || _downloadingFileId == file.id) return;
    _downloadingFileId = file.id;
    // An empty poster is only better than a soft one for as long as the
    // sharp copy is actually coming. Past this, show what we have: a slow
    // network should not leave the page with no face on it at all.
    _thumbFallback?.cancel();
    _thumbFallback = Timer(const Duration(milliseconds: 600), () {
      final thumb = fileThumbBytes(file);
      if (thumb == null ||
          !mounted ||
          _resolvedPhoto != null ||
          _optimisticRemoved ||
          widget.summary.id != patientId ||
          _lastFile?.id != file.id) {
        return;
      }
      setState(() {
        _resolvedPhoto = MemoryImage(thumb);
        _resolvedForId = file.id;
      });
    });
    try {
      final downloaded = await repo.localCopy(file);
      if (!mounted ||
          widget.summary.id != patientId ||
          _lastFile?.id != file.id ||
          _optimisticRemoved) {
        return;
      }
      final image = _forPoster(downloaded);
      // Decoded before it is shown. Handed straight to the poster, a
      // FileImage paints one empty frame while it decodes, which is the
      // flicker this whole path is here to avoid.
      try {
        await precacheImage(image, context);
      } catch (_) {
        // A picture that will not decode is the download's problem, not
        // this one: fall through and let the poster report it.
      }
      if (!mounted ||
          widget.summary.id != patientId ||
          _lastFile?.id != file.id ||
          _optimisticRemoved) {
        return;
      }
      setState(() {
        _resolvedPhoto = image;
        _resolvedForId = file.id;
      });
    } catch (e) {
      debugPrint('[PatientPhoto] download failed for ${file.id}: $e');
      // The download was the only way to a sharp picture, and it is gone.
      // A soft thumbnail now beats an empty poster: there is nothing
      // better coming for it to sharpen up in front of.
      final thumb = fileThumbBytes(file);
      if (thumb != null &&
          mounted &&
          widget.summary.id == patientId &&
          _lastFile?.id == file.id &&
          !_optimisticRemoved &&
          _resolvedPhoto == null) {
        setState(() {
          _resolvedPhoto = MemoryImage(thumb);
          _resolvedForId = file.id;
        });
      }
    } finally {
      _thumbFallback?.cancel();
      _thumbFallback = null;
      if (_downloadingFileId == file.id) _downloadingFileId = null;
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showIsland(
      SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> openPhotoSheet() async {
    if (!widget.canEdit) return;
    final hasPhoto =
        !_optimisticRemoved &&
        (_optimisticPhoto != null || _resolvedPhoto != null);
    _PhotoAction? chosen;
    await _showFieldSheet(
      context,
      title: 'Patient photo',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PhotoSheetOption(
            icon: _cameraIcon,
            label: 'Take photo',
            onTap: () {
              chosen = _PhotoAction.camera;
              Navigator.of(ctx).pop();
            },
          ),
          _PhotoSheetOption(
            icon: _galleryIcon,
            label: 'Choose from gallery',
            onTap: () {
              chosen = _PhotoAction.gallery;
              Navigator.of(ctx).pop();
            },
          ),
          if (hasPhoto)
            _PhotoSheetOption(
              icon: _trashIcon,
              label: 'Remove photo',
              onTap: () {
                chosen = _PhotoAction.remove;
                Navigator.of(ctx).pop();
              },
            ),
        ],
      ),
    );
    if (!mounted || chosen == null) return;
    switch (chosen!) {
      case _PhotoAction.camera:
        await _pickPhoto(ImageSource.camera);
      case _PhotoAction.gallery:
        await _pickPhoto(ImageSource.gallery);
      case _PhotoAction.remove:
        await _removePhoto();
    }
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final XFile? picked;
    try {
      picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
    } catch (e) {
      debugPrint('[PatientPhoto] pick failed: $e');
      _showMessage(
        source == ImageSource.camera
            ? "Couldn't open the camera."
            : "Couldn't open your photos.",
      );
      return;
    }
    if (picked == null || !mounted) return;

    try {
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _optimisticRemoved = false;
        _optimisticPhoto = MemoryImage(bytes);
      });

      final ext = pkg_path.extension(picked.path).toLowerCase();
      final candidateType = PatientFileTypes.contentTypeFor('photo$ext');
      final safeExt =
          candidateType != null &&
              PatientFileTypes.isViewableImage(candidateType)
          ? ext
          : '.jpg';
      final saved = await FilesRepository.instance.setPatientProfilePhoto(
        widget.summary.id,
        FileSource(
          name: 'profile_photo$safeExt',
          sizeBytes: bytes.lengthInBytes,
          bytes: bytes,
          note: kPatientProfilePhotoMarker,
        ),
      );
      if (!mounted) return;
      if (saved == null) {
        setState(() => _optimisticPhoto = null);
        _showMessage("Couldn't save the photo.");
        return;
      }
      _pendingSavedId = saved.id;
      unawaited(_onFileChanged(saved));
    } catch (e) {
      debugPrint('[PatientPhoto] save failed: $e');
      if (!mounted) return;
      setState(() => _optimisticPhoto = null);
      _showMessage("Couldn't save the photo.");
    }
  }

  Future<void> _removePhoto() async {
    final prevOptimistic = _optimisticPhoto;
    final prevResolved = _resolvedPhoto;
    setState(() {
      _optimisticPhoto = null;
      _pendingSavedId = null;
      _optimisticRemoved = true;
      _resolvedPhoto = null;
    });
    try {
      await FilesRepository.instance.removePatientProfilePhoto(
        widget.summary.id,
      );
      if (mounted) setState(() => _optimisticRemoved = false);
    } catch (e) {
      debugPrint('[PatientPhoto] remove failed: $e');
      if (!mounted) return;
      setState(() {
        _optimisticRemoved = false;
        _optimisticPhoto = prevOptimistic;
        _resolvedPhoto = prevResolved;
      });
      _showMessage("Couldn't remove the photo.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final patientId = widget.summary.id;
    ref.listen<AsyncValue<PatientFile?>>(
      patientProfilePhotoProvider(patientId),
      (_, next) => _onFileChanged(next.value),
    );
    final file = ref.watch(patientProfilePhotoProvider(patientId)).value;
    if (file != null && _lastFile?.id != file.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _lastFile?.id != file.id) _onFileChanged(file);
      });
    }

    final photo = _optimisticRemoved
        ? null
        : (_optimisticPhoto ?? (file != null ? _resolvedPhoto : null));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPhoto?.call(photo);
    });

    return PatientPosterHero(
      summary: widget.summary,
      photo: photo,
      glance: widget.glance,
      onEditName: widget.onEditDetails,
      onEditAge: widget.onEditDetails,
      onEditSex: widget.onEditDetails,
      onEditPhone: widget.onEditDetails,
      onEditEmail: widget.onEditDetails,
      top: widget.top,
    );
  }
}

class _PhotoSheetOption extends StatelessWidget {
  const _PhotoSheetOption({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final CruIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: label,
      builder: (ctx, hovered) => Container(
        height: CruSize.collapsedRow,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: hovered ? c.hoverFill : Colors.transparent,
          shape: cruShape(CruRadius.control),
        ),
        child: Row(
          children: [
            PhysioTile(icon: icon),
            const SizedBox(width: CruSpace.s12),
            Expanded(child: Text(label, style: CruType.body.tint(c.label))),
          ],
        ),
      ),
    );
  }
}

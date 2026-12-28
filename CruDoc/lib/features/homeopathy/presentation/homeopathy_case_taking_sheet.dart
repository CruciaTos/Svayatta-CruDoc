import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_overlay.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/homeopathy/data/homeopathy_follow_up_recall.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_form_helpers.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_remedy_field.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_potency_chips.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_icons.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_extended_form_sections.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_voice_scribe_modal.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';

part 'homeopathy_case_taking_controllers.dart';
part 'homeopathy_case_taking_sections_primary.dart';
part 'homeopathy_case_taking_sections_secondary.dart';

/// Same column width as the case sheet page this opens from.
const double _maxWidth = 760;
const double _headerHeight = 104;

/// Interactive mobile-first Homeopathy Case Taking Sheet.
class HomeopathyCaseTakingSheet extends ConsumerStatefulWidget {
  final Patient patient;
  final HomeopathyCaseSheet? initialCaseSheet;

  const HomeopathyCaseTakingSheet({
    super.key,
    required this.patient,
    this.initialCaseSheet,
  });

  static Future<bool?> show(
    BuildContext context, {
    required Patient patient,
    HomeopathyCaseSheet? initialCaseSheet,
  }) {
    return Navigator.push<bool>(
      context,
      CruPageRoute(
        builder: (_) => HomeopathyCaseTakingSheet(
          patient: patient,
          initialCaseSheet: initialCaseSheet,
        ),
      ),
    );
  }

  @override
  ConsumerState<HomeopathyCaseTakingSheet> createState() =>
      _HomeopathyCaseTakingSheetState();
}

class _HomeopathyCaseTakingSheetState
    extends ConsumerState<HomeopathyCaseTakingSheet> {
  late HomeopathyCaseSheet _sheet;
  late HomeopathyCaseSheetCategory _category;
  late final ExtendedCaseSheetControllers _extCtrl;
  bool _isSaving = false;
  bool _sexualHistoryUnlocked = false;

  // Controllers for Section A: Overview
  late final TextEditingController _chiefProblemCtrl;
  late final TextEditingController _consultationReasonCtrl;
  late final TextEditingController _referralSourceCtrl;
  late final TextEditingController _priorHomeoExpCtrl;
  late final TextEditingController _perceivedCauseCtrl;

  // Controllers for Section B: Chief Complaint
  late final TextEditingController _complaintCtrl;
  late final TextEditingController _locationCtrl;
  late final TextEditingController _sensationCtrl;
  late final TextEditingController _onsetCtrl;
  late final TextEditingController _durationCtrl;
  late final TextEditingController _frequencyCtrl;
  late final TextEditingController _progressionCtrl;
  late final TextEditingController _triggeringCausesCtrl;
  late final TextEditingController _associatedSymptomsCtrl;

  // Controllers for Section C: Modalities
  late final TextEditingController _aggravatingCtrl;
  late final TextEditingController _amelioratingCtrl;
  late final TextEditingController _timePatternsCtrl;
  late final TextEditingController _positionCtrl;
  late final TextEditingController _motionCtrl;
  late final TextEditingController _temperatureWeatherCtrl;
  late final TextEditingController _foodDrinkModalitiesCtrl;
  late final TextEditingController _otherTriggersCtrl;

  // Controllers for Section D: Generals
  late final TextEditingController _appetiteCtrl;
  late final TextEditingController _thirstCtrl;
  late final TextEditingController _thirstStyleCtrl;
  late final TextEditingController _stoolsCtrl;
  late final TextEditingController _urineCtrl;
  late final TextEditingController _skinCtrl;
  late final TextEditingController _perspirationCtrl;
  late final TextEditingController _perspLocationCtrl;
  late final TextEditingController _perspOdourCtrl;
  late final TextEditingController _energyCtrl;

  // Controllers for Section E: Physicals
  late final TextEditingController _rheumatologyCtrl;
  late final TextEditingController _cnsCtrl;
  late final TextEditingController _faceEntCtrl;
  late final TextEditingController _headVertigoCtrl;
  late final TextEditingController _respiratoryCtrl;
  late final TextEditingController _feverChillCtrl;
  late final TextEditingController _feverHeatCtrl;
  late final TextEditingController _feverSweatCtrl;
  late final TextEditingController _feverPeriodicityCtrl;
  late final TextEditingController _coughTypeCtrl;
  late final TextEditingController _sputumDetailsCtrl;
  late final TextEditingController _coughTasteCtrl;
  late final TextEditingController _digestiveStoolCtrl;
  late final TextEditingController _painCharCtrl;
  late final TextEditingController _painLocCtrl;
  late final TextEditingController _painModCtrl;

  // Controllers for Section F: Female
  late final TextEditingController _mensesCycleCtrl;
  late final TextEditingController _mensesDurationCtrl;
  late final TextEditingController _flowCharCtrl;
  late final TextEditingController _menopauseCtrl;
  late final TextEditingController _suppressionCtrl;
  late final TextEditingController _leucorrhoeaCtrl;
  late final TextEditingController _obstetricCtrl;

  // Controllers for Section G: Mind & Emotions
  late final TextEditingController _dispositionCtrl;
  late final TextEditingController _anxietyCtrl;
  late final TextEditingController _companySolitudeCtrl;
  late final TextEditingController _consolationCtrl;
  late final TextEditingController _emotionalTriggersCtrl;
  late final TextEditingController _timeMoodCtrl;
  late final TextEditingController _behavioralCtrl;
  late final TextEditingController _reactionToDiseaseCtrl;
  late final TextEditingController _dullnessRestlessCtrl;
  late final TextEditingController _facialExpressionCtrl;
  late final TextEditingController _mentalShiftCtrl;
  late final TextEditingController _familyDynamicsCtrl;
  late final TextEditingController _spouseRelCtrl;
  late final TextEditingController _childrenRelCtrl;
  late final TextEditingController _inlawsRelCtrl;
  late final TextEditingController _colleaguesCtrl;
  late final TextEditingController _majorTensionsCtrl;

  // Controllers for Section H: Dreams & Sleep
  late final TextEditingController _sleepQualityCtrl;
  late final TextEditingController _sleepDisturbancesCtrl;
  late final TextEditingController _dreamCharCtrl;

  // Controllers for Section I: Sexual History
  late final TextEditingController _desireLevelCtrl;
  late final TextEditingController _sexualConcernsCtrl;
  late final TextEditingController _sexualNotesCtrl;

  // Controllers for Section J: Medical History
  late final TextEditingController _pastIllnessesCtrl;
  late final TextEditingController _surgeriesCtrl;
  late final TextEditingController _medicationsCtrl;
  late final TextEditingController _allergiesCtrl;
  late final TextEditingController _vaccinationCtrl;
  late final TextEditingController _familyHistoryCtrl;

  // Controllers for Section K: Physical Exam
  late final TextEditingController _constitutionCtrl;
  late final TextEditingController _tongueExamCtrl;
  late final TextEditingController _pulseBpCtrl;
  late final TextEditingController _sensitiveAreasCtrl;
  late final TextEditingController _clinicalObservationsCtrl;

  // Controllers for Section L: Investigations
  late final TextEditingController _labReportsCtrl;
  late final TextEditingController _imagingNotesCtrl;

  // Controllers for Section M: Peculiar SRP Symptoms
  late final TextEditingController _peculiarSrpCtrl;
  late final TextEditingController _keynoteObsCtrl;

  // Controllers for Section N: Prescription & Repertory
  late final TextEditingController _repertoryNotesCtrl;
  late final TextEditingController _totalityRubricsCtrl;
  late final TextEditingController _miasmCtrl;
  late final TextEditingController _remedyCtrl;
  late final TextEditingController _differentialRemediesCtrl;
  late final TextEditingController _potencyCtrl;
  late final TextEditingController _repetitionCtrl;
  late final TextEditingController _adviceDietCtrl;
  late final TextEditingController _additionalNotesCtrl;

  // Controllers for Section O: Follow-Up
  late final TextEditingController _followUpResponseCtrl;
  late final TextEditingController _heringsLawCtrl;
  late final TextEditingController _clinicalChangesCtrl;
  late final TextEditingController _nextPrescriptionPlanCtrl;
  late final TextEditingController _followUpNotesCtrl;
  DateTime? _nextFollowUpDate;

  bool get _isPatientFemale =>
      widget.patient.gender.toLowerCase().trim() == 'female';

  void _set(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    final initial =
        widget.initialCaseSheet ??
        HomeopathyCaseSheet.empty(
          id: '',
          patientId: widget.patient.id,
          doctorId: widget.patient.doctorId,
        );
    _sheet = initial;
    _category = initial.caseSheetCategory;
    _extCtrl = ExtendedCaseSheetControllers.fromSheet(initial);
    _initControllers(initial);
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  Future<void> _saveCase({required bool markComplete}) async {
    setState(() => _isSaving = true);
    try {
      final updated = _buildSheetFromForm(isCompleted: markComplete);
      await ref.read(homeopathyRepositoryProvider).saveCaseSheet(updated);
      ref.invalidate(homeopathyCaseSheetProvider(widget.patient.id));
      // The follow-up date is the whole of homeopathy's long-term care, so it
      // becomes a recall somebody is actually reminded to act on.
      await syncHomeoFollowUpRecall(
        ref,
        patientId: widget.patient.id,
        patientName: widget.patient.fullName,
        date: updated.followUp.nextFollowUpDate,
        notes: updated.prescriptionNotes.prescribedRemedy,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showIsland(
        SnackBar(
          content: Text(
            markComplete
                ? 'Case sheet completed and saved'
                : 'Case sheet draft saved',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (e, st) {
      if (!mounted) return;
      AppNotice.error(
        context,
        "Couldn't save the case sheet. Your entries are still here. Try again.",
        error: e,
        stack: st,
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _launchVoiceScribe() async {
    // The doctor has already reviewed what this fills in; it only ever
    // fills empty fields, so nothing they wrote is replaced.
    final result = await HomeopathyVoiceScribeModal.show(
      context,
      existingSheet: _buildSheetFromForm(isCompleted: false),
      patientNames: [widget.patient.fullName],
    );

    if (result != null && mounted) {
      final updated = result.sheet;
      setState(() {
        _sheet = updated;
        _populateControllersFromSheet(updated);
      });

      final n = result.filled.length;
      ScaffoldMessenger.of(context).showIsland(
        SnackBar(
          duration: const Duration(seconds: 4),
          content: Text(
            'Filled ${n == 1 ? '1 empty field' : '$n empty fields'} from the '
            'recording. Check them before you save.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final completedCount = _sheet.completedSectionsCount(
      isFemale: _isPatientFemale,
    );
    final totalCount = _sheet.totalSectionsCount(isFemale: _isPatientFemale);

    final patient = widget.patient;
    final patientLine = [
      patient.fullName,
      if ((patient.age ?? 0) > 0) '${patient.age} y',
      if (patient.gender.trim().isNotEmpty) patient.gender,
    ].join(' · ');

    return MobileBackdropPage(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // Same header as the case sheet page this opens from.
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(_headerHeight),
          child: SafeArea(
            bottom: false,
            child: _centred(
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s16,
                  CruSpace.s8,
                  CruSpace.s16,
                  0,
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        FloatingRound(
                          icon: CruIcons.chevronLeft,
                          label: 'Back',
                          onTap: () => Navigator.pop(context),
                        ),
                        const SizedBox(width: CruSpace.s12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Case taking',
                                style: CruType.title2.tint(c.label),
                              ),
                              Text(
                                patientLine,
                                style: CruType.subhead.tint(c.label2).tabular,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        _VoiceScribeButton(onPressed: _launchVoiceScribe),
                      ],
                    ),
                    const SizedBox(height: CruSpace.s12),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s4,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: CruProgressBar(
                              value: totalCount > 0
                                  ? completedCount / totalCount
                                  : 0.0,
                              semanticLabel: 'Sections complete',
                            ),
                          ),
                          const SizedBox(width: CruSpace.s12),
                          Text(
                            '$completedCount of $totalCount sections',
                            style: CruType.caption.w600.tint(c.label2).tabular,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: ListView(
          padding: _bodyPadding(context),
          children: [
            // Category Selector: General, Children, Female & Endocrine, Acute
            HomeopathyCategorySelector(
              selectedCategory: _category,
              patientAge: widget.patient.age,
              isFemale: _isPatientFemale,
              onCategoryChanged: (cat) {
                setState(() {
                  _category = cat;
                  if (cat == HomeopathyCaseSheetCategory.acute &&
                      _sheet.overview.caseType != HomeopathyCaseType.acute) {
                    _sheet = _sheet.copyWith(
                      overview: _sheet.overview.copyWith(
                        caseType: HomeopathyCaseType.acute,
                      ),
                    );
                  }
                });
              },
            ),

            // Section A: Case Overview
            _buildOverviewSection(),

            // Specialized Questionnaires (Children, Female & Endocrine, Acute)
            if (_category == HomeopathyCaseSheetCategory.children)
              _buildChildrenPediatricCard(),

            if (_category == HomeopathyCaseSheetCategory.femaleEndocrine)
              _buildFemaleEndocrineCard(),

            if (_category == HomeopathyCaseSheetCategory.acute)
              _buildAcuteCaseSheetCard(),

            // Section B: Chief Complaint
            if (_category == HomeopathyCaseSheetCategory.general ||
                _category == HomeopathyCaseSheetCategory.femaleEndocrine)
              _buildChiefComplaintSection(),

            // Section C: Modalities (< Aggravations & > Ameliorations)
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildModalitiesSection(),

            // Section D: General Symptoms & Thermal State
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildGeneralSymptomsSection(),

            // Section E: Physical Symptoms
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildPhysicalSymptomsSection(),

            // Section F: Female / Reproductive History (Conditional / Adaptive)
            if (_isPatientFemale &&
                (_category == HomeopathyCaseSheetCategory.general ||
                    _category == HomeopathyCaseSheetCategory.femaleEndocrine))
              _buildFemaleReproductiveSection(),

            // Section G: Mental & Emotional State
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildMentalEmotionalSection(),

            // Detailed Mind & Personality Questionnaire (Q1–Q18)
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildExpandedMindPersonalityCard(),

            // Section H: Dreams & Sleep
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildDreamsSleepSection(),

            // Childhood History (General Case Sheet Q25)
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildChildhoodHistoryCard(),

            // Section I: Sexual History (Discreet & Collapsible with privacy lock)
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildSexualHistorySection(),

            // Section J: Medical / Health History
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildMedicalHistorySection(),

            // Section K: Physical Examination
            _buildPhysicalExamSection(),

            // Section L: Investigations & Diagnostics
            if (_category != HomeopathyCaseSheetCategory.acute)
              _buildInvestigationsSection(),

            // Section M: Peculiar Symptoms (SRP Keynotes)
            if (_category == HomeopathyCaseSheetCategory.general)
              _buildPeculiarSymptomsSection(),

            // Section N: Prescription, Repertorization & Advice
            _buildPrescriptionSection(),

            // Section O: Follow-Up & Second Prescription
            _buildFollowUpSection(),
          ],
        ),
        // One filled action (Save & complete); Save draft is secondary.
        bottomNavigationBar: VoicePillAvoid(
          child: Container(
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: SafeArea(
              child: _centred(
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CruSpace.s20,
                    vertical: CruSpace.s12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: CruButton(
                          label: 'Save draft',
                          kind: CruButtonKind.inset,
                          expand: true,
                          onPressed: _isSaving
                              ? null
                              : () => _saveCase(markComplete: false),
                        ),
                      ),
                      const SizedBox(width: CruSpace.s12),
                      Expanded(
                        child: CruButton(
                          label: _isSaving ? 'Saving…' : 'Save & complete',
                          icon: _isSaving ? null : CruIcons.check,
                          expand: true,
                          onPressed: _isSaving
                              ? null
                              : () => _saveCase(markComplete: true),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The page column: as wide as the case sheet page it opens from.
  Widget _centred(Widget child) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: child,
    ),
  );

  /// Keeps the form in the same centred column as the header and save bar.
  EdgeInsets _bodyPadding(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final side = width > _maxWidth
        ? (width - _maxWidth) / 2 + CruSpace.s20
        : CruSpace.s16;
    return EdgeInsets.fromLTRB(side, CruSpace.s16, side, CruSpace.s32);
  }

  Widget _buildAccordionCard({
    required String title,
    String? subtitle,
    required bool isComplete,
    required CruIconData icon,
    required List<Widget> children,
    bool initiallyExpanded = false,
  }) {
    return HomeopathyAccordionCard(
      title: title,
      subtitle: subtitle,
      isComplete: isComplete,
      icon: icon,
      initiallyExpanded: initiallyExpanded,
      children: children,
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    int maxLines = 1,
    bool enableVoice = true,
  }) {
    return HomeopathyFormField(
      controller: controller,
      label: label,
      hint: hint,
      maxLines: maxLines,
      enableVoice: enableVoice,
    );
  }

  Widget _buildChildrenPediatricCard() {
    return ChildrenPediatricFormCard(
      coldHeatCtrl: _extCtrl.childColdHeatCtrl,
      behaviorWhenUpsetCtrl: _extCtrl.childBehaviorUpsetCtrl,
      whatMakesHappyCtrl: _extCtrl.childWhatMakesHappyCtrl,
      schoolBehaviorCtrl: _extCtrl.childSchoolBehaviorCtrl,
      graspingScoreCtrl: _extCtrl.childGraspingScoreCtrl,
      childTypeCtrl: _extCtrl.childTypeCtrl,
      vaccinationCtrl: _extCtrl.childVaccinationCtrl,
      favoriteSportCtrl: _extCtrl.childFavoriteSportCtrl,
      attitudeParentsCtrl: _extCtrl.childAttitudeParentsCtrl,
      medicalHistoryCtrl: _extCtrl.childMedicalHistoryCtrl,
      maturityCtrl: _extCtrl.childMaturityCtrl,
      familyProblemsCtrl: _extCtrl.childFamilyProblemsCtrl,
      introvertExtrovertCtrl: _extCtrl.childIntrovertCtrl,
      independenceCtrl: _extCtrl.childIndependenceCtrl,
      waterIntakeCtrl: _extCtrl.childWaterIntakeCtrl,
      birthComplicationsCtrl: _extCtrl.childBirthComplicationsCtrl,
      motherPregnancyCtrl: _extCtrl.childMotherPregnancyCtrl,
      motherMedicalCtrl: _extCtrl.childMotherMedicalCtrl,
      familyHereditaryCtrl: _extCtrl.childFamilyHereditaryCtrl,
      walkingTeethingCtrl: _extCtrl.childWalkingTeethingCtrl,
      abnormalBehaviorsCtrl: _extCtrl.childAbnormalBehaviorsCtrl,
      childFearsCtrl: _extCtrl.childFearsSpecificCtrl,
      sleepingHabitsCtrl: _extCtrl.childSleepingHabitsCtrl,
      abnormalCravingsCtrl: _extCtrl.abnormalCravingsCtrl,
      wormsCtrl: _extCtrl.childWormsCtrl,
      headCtrl: _extCtrl.childHeadCtrl,
      coughCtrl: _extCtrl.childCoughAsthmaCtrl,
      stomachCtrl: _extCtrl.childStomachCtrl,
      stoolCtrl: _extCtrl.childStoolRectumCtrl,
      sexualAwarenessCtrl: _extCtrl.childSexualAwarenessCtrl,
      additionalInfoCtrl: _extCtrl.childAdditionalInfoCtrl,
      isComplete: _sheet.childrenCaseSheet.isCompleted,
    );
  }

  Widget _buildFemaleEndocrineCard() {
    return FemaleEndocrineFormCard(
      diagnosisCtrl: _extCtrl.endoDiagnosisCtrl,
      howStartedCtrl: _extCtrl.endoHowStartedCtrl,
      physioTriggerCtrl: _extCtrl.endoPhysioTriggerCtrl,
      emotionalTriggerCtrl: _extCtrl.endoEmotionalTriggerCtrl,
      manifestationLocCtrl: _extCtrl.endoManifestationLocCtrl,
      otherOrgansCtrl: _extCtrl.endoOtherOrgansCtrl,
      goitreCtrl: _extCtrl.endoGoitreCtrl,
      glandsCtrl: _extCtrl.endoGlandsCtrl,
      skinCtrl: _extCtrl.endoSkinCtrl,
      cardiacCtrl: _extCtrl.endoCardiacCtrl,
      stagesOfLifeCtrl: _extCtrl.endoStagesOfLifeCtrl,
      menstrualCtrl: _extCtrl.endoMenstrualCtrl,
      weaknessCtrl: _extCtrl.endoWeaknessCtrl,
      relationshipsCtrl: _extCtrl.endoRelationshipsCtrl,
      isComplete: _sheet.femaleEndocrine.isCompleted,
    );
  }

  Widget _buildAcuteCaseSheetCard() {
    return AcuteCaseSheetCard(
      complaintCtrl: _extCtrl.acuteComplaintCtrl,
      causeCtrl: _extCtrl.acuteCauseCtrl,
      worseCtrl: _extCtrl.acuteWorseCtrl,
      betterCtrl: _extCtrl.acuteBetterCtrl,
      mentalConditionCtrl: _extCtrl.acuteMentalConditionCtrl,
      waterReqCtrl: _extCtrl.acuteWaterReqCtrl,
      sweatCtrl: _extCtrl.acuteSweatCtrl,
      postureCtrl: _extCtrl.acutePostureCtrl,
      feverCtrl: _extCtrl.acuteFeverCtrl,
      coughCtrl: _extCtrl.acuteCoughCtrl,
      looseDryCoughCtrl: _extCtrl.acuteLooseDryCoughCtrl,
      diarrheaCtrl: _extCtrl.acuteDiarrheaCtrl,
      painCtrl: _extCtrl.acutePainCtrl,
      uncommonSymptomsCtrl: _extCtrl.acuteUncommonSymptomsCtrl,
      additionalInfoCtrl: _extCtrl.acuteAdditionalInfoCtrl,
      isComplete: _sheet.acuteSheet.isCompleted,
    );
  }

  Widget _buildExpandedMindPersonalityCard() {
    return ExpandedMindPersonalityCard(
      upsetWorryCtrl: _extCtrl.upsetWorryCtrl,
      fearDetailsCtrl: _extCtrl.fearDetailsCtrl,
      introvertExtrovertCtrl: _extCtrl.introvertExtrovertCtrl,
      stressHistoryCtrl: _extCtrl.stressHistoryCtrl,
      stressCopingCtrl: _extCtrl.stressCopingCtrl,
      sensitivityDetailsCtrl: _extCtrl.sensitivityDetailsCtrl,
      fixedHabitsCtrl: _extCtrl.fixedHabitsCtrl,
      angerBodyCtrl: _extCtrl.angerBodyCtrl,
      disorderSensitivityCtrl: _extCtrl.disorderSensitivityCtrl,
      greatestGriefCtrl: _extCtrl.greatestGriefCtrl,
      greatestJoysCtrl: _extCtrl.greatestJoysCtrl,
      deeplyLikedCtrl: _extCtrl.deeplyLikedCtrl,
      deeplyDislikedCtrl: _extCtrl.deeplyDislikedCtrl,
      disagreeableMindCtrl: _extCtrl.disagreeableMindCtrl,
      lifeSituationCtrl: _extCtrl.lifeSituationCtrl,
      isComplete:
          _extCtrl.upsetWorryCtrl.text.trim().isNotEmpty ||
          _extCtrl.stressHistoryCtrl.text.trim().isNotEmpty ||
          _extCtrl.greatestGriefCtrl.text.trim().isNotEmpty,
    );
  }

  Widget _buildChildhoodHistoryCard() {
    return ChildhoodHistoryCard(
      natureCtrl: _extCtrl.childhoodNatureCtrl,
      habitsCtrl: _extCtrl.childhoodHabitsCtrl,
      fearsCtrl: _extCtrl.childhoodFearsCtrl,
      dreamsCtrl: _extCtrl.childhoodDreamsHistoryCtrl,
      relationshipsCtrl: _extCtrl.childhoodRelationshipsCtrl,
      sensitivitiesCtrl: _extCtrl.childhoodSensitivitiesCtrl,
      isComplete: _sheet.childhoodHistory.isCompleted,
    );
  }
}

/// "Voice scribe": fills the sheet from a recorded consultation, so it
/// wears the AI colour (violet), like Scribe's Transcribe button.
class _VoiceScribeButton extends StatelessWidget {
  const _VoiceScribeButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onPressed,
      semanticLabel: 'Fill the case sheet from a consultation recording',
      tooltip: 'Record the consultation; Scribe fills the sheet',
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        height: CruSize.filterChip,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
        decoration: ShapeDecoration(
          color: hovered ? c.aiTint : c.surface,
          shape: StadiumBorder(side: BorderSide(color: c.hairline)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(CruIcons.sparkle, size: 14, strokeWidth: 2, color: c.ai),
            const SizedBox(width: CruSpace.s6),
            Text('Voice scribe', style: CruType.subhead.w500.tint(c.ai)),
          ],
        ),
      ),
    );
  }
}

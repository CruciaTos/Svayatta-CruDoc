part of 'homeopathy_case_taking_sheet.dart';

extension _HomeopathyCaseTakingControllers on _HomeopathyCaseTakingSheetState {
  void _initControllers(HomeopathyCaseSheet initial) {
    _chiefProblemCtrl = TextEditingController(
      text: initial.overview.chiefProblem,
    );
    _consultationReasonCtrl = TextEditingController(
      text: initial.overview.consultationReason,
    );
    _referralSourceCtrl = TextEditingController(
      text: initial.overview.referralSource,
    );
    _priorHomeoExpCtrl = TextEditingController(
      text: initial.overview.priorHomeopathyExperience,
    );
    _perceivedCauseCtrl = TextEditingController(
      text: initial.overview.patientPerceivedCause,
    );

    _complaintCtrl = TextEditingController(
      text: initial.chiefComplaint.complaint,
    );
    _locationCtrl = TextEditingController(
      text: initial.chiefComplaint.location,
    );
    _sensationCtrl = TextEditingController(
      text: initial.chiefComplaint.sensationDescription,
    );
    _onsetCtrl = TextEditingController(text: initial.chiefComplaint.onset);
    _durationCtrl = TextEditingController(
      text: initial.chiefComplaint.duration,
    );
    _frequencyCtrl = TextEditingController(
      text: initial.chiefComplaint.frequency,
    );
    _progressionCtrl = TextEditingController(
      text: initial.chiefComplaint.progression,
    );
    _triggeringCausesCtrl = TextEditingController(
      text: initial.chiefComplaint.triggeringCauses,
    );
    _associatedSymptomsCtrl = TextEditingController(
      text: initial.chiefComplaint.associatedSymptoms,
    );

    _aggravatingCtrl = TextEditingController(
      text: initial.modalities.aggravatingFactors,
    );
    _amelioratingCtrl = TextEditingController(
      text: initial.modalities.amelioratingFactors,
    );
    _timePatternsCtrl = TextEditingController(
      text: initial.modalities.timePatterns,
    );
    _positionCtrl = TextEditingController(
      text: initial.modalities.positionModalities,
    );
    _motionCtrl = TextEditingController(
      text: initial.modalities.motionModalities,
    );
    _temperatureWeatherCtrl = TextEditingController(
      text: initial.modalities.temperatureWeather,
    );
    _foodDrinkModalitiesCtrl = TextEditingController(
      text: initial.modalities.foodDrinkModalities,
    );
    _otherTriggersCtrl = TextEditingController(
      text: initial.modalities.otherTriggers,
    );

    _appetiteCtrl = TextEditingController(
      text: initial.generalSymptoms.appetite,
    );
    _thirstCtrl = TextEditingController(text: initial.generalSymptoms.thirst);
    _thirstStyleCtrl = TextEditingController(
      text: initial.generalSymptoms.thirstStyle,
    );
    _stoolsCtrl = TextEditingController(text: initial.generalSymptoms.stools);
    _urineCtrl = TextEditingController(text: initial.generalSymptoms.urine);
    _skinCtrl = TextEditingController(text: initial.generalSymptoms.skinState);
    _perspirationCtrl = TextEditingController(
      text: initial.generalSymptoms.perspiration,
    );
    _perspLocationCtrl = TextEditingController(
      text: initial.generalSymptoms.perspirationLocation,
    );
    _perspOdourCtrl = TextEditingController(
      text: initial.generalSymptoms.perspirationOdour,
    );
    _energyCtrl = TextEditingController(
      text: initial.generalSymptoms.energyWeakness,
    );

    _rheumatologyCtrl = TextEditingController(
      text: initial.physicalSymptoms.rheumatologyJoints,
    );
    _cnsCtrl = TextEditingController(text: initial.physicalSymptoms.cnsNervous);
    _faceEntCtrl = TextEditingController(
      text: initial.physicalSymptoms.faceEnt,
    );
    _headVertigoCtrl = TextEditingController(
      text: initial.physicalSymptoms.headVertigoSymptoms,
    );
    _respiratoryCtrl = TextEditingController(
      text: initial.physicalSymptoms.respiratory,
    );
    _feverChillCtrl = TextEditingController(
      text: initial.physicalSymptoms.thermoregulationFever.isNotEmpty
          ? initial.physicalSymptoms.thermoregulationFever
          : initial.physicalSymptoms.feverChillStage,
    );
    _feverHeatCtrl = TextEditingController(
      text: initial.physicalSymptoms.feverHeatStage,
    );
    _feverSweatCtrl = TextEditingController(
      text: initial.physicalSymptoms.feverSweatStage,
    );
    _feverPeriodicityCtrl = TextEditingController(
      text: initial.physicalSymptoms.feverPeriodicity,
    );
    _coughTypeCtrl = TextEditingController(
      text: initial.physicalSymptoms.coughType,
    );
    _sputumDetailsCtrl = TextEditingController(
      text: initial.physicalSymptoms.sputumDetails,
    );
    _coughTasteCtrl = TextEditingController(
      text: initial.physicalSymptoms.coughTasteInMouth,
    );
    _digestiveStoolCtrl = TextEditingController(
      text: initial.physicalSymptoms.digestiveStoolDetails,
    );
    _painCharCtrl = TextEditingController(
      text: initial.physicalSymptoms.painCharacteristics,
    );
    _painLocCtrl = TextEditingController(
      text: initial.physicalSymptoms.painLocation,
    );
    _painModCtrl = TextEditingController(
      text: initial.physicalSymptoms.painModalities,
    );

    _mensesCycleCtrl = TextEditingController(
      text: initial.femaleReproductive.mensesCycle,
    );
    _mensesDurationCtrl = TextEditingController(
      text: initial.femaleReproductive.mensesDuration,
    );
    _flowCharCtrl = TextEditingController(
      text: initial.femaleReproductive.flowCharacter,
    );
    _menopauseCtrl = TextEditingController(
      text: initial.femaleReproductive.menopauseDetails,
    );
    _suppressionCtrl = TextEditingController(
      text: initial.femaleReproductive.menstrualSuppressionEffects,
    );
    _leucorrhoeaCtrl = TextEditingController(
      text: initial.femaleReproductive.leucorrhoeaDetails,
    );
    _obstetricCtrl = TextEditingController(
      text: initial.femaleReproductive.obstetricHistory,
    );

    _dispositionCtrl = TextEditingController(
      text: initial.mentalEmotional.disposition,
    );
    _anxietyCtrl = TextEditingController(
      text: initial.mentalEmotional.anxietyTriggers,
    );
    _companySolitudeCtrl = TextEditingController(
      text: initial.mentalEmotional.companyVsSolitude,
    );
    _consolationCtrl = TextEditingController(
      text: initial.mentalEmotional.reactionToConsolation,
    );
    _emotionalTriggersCtrl = TextEditingController(
      text: initial.mentalEmotional.emotionalAetiology,
    );
    _timeMoodCtrl = TextEditingController(
      text: initial.mentalEmotional.timeOfDayMood,
    );
    _behavioralCtrl = TextEditingController(
      text: initial.mentalEmotional.behavioralChanges,
    );
    _reactionToDiseaseCtrl = TextEditingController(
      text: initial.mentalEmotional.reactionToDisease,
    );
    _dullnessRestlessCtrl = TextEditingController(
      text: initial.mentalEmotional.dullnessVsRestlessness,
    );
    _facialExpressionCtrl = TextEditingController(
      text: initial.mentalEmotional.facialExpression,
    );
    _mentalShiftCtrl = TextEditingController(
      text: initial.mentalEmotional.mentalShiftSinceIllness,
    );
    _familyDynamicsCtrl = TextEditingController(
      text: initial.mentalEmotional.familyDynamics,
    );
    _spouseRelCtrl = TextEditingController(
      text: initial.mentalEmotional.spouseRelationship,
    );
    _childrenRelCtrl = TextEditingController(
      text: initial.mentalEmotional.childrenRelationship,
    );
    _inlawsRelCtrl = TextEditingController(
      text: initial.mentalEmotional.inlawsRelationship,
    );
    _colleaguesCtrl = TextEditingController(
      text: initial.mentalEmotional.colleaguesWorkStress,
    );
    _majorTensionsCtrl = TextEditingController(
      text: initial.mentalEmotional.majorTensions,
    );

    _sleepQualityCtrl = TextEditingController(
      text: initial.dreamsSleep.sleepQuality,
    );
    _sleepDisturbancesCtrl = TextEditingController(
      text: initial.dreamsSleep.sleepDisturbances,
    );
    _dreamCharCtrl = TextEditingController(
      text: initial.dreamsSleep.dreamCharacteristics,
    );

    _desireLevelCtrl = TextEditingController(
      text: initial.sexualHistory.desireLevel,
    );
    _sexualConcernsCtrl = TextEditingController(
      text: initial.sexualHistory.complaintsConcerns,
    );
    _sexualNotesCtrl = TextEditingController(text: initial.sexualHistory.notes);

    _pastIllnessesCtrl = TextEditingController(
      text: initial.medicalHistory.pastIllnesses,
    );
    _surgeriesCtrl = TextEditingController(
      text: initial.medicalHistory.surgicalHistory,
    );
    _medicationsCtrl = TextEditingController(
      text: initial.medicalHistory.pastMedications,
    );
    _allergiesCtrl = TextEditingController(
      text: initial.medicalHistory.allergies,
    );
    _vaccinationCtrl = TextEditingController(
      text: initial.medicalHistory.vaccinationReactions,
    );
    _familyHistoryCtrl = TextEditingController(
      text: initial.medicalHistory.familyHistory,
    );

    _constitutionCtrl = TextEditingController(
      text: initial.physicalExamination.constitutionBuild,
    );
    _tongueExamCtrl = TextEditingController(
      text: initial.physicalExamination.tongueExamination,
    );
    _pulseBpCtrl = TextEditingController(
      text: initial.physicalExamination.nailsPulseBP,
    );
    _sensitiveAreasCtrl = TextEditingController(
      text: initial.physicalExamination.sensitiveAreas,
    );
    _clinicalObservationsCtrl = TextEditingController(
      text: initial.physicalExamination.clinicalObservations,
    );

    _labReportsCtrl = TextEditingController(
      text: initial.investigations.labReports,
    );
    _imagingNotesCtrl = TextEditingController(
      text: initial.investigations.imagingDiagnosticNotes,
    );

    _peculiarSrpCtrl = TextEditingController(
      text: initial.peculiarSymptoms.peculiarSRP,
    );
    _keynoteObsCtrl = TextEditingController(
      text: initial.peculiarSymptoms.keynoteObservations,
    );

    _repertoryNotesCtrl = TextEditingController(
      text: initial.prescriptionNotes.repertorizationNotes,
    );
    _totalityRubricsCtrl = TextEditingController(
      text: initial.prescriptionNotes.totalityOfSymptoms,
    );
    _miasmCtrl = TextEditingController(
      text: initial.prescriptionNotes.miasmaticTendency,
    );
    _remedyCtrl = TextEditingController(
      text: initial.prescriptionNotes.prescribedRemedy,
    );
    _differentialRemediesCtrl = TextEditingController(
      text: initial.prescriptionNotes.differentialRemedies,
    );
    _potencyCtrl = TextEditingController(
      text: initial.prescriptionNotes.potency,
    );
    _repetitionCtrl = TextEditingController(
      text: initial.prescriptionNotes.repetitionScale,
    );
    _adviceDietCtrl = TextEditingController(
      text: initial.prescriptionNotes.adviceDiet,
    );

    _followUpResponseCtrl = TextEditingController(
      text: initial.followUp.responseRating,
    );
    _heringsLawCtrl = TextEditingController(
      text: initial.followUp.heringsLawDirection,
    );
    _clinicalChangesCtrl = TextEditingController(
      text: initial.followUp.clinicalChangesObserved,
    );
    _nextPrescriptionPlanCtrl = TextEditingController(
      text: initial.followUp.nextPrescriptionPlan,
    );
    _followUpNotesCtrl = TextEditingController(
      text: initial.followUp.followUpNotes,
    );
    _nextFollowUpDate = initial.followUp.nextFollowUpDate;

    _additionalNotesCtrl = TextEditingController(text: initial.additionalNotes);
  }

  void _disposeControllers() {
    _chiefProblemCtrl.dispose();
    _consultationReasonCtrl.dispose();
    _referralSourceCtrl.dispose();
    _priorHomeoExpCtrl.dispose();
    _perceivedCauseCtrl.dispose();
    _complaintCtrl.dispose();
    _locationCtrl.dispose();
    _sensationCtrl.dispose();
    _onsetCtrl.dispose();
    _durationCtrl.dispose();
    _frequencyCtrl.dispose();
    _progressionCtrl.dispose();
    _triggeringCausesCtrl.dispose();
    _associatedSymptomsCtrl.dispose();
    _aggravatingCtrl.dispose();
    _amelioratingCtrl.dispose();
    _timePatternsCtrl.dispose();
    _positionCtrl.dispose();
    _motionCtrl.dispose();
    _temperatureWeatherCtrl.dispose();
    _foodDrinkModalitiesCtrl.dispose();
    _otherTriggersCtrl.dispose();
    _appetiteCtrl.dispose();
    _thirstCtrl.dispose();
    _thirstStyleCtrl.dispose();
    _stoolsCtrl.dispose();
    _urineCtrl.dispose();
    _skinCtrl.dispose();
    _perspirationCtrl.dispose();
    _perspLocationCtrl.dispose();
    _perspOdourCtrl.dispose();
    _energyCtrl.dispose();
    _rheumatologyCtrl.dispose();
    _cnsCtrl.dispose();
    _faceEntCtrl.dispose();
    _headVertigoCtrl.dispose();
    _respiratoryCtrl.dispose();
    _feverChillCtrl.dispose();
    _feverHeatCtrl.dispose();
    _feverSweatCtrl.dispose();
    _feverPeriodicityCtrl.dispose();
    _coughTypeCtrl.dispose();
    _sputumDetailsCtrl.dispose();
    _coughTasteCtrl.dispose();
    _digestiveStoolCtrl.dispose();
    _painCharCtrl.dispose();
    _painLocCtrl.dispose();
    _painModCtrl.dispose();
    _mensesCycleCtrl.dispose();
    _mensesDurationCtrl.dispose();
    _flowCharCtrl.dispose();
    _menopauseCtrl.dispose();
    _suppressionCtrl.dispose();
    _leucorrhoeaCtrl.dispose();
    _obstetricCtrl.dispose();
    _dispositionCtrl.dispose();
    _anxietyCtrl.dispose();
    _companySolitudeCtrl.dispose();
    _consolationCtrl.dispose();
    _emotionalTriggersCtrl.dispose();
    _timeMoodCtrl.dispose();
    _behavioralCtrl.dispose();
    _reactionToDiseaseCtrl.dispose();
    _dullnessRestlessCtrl.dispose();
    _facialExpressionCtrl.dispose();
    _mentalShiftCtrl.dispose();
    _familyDynamicsCtrl.dispose();
    _spouseRelCtrl.dispose();
    _childrenRelCtrl.dispose();
    _inlawsRelCtrl.dispose();
    _colleaguesCtrl.dispose();
    _majorTensionsCtrl.dispose();
    _sleepQualityCtrl.dispose();
    _sleepDisturbancesCtrl.dispose();
    _dreamCharCtrl.dispose();
    _desireLevelCtrl.dispose();
    _sexualConcernsCtrl.dispose();
    _sexualNotesCtrl.dispose();
    _pastIllnessesCtrl.dispose();
    _surgeriesCtrl.dispose();
    _medicationsCtrl.dispose();
    _allergiesCtrl.dispose();
    _vaccinationCtrl.dispose();
    _familyHistoryCtrl.dispose();
    _constitutionCtrl.dispose();
    _tongueExamCtrl.dispose();
    _pulseBpCtrl.dispose();
    _sensitiveAreasCtrl.dispose();
    _clinicalObservationsCtrl.dispose();
    _labReportsCtrl.dispose();
    _imagingNotesCtrl.dispose();
    _peculiarSrpCtrl.dispose();
    _keynoteObsCtrl.dispose();
    _repertoryNotesCtrl.dispose();
    _totalityRubricsCtrl.dispose();
    _miasmCtrl.dispose();
    _remedyCtrl.dispose();
    _differentialRemediesCtrl.dispose();
    _potencyCtrl.dispose();
    _repetitionCtrl.dispose();
    _adviceDietCtrl.dispose();
    _followUpResponseCtrl.dispose();
    _heringsLawCtrl.dispose();
    _clinicalChangesCtrl.dispose();
    _nextPrescriptionPlanCtrl.dispose();
    _followUpNotesCtrl.dispose();
    _additionalNotesCtrl.dispose();
    _extCtrl.dispose();
  }

  HomeopathyCaseSheet _buildSheetFromForm({required bool isCompleted}) {
    final genSymptoms = _extCtrl.updateGeneralSymptoms(
      _sheet.generalSymptoms.copyWith(
        appetite: _appetiteCtrl.text.trim(),
        thirst: _thirstCtrl.text.trim(),
        thirstStyle: _thirstStyleCtrl.text.trim(),
        stools: _stoolsCtrl.text.trim(),
        urine: _urineCtrl.text.trim(),
        skinState: _skinCtrl.text.trim(),
        perspiration: _perspirationCtrl.text.trim(),
        perspirationLocation: _perspLocationCtrl.text.trim(),
        perspirationOdour: _perspOdourCtrl.text.trim(),
        energyWeakness: _energyCtrl.text.trim(),
      ),
    );

    final mindSymptoms = _extCtrl.updateMentalEmotional(
      _sheet.mentalEmotional.copyWith(
        disposition: _dispositionCtrl.text.trim(),
        anxietyTriggers: _anxietyCtrl.text.trim(),
        companyVsSolitude: _companySolitudeCtrl.text.trim(),
        reactionToConsolation: _consolationCtrl.text.trim(),
        emotionalAetiology: _emotionalTriggersCtrl.text.trim(),
        timeOfDayMood: _timeMoodCtrl.text.trim(),
        behavioralChanges: _behavioralCtrl.text.trim(),
        reactionToDisease: _reactionToDiseaseCtrl.text.trim(),
        dullnessVsRestlessness: _dullnessRestlessCtrl.text.trim(),
        facialExpression: _facialExpressionCtrl.text.trim(),
        mentalShiftSinceIllness: _mentalShiftCtrl.text.trim(),
        familyDynamics: _familyDynamicsCtrl.text.trim(),
        spouseRelationship: _spouseRelCtrl.text.trim(),
        childrenRelationship: _childrenRelCtrl.text.trim(),
        inlawsRelationship: _inlawsRelCtrl.text.trim(),
        colleaguesWorkStress: _colleaguesCtrl.text.trim(),
        majorTensions: _majorTensionsCtrl.text.trim(),
      ),
    );

    final dreamsSymptoms = _extCtrl.updateDreamsSleep(
      _sheet.dreamsSleep.copyWith(
        sleepQuality: _sleepQualityCtrl.text.trim(),
        sleepDisturbances: _sleepDisturbancesCtrl.text.trim(),
        dreamCharacteristics: _dreamCharCtrl.text.trim(),
      ),
    );

    final childHist = _extCtrl.buildChildhoodHistory(_sheet.childhoodHistory);
    final pediaSheet = _extCtrl.buildChildrenCaseSheet(
      _sheet.childrenCaseSheet,
    );
    final femEndo = _extCtrl.buildFemaleEndocrine(_sheet.femaleEndocrine);
    final acute = _extCtrl.buildAcuteSheet(_sheet.acuteSheet);

    return _sheet.copyWith(
      isCompleted: isCompleted,
      caseSheetCategory: _category,
      overview: _sheet.overview.copyWith(
        chiefProblem: _chiefProblemCtrl.text.trim(),
        consultationReason: _consultationReasonCtrl.text.trim(),
        referralSource: _referralSourceCtrl.text.trim(),
        priorHomeopathyExperience: _priorHomeoExpCtrl.text.trim(),
        patientPerceivedCause: _perceivedCauseCtrl.text.trim(),
      ),
      chiefComplaint: _sheet.chiefComplaint.copyWith(
        complaint: _complaintCtrl.text.trim(),
        location: _locationCtrl.text.trim(),
        sensationDescription: _sensationCtrl.text.trim(),
        onset: _onsetCtrl.text.trim(),
        duration: _durationCtrl.text.trim(),
        frequency: _frequencyCtrl.text.trim(),
        progression: _progressionCtrl.text.trim(),
        triggeringCauses: _triggeringCausesCtrl.text.trim(),
        associatedSymptoms: _associatedSymptomsCtrl.text.trim(),
      ),
      modalities: _sheet.modalities.copyWith(
        aggravatingFactors: _aggravatingCtrl.text.trim(),
        amelioratingFactors: _amelioratingCtrl.text.trim(),
        timePatterns: _timePatternsCtrl.text.trim(),
        positionModalities: _positionCtrl.text.trim(),
        motionModalities: _motionCtrl.text.trim(),
        temperatureWeather: _temperatureWeatherCtrl.text.trim(),
        foodDrinkModalities: _foodDrinkModalitiesCtrl.text.trim(),
        otherTriggers: _otherTriggersCtrl.text.trim(),
      ),
      generalSymptoms: genSymptoms,
      physicalSymptoms: _sheet.physicalSymptoms.copyWith(
        rheumatologyJoints: _rheumatologyCtrl.text.trim(),
        cnsNervous: _cnsCtrl.text.trim(),
        faceEnt: _faceEntCtrl.text.trim(),
        headVertigoSymptoms: _headVertigoCtrl.text.trim(),
        respiratory: _respiratoryCtrl.text.trim(),
        thermoregulationFever: _feverChillCtrl.text.trim(),
        feverChillStage: _feverChillCtrl.text.trim(),
        feverHeatStage: _feverHeatCtrl.text.trim(),
        feverSweatStage: _feverSweatCtrl.text.trim(),
        feverPeriodicity: _feverPeriodicityCtrl.text.trim(),
        coughType: _coughTypeCtrl.text.trim(),
        sputumDetails: _sputumDetailsCtrl.text.trim(),
        coughTasteInMouth: _coughTasteCtrl.text.trim(),
        digestiveStoolDetails: _digestiveStoolCtrl.text.trim(),
        painCharacteristics: _painCharCtrl.text.trim(),
        painLocation: _painLocCtrl.text.trim(),
        painModalities: _painModCtrl.text.trim(),
      ),
      femaleReproductive: _sheet.femaleReproductive.copyWith(
        mensesCycle: _mensesCycleCtrl.text.trim(),
        mensesDuration: _mensesDurationCtrl.text.trim(),
        flowCharacter: _flowCharCtrl.text.trim(),
        menopauseDetails: _menopauseCtrl.text.trim(),
        menstrualSuppressionEffects: _suppressionCtrl.text.trim(),
        leucorrhoeaDetails: _leucorrhoeaCtrl.text.trim(),
        obstetricHistory: _obstetricCtrl.text.trim(),
      ),
      mentalEmotional: mindSymptoms,
      dreamsSleep: dreamsSymptoms,
      childhoodHistory: childHist,
      childrenCaseSheet: pediaSheet,
      femaleEndocrine: femEndo,
      acuteSheet: acute,
      sexualHistory: _sheet.sexualHistory.copyWith(
        desireLevel: _desireLevelCtrl.text.trim(),
        complaintsConcerns: _sexualConcernsCtrl.text.trim(),
        notes: _sexualNotesCtrl.text.trim(),
      ),
      medicalHistory: _sheet.medicalHistory.copyWith(
        pastIllnesses: _pastIllnessesCtrl.text.trim(),
        surgicalHistory: _surgeriesCtrl.text.trim(),
        pastMedications: _medicationsCtrl.text.trim(),
        allergies: _allergiesCtrl.text.trim(),
        vaccinationReactions: _vaccinationCtrl.text.trim(),
        familyHistory: _familyHistoryCtrl.text.trim(),
      ),
      physicalExamination: _sheet.physicalExamination.copyWith(
        constitutionBuild: _constitutionCtrl.text.trim(),
        tongueExamination: _tongueExamCtrl.text.trim(),
        nailsPulseBP: _pulseBpCtrl.text.trim(),
        sensitiveAreas: _sensitiveAreasCtrl.text.trim(),
        clinicalObservations: _clinicalObservationsCtrl.text.trim(),
      ),
      investigations: _sheet.investigations.copyWith(
        labReports: _labReportsCtrl.text.trim(),
        imagingDiagnosticNotes: _imagingNotesCtrl.text.trim(),
      ),
      peculiarSymptoms: _sheet.peculiarSymptoms.copyWith(
        peculiarSRP: _peculiarSrpCtrl.text.trim(),
        keynoteObservations: _keynoteObsCtrl.text.trim(),
      ),
      prescriptionNotes: _sheet.prescriptionNotes.copyWith(
        repertorizationNotes: _repertoryNotesCtrl.text.trim(),
        totalityOfSymptoms: _totalityRubricsCtrl.text.trim(),
        miasmaticTendency: _miasmCtrl.text.trim(),
        prescribedRemedy: _remedyCtrl.text.trim(),
        differentialRemedies: _differentialRemediesCtrl.text.trim(),
        potency: _potencyCtrl.text.trim(),
        repetitionScale: _repetitionCtrl.text.trim(),
        adviceDiet: _adviceDietCtrl.text.trim(),
      ),
      followUp: _sheet.followUp.copyWith(
        responseRating: _followUpResponseCtrl.text.trim(),
        heringsLawDirection: _heringsLawCtrl.text.trim(),
        clinicalChangesObserved: _clinicalChangesCtrl.text.trim(),
        nextPrescriptionPlan: _nextPrescriptionPlanCtrl.text.trim(),
        nextFollowUpDate: _nextFollowUpDate,
        followUpNotes: _followUpNotesCtrl.text.trim(),
      ),
      additionalNotes: _additionalNotesCtrl.text.trim(),
    );
  }

  void _populateControllersFromSheet(HomeopathyCaseSheet s) {
    _chiefProblemCtrl.text = s.overview.chiefProblem;
    _consultationReasonCtrl.text = s.overview.consultationReason;
    _referralSourceCtrl.text = s.overview.referralSource;
    _priorHomeoExpCtrl.text = s.overview.priorHomeopathyExperience;
    _perceivedCauseCtrl.text = s.overview.patientPerceivedCause;
    _complaintCtrl.text = s.chiefComplaint.complaint;
    _locationCtrl.text = s.chiefComplaint.location;
    _sensationCtrl.text = s.chiefComplaint.sensationDescription;
    _onsetCtrl.text = s.chiefComplaint.onset;
    _durationCtrl.text = s.chiefComplaint.duration;
    _frequencyCtrl.text = s.chiefComplaint.frequency;
    _progressionCtrl.text = s.chiefComplaint.progression;
    _triggeringCausesCtrl.text = s.chiefComplaint.triggeringCauses;
    _associatedSymptomsCtrl.text = s.chiefComplaint.associatedSymptoms;
    _aggravatingCtrl.text = s.modalities.aggravatingFactors;
    _amelioratingCtrl.text = s.modalities.amelioratingFactors;
    _timePatternsCtrl.text = s.modalities.timePatterns;
    _positionCtrl.text = s.modalities.positionModalities;
    _motionCtrl.text = s.modalities.motionModalities;
    _temperatureWeatherCtrl.text = s.modalities.temperatureWeather;
    _foodDrinkModalitiesCtrl.text = s.modalities.foodDrinkModalities;
    _otherTriggersCtrl.text = s.modalities.otherTriggers;
    _appetiteCtrl.text = s.generalSymptoms.appetite;
    _thirstCtrl.text = s.generalSymptoms.thirst;
    _thirstStyleCtrl.text = s.generalSymptoms.thirstStyle;
    _perspirationCtrl.text = s.generalSymptoms.perspiration;
    _perspLocationCtrl.text = s.generalSymptoms.perspirationLocation;
    _perspOdourCtrl.text = s.generalSymptoms.perspirationOdour;
    _stoolsCtrl.text = s.generalSymptoms.stools;
    _urineCtrl.text = s.generalSymptoms.urine;
    _skinCtrl.text = s.generalSymptoms.skinState;
    _energyCtrl.text = s.generalSymptoms.energyWeakness;
    _headVertigoCtrl.text = s.physicalSymptoms.headVertigoSymptoms;
    _respiratoryCtrl.text = s.physicalSymptoms.respiratory;
    _coughTypeCtrl.text = s.physicalSymptoms.coughType;
    _sputumDetailsCtrl.text = s.physicalSymptoms.sputumDetails;
    _coughTasteCtrl.text = s.physicalSymptoms.coughTasteInMouth;
    _feverChillCtrl.text = s.physicalSymptoms.feverChillStage;
    _feverHeatCtrl.text = s.physicalSymptoms.feverHeatStage;
    _feverSweatCtrl.text = s.physicalSymptoms.feverSweatStage;
    _feverPeriodicityCtrl.text = s.physicalSymptoms.feverPeriodicity;
    _digestiveStoolCtrl.text = s.physicalSymptoms.digestiveStoolDetails;
    _rheumatologyCtrl.text = s.physicalSymptoms.rheumatologyJoints;
    _cnsCtrl.text = s.physicalSymptoms.cnsNervous;
    _faceEntCtrl.text = s.physicalSymptoms.faceEnt;
    _painCharCtrl.text = s.physicalSymptoms.painCharacteristics;
    _painLocCtrl.text = s.physicalSymptoms.painLocation;
    _painModCtrl.text = s.physicalSymptoms.painModalities;
    _mensesCycleCtrl.text = s.femaleReproductive.mensesCycle;
    _mensesDurationCtrl.text = s.femaleReproductive.mensesDuration;
    _flowCharCtrl.text = s.femaleReproductive.flowCharacter;
    _menopauseCtrl.text = s.femaleReproductive.menopauseDetails;
    _suppressionCtrl.text = s.femaleReproductive.menstrualSuppressionEffects;
    _leucorrhoeaCtrl.text = s.femaleReproductive.leucorrhoeaDetails;
    _obstetricCtrl.text = s.femaleReproductive.obstetricHistory;
    _dispositionCtrl.text = s.mentalEmotional.disposition;
    _anxietyCtrl.text = s.mentalEmotional.anxietyTriggers;
    _companySolitudeCtrl.text = s.mentalEmotional.companyVsSolitude;
    _consolationCtrl.text = s.mentalEmotional.reactionToConsolation;
    _emotionalTriggersCtrl.text = s.mentalEmotional.emotionalAetiology;
    _reactionToDiseaseCtrl.text = s.mentalEmotional.reactionToDisease;
    _dullnessRestlessCtrl.text = s.mentalEmotional.dullnessVsRestlessness;
    _facialExpressionCtrl.text = s.mentalEmotional.facialExpression;
    _mentalShiftCtrl.text = s.mentalEmotional.mentalShiftSinceIllness;
    _familyDynamicsCtrl.text = s.mentalEmotional.familyDynamics;
    _spouseRelCtrl.text = s.mentalEmotional.spouseRelationship;
    _childrenRelCtrl.text = s.mentalEmotional.childrenRelationship;
    _inlawsRelCtrl.text = s.mentalEmotional.inlawsRelationship;
    _colleaguesCtrl.text = s.mentalEmotional.colleaguesWorkStress;
    _majorTensionsCtrl.text = s.mentalEmotional.majorTensions;
    _sleepQualityCtrl.text = s.dreamsSleep.sleepQuality;
    _sleepDisturbancesCtrl.text = s.dreamsSleep.sleepDisturbances;
    _dreamCharCtrl.text = s.dreamsSleep.dreamCharacteristics;
    _pastIllnessesCtrl.text = s.medicalHistory.pastIllnesses;
    _surgeriesCtrl.text = s.medicalHistory.surgicalHistory;
    _medicationsCtrl.text = s.medicalHistory.pastMedications;
    _allergiesCtrl.text = s.medicalHistory.allergies;
    _vaccinationCtrl.text = s.medicalHistory.vaccinationReactions;
    _familyHistoryCtrl.text = s.medicalHistory.familyHistory;
    _constitutionCtrl.text = s.physicalExamination.constitutionBuild;
    _tongueExamCtrl.text = s.physicalExamination.tongueExamination;
    _pulseBpCtrl.text = s.physicalExamination.nailsPulseBP;
    _sensitiveAreasCtrl.text = s.physicalExamination.sensitiveAreas;
    _clinicalObservationsCtrl.text = s.physicalExamination.clinicalObservations;
    _labReportsCtrl.text = s.investigations.labReports;
    _imagingNotesCtrl.text = s.investigations.imagingDiagnosticNotes;
    _peculiarSrpCtrl.text = s.peculiarSymptoms.peculiarSRP;
    _keynoteObsCtrl.text = s.peculiarSymptoms.keynoteObservations;
    _repertoryNotesCtrl.text = s.prescriptionNotes.repertorizationNotes;
    _totalityRubricsCtrl.text = s.prescriptionNotes.totalityOfSymptoms;
    _miasmCtrl.text = s.prescriptionNotes.miasmaticTendency;
    _remedyCtrl.text = s.prescriptionNotes.prescribedRemedy;
    _differentialRemediesCtrl.text = s.prescriptionNotes.differentialRemedies;
    _potencyCtrl.text = s.prescriptionNotes.potency;
    _repetitionCtrl.text = s.prescriptionNotes.repetitionScale;
    _adviceDietCtrl.text = s.prescriptionNotes.adviceDiet;
    _followUpResponseCtrl.text = s.followUp.responseRating;
    _heringsLawCtrl.text = s.followUp.heringsLawDirection;
    _clinicalChangesCtrl.text = s.followUp.clinicalChangesObserved;
    _nextPrescriptionPlanCtrl.text = s.followUp.nextPrescriptionPlan;
    _followUpNotesCtrl.text = s.followUp.followUpNotes;
    _nextFollowUpDate = s.followUp.nextFollowUpDate;
    _additionalNotesCtrl.text = s.additionalNotes;
    _category = s.caseSheetCategory;
    _extCtrl.populateFromSheet(s);
  }
}

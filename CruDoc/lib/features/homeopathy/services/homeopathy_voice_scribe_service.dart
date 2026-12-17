import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_ai/firebase_ai.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/services/gateway_gemini.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/utils/json_isolate.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';

/// Service that leverages Gemini 2.0 Flash to extract structured homeopathic case
/// data (Chief complaint, Modalities, Generals, Physicals, Mind, Totality, Remedy)
/// from clinical speech or consultation transcripts.
class HomeopathyVoiceScribeService {
  HomeopathyVoiceScribeService._();
  static final instance = HomeopathyVoiceScribeService._();

  // gemini-2.0-flash was shut down on 1 Jun 2026; every call to it failed.
  static const String _model = GeminiJsonClient.fallbackModel;
  static const String _baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models';

  /// Resolves optional developer Gemini key via explicit --dart-define.
  /// NOTE: Firebase client key is NEVER used as a fallback to prevent secret misuse.
  String get _apiKey {
    const envKey = String.fromEnvironment('GEMINI_API_KEY');
    return envKey;
  }

  /// System prompt instructing Gemini on homeopathic case synthesis
  static const String _systemPrompt = '''
You are an expert Homeopathic Clinical Scribe assistant.
Your task is to analyze a doctor's spoken case notes or patient consultation transcript, and extract the clinical details into structured JSON matching a Homeopathy Case Sheet.

CRITICAL INSTRUCTIONS:
1. ONLY extract information that was explicitly mentioned or clearly described in the narrative.
2. If a field was not mentioned in the recording, leave it as an empty string "" or empty array [].
3. For thermalState, value MUST be one of: "chilly", "hot", "ambithermal", or "unspecified".
4. For caseType, value MUST be one of: "chronic" or "acute".
5. For cravingsDesires and fears, map mentioned items to simple descriptive strings.
6. For reactionToConsolation, identify if patient is aggravated, ameliorated (soothed), or indifferent.
7. unclear: name anything you could not make out clearly or that may be misheard, especially remedy names, potencies, doses and numbers. Use an empty string if everything was clear. Never guess a remedy or potency to fill a field: leave it empty and mention it in unclear.
8. Return ONLY a valid, raw JSON object with NO markdown formatting, NO backticks (```json), and NO extra explanations.

JSON SCHEMA STRUCTURE:
{
  "unclear": "string",
  "overview": {
    "caseType": "acute" or "chronic",
    "chiefProblem": "string",
    "consultationReason": "string",
    "referralSource": "string",
    "priorHomeopathyExperience": "string",
    "patientPerceivedCause": "string"
  },
  "chiefComplaint": {
    "complaint": "string",
    "location": "string",
    "sensationDescription": "string",
    "onset": "string",
    "duration": "string",
    "frequency": "string",
    "progression": "string",
    "triggeringCauses": "string",
    "associatedSymptoms": "string"
  },
  "modalities": {
    "aggravatingFactors": "string",
    "amelioratingFactors": "string",
    "timePatterns": "string",
    "positionModalities": "string",
    "motionModalities": "string",
    "temperatureWeather": "string",
    "foodDrinkModalities": "string",
    "otherTriggers": "string"
  },
  "caseSheetCategory": "general" | "children" | "femaleEndocrine" | "acute",
  "generalSymptoms": {
    "thermalState": "chilly" | "hot" | "ambithermal" | "unspecified",
    "appetite": "string",
    "thirst": "string",
    "thirstStyle": "string",
    "hungerTime": "string",
    "hungerReaction": "string",
    "eatingSpeed": "string",
    "thirstTime": "string",
    "tasteChanges": "string",
    "cravingsDesires": ["string"],
    "aversionsDislikes": ["string"],
    "perspiration": "string",
    "perspirationLocation": "string",
    "perspirationOdour": "string",
    "stools": "string",
    "urine": "string",
    "skinState": "string",
    "energyWeakness": "string"
  },
  "physicalSymptoms": {
    "rheumatologyJoints": "string",
    "faceEnt": "string",
    "headVertigoSymptoms": "string",
    "respiratory": "string",
    "coughType": "string",
    "sputumDetails": "string",
    "coughTasteInMouth": "string",
    "feverChillStage": "string",
    "feverHeatStage": "string",
    "feverSweatStage": "string",
    "feverPeriodicity": "string",
    "digestiveStoolDetails": "string",
    "cnsNervous": "string",
    "painCharacteristics": "string",
    "painLocation": "string",
    "painModalities": "string"
  },
  "mentalEmotional": {
    "disposition": "string",
    "fears": ["string"],
    "anxietyTriggers": "string",
    "companyVsSolitude": "string",
    "reactionToConsolation": "string",
    "emotionalAetiology": "string",
    "reactionToDisease": "string",
    "dullnessVsRestlessness": "string",
    "facialExpression": "string",
    "mentalShiftSinceIllness": "string",
    "familyDynamics": "string",
    "spouseRelationship": "string",
    "childrenRelationship": "string",
    "inlawsRelationship": "string",
    "colleaguesWorkStress": "string",
    "majorTensions": "string",
    "upsetWorryTriggers": "string",
    "fearDetails": "string",
    "introvertExtrovert": "string",
    "stressHistory": "string",
    "relationshipStress": "string",
    "stressCopingMethods": "string",
    "sensitivityDetails": "string",
    "fixedHabits": "string",
    "angerBodySymptoms": "string",
    "companyPreference": "string",
    "disorderSensitivity": "string",
    "greatestGrief": "string",
    "greatestJoys": "string",
    "deeplyLikedActivities": "string",
    "deeplyDislikedMatters": "string",
    "disagreeableMindAspects": "string",
    "lifeSituationPicture": "string"
  },
  "dreamsSleep": {
    "sleepQuality": "string",
    "sleepDisturbances": "string",
    "dreamCharacteristics": "string",
    "sleepPosture": "string",
    "sleepPositionRestrictions": "string",
    "sleepBehaviors": "string",
    "childhoodDreams": "string"
  },
  "childhoodHistory": {
    "childhoodNature": "string",
    "childhoodHabits": "string",
    "childhoodFears": "string",
    "childhoodDreams": "string",
    "childhoodRelationships": "string",
    "childhoodSensitivities": "string"
  },
  "childrenCaseSheet": {
    "coldOrHeatSensitive": "string",
    "behaviorWhenUpset": "string",
    "whatMakesHappy": "string",
    "schoolBehavior": "string",
    "graspingIntelligenceScore": "number 1-10",
    "childTypeDescription": "string",
    "vaccinationHistory": "string",
    "favoriteSport": "string",
    "attitudeToParents": "string",
    "pastMedicalHistory": "string",
    "maturityLevel": "string",
    "familyProblemsReaction": "string",
    "introvertExtrovert": "string",
    "independenceLevel": "string",
    "dailyWaterIntake": "string",
    "birthComplications": "string",
    "motherPregnancyHistory": "string",
    "motherMedicalHistory": "string",
    "familyHealthHereditary": "string",
    "walkingTeethingAge": "string",
    "abnormalBehaviors": "string",
    "childFears": "string",
    "sleepingHabits": "string",
    "abnormalCravings": "string",
    "wormsProblems": "string",
    "headNoseThroat": "string",
    "coughRespiration": "string",
    "stomachAppetite": "string",
    "stoolUrinary": "string",
    "sexualAwareness": "string",
    "additionalChildInfo": "string"
  },
  "femaleEndocrine": {
    "medicalDiagnosis": "string",
    "howAndWhenStarted": "string",
    "physiologicalCauseTrigger": "string",
    "emotionalTriggers": "string",
    "diseaseManifestationLocation": "string",
    "otherOrgansInvolved": "string",
    "goitreDetails": "string",
    "glandsProblems": "string",
    "skinSymptoms": "string",
    "cardiacCirculatorySymptoms": "string",
    "stagesOfLifeChildhood": "string",
    "stagesOfLifePuberty": "string",
    "stagesOfLifePregnancy": "string",
    "stagesOfLifePostPartum": "string",
    "stagesOfLifeMenopause": "string",
    "physicalWeakness": "string"
  },
  "acuteSheet": {
    "howKnewAboutUs": "string",
    "priorHomeopathyUse": "string",
    "causeOfComplaint": "string",
    "otherProblems": "string",
    "mentalConditionDuringSuffering": "string",
    "waterRequirement": "string",
    "sweatDetails": "string",
    "postureModalities": "string",
    "sleepStoolUrination": "string",
    "overallHealthHistory": "string",
    "feverDetails": "string",
    "specialUncommonSymptoms": "string",
    "coughRespirationDetails": "string",
    "additionalCoughInfo": "string",
    "looseDryCough": "string",
    "diarrheaDysenteryConstipation": "string",
    "bodyPains": "string",
    "additionalInfo": "string"
  },
  "prescriptionNotes": {
    "prescribedRemedy": "string",
    "potency": "string",
    "repetitionScale": "string",
    "totalityOfSymptoms": "string",
    "differentialRemedies": "string",
    "repertorizationNotes": "string",
    "miasmaticTendency": "string",
    "adviceDiet": "string"
  },
  "followUp": {
    "responseRating": "string",
    "heringsLawDirection": "string",
    "clinicalChangesObserved": "string",
    "nextPrescriptionPlan": "string",
    "followUpNotes": "string"
  }
}
''';

  /// Reads a spoken consultation or dictation transcript and proposes what
  /// to fill in on [existingSheet]; see [CaseSheetScribeResult]. Nothing is
  /// applied here: the doctor reviews the proposal first.
  ///
  /// Throws [CaseScribeException] when nothing could be read.
  Future<CaseSheetScribeResult> extractFromTranscript(
    String transcript, {
    required HomeopathyCaseSheet existingSheet,
    List<String> maskNames = const [],
  }) async {
    if (transcript.trim().isEmpty) {
      throw const CaseScribeException('Nothing was heard in the recording.');
    }

    // Names, phone numbers and e-mails never go up with the transcript.
    transcript = scrubPii(transcript, names: maskNames);
    final prompt = 'TRANSCRIPT TO PARSE:\n"""\n$transcript\n"""';

    String rawJsonResponse = '';

    if (GatewayClient.instance.enabled) {
      try {
        final resp = await GatewayGemini.generate(
          model: _model,
          systemInstruction: _systemPrompt,
          contents: GatewayGemini.contentsFrom([Content.text(prompt)]),
          generationConfig: const {
            'temperature': 0.1,
            'maxOutputTokens': 2048,
            'responseMimeType': 'application/json',
          },
          timeout: const Duration(seconds: 15),
        );
        final usage = GatewayGemini.usageOf(resp);
        ApiUsage.record(
          ApiService.gemini,
          feature: 'homeopathy_voice',
          inputTokens: usage.inputTokens,
          outputTokens: usage.outputTokens,
        );
        rawJsonResponse = GatewayGemini.textOf(resp).trim();
      } catch (e) {
        ApiUsage.record(
          ApiService.gemini,
          feature: 'homeopathy_voice',
          error: true,
        );
        debugPrint('[HomeopathyVoiceScribeService] Gateway failed: $e');
      }
    } else {
      // Attempt 1: Firebase AI SDK
      try {
        final model = FirebaseAI.googleAI().generativeModel(
          model: _model,
          systemInstruction: Content.text(_systemPrompt),
        );

        final response = await model
            .generateContent([Content.text(prompt)])
            .timeout(const Duration(seconds: 15));

        rawJsonResponse = response.text?.trim() ?? '';
      } catch (e) {
        debugPrint(
          '[HomeopathyVoiceScribeService] Firebase AI failed, trying REST: $e',
        );
      }

      // Attempt 2: Production Secure Route: Firebase Cloud Function (Server-Side Secret Management)
      if (rawJsonResponse.isEmpty) {
        try {
          // CallableClient: the cloud_functions plugin has no Windows build.
          final data = await CallableClient()
              .call('extractHomeopathyCaseSheet', {'transcript': transcript})
              .timeout(const Duration(seconds: 15));
          if (data is Map) {
            if (data['caseSheet'] is Map) {
              rawJsonResponse = jsonEncode(data['caseSheet']);
            } else if (data['rawResponse'] is String) {
              rawJsonResponse = data['rawResponse'] as String;
            }
          }
        } catch (e) {
          debugPrint('[HomeopathyVoiceScribeService] Cloud Function note: $e');
        }
      }

      // Attempt 3: Optional Direct REST Fallback (only if explicit developer key provided via --dart-define)
      if (rawJsonResponse.isEmpty) {
        try {
          final apiKey = _apiKey;
          if (apiKey.isNotEmpty) {
            final url = Uri.parse(
              '$_baseUrl/$_model:generateContent?key=$apiKey',
            );
            final response = await http
                .post(
                  url,
                  headers: {'Content-Type': 'application/json'},
                  body: jsonEncode({
                    'systemInstruction': {
                      'parts': [
                        {'text': _systemPrompt},
                      ],
                    },
                    'contents': [
                      {
                        'role': 'user',
                        'parts': [
                          {'text': prompt},
                        ],
                      },
                    ],
                    'generationConfig': {
                      'temperature': 0.1,
                      'maxOutputTokens': 2048,
                      'responseMimeType': 'application/json',
                    },
                  }),
                )
                .timeout(const Duration(seconds: 15));
            ApiUsage.recordGeminiRest(
              response.statusCode,
              response.body,
              feature: 'homeopathy_voice',
            );

            if (response.statusCode == 200) {
              final body =
                  await decodeJsonInBackground(response.body)
                      as Map<String, dynamic>;
              final candidates = body['candidates'] as List<dynamic>?;
              if (candidates != null && candidates.isNotEmpty) {
                final content =
                    candidates[0]['content'] as Map<String, dynamic>?;
                final parts = content?['parts'] as List<dynamic>?;
                if (parts != null && parts.isNotEmpty) {
                  rawJsonResponse = parts[0]['text'] as String? ?? '';
                }
              }
            }
          }
        } catch (e) {
          debugPrint('[HomeopathyVoiceScribeService] REST fallback failed: $e');
        }
      }
    }

    if (rawJsonResponse.isEmpty) {
      throw const CaseScribeException(
        "The AI couldn't be reached to read the consultation. Try again.",
      );
    }

    return parseCaseSheetProposal(rawJsonResponse, existingSheet: existingSheet);
  }

  /// Parses JSON output from Gemini into [existingSheet], filling only its
  /// empty fields. Returns [existingSheet] unchanged if the JSON is unusable.
  HomeopathyCaseSheet parseJsonIntoSheet(
    String rawJson, {
    required HomeopathyCaseSheet existingSheet,
  }) {
    try {
      return parseCaseSheetProposal(rawJson, existingSheet: existingSheet).sheet;
    } on CaseScribeException {
      return existingSheet;
    }
  }

  /// What the AI's JSON would fill in on [existingSheet], and where it heard
  /// something different from what the doctor already wrote.
  ///
  /// Throws [CaseScribeException] if the JSON is unusable.
  CaseSheetScribeResult parseCaseSheetProposal(
    String rawJson, {
    required HomeopathyCaseSheet existingSheet,
  }) {
    _filled = [];
    _differs = [];
    try {
      var cleaned = rawJson.trim();
      if (cleaned.startsWith('```json')) {
        cleaned = cleaned.substring(7);
      }
      if (cleaned.startsWith('```')) {
        cleaned = cleaned.substring(3);
      }
      if (cleaned.endsWith('```')) {
        cleaned = cleaned.substring(0, cleaned.length - 3);
      }
      cleaned = cleaned.trim();

      final data = jsonDecode(cleaned) as Map<String, dynamic>;

      // Overview
      final overviewData = data['overview'] as Map<String, dynamic>? ?? {};
      final parsedCaseType = _mergeChoice(
        'overview.caseType',
        existingSheet.overview.caseType,
        overviewData['caseType'] != null
            ? HomeopathyCaseType.fromString(overviewData['caseType'].toString())
            : null,
        unset: HomeopathyCaseType.chronic,
      );

      final updatedOverview = existingSheet.overview.copyWith(
        caseType: parsedCaseType,
        chiefProblem: _mergeString(
          'overview.chiefProblem',
          existingSheet.overview.chiefProblem,
          overviewData['chiefProblem'],
        ),
        consultationReason: _mergeString(
          'overview.consultationReason',
          existingSheet.overview.consultationReason,
          overviewData['consultationReason'],
        ),
        referralSource: _mergeString(
          'overview.referralSource',
          existingSheet.overview.referralSource,
          overviewData['referralSource'],
        ),
        priorHomeopathyExperience: _mergeString(
          'overview.priorHomeopathyExperience',
          existingSheet.overview.priorHomeopathyExperience,
          overviewData['priorHomeopathyExperience'],
        ),
        patientPerceivedCause: _mergeString(
          'overview.patientPerceivedCause',
          existingSheet.overview.patientPerceivedCause,
          overviewData['patientPerceivedCause'],
        ),
      );

      // Chief Complaint
      final ccData = data['chiefComplaint'] as Map<String, dynamic>? ?? {};
      final updatedCC = existingSheet.chiefComplaint.copyWith(
        complaint: _mergeString(
          'chiefComplaint.complaint',
          existingSheet.chiefComplaint.complaint,
          ccData['complaint'],
        ),
        location: _mergeString(
          'chiefComplaint.location',
          existingSheet.chiefComplaint.location,
          ccData['location'],
        ),
        sensationDescription: _mergeString(
          'chiefComplaint.sensationDescription',
          existingSheet.chiefComplaint.sensationDescription,
          ccData['sensationDescription'],
        ),
        onset: _mergeString(
          'chiefComplaint.onset',
          existingSheet.chiefComplaint.onset,
          ccData['onset'],
        ),
        duration: _mergeString(
          'chiefComplaint.duration',
          existingSheet.chiefComplaint.duration,
          ccData['duration'],
        ),
        frequency: _mergeString(
          'chiefComplaint.frequency',
          existingSheet.chiefComplaint.frequency,
          ccData['frequency'],
        ),
        progression: _mergeString(
          'chiefComplaint.progression',
          existingSheet.chiefComplaint.progression,
          ccData['progression'],
        ),
        triggeringCauses: _mergeString(
          'chiefComplaint.triggeringCauses',
          existingSheet.chiefComplaint.triggeringCauses,
          ccData['triggeringCauses'],
        ),
        associatedSymptoms: _mergeString(
          'chiefComplaint.associatedSymptoms',
          existingSheet.chiefComplaint.associatedSymptoms,
          ccData['associatedSymptoms'],
        ),
      );

      // Modalities
      final modData = data['modalities'] as Map<String, dynamic>? ?? {};
      final updatedMod = existingSheet.modalities.copyWith(
        aggravatingFactors: _mergeString(
          'modalities.aggravatingFactors',
          existingSheet.modalities.aggravatingFactors,
          modData['aggravatingFactors'],
        ),
        amelioratingFactors: _mergeString(
          'modalities.amelioratingFactors',
          existingSheet.modalities.amelioratingFactors,
          modData['amelioratingFactors'],
        ),
        timePatterns: _mergeString(
          'modalities.timePatterns',
          existingSheet.modalities.timePatterns,
          modData['timePatterns'],
        ),
        positionModalities: _mergeString(
          'modalities.positionModalities',
          existingSheet.modalities.positionModalities,
          modData['positionModalities'],
        ),
        motionModalities: _mergeString(
          'modalities.motionModalities',
          existingSheet.modalities.motionModalities,
          modData['motionModalities'],
        ),
        temperatureWeather: _mergeString(
          'modalities.temperatureWeather',
          existingSheet.modalities.temperatureWeather,
          modData['temperatureWeather'],
        ),
        foodDrinkModalities: _mergeString(
          'modalities.foodDrinkModalities',
          existingSheet.modalities.foodDrinkModalities,
          modData['foodDrinkModalities'],
        ),
        otherTriggers: _mergeString(
          'modalities.otherTriggers',
          existingSheet.modalities.otherTriggers,
          modData['otherTriggers'],
        ),
      );

      // Generals
      final genData = data['generalSymptoms'] as Map<String, dynamic>? ?? {};
      final heardThermal = genData['thermalState'] != null
          ? HomeopathyThermalState.fromString(
              genData['thermalState'].toString(),
            )
          : null;
      final parsedThermal = _mergeChoice(
        'generalSymptoms.thermalState',
        existingSheet.generalSymptoms.thermalState,
        heardThermal == HomeopathyThermalState.unspecified ? null : heardThermal,
        unset: HomeopathyThermalState.unspecified,
      );

      final updatedGen = existingSheet.generalSymptoms.copyWith(
        thermalState: parsedThermal,
        appetite: _mergeString(
          'generalSymptoms.appetite',
          existingSheet.generalSymptoms.appetite,
          genData['appetite'],
        ),
        thirst: _mergeString(
          'generalSymptoms.thirst',
          existingSheet.generalSymptoms.thirst,
          genData['thirst'],
        ),
        thirstStyle: _mergeString(
          'generalSymptoms.thirstStyle',
          existingSheet.generalSymptoms.thirstStyle,
          genData['thirstStyle'],
        ),
        hungerTime: _mergeString(
          'generalSymptoms.hungerTime',
          existingSheet.generalSymptoms.hungerTime,
          genData['hungerTime'],
        ),
        hungerReaction: _mergeString(
          'generalSymptoms.hungerReaction',
          existingSheet.generalSymptoms.hungerReaction,
          genData['hungerReaction'],
        ),
        eatingSpeed: _mergeString(
          'generalSymptoms.eatingSpeed',
          existingSheet.generalSymptoms.eatingSpeed,
          genData['eatingSpeed'],
        ),
        thirstTime: _mergeString(
          'generalSymptoms.thirstTime',
          existingSheet.generalSymptoms.thirstTime,
          genData['thirstTime'],
        ),
        tasteChanges: _mergeString(
          'generalSymptoms.tasteChanges',
          existingSheet.generalSymptoms.tasteChanges,
          genData['tasteChanges'],
        ),
        cravingsDesires: _mergeList(
          'generalSymptoms.cravingsDesires',
          existingSheet.generalSymptoms.cravingsDesires,
          genData['cravingsDesires'],
        ),
        aversionsDislikes: _mergeList(
          'generalSymptoms.aversionsDislikes',
          existingSheet.generalSymptoms.aversionsDislikes,
          genData['aversionsDislikes'],
        ),
        perspiration: _mergeString(
          'generalSymptoms.perspiration',
          existingSheet.generalSymptoms.perspiration,
          genData['perspiration'],
        ),
        perspirationLocation: _mergeString(
          'generalSymptoms.perspirationLocation',
          existingSheet.generalSymptoms.perspirationLocation,
          genData['perspirationLocation'],
        ),
        perspirationOdour: _mergeString(
          'generalSymptoms.perspirationOdour',
          existingSheet.generalSymptoms.perspirationOdour,
          genData['perspirationOdour'],
        ),
        stools: _mergeString(
          'generalSymptoms.stools',
          existingSheet.generalSymptoms.stools,
          genData['stools'],
        ),
        urine: _mergeString(
          'generalSymptoms.urine',
          existingSheet.generalSymptoms.urine,
          genData['urine'],
        ),
        skinState: _mergeString(
          'generalSymptoms.skinState',
          existingSheet.generalSymptoms.skinState,
          genData['skinState'],
        ),
        energyWeakness: _mergeString(
          'generalSymptoms.energyWeakness',
          existingSheet.generalSymptoms.energyWeakness,
          genData['energyWeakness'],
        ),
      );

      // Physicals
      final physData = data['physicalSymptoms'] as Map<String, dynamic>? ?? {};
      final updatedPhys = existingSheet.physicalSymptoms.copyWith(
        rheumatologyJoints: _mergeString(
          'physicalSymptoms.rheumatologyJoints',
          existingSheet.physicalSymptoms.rheumatologyJoints,
          physData['rheumatologyJoints'],
        ),
        faceEnt: _mergeString(
          'physicalSymptoms.faceEnt',
          existingSheet.physicalSymptoms.faceEnt,
          physData['faceEnt'],
        ),
        headVertigoSymptoms: _mergeString(
          'physicalSymptoms.headVertigoSymptoms',
          existingSheet.physicalSymptoms.headVertigoSymptoms,
          physData['headVertigoSymptoms'],
        ),
        respiratory: _mergeString(
          'physicalSymptoms.respiratory',
          existingSheet.physicalSymptoms.respiratory,
          physData['respiratory'],
        ),
        coughType: _mergeString(
          'physicalSymptoms.coughType',
          existingSheet.physicalSymptoms.coughType,
          physData['coughType'],
        ),
        sputumDetails: _mergeString(
          'physicalSymptoms.sputumDetails',
          existingSheet.physicalSymptoms.sputumDetails,
          physData['sputumDetails'],
        ),
        coughTasteInMouth: _mergeString(
          'physicalSymptoms.coughTasteInMouth',
          existingSheet.physicalSymptoms.coughTasteInMouth,
          physData['coughTasteInMouth'],
        ),
        feverChillStage: _mergeString(
          'physicalSymptoms.feverChillStage',
          existingSheet.physicalSymptoms.feverChillStage,
          physData['feverChillStage'],
        ),
        feverHeatStage: _mergeString(
          'physicalSymptoms.feverHeatStage',
          existingSheet.physicalSymptoms.feverHeatStage,
          physData['feverHeatStage'],
        ),
        feverSweatStage: _mergeString(
          'physicalSymptoms.feverSweatStage',
          existingSheet.physicalSymptoms.feverSweatStage,
          physData['feverSweatStage'],
        ),
        feverPeriodicity: _mergeString(
          'physicalSymptoms.feverPeriodicity',
          existingSheet.physicalSymptoms.feverPeriodicity,
          physData['feverPeriodicity'],
        ),
        digestiveStoolDetails: _mergeString(
          'physicalSymptoms.digestiveStoolDetails',
          existingSheet.physicalSymptoms.digestiveStoolDetails,
          physData['digestiveStoolDetails'],
        ),
        cnsNervous: _mergeString(
          'physicalSymptoms.cnsNervous',
          existingSheet.physicalSymptoms.cnsNervous,
          physData['cnsNervous'],
        ),
        painCharacteristics: _mergeString(
          'physicalSymptoms.painCharacteristics',
          existingSheet.physicalSymptoms.painCharacteristics,
          physData['painCharacteristics'],
        ),
        painLocation: _mergeString(
          'physicalSymptoms.painLocation',
          existingSheet.physicalSymptoms.painLocation,
          physData['painLocation'],
        ),
        painModalities: _mergeString(
          'physicalSymptoms.painModalities',
          existingSheet.physicalSymptoms.painModalities,
          physData['painModalities'],
        ),
      );

      // Mental & Emotional
      final mindData = data['mentalEmotional'] as Map<String, dynamic>? ?? {};
      final updatedMind = existingSheet.mentalEmotional.copyWith(
        disposition: _mergeString(
          'mentalEmotional.disposition',
          existingSheet.mentalEmotional.disposition,
          mindData['disposition'],
        ),
        fears: _mergeList(
          'mentalEmotional.fears',
          existingSheet.mentalEmotional.fears,
          mindData['fears'],
        ),
        anxietyTriggers: _mergeString(
          'mentalEmotional.anxietyTriggers',
          existingSheet.mentalEmotional.anxietyTriggers,
          mindData['anxietyTriggers'],
        ),
        companyVsSolitude: _mergeString(
          'mentalEmotional.companyVsSolitude',
          existingSheet.mentalEmotional.companyVsSolitude,
          mindData['companyVsSolitude'],
        ),
        reactionToConsolation: _mergeString(
          'mentalEmotional.reactionToConsolation',
          existingSheet.mentalEmotional.reactionToConsolation,
          mindData['reactionToConsolation'],
        ),
        emotionalAetiology: _mergeString(
          'mentalEmotional.emotionalAetiology',
          existingSheet.mentalEmotional.emotionalAetiology,
          mindData['emotionalAetiology'],
        ),
        reactionToDisease: _mergeString(
          'mentalEmotional.reactionToDisease',
          existingSheet.mentalEmotional.reactionToDisease,
          mindData['reactionToDisease'],
        ),
        dullnessVsRestlessness: _mergeString(
          'mentalEmotional.dullnessVsRestlessness',
          existingSheet.mentalEmotional.dullnessVsRestlessness,
          mindData['dullnessVsRestlessness'],
        ),
        facialExpression: _mergeString(
          'mentalEmotional.facialExpression',
          existingSheet.mentalEmotional.facialExpression,
          mindData['facialExpression'],
        ),
        mentalShiftSinceIllness: _mergeString(
          'mentalEmotional.mentalShiftSinceIllness',
          existingSheet.mentalEmotional.mentalShiftSinceIllness,
          mindData['mentalShiftSinceIllness'],
        ),
        familyDynamics: _mergeString(
          'mentalEmotional.familyDynamics',
          existingSheet.mentalEmotional.familyDynamics,
          mindData['familyDynamics'],
        ),
        spouseRelationship: _mergeString(
          'mentalEmotional.spouseRelationship',
          existingSheet.mentalEmotional.spouseRelationship,
          mindData['spouseRelationship'],
        ),
        childrenRelationship: _mergeString(
          'mentalEmotional.childrenRelationship',
          existingSheet.mentalEmotional.childrenRelationship,
          mindData['childrenRelationship'],
        ),
        inlawsRelationship: _mergeString(
          'mentalEmotional.inlawsRelationship',
          existingSheet.mentalEmotional.inlawsRelationship,
          mindData['inlawsRelationship'],
        ),
        colleaguesWorkStress: _mergeString(
          'mentalEmotional.colleaguesWorkStress',
          existingSheet.mentalEmotional.colleaguesWorkStress,
          mindData['colleaguesWorkStress'],
        ),
        majorTensions: _mergeString(
          'mentalEmotional.majorTensions',
          existingSheet.mentalEmotional.majorTensions,
          mindData['majorTensions'],
        ),
        upsetWorryTriggers: _mergeString(
          'mentalEmotional.upsetWorryTriggers',
          existingSheet.mentalEmotional.upsetWorryTriggers,
          mindData['upsetWorryTriggers'],
        ),
        fearDetails: _mergeString(
          'mentalEmotional.fearDetails',
          existingSheet.mentalEmotional.fearDetails,
          mindData['fearDetails'],
        ),
        introvertExtrovert: _mergeString(
          'mentalEmotional.introvertExtrovert',
          existingSheet.mentalEmotional.introvertExtrovert,
          mindData['introvertExtrovert'],
        ),
        stressHistory: _mergeString(
          'mentalEmotional.stressHistory',
          existingSheet.mentalEmotional.stressHistory,
          mindData['stressHistory'],
        ),
        stressCopingMethods: _mergeString(
          'mentalEmotional.stressCopingMethods',
          existingSheet.mentalEmotional.stressCopingMethods,
          mindData['stressCopingMethods'],
        ),
        sensitivityDetails: _mergeString(
          'mentalEmotional.sensitivityDetails',
          existingSheet.mentalEmotional.sensitivityDetails,
          mindData['sensitivityDetails'],
        ),
        fixedHabits: _mergeString(
          'mentalEmotional.fixedHabits',
          existingSheet.mentalEmotional.fixedHabits,
          mindData['fixedHabits'],
        ),
        angerBodySymptoms: _mergeString(
          'mentalEmotional.angerBodySymptoms',
          existingSheet.mentalEmotional.angerBodySymptoms,
          mindData['angerBodySymptoms'],
        ),
        disorderSensitivity: _mergeString(
          'mentalEmotional.disorderSensitivity',
          existingSheet.mentalEmotional.disorderSensitivity,
          mindData['disorderSensitivity'],
        ),
        greatestGrief: _mergeString(
          'mentalEmotional.greatestGrief',
          existingSheet.mentalEmotional.greatestGrief,
          mindData['greatestGrief'],
        ),
        greatestJoys: _mergeString(
          'mentalEmotional.greatestJoys',
          existingSheet.mentalEmotional.greatestJoys,
          mindData['greatestJoys'],
        ),
        deeplyLikedActivities: _mergeString(
          'mentalEmotional.deeplyLikedActivities',
          existingSheet.mentalEmotional.deeplyLikedActivities,
          mindData['deeplyLikedActivities'],
        ),
        deeplyDislikedMatters: _mergeString(
          'mentalEmotional.deeplyDislikedMatters',
          existingSheet.mentalEmotional.deeplyDislikedMatters,
          mindData['deeplyDislikedMatters'],
        ),
        disagreeableMindAspects: _mergeString(
          'mentalEmotional.disagreeableMindAspects',
          existingSheet.mentalEmotional.disagreeableMindAspects,
          mindData['disagreeableMindAspects'],
        ),
        lifeSituationPicture: _mergeString(
          'mentalEmotional.lifeSituationPicture',
          existingSheet.mentalEmotional.lifeSituationPicture,
          mindData['lifeSituationPicture'],
        ),
      );

      // Dreams & Sleep
      final sleepData = data['dreamsSleep'] as Map<String, dynamic>? ?? {};
      final updatedSleep = existingSheet.dreamsSleep.copyWith(
        sleepQuality: _mergeString(
          'dreamsSleep.sleepQuality',
          existingSheet.dreamsSleep.sleepQuality,
          sleepData['sleepQuality'],
        ),
        sleepDisturbances: _mergeString(
          'dreamsSleep.sleepDisturbances',
          existingSheet.dreamsSleep.sleepDisturbances,
          sleepData['sleepDisturbances'],
        ),
        dreamCharacteristics: _mergeString(
          'dreamsSleep.dreamCharacteristics',
          existingSheet.dreamsSleep.dreamCharacteristics,
          sleepData['dreamCharacteristics'],
        ),
        sleepPosture: _mergeString(
          'dreamsSleep.sleepPosture',
          existingSheet.dreamsSleep.sleepPosture,
          sleepData['sleepPosture'],
        ),
        sleepPositionRestrictions: _mergeString(
          'dreamsSleep.sleepPositionRestrictions',
          existingSheet.dreamsSleep.sleepPositionRestrictions,
          sleepData['sleepPositionRestrictions'],
        ),
        sleepBehaviors: _mergeString(
          'dreamsSleep.sleepBehaviors',
          existingSheet.dreamsSleep.sleepBehaviors,
          sleepData['sleepBehaviors'],
        ),
        childhoodDreams: _mergeString(
          'dreamsSleep.childhoodDreams',
          existingSheet.dreamsSleep.childhoodDreams,
          sleepData['childhoodDreams'],
        ),
      );

      // Childhood History
      final childHistData =
          data['childhoodHistory'] as Map<String, dynamic>? ?? {};
      final updatedChildHist = existingSheet.childhoodHistory.copyWith(
        childhoodNature: _mergeString(
          'childhoodHistory.childhoodNature',
          existingSheet.childhoodHistory.childhoodNature,
          childHistData['childhoodNature'],
        ),
        childhoodHabits: _mergeString(
          'childhoodHistory.childhoodHabits',
          existingSheet.childhoodHistory.childhoodHabits,
          childHistData['childhoodHabits'],
        ),
        childhoodFears: _mergeString(
          'childhoodHistory.childhoodFears',
          existingSheet.childhoodHistory.childhoodFears,
          childHistData['childhoodFears'],
        ),
        childhoodDreams: _mergeString(
          'childhoodHistory.childhoodDreams',
          existingSheet.childhoodHistory.childhoodDreams,
          childHistData['childhoodDreams'],
        ),
        childhoodRelationships: _mergeString(
          'childhoodHistory.childhoodRelationships',
          existingSheet.childhoodHistory.childhoodRelationships,
          childHistData['childhoodRelationships'],
        ),
        childhoodSensitivities: _mergeString(
          'childhoodHistory.childhoodSensitivities',
          existingSheet.childhoodHistory.childhoodSensitivities,
          childHistData['childhoodSensitivities'],
        ),
      );

      // Children Case Sheet
      final pediaData =
          data['childrenCaseSheet'] as Map<String, dynamic>? ?? {};
      final scoreVal = (pediaData['graspingIntelligenceScore'] as num?)
          ?.toInt();
      final updatedPedia = existingSheet.childrenCaseSheet.copyWith(
        coldOrHeatSensitive: _mergeString(
          'childrenCaseSheet.coldOrHeatSensitive',
          existingSheet.childrenCaseSheet.coldOrHeatSensitive,
          pediaData['coldOrHeatSensitive'],
        ),
        behaviorWhenUpset: _mergeString(
          'childrenCaseSheet.behaviorWhenUpset',
          existingSheet.childrenCaseSheet.behaviorWhenUpset,
          pediaData['behaviorWhenUpset'],
        ),
        whatMakesHappy: _mergeString(
          'childrenCaseSheet.whatMakesHappy',
          existingSheet.childrenCaseSheet.whatMakesHappy,
          pediaData['whatMakesHappy'],
        ),
        schoolBehavior: _mergeString(
          'childrenCaseSheet.schoolBehavior',
          existingSheet.childrenCaseSheet.schoolBehavior,
          pediaData['schoolBehavior'],
        ),
        graspingIntelligenceScore:
            scoreVal ??
            existingSheet.childrenCaseSheet.graspingIntelligenceScore,
        childTypeDescription: _mergeString(
          'childrenCaseSheet.childTypeDescription',
          existingSheet.childrenCaseSheet.childTypeDescription,
          pediaData['childTypeDescription'],
        ),
        vaccinationHistory: _mergeString(
          'childrenCaseSheet.vaccinationHistory',
          existingSheet.childrenCaseSheet.vaccinationHistory,
          pediaData['vaccinationHistory'],
        ),
        favoriteSportActivity: _mergeString(
          'childrenCaseSheet.favoriteSportActivity',
          existingSheet.childrenCaseSheet.favoriteSportActivity,
          pediaData['favoriteSportActivity'] ?? pediaData['favoriteSport'],
        ),
        attitudeToParents: _mergeString(
          'childrenCaseSheet.attitudeToParents',
          existingSheet.childrenCaseSheet.attitudeToParents,
          pediaData['attitudeToParents'],
        ),
        childMedicalHistory: _mergeString(
          'childrenCaseSheet.childMedicalHistory',
          existingSheet.childrenCaseSheet.childMedicalHistory,
          pediaData['childMedicalHistory'] ?? pediaData['pastMedicalHistory'],
        ),
        maturityLevel: _mergeString(
          'childrenCaseSheet.maturityLevel',
          existingSheet.childrenCaseSheet.maturityLevel,
          pediaData['maturityLevel'],
        ),
        familyProblemsReaction: _mergeString(
          'childrenCaseSheet.familyProblemsReaction',
          existingSheet.childrenCaseSheet.familyProblemsReaction,
          pediaData['familyProblemsReaction'],
        ),
        childIntrovertExtrovert: _mergeString(
          'childrenCaseSheet.childIntrovertExtrovert',
          existingSheet.childrenCaseSheet.childIntrovertExtrovert,
          pediaData['childIntrovertExtrovert'] ??
              pediaData['introvertExtrovert'],
        ),
        independenceLevel: _mergeString(
          'childrenCaseSheet.independenceLevel',
          existingSheet.childrenCaseSheet.independenceLevel,
          pediaData['independenceLevel'],
        ),
        dailyWaterIntake: _mergeString(
          'childrenCaseSheet.dailyWaterIntake',
          existingSheet.childrenCaseSheet.dailyWaterIntake,
          pediaData['dailyWaterIntake'],
        ),
        birthComplications: _mergeString(
          'childrenCaseSheet.birthComplications',
          existingSheet.childrenCaseSheet.birthComplications,
          pediaData['birthComplications'],
        ),
        motherPregnancyHistory: _mergeString(
          'childrenCaseSheet.motherPregnancyHistory',
          existingSheet.childrenCaseSheet.motherPregnancyHistory,
          pediaData['motherPregnancyHistory'],
        ),
        motherMedicalHistory: _mergeString(
          'childrenCaseSheet.motherMedicalHistory',
          existingSheet.childrenCaseSheet.motherMedicalHistory,
          pediaData['motherMedicalHistory'],
        ),
        familyHealthHereditary: _mergeString(
          'childrenCaseSheet.familyHealthHereditary',
          existingSheet.childrenCaseSheet.familyHealthHereditary,
          pediaData['familyHealthHereditary'],
        ),
        walkingTeethingAge: _mergeString(
          'childrenCaseSheet.walkingTeethingAge',
          existingSheet.childrenCaseSheet.walkingTeethingAge,
          pediaData['walkingTeethingAge'],
        ),
        abnormalBehaviors: _mergeString(
          'childrenCaseSheet.abnormalBehaviors',
          existingSheet.childrenCaseSheet.abnormalBehaviors,
          pediaData['abnormalBehaviors'],
        ),
        childFears: _mergeString(
          'childrenCaseSheet.childFears',
          existingSheet.childrenCaseSheet.childFears,
          pediaData['childFears'],
        ),
        childSleepingHabits: _mergeString(
          'childrenCaseSheet.childSleepingHabits',
          existingSheet.childrenCaseSheet.childSleepingHabits,
          pediaData['childSleepingHabits'] ?? pediaData['sleepingHabits'],
        ),
        abnormalCravings: _mergeString(
          'childrenCaseSheet.abnormalCravings',
          existingSheet.childrenCaseSheet.abnormalCravings,
          pediaData['abnormalCravings'],
        ),
        wormsProblems: _mergeString(
          'childrenCaseSheet.wormsProblems',
          existingSheet.childrenCaseSheet.wormsProblems,
          pediaData['wormsProblems'],
        ),
        headSymptoms: _mergeString(
          'childrenCaseSheet.headSymptoms',
          existingSheet.childrenCaseSheet.headSymptoms,
          pediaData['headSymptoms'] ?? pediaData['headNoseThroat'],
        ),
        coughAsthmaDetails: _mergeString(
          'childrenCaseSheet.coughAsthmaDetails',
          existingSheet.childrenCaseSheet.coughAsthmaDetails,
          pediaData['coughAsthmaDetails'] ?? pediaData['coughRespiration'],
        ),
        stomachSymptoms: _mergeString(
          'childrenCaseSheet.stomachSymptoms',
          existingSheet.childrenCaseSheet.stomachSymptoms,
          pediaData['stomachSymptoms'] ?? pediaData['stomachAppetite'],
        ),
        stoolRectumSymptoms: _mergeString(
          'childrenCaseSheet.stoolRectumSymptoms',
          existingSheet.childrenCaseSheet.stoolRectumSymptoms,
          pediaData['stoolRectumSymptoms'] ?? pediaData['stoolUrinary'],
        ),
        sexualAwareness: _mergeString(
          'childrenCaseSheet.sexualAwareness',
          existingSheet.childrenCaseSheet.sexualAwareness,
          pediaData['sexualAwareness'],
        ),
        additionalChildInfo: _mergeString(
          'childrenCaseSheet.additionalChildInfo',
          existingSheet.childrenCaseSheet.additionalChildInfo,
          pediaData['additionalChildInfo'],
        ),
      );

      // Female & Endocrine
      final femEndoData =
          data['femaleEndocrine'] as Map<String, dynamic>? ?? {};
      final updatedFemEndo = existingSheet.femaleEndocrine.copyWith(
        medicalDiagnosis: _mergeString(
          'femaleEndocrine.medicalDiagnosis',
          existingSheet.femaleEndocrine.medicalDiagnosis,
          femEndoData['medicalDiagnosis'],
        ),
        howAndWhenStarted: _mergeString(
          'femaleEndocrine.howAndWhenStarted',
          existingSheet.femaleEndocrine.howAndWhenStarted,
          femEndoData['howAndWhenStarted'],
        ),
        physiologicalCauseTrigger: _mergeString(
          'femaleEndocrine.physiologicalCauseTrigger',
          existingSheet.femaleEndocrine.physiologicalCauseTrigger,
          femEndoData['physiologicalCauseTrigger'],
        ),
        emotionalTriggers: _mergeString(
          'femaleEndocrine.emotionalTriggers',
          existingSheet.femaleEndocrine.emotionalTriggers,
          femEndoData['emotionalTriggers'],
        ),
        diseaseManifestationLocation: _mergeString(
          'femaleEndocrine.diseaseManifestationLocation',
          existingSheet.femaleEndocrine.diseaseManifestationLocation,
          femEndoData['diseaseManifestationLocation'],
        ),
        otherOrgansInvolved: _mergeString(
          'femaleEndocrine.otherOrgansInvolved',
          existingSheet.femaleEndocrine.otherOrgansInvolved,
          femEndoData['otherOrgansInvolved'],
        ),
        goitreDetails: _mergeString(
          'femaleEndocrine.goitreDetails',
          existingSheet.femaleEndocrine.goitreDetails,
          femEndoData['goitreDetails'],
        ),
        glandsProblems: _mergeString(
          'femaleEndocrine.glandsProblems',
          existingSheet.femaleEndocrine.glandsProblems,
          femEndoData['glandsProblems'],
        ),
        skinSymptoms: _mergeString(
          'femaleEndocrine.skinSymptoms',
          existingSheet.femaleEndocrine.skinSymptoms,
          femEndoData['skinSymptoms'],
        ),
        cardiacCirculatorySymptoms: _mergeString(
          'femaleEndocrine.cardiacCirculatorySymptoms',
          existingSheet.femaleEndocrine.cardiacCirculatorySymptoms,
          femEndoData['cardiacCirculatorySymptoms'],
        ),
        stagesOfLife: _mergeString(
          'femaleEndocrine.stagesOfLife',
          existingSheet.femaleEndocrine.stagesOfLife,
          femEndoData['stagesOfLife'] ?? femEndoData['stagesOfLifeChildhood'],
        ),
        physicalWeakness: _mergeString(
          'femaleEndocrine.physicalWeakness',
          existingSheet.femaleEndocrine.physicalWeakness,
          femEndoData['physicalWeakness'],
        ),
      );

      // Acute Sheet
      final acuteData = data['acuteSheet'] as Map<String, dynamic>? ?? {};
      final updatedAcute = existingSheet.acuteSheet.copyWith(
        howKnewAboutUs: _mergeString(
          'acuteSheet.howKnewAboutUs',
          existingSheet.acuteSheet.howKnewAboutUs,
          acuteData['howKnewAboutUs'],
        ),
        priorHomeopathyUse: _mergeString(
          'acuteSheet.priorHomeopathyUse',
          existingSheet.acuteSheet.priorHomeopathyUse,
          acuteData['priorHomeopathyUse'],
        ),
        causeOfComplaint: _mergeString(
          'acuteSheet.causeOfComplaint',
          existingSheet.acuteSheet.causeOfComplaint,
          acuteData['causeOfComplaint'],
        ),
        otherProblems: _mergeString(
          'acuteSheet.otherProblems',
          existingSheet.acuteSheet.otherProblems,
          acuteData['otherProblems'],
        ),
        mentalConditionDuringSuffering: _mergeString(
          'acuteSheet.mentalConditionDuringSuffering',
          existingSheet.acuteSheet.mentalConditionDuringSuffering,
          acuteData['mentalConditionDuringSuffering'],
        ),
        waterRequirement: _mergeString(
          'acuteSheet.waterRequirement',
          existingSheet.acuteSheet.waterRequirement,
          acuteData['waterRequirement'],
        ),
        sweatDetails: _mergeString(
          'acuteSheet.sweatDetails',
          existingSheet.acuteSheet.sweatDetails,
          acuteData['sweatDetails'],
        ),
        postureModalities: _mergeString(
          'acuteSheet.postureModalities',
          existingSheet.acuteSheet.postureModalities,
          acuteData['postureModalities'],
        ),
        sleepStoolUrination: _mergeString(
          'acuteSheet.sleepStoolUrination',
          existingSheet.acuteSheet.sleepStoolUrination,
          acuteData['sleepStoolUrination'],
        ),
        overallHealthHistory: _mergeString(
          'acuteSheet.overallHealthHistory',
          existingSheet.acuteSheet.overallHealthHistory,
          acuteData['overallHealthHistory'],
        ),
        acuteFeverDetails: _mergeString(
          'acuteSheet.acuteFeverDetails',
          existingSheet.acuteSheet.acuteFeverDetails,
          acuteData['acuteFeverDetails'] ?? acuteData['feverDetails'],
        ),
        specialUncommonSymptoms: _mergeString(
          'acuteSheet.specialUncommonSymptoms',
          existingSheet.acuteSheet.specialUncommonSymptoms,
          acuteData['specialUncommonSymptoms'],
        ),
        coughRespirationDetail: _mergeString(
          'acuteSheet.coughRespirationDetail',
          existingSheet.acuteSheet.coughRespirationDetail,
          acuteData['coughRespirationDetail'] ??
              acuteData['coughRespirationDetails'],
        ),
        additionalCoughInfo: _mergeString(
          'acuteSheet.additionalCoughInfo',
          existingSheet.acuteSheet.additionalCoughInfo,
          acuteData['additionalCoughInfo'],
        ),
        looseDryCoughDetails: _mergeString(
          'acuteSheet.looseDryCoughDetails',
          existingSheet.acuteSheet.looseDryCoughDetails,
          acuteData['looseDryCoughDetails'] ?? acuteData['looseDryCough'],
        ),
        diarrheaConstipationDetails: _mergeString(
          'acuteSheet.diarrheaConstipationDetails',
          existingSheet.acuteSheet.diarrheaConstipationDetails,
          acuteData['diarrheaConstipationDetails'] ??
              acuteData['diarrheaDysenteryConstipation'],
        ),
        bodyPainDetails: _mergeString(
          'acuteSheet.bodyPainDetails',
          existingSheet.acuteSheet.bodyPainDetails,
          acuteData['bodyPainDetails'] ?? acuteData['bodyPains'],
        ),
        additionalInfo: _mergeString(
          'acuteSheet.additionalInfo',
          existingSheet.acuteSheet.additionalInfo,
          acuteData['additionalInfo'],
        ),
      );

      // Prescription & Totality
      final rxData = data['prescriptionNotes'] as Map<String, dynamic>? ?? {};
      final updatedRx = existingSheet.prescriptionNotes.copyWith(
        prescribedRemedy: _mergeString(
          'prescriptionNotes.prescribedRemedy',
          existingSheet.prescriptionNotes.prescribedRemedy,
          rxData['prescribedRemedy'],
        ),
        potency: _mergeString(
          'prescriptionNotes.potency',
          existingSheet.prescriptionNotes.potency,
          rxData['potency'],
        ),
        repetitionScale: _mergeString(
          'prescriptionNotes.repetitionScale',
          existingSheet.prescriptionNotes.repetitionScale,
          rxData['repetitionScale'],
        ),
        totalityOfSymptoms: _mergeString(
          'prescriptionNotes.totalityOfSymptoms',
          existingSheet.prescriptionNotes.totalityOfSymptoms,
          rxData['totalityOfSymptoms'],
        ),
        differentialRemedies: _mergeString(
          'prescriptionNotes.differentialRemedies',
          existingSheet.prescriptionNotes.differentialRemedies,
          rxData['differentialRemedies'],
        ),
        repertorizationNotes: _mergeString(
          'prescriptionNotes.repertorizationNotes',
          existingSheet.prescriptionNotes.repertorizationNotes,
          rxData['repertorizationNotes'],
        ),
        miasmaticTendency: _mergeString(
          'prescriptionNotes.miasmaticTendency',
          existingSheet.prescriptionNotes.miasmaticTendency,
          rxData['miasmaticTendency'],
        ),
        adviceDiet: _mergeString(
          'prescriptionNotes.adviceDiet',
          existingSheet.prescriptionNotes.adviceDiet,
          rxData['adviceDiet'],
        ),
      );

      // Follow-up
      final fuData = data['followUp'] as Map<String, dynamic>? ?? {};
      final updatedFu = existingSheet.followUp.copyWith(
        responseRating: _mergeString(
          'followUp.responseRating',
          existingSheet.followUp.responseRating,
          fuData['responseRating'],
        ),
        heringsLawDirection: _mergeString(
          'followUp.heringsLawDirection',
          existingSheet.followUp.heringsLawDirection,
          fuData['heringsLawDirection'],
        ),
        clinicalChangesObserved: _mergeString(
          'followUp.clinicalChangesObserved',
          existingSheet.followUp.clinicalChangesObserved,
          fuData['clinicalChangesObserved'],
        ),
        nextPrescriptionPlan: _mergeString(
          'followUp.nextPrescriptionPlan',
          existingSheet.followUp.nextPrescriptionPlan,
          fuData['nextPrescriptionPlan'],
        ),
        followUpNotes: _mergeString(
          'followUp.followUpNotes',
          existingSheet.followUp.followUpNotes,
          fuData['followUpNotes'],
        ),
      );

      // Case Category
      final catStr = data['caseSheetCategory']?.toString();
      final parsedCategory = _mergeChoice(
        'caseSheetCategory',
        existingSheet.caseSheetCategory,
        catStr != null && catStr.isNotEmpty
            ? HomeopathyCaseSheetCategory.fromString(catStr)
            : null,
        unset: HomeopathyCaseSheetCategory.general,
      );

      final sheet = existingSheet.copyWith(
        caseSheetCategory: parsedCategory,
        overview: updatedOverview,
        chiefComplaint: updatedCC,
        modalities: updatedMod,
        generalSymptoms: updatedGen,
        physicalSymptoms: updatedPhys,
        mentalEmotional: updatedMind,
        dreamsSleep: updatedSleep,
        childhoodHistory: updatedChildHist,
        childrenCaseSheet: updatedPedia,
        femaleEndocrine: updatedFemEndo,
        acuteSheet: updatedAcute,
        prescriptionNotes: updatedRx,
        followUp: updatedFu,
        updatedAt: DateTime.now(),
      );
      final unclear = data['unclear'];
      return CaseSheetScribeResult(
        sheet: sheet,
        filled: List.unmodifiable(_filled),
        differs: List.unmodifiable(_differs),
        unclear: unclear is String && unclear.trim().toLowerCase() != 'null'
            ? unclear.trim()
            : '',
      );
    } catch (e) {
      debugPrint(
        '[HomeopathyVoiceScribeService] Error parsing JSON into sheet: $e',
      );
      throw const CaseScribeException(
        "The AI's reading of the consultation couldn't be used. Try again.",
      );
    }
  }

  // What the parse in progress filled in and heard differently. Parsing is
  // synchronous, so one parse never sees another's lists.
  List<CaseSheetFieldChange> _filled = [];
  List<CaseSheetFieldChange> _differs = [];

  /// Fills [existing] only when it is empty. Text the doctor already wrote
  /// is never replaced: if the recording said something else, that is
  /// noted in [_differs] for the doctor to look at.
  String _mergeString(String path, String existing, dynamic incoming) {
    if (incoming == null) return existing;
    final heard = incoming.toString().trim();
    if (heard.isEmpty) return existing;
    final current = existing.trim();
    if (current.isEmpty) {
      _filled.add(CaseSheetFieldChange(label: labelFor(path), heard: heard));
      return heard;
    }
    if (current.toLowerCase() != heard.toLowerCase()) {
      _differs.add(
        CaseSheetFieldChange(
          label: labelFor(path),
          current: current,
          heard: heard,
        ),
      );
    }
    return existing;
  }

  /// Adds the items the recording mentioned that the list doesn't have.
  List<String> _mergeList(
    String path,
    List<String> existing,
    dynamic incoming,
  ) {
    if (incoming == null) return existing;
    if (incoming is! List) return existing;
    final have = {for (final e in existing) e.trim().toLowerCase()};
    final added = <String>[];
    for (final item in incoming) {
      final s = item?.toString().trim() ?? '';
      if (s.isNotEmpty && have.add(s.toLowerCase())) added.add(s);
    }
    if (added.isEmpty) return existing;
    _filled.add(
      CaseSheetFieldChange(
        label: labelFor(path),
        current: existing.join(', '),
        heard: added.join(', '),
      ),
    );
    return [...existing, ...added];
  }

  /// A choice (case type, thermal state, sheet type) is set from the
  /// recording only while it is still [unset]; a choice the doctor made is
  /// kept, and a different one heard is noted.
  T _mergeChoice<T extends Enum>(
    String path,
    T existing,
    T? heard, {
    required T unset,
  }) {
    if (heard == null || heard == existing) return existing;
    if (existing == unset) {
      _filled.add(
        CaseSheetFieldChange(label: labelFor(path), heard: _words(heard.name)),
      );
      return heard;
    }
    _differs.add(
      CaseSheetFieldChange(
        label: labelFor(path),
        current: _words(existing.name),
        heard: _words(heard.name),
      ),
    );
    return existing;
  }

  static const _sectionLabels = {
    'overview': 'Overview',
    'chiefComplaint': 'Chief complaint',
    'modalities': 'Modalities',
    'generalSymptoms': 'Generals',
    'physicalSymptoms': 'Physicals',
    'mentalEmotional': 'Mind',
    'dreamsSleep': 'Dreams and sleep',
    'childhoodHistory': 'Childhood',
    'childrenCaseSheet': 'Children',
    'femaleEndocrine': 'Female and endocrine',
    'acuteSheet': 'Acute',
    'prescriptionNotes': 'Prescription',
    'followUp': 'Follow-up',
  };

  /// "chiefComplaint.onset" -> "Chief complaint · Onset".
  @visibleForTesting
  static String labelFor(String path) {
    final parts = path.split('.');
    if (parts.length == 1) {
      return parts.first == 'caseSheetCategory'
          ? 'Case sheet type'
          : _words(parts.first);
    }
    final section = _sectionLabels[parts.first] ?? _words(parts.first);
    return '$section · ${_words(parts.last)}';
  }

  /// "sensationDescription" -> "Sensation description".
  static String _words(String camel) {
    final spaced = camel.replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (m) => '${m[1]} ${m[2]!.toLowerCase()}',
    );
    return spaced.isEmpty
        ? spaced
        : spaced[0].toUpperCase() + spaced.substring(1);
  }
}

/// One field the voice scribe would fill, or heard differently.
class CaseSheetFieldChange {
  const CaseSheetFieldChange({
    required this.label,
    this.current = '',
    required this.heard,
  });

  /// "Chief complaint · Onset".
  final String label;

  /// What the case sheet already had; empty when the field was blank.
  final String current;

  /// What the AI heard in the recording.
  final String heard;
}

/// What the voice scribe proposes for a case sheet, for the doctor to
/// review before it is applied.
///
/// [sheet] has only the empty fields filled (and new list items added):
/// nothing the doctor already wrote is replaced. Where the recording said
/// something else, the doctor's text stays and the difference is in
/// [differs]. [unclear] is what the AI couldn't make out.
class CaseSheetScribeResult {
  const CaseSheetScribeResult({
    required this.sheet,
    this.filled = const [],
    this.differs = const [],
    this.unclear = '',
  });

  final HomeopathyCaseSheet sheet;
  final List<CaseSheetFieldChange> filled;
  final List<CaseSheetFieldChange> differs;
  final String unclear;

  bool get hasChanges => filled.isNotEmpty;
}

/// Reading the consultation failed; [message] says why, for the doctor.
class CaseScribeException implements Exception {
  const CaseScribeException(this.message);

  final String message;

  @override
  String toString() => message;
}

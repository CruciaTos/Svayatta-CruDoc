part of 'homeopathy_case_taking_sheet.dart';

extension _HomeopathyCaseTakingSectionsPrimary on _HomeopathyCaseTakingSheetState {
  // Section A: Case Overview
  Widget _buildOverviewSection() {
    return _buildAccordionCard(
      title: 'A. Case overview',
      subtitle: _sheet.overview.caseType.label,
      isComplete: _sheet.overview.isCompleted,
      icon: HomeopathyIcons.clipboard,
      children: [
        // Acute vs Chronic toggle
        CruSegmentedControl<HomeopathyCaseType>(
          semanticLabel: 'Case type',
          segments: const [
            CruSegment(HomeopathyCaseType.chronic, 'Chronic case'),
            CruSegment(HomeopathyCaseType.acute, 'Acute case'),
          ],
          selected: _sheet.overview.caseType == HomeopathyCaseType.acute
              ? HomeopathyCaseType.acute
              : HomeopathyCaseType.chronic,
          onChanged: (type) => _set(() {
            _sheet = _sheet.copyWith(
              overview: _sheet.overview.copyWith(caseType: type),
            );
          }),
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _chiefProblemCtrl,
          label: 'Chief problem / presenting issue *',
          hint: 'e.g. Recurrent migraine headaches, skin eczema',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _consultationReasonCtrl,
          label: 'Reason for consultation / expectations',
          hint: 'Why patient is seeking homeopathic constitutional treatment',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _perceivedCauseCtrl,
          label: 'Patient\'s perceived cause (physical or emotional)',
          hint:
              'What caused the complaint according to the patient? (e.g. Grief, cold wind, injury, work stress)',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _priorHomeoExpCtrl,
                label: 'Prior homeopathy use',
                hint: 'Past remedies / reactions / suppressions',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _referralSourceCtrl,
                label: 'How known about us',
                hint: 'Referral, Google, Family, Social',
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Section B: Chief Complaint
  Widget _buildChiefComplaintSection() {
    return _buildAccordionCard(
      title: 'B. Chief complaint & description',
      isComplete: _sheet.chiefComplaint.isCompleted,
      icon: HomeopathyIcons.target,
      children: [
        _buildTextField(
          controller: _complaintCtrl,
          label: 'Detailed complaint',
          hint: 'Describe patient\'s chief complaint in their own words',
          maxLines: 3,
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _locationCtrl,
                label: 'Location / side',
                hint: 'e.g. Right hypochondrium, forehead',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _sensationCtrl,
                label: 'Sensation',
                hint: 'e.g. Burning, stitching, throbbing',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _onsetCtrl,
                label: 'Onset',
                hint: 'Sudden or gradual',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _durationCtrl,
                label: 'Duration',
                hint: 'e.g. 6 months, 3 weeks',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _frequencyCtrl,
                label: 'Frequency',
                hint: 'e.g. Daily, periodic, seasonal',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _progressionCtrl,
                label: 'Progression',
                hint: 'Improving, worsening, constant',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _triggeringCausesCtrl,
          label: 'Triggering causes / aetiology',
          hint:
              'After grief, exposure to cold wind, wet weather, anger, bad food',
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _associatedSymptomsCtrl,
          label: 'Associated symptoms',
          hint: 'Accompanying complaints occurring with main problem',
        ),
      ],
    );
  }

  // Section C: Modalities (< Aggravations & > Ameliorations)
  Widget _buildModalitiesSection() {
    return _buildAccordionCard(
      title: 'C. Modalities (< aggravations & > ameliorations)',
      isComplete: _sheet.modalities.isCompleted,
      icon: HomeopathyIcons.sliders,
      children: [
        _buildTextField(
          controller: _aggravatingCtrl,
          label: '< aggravating factors (worse from)',
          hint: 'e.g. Cold air, motion, night (3 AM), fatty foods, dampness',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _amelioratingCtrl,
          label: '> ameliorating factors (better from)',
          hint:
              'e.g. Warm applications, resting, open air, hard pressure, eating',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _timePatternsCtrl,
                label: 'Time modality',
                hint: 'Morning, evening, midnight, periodically',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _positionCtrl,
                label: 'Position modality',
                hint: 'Lying, sitting, bending double',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _motionCtrl,
                label: 'Motion / rest',
                hint: 'Continued motion, initial motion, rest',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _temperatureWeatherCtrl,
                label: 'Weather & temperature',
                hint: 'Rainy, stormy, heat of sun, draft of air',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _foodDrinkModalitiesCtrl,
          label: 'Food & drink modalities',
          hint: 'Aggravation from milk, tea, coffee, sweets, spicy food',
        ),
      ],
    );
  }

  // Section D: General Symptoms & Thermal State
  Widget _buildGeneralSymptomsSection() {
    final c = context.cru;
    return _buildAccordionCard(
      title: 'D. General symptoms & thermal state',
      isComplete: _sheet.generalSymptoms.isCompleted,
      icon: HomeopathyIcons.thermometer,
      children: [
        Text(
          'Thermal state (crucial keynote) *',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s8,
          children: [
            HomeopathyChoiceChip(
              label: 'Chilly',
              selected:
                  _sheet.generalSymptoms.thermalState ==
                  HomeopathyThermalState.chilly,
              onSelected: (val) {
                _set(() {
                  _sheet = _sheet.copyWith(
                    generalSymptoms: _sheet.generalSymptoms.copyWith(
                      thermalState: val
                          ? HomeopathyThermalState.chilly
                          : HomeopathyThermalState.unspecified,
                    ),
                  );
                });
              },
            ),
            HomeopathyChoiceChip(
              label: 'Hot',
              selected:
                  _sheet.generalSymptoms.thermalState ==
                  HomeopathyThermalState.hot,
              onSelected: (val) {
                _set(() {
                  _sheet = _sheet.copyWith(
                    generalSymptoms: _sheet.generalSymptoms.copyWith(
                      thermalState: val
                          ? HomeopathyThermalState.hot
                          : HomeopathyThermalState.unspecified,
                    ),
                  );
                });
              },
            ),
            HomeopathyChoiceChip(
              label: 'Ambithermal',
              selected:
                  _sheet.generalSymptoms.thermalState ==
                  HomeopathyThermalState.ambithermal,
              onSelected: (val) {
                _set(() {
                  _sheet = _sheet.copyWith(
                    generalSymptoms: _sheet.generalSymptoms.copyWith(
                      thermalState: val
                          ? HomeopathyThermalState.ambithermal
                          : HomeopathyThermalState.unspecified,
                    ),
                  );
                });
              },
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s16),
        // Thirst Quick-chips
        Text('Thirst pattern', style: CruType.subhead.w600.tint(c.label)),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Thirsty - large quantities',
                'Thirsty - small sips frequently',
                'Thirstless even with fever',
                'Craves cold ice water',
                'Craves warm drinks',
              ].map((thirstPreset) {
                final isSelected = _thirstCtrl.text == thirstPreset;
                return HomeopathyChoiceChip(
                  label: thirstPreset,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _thirstCtrl.text = sel ? thirstPreset : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _thirstCtrl,
          label: 'Thirst details',
          hint: 'Quantity, frequency, temperature preference',
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _thirstStyleCtrl,
          label: 'Manner of drinking water',
          hint:
              'e.g. Sips frequently (Ars), large gulps at long intervals (Bry), gulps rapidly',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _extCtrl.thirstTimeCtrl,
                label: 'Thirst time / modal hour',
                hint: 'Night, morning, during chill/heat',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _extCtrl.tasteChangesCtrl,
                label: 'Taste in mouth / changes',
                hint: 'Bitter, metallic, salty, sour, sweet, lost',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s14),
        // Food Cravings & Aversions
        Text(
          'Common food desires / cravings',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Sweets / Sugar',
                'Salty items',
                'Sour / Pickles',
                'Spicy / Pungent',
                'Fried / Fatty food',
                'Ice / Cold food',
                'Eggs',
                'Warm milk',
              ].map((item) {
                final list = _sheet.generalSymptoms.cravingsDesires;
                final isPresent = list.contains(item);
                return HomeopathyChoiceChip(
                  label: item,
                  selected: isPresent,
                  onSelected: (sel) {
                    final updated = List<String>.from(list);
                    if (sel) {
                      updated.add(item);
                    } else {
                      updated.remove(item);
                    }
                    _set(() {
                      _sheet = _sheet.copyWith(
                        generalSymptoms: _sheet.generalSymptoms.copyWith(
                          cravingsDesires: updated,
                        ),
                      );
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _appetiteCtrl,
                label: 'Appetite',
                hint: 'Ravenous, decreased, easily satisfied',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _perspirationCtrl,
                label: 'Perspiration / sweat',
                hint: 'Profuse, offensive, stains yellow, head only',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _extCtrl.hungerTimeCtrl,
                label: 'Hunger time & fasting effect',
                hint: 'Aggravation from fasting, 11 AM hunger (Sulph)',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _extCtrl.eatingSpeedCtrl,
                label: 'Eating speed',
                hint: 'Eats hastily/in hurry, slow eater',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _extCtrl.hungerReactionCtrl,
          label: 'Reaction if meal delayed',
          hint: 'Headache, trembling, irritability, faintness (Lyc, Sulph)',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _perspLocationCtrl,
                label: 'Perspiration location',
                hint: 'Head/occiput, palms, soles, chest, axillae',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _perspOdourCtrl,
                label: 'Perspiration odour / staining',
                hint: 'Sour, offensive, sweet, stains yellow, oily',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _stoolsCtrl,
                label: 'Stool & bowels',
                hint: 'Constipation, ineffectual urging, diarrhea',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _urineCtrl,
                label: 'Urine',
                hint: 'Frequency, burning, strong odor',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _skinCtrl,
                label: 'Skin conditions',
                hint: 'Dry, unhealthy, eruptions, itching',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _energyCtrl,
                label: 'Energy & weakness',
                hint: 'Fatigue time, prostration',
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Section E: Physical Symptoms
  Widget _buildPhysicalSymptomsSection() {
    final c = context.cru;
    return _buildAccordionCard(
      title: 'E. Physical symptoms by systems',
      isComplete: _sheet.physicalSymptoms.isCompleted,
      icon: HomeopathyIcons.pulse,
      children: [
        _buildTextField(
          controller: _rheumatologyCtrl,
          label: 'Musculoskeletal & joints',
          hint: 'Stiffness on waking, gouty swellings, cracking joints',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _faceEntCtrl,
                label: 'Face & ENT',
                hint: 'Sinus congestion, epistaxis, polyps, tinnitus',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _headVertigoCtrl,
                label: 'Head & vertigo symptoms',
                hint: 'Headache location, sidedness, dizziness',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _respiratoryCtrl,
          label: 'Respiratory (chest, dyspnea, asthma)',
          hint: 'Breathing difficulty, chest oppression, asthmatic wheeze',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _coughTypeCtrl,
                label: 'Cough type',
                hint: 'Dry, loose, paroxysmal, barking, rattling',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _sputumDetailsCtrl,
                label: 'Sputum / expectoration',
                hint: 'Yellow/green/rusty, thick, frothy, blood-streaked',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _coughTasteCtrl,
          label: 'Taste in mouth during cough / illness',
          hint: 'Metallic, bitter, salty, sour, sweet, putrid',
        ),
        const SizedBox(height: CruSpace.s14),
        Text('Acute fever stages', style: CruType.subhead.w600.tint(c.label)),
        const SizedBox(height: CruSpace.s8),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _feverChillCtrl,
                label: 'Chill stage',
                hint: 'Onset direction, shivering, thirst',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _feverHeatCtrl,
                label: 'Heat / flush stage',
                hint: 'Burning dry heat, thirst during heat',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _feverSweatCtrl,
                label: 'Sweat stage',
                hint: 'Profuse/scanty, relief after sweat',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _feverPeriodicityCtrl,
                label: 'Fever periodicity / spike time',
                hint: 'Alternate days, 3 PM-8 PM, night rise',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _digestiveStoolCtrl,
          label: 'Gastrointestinal & bowels (diarrhea / dysentery / tenesmus)',
          hint:
              'Stool consistency, color, ineffectual urging, relief or aggravation after stool',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _cnsCtrl,
          label: 'Central nervous system',
          hint: 'Trembling, numbness, twitching, sensory changes',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _painCharCtrl,
                label: 'Pain characteristics',
                hint: 'Stitching, burning, throbbing, shooting',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _painLocCtrl,
                label: 'Pain location',
                hint: 'Exact site & radiation',
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Section F: Female / Reproductive History (Conditional / Adaptive)
  Widget _buildFemaleReproductiveSection() {
    return _buildAccordionCard(
      title: 'F. Female / reproductive history',
      isComplete: _sheet.femaleReproductive.isCompleted,
      icon: HomeopathyIcons.female,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _mensesCycleCtrl,
                label: 'Menstrual cycle',
                hint: 'Regular, early, delayed (e.g. 28 days)',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _mensesDurationCtrl,
                label: 'Duration',
                hint: 'e.g. 3-5 days',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _flowCharCtrl,
                label: 'Flow character',
                hint: 'Profuse, scanty, dark, clotted, acrid',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _leucorrhoeaCtrl,
                label: 'Leucorrhoea',
                hint: 'Color, consistency, itching, stains',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _suppressionCtrl,
          label: 'Menstrual suppression & consequences',
          hint:
              'Suppression from getting feet wet, grief, anger; resulting ailments',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _menopauseCtrl,
                label: 'Menopause details',
                hint: 'Hot flushes, palpitations',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _obstetricCtrl,
                label: 'Obstetric history',
                hint: 'Gravida, Para, abortions',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

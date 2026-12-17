part of 'homeopathy_case_taking_sheet.dart';

extension _HomeopathyCaseTakingSectionsSecondary
    on _HomeopathyCaseTakingSheetState {
  // Section G: Mental & Emotional State
  Widget _buildMentalEmotionalSection() {
    final c = context.cru;
    return _buildAccordionCard(
      title: 'G. Mental & emotional state',
      isComplete: _sheet.mentalEmotional.isCompleted,
      icon: HomeopathyIcons.heart,
      children: [
        _buildTextField(
          controller: _dispositionCtrl,
          label: 'General disposition',
          hint:
              'Mild, irritable, hurried, weeping, fastidious, reserved, stubborn',
        ),
        const SizedBox(height: CruSpace.s14),
        // Common Fears Quick-chips
        Text('Fears & phobias', style: CruType.subhead.w600.tint(c.label)),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Fear of Dark',
                'Fear of Being Alone',
                'Fear of Death',
                'Fear of Disease / Illness',
                'Fear of Heights',
                'Fear of Dogs / Animals',
                'Fear of Thunderstorm',
                'Fear of Crowd',
                'Fear of Narrow spaces',
                'Fear of Failure',
              ].map((fear) {
                final list = _sheet.mentalEmotional.fears;
                final isPresent = list.contains(fear);
                return HomeopathyChoiceChip(
                  label: fear,
                  selected: isPresent,
                  onSelected: (sel) {
                    final updated = List<String>.from(list);
                    if (sel) {
                      updated.add(fear);
                    } else {
                      updated.remove(fear);
                    }
                    _set(() {
                      _sheet = _sheet.copyWith(
                        mentalEmotional: _sheet.mentalEmotional.copyWith(
                          fears: updated,
                        ),
                      );
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s14),
        Text(
          'Reaction to disease & illness',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Fears death / Fatalistic',
                'Despair of recovery',
                'Indifferent / Apathetic to illness',
                'Hypochondriac / High anxiety',
                'Demanding, complaining & irritable',
                'Calm & resigned',
              ].map((item) {
                final isSelected = _reactionToDiseaseCtrl.text == item;
                return HomeopathyChoiceChip(
                  label: item,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _reactionToDiseaseCtrl.text = sel ? item : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s8),
        _buildTextField(
          controller: _reactionToDiseaseCtrl,
          label: 'Reaction to disease details',
          hint: 'Patient\'s attitude towards illness and suffering',
        ),
        const SizedBox(height: CruSpace.s14),
        Text(
          'Demeanor / sensorium during illness',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Dullness, drowsiness & apathy',
                'Restless tossing in bed',
                'Quiet stupor / Desires silence',
                'Hurried, agitated & impatient',
              ].map((item) {
                final isSelected = _dullnessRestlessCtrl.text == item;
                return HomeopathyChoiceChip(
                  label: item,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _dullnessRestlessCtrl.text = sel ? item : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s8),
        _buildTextField(
          controller: _dullnessRestlessCtrl,
          label: 'Demeanor details',
          hint: 'Restlessness vs dullness behavior in illness',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _facialExpressionCtrl,
                label: 'Facial expression & demeanor',
                hint: 'Anxious, pale, flushed, sunken, glassy',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _mentalShiftCtrl,
                label: 'Mental shift since illness',
                hint: 'How mood changed since disease began',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s14),
        // Consolation Reaction Quick-chips
        Text(
          'Reaction to consolation',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Aggravates from consolation (Angered)',
                'Ameliorates from consolation (Soothed)',
                'Indifferent to consolation',
              ].map((cons) {
                final isSelected = _consolationCtrl.text == cons;
                return HomeopathyChoiceChip(
                  label: cons,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _consolationCtrl.text = sel ? cons : '';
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
                controller: _anxietyCtrl,
                label: 'Anxiety & worries',
                hint: 'Health, family, financial',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _companySolitudeCtrl,
                label: 'Company vs alone',
                hint: 'Craves company or desires solitude',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _emotionalTriggersCtrl,
          label: 'Emotional aetiology (causes)',
          hint:
              'Ailments from grief, mortification, suppressed anger, fright, shock',
        ),
        const SizedBox(height: CruSpace.s14),
        Text(
          'Family & Interpersonal Dynamics (Relationships & Stressors)',
          style: CruType.subhead.w700.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _familyDynamicsCtrl,
                label: 'Family atmosphere',
                hint: 'Domestic environment, harmony',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _spouseRelCtrl,
                label: 'Spouse / marriage',
                hint: 'Relationship with spouse, conflicts',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _childrenRelCtrl,
                label: 'Children',
                hint: 'Parenting stress, relations with kids',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _inlawsRelCtrl,
                label: 'In-laws',
                hint: 'Domestic friction with in-laws',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _colleaguesCtrl,
                label: 'Colleagues & workplace',
                hint: 'Job stress, interpersonal frictions',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _majorTensionsCtrl,
                label: 'Major life tensions',
                hint: 'Financial strain, legal, chronic tensions',
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Section H: Dreams & Sleep
  Widget _buildDreamsSleepSection() {
    final c = context.cru;
    return _buildAccordionCard(
      title: 'H. Dreams & sleep profile',
      isComplete: _sheet.dreamsSleep.isCompleted,
      icon: HomeopathyIcons.moon,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _sleepQualityCtrl,
                label: 'Sleep quality',
                hint: 'Refreshing, unrefreshing, restless',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _sleepDisturbancesCtrl,
                label: 'Sleep disturbances',
                hint: 'Waking at 3 AM, insomnia, night terrors',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s14),
        Text(
          'Common / recurring dreams',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s6,
          runSpacing: CruSpace.s6,
          children:
              [
                'Falling from heights',
                'Flying',
                'Water / Drowning',
                'Dead relatives',
                'Animals / Snakes',
                'Robbers / Thieves',
                'Being chased / Danger',
                'Daily business',
                'Examinations / Unprepared',
              ].map((dream) {
                final list = _sheet.dreamsSleep.recurringDreams;
                final isPresent = list.contains(dream);
                return HomeopathyChoiceChip(
                  label: dream,
                  selected: isPresent,
                  onSelected: (sel) {
                    final updated = List<String>.from(list);
                    if (sel) {
                      updated.add(dream);
                    } else {
                      updated.remove(dream);
                    }
                    _set(() {
                      _sheet = _sheet.copyWith(
                        dreamsSleep: _sheet.dreamsSleep.copyWith(
                          recurringDreams: updated,
                        ),
                      );
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _dreamCharCtrl,
          label: 'Dream characteristics & feelings upon waking',
          hint: 'Anxious, vivid, frightful, pleasant',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _extCtrl.sleepPostureCtrl,
                label: 'Sleep posture',
                hint: 'On back, abdomen, right side, left side',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _extCtrl.sleepRestrictionsCtrl,
                label: 'Position restrictions',
                hint: 'Cannot lie on left side (heart), flat',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _extCtrl.sleepBehaviorsCtrl,
          label: 'Sleep behaviors',
          hint:
              'Grinding teeth, talking, laughing, snoring, twitching, starts in sleep',
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _extCtrl.childhoodDreamsCtrl,
          label: 'Childhood dreams (if recurring)',
          hint: 'Monsters, falling, ghosts, animals, exams',
        ),
      ],
    );
  }

  // Section I: Sexual History (Discreet & Collapsible with privacy lock)
  Widget _buildSexualHistorySection() {
    return _buildAccordionCard(
      title: 'I. Sexual history (privacy protected)',
      isComplete: _sheet.sexualHistory.isCompleted,
      icon: HomeopathyIcons.lock,
      children: [
        if (!_sexualHistoryUnlocked)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
              child: CruButton(
                label: 'Show this section',
                kind: CruButtonKind.inset,
                icon: HomeopathyIcons.eye,
                onPressed: () {
                  _set(() => _sexualHistoryUnlocked = true);
                },
              ),
            ),
          )
        else ...[
          _buildTextField(
            controller: _desireLevelCtrl,
            label: 'Sexual desires',
            hint: 'Normal, increased, diminished, absent, aversions',
          ),
          const SizedBox(height: CruSpace.s12),
          _buildTextField(
            controller: _sexualConcernsCtrl,
            label: 'Complaints / physical concerns',
            hint: 'Specific clinical symptoms or dysfunction',
          ),
          const SizedBox(height: CruSpace.s12),
          _buildTextField(
            controller: _sexualNotesCtrl,
            label: 'Confidential clinical notes',
            hint: 'Additional notes for practitioner reference',
            maxLines: 2,
          ),
        ],
      ],
    );
  }

  // Section J: Medical / Health History
  Widget _buildMedicalHistorySection() {
    return _buildAccordionCard(
      title: 'J. Past medical & family history',
      isComplete: _sheet.medicalHistory.isCompleted,
      icon: HomeopathyIcons.history,
      children: [
        _buildTextField(
          controller: _pastIllnessesCtrl,
          label: 'Past illnesses',
          hint: 'Typhoid, jaundice, recurrent pneumonia, measles, malaria',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _surgeriesCtrl,
                label: 'Surgical & injury history',
                hint: 'Appendectomy, fractures, head injury',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _medicationsCtrl,
                label: 'Past / current allopathic meds',
                hint: 'Steroids, antibiotics, painkillers',
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _allergiesCtrl,
                label: 'Allergies & sensitivities',
                hint: 'Dust, pollen, penicillin, sulfur',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _familyHistoryCtrl,
                label: 'Family medical history',
                hint: 'T.B., Cancer, Diabetes, Asthma, Autoimmune',
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Section K: Physical Examination
  Widget _buildPhysicalExamSection() {
    return _buildAccordionCard(
      title: 'K. Physical examination',
      isComplete: _sheet.physicalExamination.isCompleted,
      icon: HomeopathyIcons.stethoscope,
      children: [
        _buildTextField(
          controller: _constitutionCtrl,
          label: 'Physical constitution & build',
          hint: 'Lean, obese, plethoric, pale, flushed, posture',
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _tongueExamCtrl,
          label: 'Tongue examination (homeopathic keynote)',
          hint:
              'White coated, yellow at base, mapped, red edges, teeth indentations',
        ),
        const SizedBox(height: CruSpace.s12),
        Row(
          children: [
            Expanded(
              child: _buildTextField(
                controller: _pulseBpCtrl,
                label: 'Pulse & BP',
                hint: 'BP 120/80, Pulse 74/min',
              ),
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: _buildTextField(
                controller: _sensitiveAreasCtrl,
                label: 'Tender / sensitive areas',
                hint: 'Epigastric tenderness, spinal spots',
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Section L: Investigations & Diagnostics
  Widget _buildInvestigationsSection() {
    return _buildAccordionCard(
      title: 'L. Investigations & lab reports',
      isComplete: _sheet.investigations.isCompleted,
      icon: HomeopathyIcons.flask,
      children: [
        _buildTextField(
          controller: _labReportsCtrl,
          label: 'Laboratory test results',
          hint: 'CBC, ESR, Blood Sugar, Thyroid panel, Urine R/M',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _imagingNotesCtrl,
          label: 'Imaging & diagnostics',
          hint: 'X-Ray, Ultrasound, MRI reports summary',
          maxLines: 2,
        ),
      ],
    );
  }

  // Section M: Peculiar Symptoms (SRP Keynotes)
  Widget _buildPeculiarSymptomsSection() {
    return _buildAccordionCard(
      title: 'M. Strange, rare & peculiar (SRP) symptoms',
      isComplete: _sheet.peculiarSymptoms.isCompleted,
      icon: HomeopathyIcons.star,
      children: [
        _buildTextField(
          controller: _peculiarSrpCtrl,
          label: 'SRP symptoms ("as if..." sensations & keynotes)',
          hint:
              'e.g. Sensation of a lump of ice in stomach, sleeps with head low',
          maxLines: 3,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _keynoteObsCtrl,
          label: 'Keynote clinical observations',
          hint:
              'Distinctive characteristic indications pointing to specific remedy',
          maxLines: 2,
        ),
      ],
    );
  }

  // Section N: Prescription, Repertorization & Advice
  Widget _buildPrescriptionSection() {
    final c = context.cru;
    return _buildAccordionCard(
      title: 'N. Repertorization & prescribed remedy',
      isComplete: _sheet.prescriptionNotes.isCompleted,
      icon: HomeopathyIcons.pill,
      initiallyExpanded: true,
      children: [
        // Miasmatic Tendency Chips
        Text(
          'Miasmatic predominance',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children:
              [
                'Psora',
                'Sycosis',
                'Syphilis',
                'Tubercular',
                'Mixed Miasm',
              ].map((miasm) {
                final isSelected = _miasmCtrl.text == miasm;
                return HomeopathyChoiceChip(
                  label: miasm,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _miasmCtrl.text = sel ? miasm : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s14),
        HomeopathyRemedyField(
          controller: _remedyCtrl,
          label: 'Prescribed remedy (Simillimum) *',
          hint: 'e.g. Lycopodium, Natrum Mur, Pulsatilla',
        ),
        const SizedBox(height: CruSpace.s12),
        HomeopathyPotencyChips(controller: _potencyCtrl),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _totalityRubricsCtrl,
          label: 'Totality of symptoms (core synthesis)',
          hint: 'Synthesis of key mental, general, and peculiar SRP symptoms',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _differentialRemediesCtrl,
          label: 'Differential remedies considered',
          hint: 'Close running remedies and reasons for choosing simillimum',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _repetitionCtrl,
          label: 'Dosage & repetition scale',
          hint: 'e.g. 4 pills once daily at night, or single dose weekly',
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _repertoryNotesCtrl,
          label: 'Repertorization rubrics & synthesis',
          hint: 'Key rubrics used in repertorization chart',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _adviceDietCtrl,
          label: 'Dietary & lifestyle advice',
          hint: 'Avoid raw onions, strong coffee, camphor ointments',
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _additionalNotesCtrl,
          label: 'General clinical notes',
          hint: 'Follow-up timeline and observation targets',
          maxLines: 2,
        ),
      ],
    );
  }

  // Section O: Follow-Up & Second Prescription
  Widget _buildFollowUpSection() {
    final c = context.cru;
    return _buildAccordionCard(
      title: 'O. Follow-up & second prescription',
      isComplete: _sheet.followUp.isCompleted,
      icon: HomeopathyIcons.refresh,
      children: [
        Text(
          'Clinical response rating',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children:
              [
                'Marked Improvement (Amelioration)',
                'Moderate Improvement',
                'Status Quo (No Change)',
                'Homeopathic Aggravation',
                'Disease Aggravation',
                'New Symptoms Appeared',
              ].map((resp) {
                final isSelected = _followUpResponseCtrl.text == resp;
                return HomeopathyChoiceChip(
                  label: resp,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _followUpResponseCtrl.text = sel ? resp : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s14),
        Text(
          'Direction of cure (Hering\'s law)',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children:
              [
                'Inside-outward (Center to periphery)',
                'Above-downward (Head to limbs)',
                'Reverse order of symptoms',
                'Disorderly / Outward to inward (Suppression warning)',
              ].map((hering) {
                final isSelected = _heringsLawCtrl.text == hering;
                return HomeopathyChoiceChip(
                  label: hering,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _heringsLawCtrl.text = sel ? hering : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s14),
        Text(
          'Next prescription action plan',
          style: CruType.subhead.w600.tint(c.label),
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children:
              [
                'Continue Same (Sac Lac / Placebo)',
                'Increase Potency (Progress ceased)',
                'Repeat Dose (Action active)',
                'Change Remedy (New totality)',
                'Wait & Watch (Remedy unfolding)',
              ].map((action) {
                final isSelected = _nextPrescriptionPlanCtrl.text == action;
                return HomeopathyChoiceChip(
                  label: action,
                  selected: isSelected,
                  onSelected: (sel) {
                    _set(() {
                      _nextPrescriptionPlanCtrl.text = sel ? action : '';
                    });
                  },
                );
              }).toList(),
        ),
        const SizedBox(height: CruSpace.s14),
        _buildTextField(
          controller: _clinicalChangesCtrl,
          label: 'Clinical changes observed',
          hint: 'Changes in chief complaint, energy, well-being, mood',
          maxLines: 2,
        ),
        const SizedBox(height: CruSpace.s12),
        _buildTextField(
          controller: _followUpNotesCtrl,
          label: 'Follow-up notes & instructions',
          hint: 'Specific observation goals, date to review, SOS instructions',
          maxLines: 2,
        ),
      ],
    );
  }
}

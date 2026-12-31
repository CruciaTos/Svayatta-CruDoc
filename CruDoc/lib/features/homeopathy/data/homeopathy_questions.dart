// What a homeopath is asked to ask, a page at a time, in a consultation.
//
// Nothing is stored here: every answer is a field of the case sheet, so the
// sheet, the patient's page and the repertory all read the same one. Where
// the full sheet offers a choice, the stored words here are the same, so it
// shows as chosen there too.

import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart'
    show lowerFirst;

/// The three talks, in the order they go.
enum HomeoTalk { story, nature, past }

/// One question answered by tapping. [options] is stored words to label.
enum HomeoQuestion {
  // ------------------------------------------------- what brings them in
  onset('How did it start?', {
    'Suddenly': 'Suddenly',
    'Slowly': 'Slowly',
  }, one: true),
  since('How long ago?', {
    'A few days': 'A few days',
    'A few weeks': 'A few weeks',
    'A few months': 'A few months',
    'Over a year': 'Over a year',
    'Since childhood': 'Since childhood',
  }, one: true),
  cause('Did it follow anything?', {
    'Grief or loss': 'Grief or loss',
    'Shock or fright': 'Shock or fright',
    'Anger': 'Anger',
    'Worry or stress': 'Worry or stress',
    'Getting wet or cold': 'Getting wet or cold',
    'Heat or sun': 'Heat or sun',
    'An injury': 'An injury',
    'A fever or illness': 'A fever or illness',
    'Nothing they know of': 'Nothing they know of',
  }, alone: 'Nothing they know of'),
  feels('What does it feel like?', {
    'Burning': 'Burning',
    'Stitching': 'Stitching',
    'Throbbing': 'Throbbing',
    'Pressing': 'Pressing',
    'Cramping': 'Cramping',
    'Aching': 'Aching',
    'Itching': 'Itching',
    'Numb': 'Numb',
  }),
  time('When is it worst?', {
    'Morning': 'Morning',
    'Afternoon': 'Afternoon',
    'Evening': 'Evening',
    'Before midnight': 'Before midnight',
    'After midnight': 'After midnight',
    'All the time': 'All the time',
  }),
  worse('What makes it worse?', {
    'Cold': 'Cold',
    'Heat': 'Heat',
    'Damp weather': 'Damp weather',
    'Moving': 'Moving',
    'Resting': 'Resting',
    'Touch': 'Touch',
    'Eating': 'Eating',
    'Being upset': 'Being upset',
  }),
  better('What eases it?', {
    'Warmth': 'Warmth',
    'Cold': 'Cold',
    'Open air': 'Open air',
    'Moving': 'Moving',
    'Resting': 'Resting',
    'Firm pressure': 'Firm pressure',
    'Eating': 'Eating',
    'Nothing': 'Nothing',
  }, alone: 'Nothing'),

  // ------------------------------------------------------- body and mind
  thermal('Which bothers them more?', {
    'chilly': 'Cold',
    'hot': 'Heat',
    'ambithermal': 'Both',
  }, one: true),
  sweat('How much do they sweat?', {
    'Hardly at all': 'Hardly at all',
    'Normal': 'Normal',
    'Profuse': 'A lot',
  }, one: true),
  thirst('How thirsty are they?', {
    'Thirsty - large quantities': 'Drinks a lot at a time',
    'Thirsty - small sips frequently': 'Small sips, often',
    'Thirstless even with fever': 'Not thirsty, even with fever',
    'Craves cold ice water': 'Wants ice-cold water',
    'Craves warm drinks': 'Wants warm drinks',
  }, one: true),
  appetite('How is their appetite?', {
    'Good': 'Good',
    'Poor': 'Poor',
    'Always hungry': 'Always hungry',
    'Easily satisfied': 'Full after a little',
  }, one: true),
  cravings('What do they long for?', {
    'Sweets / Sugar': 'Sweets',
    'Salty items': 'Salty food',
    'Sour / Pickles': 'Sour food',
    'Spicy / Pungent': 'Spicy food',
    'Fried / Fatty food': 'Fried food',
    'Ice / Cold food': 'Ice and cold food',
    'Eggs': 'Eggs',
    'Warm milk': 'Warm milk',
  }),
  aversions('What do they dislike?', {
    'Milk': 'Milk',
    'Eggs': 'Eggs',
    'Meat': 'Meat',
    'Sweets': 'Sweets',
    'Fatty food': 'Fatty food',
    'Vegetables': 'Vegetables',
  }),
  sleep('How do they sleep?', {
    'Sleeps well': 'Well',
    'Hard to fall asleep': 'Hard to fall asleep',
    'Wakes in the night': 'Wakes in the night',
    'Wakes up tired': 'Wakes up tired',
  }, alone: 'Sleeps well'),
  dreams('Any dream that comes back?', {
    'Falling from heights': 'Falling',
    'Flying': 'Flying',
    'Water / Drowning': 'Water',
    'Dead relatives': 'Relatives who died',
    'Animals / Snakes': 'Animals or snakes',
    'Robbers / Thieves': 'Thieves',
    'Being chased / Danger': 'Being chased',
    'Daily business': 'Daily work',
    'Examinations / Unprepared': 'Exams',
  }),
  cycle('How are their periods?', {
    'Regular': 'Regular',
    'Early': 'Early',
    'Late': 'Late',
    'Irregular': 'Irregular',
    'Not started': 'Not started',
    'Stopped': 'Stopped',
  }, one: true),
  flow('How is the flow?', {
    'Scanty': 'Light',
    'Normal': 'Normal',
    'Profuse': 'Heavy',
    'Clotted': 'With clots',
  }),
  nature('What are they like?', {
    'Calm': 'Calm',
    'Irritable': 'Irritable',
    'Anxious': 'Anxious',
    'Cries easily': 'Cries easily',
    'Reserved': 'Reserved',
    'Restless': 'Restless',
    'Hurried': 'Always in a hurry',
    'Fastidious': 'Very tidy',
    'Stubborn': 'Stubborn',
  }),
  comfort('When upset, does comforting help?', {
    'Ameliorates from consolation (Soothed)': 'It helps',
    'Aggravates from consolation (Angered)': 'It makes it worse',
    'Indifferent to consolation': 'No difference',
  }, one: true),
  company('Company or alone?', {
    'Likes company': 'Likes company',
    'Likes to be alone': 'Likes to be alone',
  }, one: true),
  fears('What are they afraid of?', {
    'Fear of Dark': 'The dark',
    'Fear of Being Alone': 'Being alone',
    'Fear of Death': 'Death',
    'Fear of Disease / Illness': 'Illness',
    'Fear of Heights': 'Heights',
    'Fear of Dogs / Animals': 'Dogs or animals',
    'Fear of Thunderstorm': 'Thunderstorms',
    'Fear of Crowd': 'Crowds',
    'Fear of Narrow spaces': 'Closed spaces',
    'Fear of Failure': 'Failing',
  }),

  // --------------------------------------------- past and family health
  illnesses('What have they had?', {
    'Typhoid': 'Typhoid',
    'Jaundice': 'Jaundice',
    'Malaria': 'Malaria',
    'Dengue': 'Dengue',
    'Tuberculosis': 'Tuberculosis',
    'Pneumonia': 'Pneumonia',
    'Asthma': 'Asthma',
    'Skin disease': 'Skin disease',
    'None': 'None of these',
  }, alone: 'None'),
  family('What runs in the family?', {
    'Diabetes': 'Diabetes',
    'High blood pressure': 'High blood pressure',
    'Heart disease': 'Heart disease',
    'Asthma': 'Asthma',
    'Tuberculosis': 'Tuberculosis',
    'Cancer': 'Cancer',
    'Thyroid disease': 'Thyroid disease',
    'Skin disease': 'Skin disease',
    'None': 'None of these',
  }, alone: 'None');

  const HomeoQuestion(this.label, this.options, {this.one = false, this.alone});

  final String label;
  final Map<String, String> options;

  /// Only one of the options.
  final bool one;

  /// The option that rules out the others.
  final String? alone;

  /// What the sheet says, an option's own words where it is one. Anything
  /// else the doctor or a recording wrote there is kept as it is.
  List<String> read(HomeopathyCaseSheet s) => [
    for (final t in _raw(s))
      if (t.trim().isNotEmpty)
        options.keys
                .where((o) => o.toLowerCase() == t.trim().toLowerCase())
                .firstOrNull ??
            t.trim(),
  ];

  /// [said] after tapping [id]. Words that are no option are never dropped
  /// by choosing something else.
  List<String> tap(List<String> said, String id) {
    if (said.contains(id)) return [...said]..remove(id);
    return [
      for (final s in said)
        if (!options.containsKey(s) || !(one || id == alone || s == alone)) s,
      id,
    ];
  }

  List<String> _raw(HomeopathyCaseSheet s) {
    final g = s.generalSymptoms, m = s.mentalEmotional;
    return switch (this) {
      thermal => [
        if (g.thermalState != HomeopathyThermalState.unspecified)
          g.thermalState.name,
      ],
      cravings => g.cravingsDesires,
      aversions => g.aversionsDislikes,
      dreams => s.dreamsSleep.recurringDreams,
      fears => m.fears,
      onset => _split(s.chiefComplaint.onset),
      since => _split(s.chiefComplaint.duration),
      cause => _split(s.chiefComplaint.triggeringCauses),
      feels => _split(s.chiefComplaint.sensationDescription),
      time => _split(s.modalities.timePatterns),
      worse => _split(s.modalities.aggravatingFactors),
      better => _split(s.modalities.amelioratingFactors),
      sweat => _split(g.perspiration),
      thirst => _split(g.thirst),
      appetite => _split(g.appetite),
      sleep => _split(s.dreamsSleep.sleepQuality),
      cycle => _split(s.femaleReproductive.mensesCycle),
      flow => _split(s.femaleReproductive.flowCharacter),
      nature => _split(m.disposition),
      comfort => _split(m.reactionToConsolation),
      company => _split(m.companyVsSolitude),
      illnesses => _split(s.medicalHistory.pastIllnesses),
      family => _split(s.medicalHistory.familyHistory),
    };
  }

  static List<String> _split(String t) => t.split(',');

  /// [s] with [said] as the answer, and nothing else changed.
  HomeopathyCaseSheet write(HomeopathyCaseSheet s, List<String> said) {
    final t = [
      for (final (i, w) in said.indexed)
        i > 0 && options.containsKey(w) ? lowerFirst(w) : w,
    ].join(', ');
    HomeopathyCaseSheet complaint(HomeopathyChiefComplaint c) =>
        s.copyWith(chiefComplaint: c);
    HomeopathyCaseSheet changes(HomeopathyModalities m) =>
        s.copyWith(modalities: m);
    HomeopathyCaseSheet general(HomeopathyGeneralSymptoms g) =>
        s.copyWith(generalSymptoms: g);
    HomeopathyCaseSheet mind(HomeopathyMentalEmotional m) =>
        s.copyWith(mentalEmotional: m);
    final c = s.chiefComplaint, m = s.modalities;
    final g = s.generalSymptoms, e = s.mentalEmotional;
    return switch (this) {
      onset => complaint(c.copyWith(onset: t)),
      since => complaint(c.copyWith(duration: t)),
      cause => complaint(c.copyWith(triggeringCauses: t)),
      feels => complaint(c.copyWith(sensationDescription: t)),
      time => changes(m.copyWith(timePatterns: t)),
      worse => changes(m.copyWith(aggravatingFactors: t)),
      better => changes(m.copyWith(amelioratingFactors: t)),
      thermal => general(
        g.copyWith(
          thermalState: HomeopathyThermalState.fromString(said.firstOrNull),
        ),
      ),
      sweat => general(g.copyWith(perspiration: t)),
      thirst => general(g.copyWith(thirst: t)),
      appetite => general(g.copyWith(appetite: t)),
      cravings => general(g.copyWith(cravingsDesires: said)),
      aversions => general(g.copyWith(aversionsDislikes: said)),
      sleep => s.copyWith(dreamsSleep: s.dreamsSleep.copyWith(sleepQuality: t)),
      dreams => s.copyWith(
        dreamsSleep: s.dreamsSleep.copyWith(recurringDreams: said),
      ),
      cycle => s.copyWith(
        femaleReproductive: s.femaleReproductive.copyWith(mensesCycle: t),
      ),
      flow => s.copyWith(
        femaleReproductive: s.femaleReproductive.copyWith(flowCharacter: t),
      ),
      nature => mind(e.copyWith(disposition: t)),
      comfort => mind(e.copyWith(reactionToConsolation: t)),
      company => mind(e.copyWith(companyVsSolitude: t)),
      fears => mind(e.copyWith(fears: said)),
      illnesses => s.copyWith(
        medicalHistory: s.medicalHistory.copyWith(pastIllnesses: t),
      ),
      family => s.copyWith(
        medicalHistory: s.medicalHistory.copyWith(familyHistory: t),
      ),
    };
  }
}

/// One question answered in words.
enum HomeoWords {
  problem,
  place,
  surgeries,
  medicines,
  allergies;

  String read(HomeopathyCaseSheet s) => switch (this) {
    problem =>
      s.chiefComplaint.complaint.trim().isNotEmpty
          ? s.chiefComplaint.complaint
          : s.overview.chiefProblem,
    place => s.chiefComplaint.location,
    surgeries => s.medicalHistory.surgicalHistory,
    medicines => s.medicalHistory.pastMedications,
    allergies => s.medicalHistory.allergies,
  }.trim();

  HomeopathyCaseSheet write(HomeopathyCaseSheet s, String t) {
    final past = s.medicalHistory;
    return switch (this) {
      problem => s.copyWith(
        chiefComplaint: s.chiefComplaint.copyWith(complaint: t),
        // The sheet's own headline, unless the doctor worded it apart.
        overview:
            s.overview.chiefProblem.trim().isEmpty ||
                s.overview.chiefProblem == s.chiefComplaint.complaint
            ? s.overview.copyWith(chiefProblem: t)
            : null,
      ),
      place => s.copyWith(
        chiefComplaint: s.chiefComplaint.copyWith(location: t),
      ),
      surgeries => s.copyWith(
        medicalHistory: past.copyWith(surgicalHistory: t),
      ),
      medicines => s.copyWith(
        medicalHistory: past.copyWith(pastMedications: t),
      ),
      allergies => s.copyWith(medicalHistory: past.copyWith(allergies: t)),
    };
  }
}

/// The complaint was taken down.
bool homeoStoryTaken(HomeopathyCaseSheet? s) =>
    s != null && (s.overview.isCompleted || s.chiefComplaint.isCompleted);

/// The talks still to have. A sheet the doctor marked complete is complete,
/// whatever they left blank in it.
List<HomeoTalk> homeoTalksLeft(HomeopathyCaseSheet? s) {
  if (s == null) return HomeoTalk.values;
  if (s.isCompleted) return const [];
  final past = s.medicalHistory;
  return [
    if (!homeoStoryTaken(s)) HomeoTalk.story,
    if (!s.generalSymptoms.isCompleted || !s.mentalEmotional.isCompleted)
      HomeoTalk.nature,
    // Whether there is an allergy is asked until somebody has said.
    if (past.allergies.trim().isEmpty ||
        past.pastIllnesses.trim().isEmpty && past.familyHistory.trim().isEmpty)
      HomeoTalk.past,
  ];
}

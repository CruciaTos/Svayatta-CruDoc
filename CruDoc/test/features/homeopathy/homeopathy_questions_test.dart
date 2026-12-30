import 'package:doctor_management_app/features/homeopathy/data/homeopathy_questions.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

HomeopathyCaseSheet _sheet() =>
    HomeopathyCaseSheet.empty(id: 's', patientId: 'p', doctorId: 'd');

void main() {
  test('every answer comes back from the stored sheet as it was given', () {
    for (final q in HomeoQuestion.values) {
      final said = q.one
          ? [q.options.keys.last]
          : [
              for (final o in q.options.keys)
                if (o != q.alone) o,
            ];
      final stored = HomeopathyCaseSheet.fromMap(
        q.write(_sheet(), said).toMap(),
      );
      expect(q.read(stored), said, reason: q.name);
      for (final other in HomeoQuestion.values) {
        if (other != q) {
          expect(other.read(stored), isEmpty, reason: '${q.name} $other');
        }
      }
      expect(q.read(q.write(stored, const [])), isEmpty, reason: q.name);
    }
    for (final w in HomeoWords.values) {
      final stored = HomeopathyCaseSheet.fromMap(
        w.write(_sheet(), 'Some words').toMap(),
      );
      expect(w.read(stored), 'Some words', reason: w.name);
    }
  });

  test('what the doctor wrote is kept beside a choice', () {
    final s = HomeoQuestion.worse.write(_sheet(), ['After a quarrel at home']);
    final said = HomeoQuestion.worse.tap(HomeoQuestion.worse.read(s), 'Cold');
    expect(
      HomeoQuestion.worse.write(s, said).modalities.aggravatingFactors,
      'After a quarrel at home, cold',
    );
    expect(HomeoQuestion.thirst.tap(['Only at night'], 'Craves warm drinks'), [
      'Only at night',
      'Craves warm drinks',
    ]);
  });

  test('"none" stands alone', () {
    const q = HomeoQuestion.illnesses;
    expect(q.tap(['Typhoid', 'Malaria'], 'None'), ['None']);
    expect(q.tap(['None'], 'Typhoid'), ['Typhoid']);
    expect(q.tap(['Typhoid'], 'Typhoid'), isEmpty);
  });

  test('the headline follows the words, unless it was worded apart', () {
    var s = HomeoWords.problem.write(_sheet(), 'Headache');
    s = HomeoWords.problem.write(s, 'Headache most mornings');
    expect(s.overview.chiefProblem, 'Headache most mornings');
    s = s.copyWith(overview: s.overview.copyWith(chiefProblem: 'Migraine'));
    s = HomeoWords.problem.write(s, 'Bad headache');
    expect(s.overview.chiefProblem, 'Migraine');
    expect(s.chiefComplaint.complaint, 'Bad headache');
  });

  test('what is left to ask', () {
    expect(homeoTalksLeft(null), HomeoTalk.values);
    expect(homeoTalksLeft(_sheet().copyWith(isCompleted: true)), isEmpty);
    var s = HomeoWords.problem.write(_sheet(), 'Headache');
    expect(homeoTalksLeft(s), [HomeoTalk.nature, HomeoTalk.past]);
    s = HomeoQuestion.thermal.write(s, ['hot']);
    s = HomeoQuestion.nature.write(s, ['Calm']);
    s = HomeoQuestion.family.write(s, ['None']);
    // Nobody has said whether there is an allergy.
    expect(homeoTalksLeft(s), [HomeoTalk.past]);
    expect(homeoTalksLeft(HomeoWords.allergies.write(s, 'None')), isEmpty);
  });
}

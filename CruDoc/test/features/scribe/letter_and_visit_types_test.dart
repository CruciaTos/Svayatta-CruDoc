import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/visit_template_store.dart';
import 'package:doctor_management_app/features/scribe/domain/patient_letter.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';

ConsultationNote _note({String notes = ''}) => ConsultationNote(
  id: 'n',
  doctorId: 'd',
  patientId: 'p',
  visitId: 'v',
  notes: notes,
  createdAt: DateTime(2026, 11, 3),
);

const _written =
    'Presenting complaint\n- Pain in lower left tooth\n\n'
    'Examination\n- Deep decay on 36\n\n'
    'Treatment given\n- Root canal opened on 36\n\n'
    'Medicines\n- Tab PCM 650 1-0-1 x 3 days\n\n'
    'Advice\n- Do not chew on the left side';

void main() {
  test('letter takes only what the note says, medicines as written', () {
    final text = composeLetter(
      parts: letterPartsOf(_note(notes: _written)),
      patientName: 'Asha Rao',
      visitDate: DateTime(2026, 11, 3),
      nextVisit: DateTime(2026, 11, 10, 10, 30),
    );
    expect(text, startsWith('Dear Asha Rao,'));
    expect(text, contains('Deep decay on 36'));
    expect(text, contains('- Tab PCM 650 1-0-1 x 3 days'));
    expect(text, contains('Tue 10 Nov 2026, 10:30 AM'));
    expect(text, isNot(contains('Pain in lower left')));
  });

  test('a note with nothing to tell leaves every part out', () {
    final parts = letterPartsOf(_note());
    expect(parts.isEmpty, isTrue);
    final text = composeLetter(
      parts: parts,
      patientName: 'Asha Rao',
      visitDate: DateTime(2026, 11, 3),
    );
    expect(text, isNot(contains('What we found')));
    expect(text, isNot(contains('Next visit')));
  });

  test('an older note with fields only still gives a letter', () {
    final parts = letterPartsOf(
      _note().copyWith(
        diagnosisSuggestions: ['Gingivitis'],
        advice: 'Brush twice a day',
        medicines: const [NotedMedicine(name: 'Mouthwash', dosage: '10 ml')],
      ),
    );
    expect(parts.found, ['Gingivitis']);
    expect(parts.home, ['Brush twice a day']);
    expect(parts.medicines, ['Mouthwash, 10 ml']);
  });

  test('laying out moves lines and never adds or loses one', () {
    final template = builtInVisitTemplates.firstWhere(
      (t) => t.id == 'builtin.dentist.rct',
    );
    final out = layOutNote(_written, template);
    final before = noteLines(_written).map((l) => l.line).toList()..sort();
    final after = noteLines(out).map((l) => l.line).toList()..sort();
    expect(after, before);
    expect(out, contains('Treatment done\n- Root canal opened on 36'));
    // Nothing was said about canals: no heading for them.
    expect(out, isNot(contains('Canals')));
    // A heading the type doesn't have keeps its own.
    expect(out, contains('Examination\n- Deep decay on 36'));

    // With the AI's choice of heading per line.
    final sorted = layOutNote(_written, template, assigned: [0, 1, 3, 6, 7]);
    expect(sorted, contains('Tooth\n- Deep decay on 36'));
  });

  test('headings nothing was said under are taken out', () {
    expect(
      dropEmptyHeadings(
        'Teeth\n- Decay 36\n\nGums\n- Not mentioned\n\nAdvice\n\n'
            'Follow-up\nIn 2 weeks',
        const ['Teeth', 'Gums', 'Advice', 'Follow-up'],
      ),
      'Teeth\n- Decay 36\n\nFollow-up\nIn 2 weeks',
    );
  });

  test('saved visit types: unreadable ones are skipped, specialty kept', () {
    final all = VisitTemplateStore.parse({
      'templates': {
        'a': {
          'name': 'Crown fitting',
          'headings': ['Tooth', ' '],
          'specialty': 'dentist',
          'fromNewerApp': 1,
        },
        'b': {'name': 'Broken'},
        'c': 'nonsense',
      },
    });
    expect(all.single.headings, ['Tooth']);
    expect(
      visitTemplatesFor(VisitSpecialty.physiotherapy, all).map((t) => t.id),
      everyElement(startsWith('builtin.physio')),
    );
    expect(
      visitTemplatesFor(VisitSpecialty.dentist, all).last.name,
      'Crown fitting',
    );
  });
}

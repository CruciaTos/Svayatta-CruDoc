import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/domain/heard_flags.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/heard_flags_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/report_words_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

class _Repo extends Fake implements DentalRecordsRepository {
  final saved = <DentalRecord>[];

  @override
  Future<void> save(String doctorId, DentalRecord r) async => saved.add(r);
}

const _heard = [
  HeardFlag(id: 'bladder-bowel', words: "I can't feel when I need to pass"),
  HeardFlag(id: 'night-pain', words: ''),
];

void main() {
  Future<(_Repo, List<List<HeardFlag>>)> show(
    WidgetTester t, {
    bool enabled = true,
  }) async {
    final repo = _Repo();
    final answers = <List<HeardFlag>>[];
    final existing = DentalRecord.create(
      'p',
      RecKind.physioScreening,
      PhysioScreening.toData(
        answers: const {'cancer-history': FlagAnswer.absent},
        note: 'kept',
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dentalRecordsRepoProvider.overrideWithValue(repo),
          dentalDoctorIdProvider.overrideWithValue('d'),
          patientRecordsProvider.overrideWith((_, _) async => [existing]),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(
            body: HeardFlagsCard(
              patientId: 'p',
              heard: _heard,
              enabled: enabled,
              onAnswered: (h) async => answers.add(h),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return (repo, answers);
  }

  testWidgets('a yes goes into the safety check beside what was there', (
    t,
  ) async {
    final (repo, answers) = await show(t);
    expect(find.textContaining("I can't feel when"), findsOneWidget);
    expect(find.text('Bladder or bowel changes?'), findsOneWidget);
    await t.tap(find.text('Yes').first);
    await t.pumpAndSettle();
    final s = PhysioScreening.fromRecord(repo.saved.single);
    expect(s.answerFor('bladder-bowel'), FlagAnswer.present);
    expect(s.answerFor('cancer-history'), FlagAnswer.absent);
    expect(s.note, 'kept');
    expect(answers.single.first.answer, isTrue);
  });

  testWidgets('a no is kept with the note and never in the check', (t) async {
    final (repo, answers) = await show(t);
    await t.tap(find.text('No').first);
    await t.pumpAndSettle();
    expect(repo.saved, isEmpty);
    expect(answers.single.first.answer, isFalse);
    expect(answers.single.last.answer, isNull);
  });

  testWidgets('someone who may not answer sees that nobody has', (t) async {
    await show(t, enabled: false);
    expect(find.text('Yes'), findsNothing);
    expect(find.text('Not answered'), findsNWidgets(2));
  });

  testWidgets('a report shows the sentence to read, or nothing', (t) async {
    Future<void> report(String text) => t.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(body: ReportWordsCard(report: text)),
      ),
    );
    await report('Disc bulge at L4-5.\nLytic lesion in L3.');
    expect(find.text('Read before treating'), findsOneWidget);
    expect(
      find.text('Lytic lesion in L3.', findRichText: true),
      findsOneWidget,
    );
    await report('No fracture.');
    expect(find.byType(Text), findsNothing);
  });
}

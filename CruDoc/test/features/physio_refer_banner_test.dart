import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/domain/red_flag_referral.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/screening_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _old = 'Red flag: refer before treating';

PhysioScreening _with(Set<String> present) => PhysioScreening.fromRecord(
  DentalRecord.create(
    'p',
    RecKind.physioScreening,
    PhysioScreening.toData(
      answers: {for (final f in present) f: FlagAnswer.present},
      note: '',
    ),
  ),
);

void main() {
  Future<void> show(
    WidgetTester t,
    Set<String> present, {
    bool? signed,
    bool? spine,
  }) => t.pumpWidget(
    MaterialApp(
      theme: CruTheme.day(),
      home: Scaffold(
        body: Builder(
          builder: (context) =>
              physioFlagBanner(
                context,
                _with(present),
                signed: signed,
                spinePain: spine,
                onOpen: () {},
              ) ??
              const SizedBox.shrink(),
        ),
      ),
    ),
  );

  testWidgets('unsigned, every red flag keeps its message', (t) async {
    for (final f in ['cancer-history', 'bladder-bowel', 'calf-swelling']) {
      await show(t, {f});
      expect(find.text(_old), findsOneWidget, reason: f);
    }
  });

  testWidgets('signed, it says how urgent and why', (t) async {
    await show(t, {'bladder-bowel'}, signed: true);
    expect(find.text('Send to hospital now'), findsOneWidget);
    expect(find.textContaining('needs a scan today'), findsOneWidget);
    await show(t, {'calf-swelling'}, signed: true);
    expect(find.textContaining('Refer before treating'), findsOneWidget);
    await show(t, {'cancer-history'}, signed: true);
    expect(find.text('Take note'), findsOneWidget);
    expect(find.text(_old), findsNothing);
  });

  testWidgets('signed, yellow flags still show', (t) async {
    await show(t, {'fear-avoidance'}, signed: true);
    expect(find.text('Yellow flags noted'), findsOneWidget);
    await show(t, {'cancer-history', 'fear-avoidance'}, signed: true);
    expect(find.text('Take note'), findsOneWidget);
    expect(find.text('Also 1 yellow flag'), findsOneWidget);
  });

  test('where the pain is comes from the first assessment', () {
    FirstAssessment at(List<BodyPlace> places) => FirstAssessment(
      DentalRecord.create(
        'p',
        RecKind.physioIntake,
        FirstAssessment.toData(
          problem: 'x',
          places: places,
          answers: const {},
          limits: '',
        ),
      ),
    );
    expect(at(const []).spinal, isNull);
    expect(at(const [BodyPlace(BodyZone.knee, 'L')]).spinal, isFalse);
    expect(
      at(const [BodyPlace(BodyZone.knee), BodyPlace(BodyZone.lowback)]).spinal,
      isTrue,
    );
  });

  testWidgets('a referral can be written from a red flag', (t) async {
    var opened = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        home: Scaffold(
          body: Builder(
            builder: (context) => physioFlagBanner(
              context,
              _with({'bladder-bowel'}),
              onOpen: () {},
              onRefer: () => opened++,
            )!,
          ),
        ),
      ),
    );
    await t.tap(find.text('Write referral'));
    expect(opened, 1);
  });

  test('the letter has the facts, and what was not asked', () {
    final screening = PhysioScreening.fromRecord(
      DentalRecord.create(
        'p',
        RecKind.physioScreening,
        PhysioScreening.toData(
          answers: {
            'calf-swelling': FlagAnswer.present,
            'chest-pain': FlagAnswer.absent,
          },
          note: 'Since Tuesday',
        ),
      ),
    );
    final d = redFlagReferral(screening);
    expect(d.reason, 'One calf swollen, warm or painful');
    expect(d.findings, contains('Note: Since Tuesday'));
    expect(d.findings, contains('Not asked: Bladder or bowel changes'));
    expect(d.findings, isNot(contains('Chest pain')));
    expect(d.urgency, ReferralUrgency.urgent);
    expect(
      redFlagReferral(screening, signed: true).urgency,
      ReferralUrgency.soon,
    );
  });
}

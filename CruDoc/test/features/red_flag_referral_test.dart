import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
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
  Future<void> show(WidgetTester t, Set<String> present) => t.pumpWidget(
    MaterialApp(
      theme: CruTheme.day(),
      home: Scaffold(
        body: Builder(
          builder: (context) =>
              physioFlagBanner(
                context,
                _with(present),
                onOpen: () {},
              ) ??
              const SizedBox.shrink(),
        ),
      ),
    ),
  );

  testWidgets('every red flag has the same message', (t) async {
    for (final f in ['cancer-history', 'bladder-bowel', 'trauma']) {
      await show(t, {f});
      expect(find.text(_old), findsOneWidget, reason: f);
    }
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
            'cancer-history': FlagAnswer.present,
            'weight-loss': FlagAnswer.absent,
          },
          note: 'Since Tuesday',
        ),
      ),
    );
    final d = redFlagReferral(screening);
    expect(d.reason, 'Past history of cancer');
    expect(d.findings, contains('Note: Since Tuesday'));
    expect(d.findings, contains('Not asked: Bladder or bowel changes'));
    expect(d.findings, isNot(contains('weight loss')));
    expect(d.urgency, ReferralUrgency.urgent);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';

import '../../tool/joint_trial/main.dart';
import '../../tool/joint_trial/trial.dart';

TrialReading reading(int? one, int? two, int? real, {int person = 1}) =>
    TrialReading(
      person: person,
      move: JointMove.kneeFlexion,
      left: true,
      at: DateTime(2027, 1, 2, 10, 30),
      one: one,
      two: two,
      goniometer: real,
    );

void main() {
  test('counts what is within 10 degrees, and refusals by themselves', () {
    final all = [
      reading(80, 88, 90),
      reading(79, 91, 90),
      reading(95, null, 90),
      reading(null, null, null),
    ];
    expect(trialScore(all, (r) => r.one), (close: 2, all: 3, refused: 1));
    expect(trialScore(all, (r) => r.two), (close: 2, all: 2, refused: 1));
  });

  test('passes with 9 in 10, and not before 20 people', () {
    expect(trialPasses((close: 9, all: 10, refused: 0), 20), isTrue);
    expect(trialPasses((close: 89, all: 100, refused: 0), 20), isFalse);
    expect(trialPasses((close: 10, all: 10, refused: 0), 19), isNull);
    expect(trialPasses((close: 0, all: 0, refused: 4), 20), isNull);
  });

  test('a reading survives being saved, and reads as a table row', () {
    final r = reading(80, null, 90, person: 7);
    final back = TrialReading.fromJson(
      jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>,
    );
    expect(
      (back.person, back.move, back.left, back.one, back.two, back.goniometer),
      (7, JointMove.kneeFlexion, true, 80, null, 90),
    );
    expect(
      trialTable([r]).split('\n').last,
      '7\tknee flexion\tleft\t80\t\t90\t2027-01-02 10:30',
    );
  });

  testWidgets('opens with what was measured before', (tester) async {
    final folder = Directory.systemTemp.createTempSync('trial');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/t.json')
      ..writeAsStringSync(
        jsonEncode([
          reading(85, 89, 90, person: 3).toJson(),
          reading(70, 88, 90, person: 4).toJson(),
        ]),
      );
    await tester.pumpWidget(JointTrialApp(file: file));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.text('Person 4'), findsOneWidget);
    expect(find.text('2 of 20 people measured'), findsOneWidget);
    expect(find.text('1 done'), findsOneWidget);
    await tester.tap(find.text('Next person'));
    await tester.pump();
    expect(find.text('Person 5'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 within 10°'), findsOneWidget);
    expect(find.text('2 of 2 within 10°'), findsOneWidget);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/opinion.dart';
import 'package:doctor_management_app/features/therapy/data/opinion_summary.dart';
import 'package:doctor_management_app/features/therapy/data/posture/page_posture_detector.dart';
import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

/// A 1000×2000 photo with the given points in pixels, all in place.
PostureReading _reading(
  PostureView view,
  Map<PosturePart, (double, double)> at, {
  double tilt = 0,
}) => PostureReading(
  view: view,
  width: 1000,
  height: 2000,
  tilt: tilt,
  facing: view == PostureView.leftSide ? -1 : 1,
  points: {
    for (final e in at.entries)
      e.key: PosturePoint(e.value.$1 / 1000, e.value.$2 / 2000),
  },
);

PostureMeasure _of(PostureReading r, PostureMeasureKind k, [String? side]) =>
    postureMeasures(r).singleWhere((m) => m.kind == k && m.side == side);

const _hips = {
  PosturePart.hipR: (430.0, 1000.0),
  PosturePart.hipL: (570.0, 1000.0),
};

void main() {
  test('every angle names points of its own view', () {
    for (final view in PostureView.values) {
      // Every point in place, so every angle is there.
      final all = PostureReading.blank(view, 1000, 2000);
      final r = all.copyWith(
        points: {
          for (final e in all.points.entries)
            e.key: PosturePoint(e.value.x, e.value.y),
        },
      );
      final measures = postureMeasures(r);
      expect(measures, isNotEmpty);
      for (final m in measures) {
        expect(view.parts, containsAll(m.parts), reason: m.label);
      }
    }
  });

  group('front and back', () {
    test('level shoulders say level', () {
      final m = _of(
        _reading(PostureView.front, {
          PosturePart.shoulderR: (400, 500),
          PosturePart.shoulderL: (600, 500),
        }),
        PostureMeasureKind.shoulders,
      );
      expect(m.text, 'Level');
      expect(m.noted, isFalse);
    });

    test('names the higher shoulder by the patient’s own side', () {
      // Higher on the left of the photo: right from the front, left from
      // the back.
      final front = _of(
        _reading(PostureView.front, {
          PosturePart.shoulderR: (400, 480),
          PosturePart.shoulderL: (600, 500),
        }),
        PostureMeasureKind.shoulders,
      );
      expect(front.text, 'Right shoulder higher');
      expect(front.degrees, closeTo(5.71, 0.01));
      expect(front.finding, 'shoulders');
      final back = _of(
        _reading(PostureView.back, {
          PosturePart.shoulderL: (400, 480),
          PosturePart.shoulderR: (600, 500),
        }),
        PostureMeasureKind.shoulders,
      );
      expect(back.text, 'Left shoulder higher');
    });

    test('a turned camera is taken off', () {
      final m = _of(
        _reading(PostureView.front, {
          PosturePart.shoulderR: (400, 480),
          PosturePart.shoulderL: (600, 500),
        }, tilt: 5.71),
        PostureMeasureKind.shoulders,
      );
      expect(m.degrees, lessThan(0.1));
    });

    test('says which way the body leans', () {
      final m = _of(
        _reading(PostureView.front, {
          ..._hips,
          PosturePart.shoulderR: (440, 500),
          PosturePart.shoulderL: (640, 500),
        }),
        PostureMeasureKind.trunkSide,
      );
      expect(m.text, 'Leaning to the left');
      expect(m.finding, 'trunk-side');
    });

    test('knees inwards and outwards, each on its side', () {
      final r = _reading(PostureView.front, {
        ..._hips,
        PosturePart.kneeR: (480, 1400),
        PosturePart.ankleR: (430, 1800),
        PosturePart.kneeL: (620, 1400),
        PosturePart.ankleL: (570, 1800),
      });
      expect(
        _of(r, PostureMeasureKind.kneeFront, 'right').finding,
        'knee-in',
      );
      expect(
        _of(r, PostureMeasureKind.kneeFront, 'left').finding,
        'knee-out',
      );
    });
  });

  group('side', () {
    PostureReading side(PostureView v, double ear, {double tilt = 0}) =>
        _reading(v, {
          PosturePart.c7: (500, 400),
          PosturePart.ear: (ear, 300),
        }, tilt: tilt);

    test('the head forward angle is the same facing either way', () {
      final right = _of(
        side(PostureView.rightSide, 600),
        PostureMeasureKind.headForward,
      );
      final left = _of(
        side(PostureView.leftSide, 400),
        PostureMeasureKind.headForward,
      );
      expect(right.degrees, closeTo(45, 0.01));
      expect(left.degrees, closeTo(45, 0.01));
      expect(right.finding, 'forward-head');
      expect(
        _of(
          side(PostureView.rightSide, 560),
          PostureMeasureKind.headForward,
        ).noted,
        isFalse,
      );
    });

    test('a knee behind the line bends backwards; a bent one is not noted', () {
      PostureMeasure knee(double x) => _of(
        _reading(PostureView.rightSide, {
          PosturePart.hip: (500, 1000),
          PosturePart.knee: (x, 1400),
          PosturePart.ankle: (500, 1800),
        }),
        PostureMeasureKind.kneeSide,
        'right',
      );
      expect(knee(460).finding, 'knee-back');
      expect(knee(560).text, 'Bent');
      expect(knee(560).noted, isFalse);
    });
  });

  test('nothing is measured from a guess', () {
    for (final v in PostureView.values) {
      final r = PostureReading.blank(v, 1000, 2000);
      expect(postureMeasures(r), isEmpty);
      expect(r.unsure, v.parts);
    }
  });

  test('says what changed since the photos before', () {
    PostureReading shoulders(double y) => _reading(PostureView.front, {
      PosturePart.shoulderR: (400, y),
      PosturePart.shoulderL: (600, 500),
    });
    Map<PostureView, PostureReading> at(double y) => {
      PostureView.front: shoulders(y),
    };
    expect(postureChanges(at(480), at(500)), [
      'Front. Shoulder level: right shoulder higher (6°), now level (0°)',
    ]);
    // Moved less than a point can be placed, or never stood out.
    expect(postureChanges(at(480), at(482)), isEmpty);
    expect(postureChanges(at(498), at(500)), isEmpty);
    expect(postureChanges({}, at(480)), isEmpty);
  });

  test('a reading survives being stored', () {
    final r = _reading(PostureView.leftSide, {
      PosturePart.c7: (500, 400),
      PosturePart.ear: (400, 300),
    }, tilt: 1.5);
    final set = DentalRecord.create(
      'p',
      RecKind.physioPhotoSet,
      withPosture({'label': 'x'}, r.view.slot.name, r),
    );
    final back = postureReadings(set).single;
    expect(back.view, PostureView.leftSide);
    expect(back.tilt, 1.5);
    expect(back.facing, -1);
    expect(back.points[PosturePart.ear]!.x, 0.4);
    // A new photo drops it, and nothing else.
    final gone = withPosture(set.data, r.view.slot.name, null);
    expect(gone['label'], 'x');
    expect(gone[kPostureKey], isEmpty);
  });

  group('from the detector', () {
    PostureMark m(double x, double y, {bool sure = true}) =>
        (x: x, y: y, sure: sure);

    test('sides mixed up from the back are put right', () {
      final r = postureFromMarks(
        {'leftShoulder': m(600, 500), 'rightShoulder': m(400, 500)},
        PostureView.back,
        1000,
        2000,
      );
      expect(r.points[PosturePart.shoulderL]!.x, 0.4);
      expect(r.points[PosturePart.shoulderR]!.x, 0.6);
    });

    test('the base of the neck always waits for the physio', () {
      final r = postureFromMarks(
        {
          'nose': m(300, 320),
          'leftEar': m(420, 300),
          'leftShoulder': m(500, 500),
        },
        PostureView.leftSide,
        1000,
        2000,
      );
      expect(r.facing, -1);
      expect(r.points[PosturePart.c7]!.sure, isFalse);
      // Behind the shoulder, and above it.
      expect(r.points[PosturePart.c7]!.x, greaterThan(0.5));
      expect(r.points[PosturePart.c7]!.y, lessThan(0.25));
      expect(
        postureMeasures(r).map((m) => m.kind),
        isNot(contains(PostureMeasureKind.headForward)),
      );
    });

    test('a point seen badly, or off the photo, is a guess', () {
      final r = postureFromMarks(
        {'leftKnee': m(600, 1400, sure: false), 'leftAnkle': m(600, 2100)},
        PostureView.front,
        1000,
        2000,
      );
      expect(r.points[PosturePart.kneeL]!.sure, isFalse);
      expect(r.points[PosturePart.ankleL]!.sure, isFalse);
    });
  });

  group('a second look, mirrored', () {
    PostureMark m(double x, double y, {bool sure = true}) =>
        (x: x, y: y, sure: sure);
    // Head to ankle, so 5% of it is about 80 pixels.
    final plain = {
      'nose': m(500, 200),
      'leftHip': m(600, 1000),
      'rightHip': m(400, 1010),
      'leftAnkle': m(560, 1800),
    };

    test('a lean to one side is taken out', () {
      // Level hips, seen 10 pixels lower on the left of the photo each time.
      final r = steadyMarks(
        plain,
        {
          'nose': m(500, 200),
          'rightHip': m(400, 1010),
          'leftHip': m(600, 1000),
          'rightAnkle': m(440, 1800),
        },
        1000,
        2000,
      );
      expect(r['leftHip'], m(600, 1005));
      expect(r['rightHip'], m(400, 1005));
      expect(r.values.every((p) => p.sure), isTrue);
    });

    test('a point the two looks do not agree on is a guess', () {
      final r = steadyMarks(
        plain,
        {
          'nose': m(500, 200),
          'rightHip': m(400, 1000),
          'leftHip': m(600, 1010),
          'rightAnkle': m(700, 1800),
        },
        1000,
        2000,
      );
      expect(r['leftAnkle'], m(560, 1800, sure: false));
      expect(r['leftHip']!.sure, isTrue);
    });

    test('one look that takes the front for the back is put right', () {
      final r = steadyMarks(
        plain,
        {
          'nose': m(500, 200),
          'leftHip': m(400, 1000),
          'rightHip': m(600, 1010),
          'leftAnkle': m(440, 1800),
        },
        1000,
        2000,
      );
      expect(r['leftHip'], m(600, 1000));
      expect(r.values.every((p) => p.sure), isTrue);
    });

    test('nobody found the second time leaves guesses', () {
      final r = steadyMarks(plain, null, 1000, 2000);
      expect(r['leftHip'], m(600, 1000, sure: false));
      expect(r.values.any((p) => p.sure), isFalse);
    });

    test('reads what the page answers', () {
      // In the mirrored photo the right ankle is taken for the left one.
      String look(int ankle) => jsonEncode([
        for (var i = 0; i < 33; i++)
          switch (i) {
            11 => [0.6, 0.25, 0.99],
            12 => [0.4, 0.26, 0.4],
            _ when i == ankle => [0.5, 0.9, 0.99],
            _ => [0.5, 0.5, 0.99],
          },
      ]);
      final r = marksFromPage(
        '{"plain":${look(28)},"mirror":${look(27)}}',
        1000,
        2000,
      )!;
      expect(r['leftShoulder']!.x, closeTo(600, 0.01));
      expect(r['leftShoulder']!.y, closeTo(510, 0.01));
      // Hidden on one look is hidden.
      expect(r['leftShoulder']!.sure, isFalse);
      expect(r['nose']!.sure, isTrue);
      expect(marksFromPage('{"plain":null,"mirror":null}', 1, 1), isNull);
      expect(() => marksFromPage('{"error":"x"}', 1, 1), throwsStateError);
    });
  });

  test('the report compares the first photos with the latest', () {
    DentalRecord set(DateTime at, double ear) {
      final r = _reading(PostureView.rightSide, {
        PosturePart.c7: (400, 400),
        PosturePart.ear: (ear, 300),
      });
      return DentalRecord.create(
        'p',
        RecKind.physioPhotoSet,
        withPosture({}, r.view.slot.name, r),
        at: at,
      );
    }

    final sets = [
      set(DateTime(2026, 12, 20), 480),
      set(DateTime(2026, 11), 520),
      set(DateTime(2026, 12), 500),
    ];
    expect(
      postureChanges(firstPosture(sets), latestPosture(sets)).single,
      'Right side. Head forward angle: head carried forward (40°), '
      'now head over the shoulders (51°)',
    );
  });

  group('opinion', () {
    final now = DateTime.now();
    FirstAssessment story(
      String place,
      Map<IntakeQuestion, Set<String>> answers,
    ) => FirstAssessment(
      DentalRecord.create(
        'p',
        RecKind.physioIntake,
        FirstAssessment.toData(
          problem: 'Pain for 3 weeks',
          places: [BodyPlace.parse(place)!],
          answers: answers,
          limits: '',
        ),
      ),
    );
    DentalRecord photos(PostureReading r, [int ago = 0]) => DentalRecord.create(
      'p',
      RecKind.physioPhotoSet,
      withPosture({}, r.view.slot.name, r),
      at: now.subtract(Duration(days: ago)),
    );
    // The right knee inwards, the left straight.
    final knees = _reading(PostureView.front, {
      ..._hips,
      PosturePart.kneeR: (480, 1400),
      PosturePart.ankleR: (430, 1800),
      PosturePart.kneeL: (570, 1400),
      PosturePart.ankleL: (570, 1800),
    });
    CaseFacts facts(
      String place, {
      int ago = 0,
      Map<IntakeQuestion, Set<String>> answers = const {},
    }) => CaseFacts(
      story: story(place, answers),
      health: HealthCheck(age: 60),
      photos: [photos(knees, ago)],
      now: now,
    );

    test('counts on the painful side, and only for this problem', () {
      expect(facts('knee|R').posture('knee-in'), isTrue);
      expect(facts('knee|L').posture('knee-in'), isFalse);
      expect(facts('knee|R', ago: 200).posture('knee-in'), isFalse);
    });

    test('a photo alone suggests nothing', () {
      expect(suggestOpinions(facts('knee|R')), isEmpty);
    });

    test('a photo adds to the story, and says so', () {
      final s = suggestOpinions(
        facts(
          'knee|R',
          answers: {
            IntakeQuestion.worse: {'stairs'},
          },
        ),
      ).firstWhere((s) => s.pattern.id == 'knee-front');
      expect(s.reasons, contains('knee inwards on the photo'));
      expect(s.strength, 'From the story and photos');
      expect(s.score, 3);
    });

    test('the AI may only repeat what it was given', () {
      final f = facts(
        'knee|R',
        answers: {
          IntakeQuestion.worse: {'stairs'},
        },
      );
      final fits = suggestOpinions(f);
      final source = summarySource(f, fits);
      expect(source, contains('Age: 60'));
      expect(source, contains('Knee line, right: inwards'));
      String check(String s) => checkSummary({'summary': s}, source, fits);

      expect(
        check('Knee pain for 3 weeks, worse on stairs.'),
        'Knee pain for 3 weeks, worse on stairs.',
      );
      expect(() => check(''), throwsFormatException);
      expect(() => check('Pain is 7 out of 10.'), throwsFormatException);
      expect(() => check('Pain is seven out of ten.'), throwsFormatException);
      expect(check('Knee pain for three weeks.'), isNotEmpty);
      expect(() => check('Diagnosed with knee pain.'), throwsFormatException);
      expect(
        () => check('This could fit a meniscal problem.'),
        throwsFormatException,
      );
    });
  });
}

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/theme/cru_theme.dart';
import 'package:doctor_management_app/features/therapy/data/posture/joint_shot.dart';
import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_assess_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/joint_photo_screen.dart';

typedef P3 = (double, double, double);

/// A standing person in metres: x to their left, y up, z forwards. [arm] and
/// [leg] are the directions of the whole left arm and the left thigh.
Map<String, P3> person({P3 arm = (0, -1, 0), P3 leg = (0, -1, 0)}) {
  P3 go(P3 a, P3 d, double l) {
    final n = math.sqrt(d.$1 * d.$1 + d.$2 * d.$2 + d.$3 * d.$3);
    return (a.$1 + d.$1 / n * l, a.$2 + d.$2 / n * l, a.$3 + d.$3 / n * l);
  }

  const shoulder = (0.18, 1.39, 0.0), hip = (0.11, 0.92, 0.0);
  final elbow = go(shoulder, arm, 0.28), knee = go(hip, leg, 0.42);
  return {
    'nose': (0, 1.58, 0.12),
    'leftEar': (0.07, 1.6, 0),
    'rightEar': (-0.07, 1.6, 0),
    'leftShoulder': shoulder,
    'rightShoulder': (-0.18, 1.39, 0),
    'leftElbow': elbow,
    'rightElbow': (-0.2, 1.11, 0),
    'leftWrist': go(elbow, arm, 0.25),
    'rightWrist': (-0.2, 0.86, 0),
    'leftHip': hip,
    'rightHip': (-0.11, 0.92, 0),
    'leftKnee': knee,
    'rightKnee': (-0.11, 0.5, 0),
    'leftAnkle': go(knee, (0, -1, 0), 0.42),
    'rightAnkle': (-0.11, 0.08, 0),
  };
}

/// Lifted [deg] from hanging, forwards, and [aside] out to the left.
P3 lift(double deg, [double aside = 0]) {
  final e = deg * math.pi / 180, a = aside * math.pi / 180;
  return (math.sin(e) * math.sin(a), -math.cos(e), math.sin(e) * math.cos(a));
}

/// Seen by a camera [away] metres off, 1 m up, standing [turn] degrees round
/// from straight ahead towards the patient's left.
Map<String, PostureMark> seen(
  Map<String, P3> body,
  double turn, {
  double away = 3,
  double zoom = 900,
  double width = 1200,
  double height = 1600,
}) {
  final a = turn * math.pi / 180;
  return {
    for (final MapEntry(key: name, value: (x, y, z)) in body.entries)
      name: () {
        final right = x * math.cos(a) - z * math.sin(a);
        final depth = away - (x * math.sin(a) + z * math.cos(a));
        return (
          x: width / 2 + zoom * right / depth,
          y: height / 2 - zoom * (y - 1) / depth,
          sure: true,
        );
      }(),
  };
}

JointShot shot(
  Map<String, PostureMark> marks,
  JointView view, {
  bool left = true,
}) =>
    jointShotFromMarks(marks, view, left: left, width: 1200, height: 1600).shot;

double two(JointMove move, Map<String, P3> body, {double zoom = 900}) =>
    switch (angleFromTwo(
      move,
      shot(seen(body, 0), JointView.front),
      shot(seen(body, 90, zoom: zoom), JointView.side),
    )) {
      JointPairAngle(:final angle) => angle,
      final other => throw StateError('$other'),
    };

double one(JointMove move, Map<String, P3> body) => angleFromOne(
  move,
  move.view == JointView.side
      ? shot(seen(body, 90), JointView.side)
      : shot(seen(body, 0), JointView.front),
)!;

class _Finder extends PostureDetector {
  _Finder(this.found);

  final Map<String, Map<String, PostureMark>?> found;
  var closed = false;

  @override
  void warmUp() {}

  @override
  Future<Map<String, PostureMark>?> marks(
    String path,
    Future<ui.Size> size,
  ) async => found[path];

  @override
  Future<void> close() async => closed = true;
}

void main() {
  test('every movement is one of the range of motion list', () {
    for (final m in JointMove.values) {
      expect(
        romRegionById(m.region).moves.map((r) => r.name),
        contains(m.move),
        reason: m.name,
      );
      expect(JointMove.of(m.region, m.move), m);
    }
    expect(JointMove.of('shoulder', 'Internal rotation'), isNull);
  });

  test('one photo reads a limb that moves flat across it', () {
    for (final deg in [40.0, 90.0, 140.0]) {
      expect(
        one(JointMove.shoulderFlexion, person(arm: lift(deg))),
        closeTo(deg, 9),
      );
    }
    expect(one(JointMove.kneeFlexion, person(leg: lift(70))), closeTo(70, 4));
  });

  test('two photos read a limb that comes towards the camera', () {
    for (final deg in [45.0, 60.0, 120.0]) {
      final body = person(arm: lift(deg, 50));
      final alone = one(JointMove.shoulderFlexion, body);
      final both = two(JointMove.shoulderFlexion, body);
      expect((both - deg).abs(), lessThan(4), reason: '$deg');
      expect((alone - deg).abs(), greaterThan((both - deg).abs() + 4));
    }
    expect(
      two(JointMove.shoulderAbduction, person(arm: lift(60, 50))),
      closeTo(60, 4),
    );
    expect(
      two(JointMove.hipFlexion, person(leg: lift(80, 30))),
      closeTo(80, 4),
    );
  });

  test('the two photos may be of different sizes', () {
    final body = person(arm: lift(100, 30));
    final same = two(JointMove.shoulderFlexion, body);
    expect(
      two(JointMove.shoulderFlexion, body, zoom: 1300),
      closeTo(same, 0.5),
    );
  });

  test('the right side reads as the left one does', () {
    final body = person(arm: lift(70, 40));
    final mirrored = {
      for (final MapEntry(key: n, value: (x, y, z)) in body.entries)
        (n.startsWith('left')
            ? 'right${n.substring(4)}'
            : n.startsWith('right')
            ? 'left${n.substring(5)}'
            : n): (
          -x,
          y,
          z,
        ),
    };
    final r = angleFromTwo(
      JointMove.shoulderFlexion,
      shot(seen(mirrored, 0), JointView.front, left: false),
      shot(seen(mirrored, -90), JointView.side, left: false),
    );
    expect(
      (r as JointPairAngle).angle,
      closeTo(two(JointMove.shoulderFlexion, body), 0.01),
    );
  });

  test('says how far the limb was out of the main photo', () {
    final r = angleFromTwo(
      JointMove.shoulderFlexion,
      shot(seen(person(arm: lift(90, 30)), 0), JointView.front),
      shot(seen(person(arm: lift(90, 30)), 90), JointView.side),
    );
    expect((r as JointPairAngle).aside, closeTo(30, 4));
  });

  test('two photos of different positions give no angle', () {
    final r = angleFromTwo(
      JointMove.shoulderFlexion,
      shot(seen(person(arm: lift(60)), 0), JointView.front),
      shot(seen(person(arm: lift(140)), 90), JointView.side),
    );
    expect((r as JointPairDiffers).part, JointPart.elbow);
  });

  test('a guessed point gives no angle', () {
    final side = seen(person(arm: lift(60)), 90);
    final e = side['leftElbow']!;
    side['leftElbow'] = (x: e.x, y: e.y, sure: false);
    final s = shot(side, JointView.side);
    expect(angleFromOne(JointMove.shoulderFlexion, s), isNull);
    final front = shot(seen(person(arm: lift(60)), 0), JointView.front);
    final r = angleFromTwo(JointMove.shoulderFlexion, front, s);
    expect((r as JointPairMissing).view, JointView.side);
    expect(r.parts, [JointPart.elbow]);
    // Put in place by the physio, it counts.
    expect(
      angleFromOne(
        JointMove.shoulderFlexion,
        s.moved(JointPart.elbow, e.x / 1200, e.y / 1600),
      ),
      isNotNull,
    );
  });

  test('someone lying down is read from one photo only', () {
    Map<String, PostureMark> lying(double turn) => {
      for (final MapEntry(key: n, value: m) in seen(
        person(leg: lift(90)),
        turn,
      ).entries)
        n: (x: 1600 - m.y, y: m.x, sure: true),
    };
    final side = shot(lying(90), JointView.side);
    expect(
      angleFromTwo(
        JointMove.kneeFlexion,
        shot(lying(0), JointView.front),
        side,
      ),
      isA<JointPairLying>(),
    );
    expect(angleFromOne(JointMove.kneeFlexion, side), closeTo(90, 5));
  });

  test('notices a photo of the wrong side', () {
    final body = person();
    JointShotDoubt? doubt(double turn, JointView view, {bool left = true}) =>
        jointShotFromMarks(
          seen(body, turn),
          view,
          left: left,
          width: 1200,
          height: 1600,
        ).doubt;
    expect(doubt(90, JointView.side), isNull);
    expect(doubt(-90, JointView.side), JointShotDoubt.otherSide);
    expect(doubt(-90, JointView.side, left: false), isNull);
    expect(doubt(0, JointView.side), JointShotDoubt.notSide);
    expect(doubt(80, JointView.side), isNull);
    expect(doubt(60, JointView.side), JointShotDoubt.notSide);
    expect(doubt(0, JointView.front), isNull);
    expect(doubt(90, JointView.front), JointShotDoubt.notFront);
  });

  test('an estimate is kept as one', () {
    const row = RomRow(move: 'Flexion', lDeg: 92, rDeg: 120, lPhotos: 2);
    final back = RomRow.fromJson(row.toJson());
    expect((back.lPhotos, back.rPhotos), (2, null));
    expect(
      const RomRow(move: 'Flexion', rDeg: 1, lPhotos: 2).toJson(),
      isNot(contains('lPhotos')),
    );
    expect(RomRow.fromJson(const {'move': 'Flexion'}).lPhotos, isNull);
  });

  testWidgets('measures on one photo, then on two', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final folder = Directory.systemTemp.createTempSync('joint');
    addTearDown(() => folder.deleteSync(recursive: true));
    final side = '${folder.path}/side.png', front = '${folder.path}/front.png';
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.grey, BlendMode.src);
      final image = await recorder.endRecording().toImage(1200, 1600);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      for (final p in [side, front]) {
        File(p).writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
    final body = person(arm: lift(60, 50));
    final finder = _Finder({side: seen(body, 90), front: seen(body, 0)});
    final next = [side, front];
    JointPhotoAngle? used;
    await tester.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => used = await measureFromPhotos(
              context,
              move: JointMove.shoulderFlexion,
              title: 'Left shoulder, flexion',
              left: true,
              detector: () => finder,
              pick: (_) async => next.removeAt(0),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.text('open'));
    await settle();
    expect(find.text('No angle yet'), findsOneWidget);
    await tester.tap(find.text('Add photo'));
    await settle();
    final alone = one(JointMove.shoulderFlexion, body).round();
    expect(find.text('$alone°'), findsOneWidget);
    expect(find.text('From one photo so far'), findsOneWidget);

    await tester.tap(find.text('Add a front photo'));
    await settle();
    expect(find.text('Use $alone°'), findsOneWidget);
    await tester.tap(find.text('Add photo').hitTestable());
    await settle();
    final both = two(JointMove.shoulderFlexion, body).round();
    expect(find.text('From both photos'), findsOneWidget);
    expect(find.textContaining('One photo alone said $alone°'), findsOneWidget);
    await tester.tap(find.text('Use $both°'));
    await settle();
    expect(used, (degrees: both, photos: 2, alone: alone));
    expect(finder.closed, isTrue);
    // On a computer the picked file is the clinic's own.
    expect(File(side).existsSync(), isTrue);
  });
}

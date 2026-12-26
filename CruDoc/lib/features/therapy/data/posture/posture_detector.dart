/// Finds body points on a posture photo, on the device itself. The model is
/// part of the app; the photo is not sent anywhere for this.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

abstract interface class PostureDetector {
  /// The points of the person on the photo at [path], which is
  /// [width]×[height] the right way up. Null when nobody was found.
  Future<PostureReading?> read(
    String path,
    PostureView view,
    double width,
    double height,
  );

  Future<void> close();
}

/// The detector for this device, or null where there is none (Windows): the
/// physio then places the points by hand. The caller closes it.
PostureDetector? createPostureDetector() {
  if (kIsWeb) return null;
  if (Platform.isAndroid || Platform.isIOS) return MlKitPostureDetector();
  return null;
}

class MlKitPostureDetector implements PostureDetector {
  final _detector = PoseDetector(
    options: PoseDetectorOptions(
      model: PoseDetectionModel.accurate,
      mode: PoseDetectionMode.single,
    ),
  );

  @override
  Future<PostureReading?> read(
    String path,
    PostureView view,
    double width,
    double height,
  ) async {
    try {
      final poses = await _detector
          .processImage(InputImage.fromFilePath(path))
          .timeout(const Duration(seconds: 30));
      if (poses.isEmpty) return null;
      return postureFromMarks(
        {
          for (final e in poses.first.landmarks.entries)
            e.key.name: (
              x: e.value.x,
              y: e.value.y,
              sure: e.value.likelihood >= 0.6,
            ),
        },
        view,
        width,
        height,
      );
    } on PlatformException catch (e) {
      debugPrint('[Posture] ML Kit failed: ${e.code}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> close() => _detector.close();
}

typedef PostureMark = ({double x, double y, bool sure});

/// Turns ML Kit's [marks] (by landmark name, in pixels) into the points this
/// app measures.
@visibleForTesting
PostureReading postureFromMarks(
  Map<String, PostureMark> marks,
  PostureView view,
  double width,
  double height,
) {
  final blank = PostureReading.blank(view, width, height);
  final points = {...blank.points};

  PosturePoint? point(PostureMark? m) {
    if (m == null) return null;
    final x = m.x / width, y = m.y / height;
    final inside = x >= 0 && x <= 1 && y >= 0 && y <= 1;
    return PosturePoint(
      x.clamp(0.0, 1.0).toDouble(),
      y.clamp(0.0, 1.0).toDouble(),
      sure: m.sure && inside,
    );
  }

  if (!view.side) {
    // Which shoulder is on which side of the photo is known from the view.
    // Seen from the back the detector can mix the two up.
    final l = marks['leftShoulder'], r = marks['rightShoulder'];
    final swap =
        l != null &&
        r != null &&
        (l.x > r.x) != (view == PostureView.front);
    for (final (part, name) in const [
      ('ear', 'Ear'),
      ('shoulder', 'Shoulder'),
      ('hip', 'Hip'),
      ('knee', 'Knee'),
      ('ankle', 'Ankle'),
    ]) {
      final left = point(marks[swap ? 'right$name' : 'left$name']);
      final right = point(marks[swap ? 'left$name' : 'right$name']);
      if (left != null) points[PosturePart.fromName('${part}L')!] = left;
      if (right != null) points[PosturePart.fromName('${part}R')!] = right;
    }
    return blank.copyWith(points: points);
  }

  final near = view == PostureView.leftSide ? 'left' : 'right';
  for (final (part, name) in const [
    (PosturePart.ear, 'Ear'),
    (PosturePart.shoulder, 'Shoulder'),
    (PosturePart.hip, 'Hip'),
    (PosturePart.knee, 'Knee'),
    (PosturePart.ankle, 'Ankle'),
  ]) {
    final p = point(marks['$near$name']);
    if (p != null) points[part] = p;
  }
  // The nose is always ahead of the ear, also in a mirrored photo.
  final nose = marks['nose'], ear = marks['${near}Ear'];
  final facing = nose == null || ear == null || nose.x == ear.x
      ? blank.facing
      : (nose.x > ear.x ? 1 : -1);
  // C7 is not among the points: a guess behind the shoulder, for the physio
  // to put right before anything is measured from it.
  final e = points[PosturePart.ear]!, s = points[PosturePart.shoulder]!;
  final up = (s.y - e.y).abs() * height;
  points[PosturePart.c7] = PosturePoint(
    (s.x - facing * up * 0.35 / width).clamp(0.0, 1.0).toDouble(),
    (s.y - up * 0.35 / height).clamp(0.0, 1.0).toDouble(),
    sure: false,
  );
  return PostureReading(
    view: view,
    points: points,
    width: width,
    height: height,
    facing: facing,
  );
}

import 'dart:math' as math;

import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart'
    show PosturePoint;

/// Why a photo may not be the one that was asked for. It is said, not
/// refused: the physio can see the patient.
enum JointShotDoubt { otherSide, notSide, notFront }

/// Turns a detector's [marks] (by ML Kit's landmark names, in pixels) into
/// the points for measuring the patient's [left] or right side.
({JointShot shot, JointShotDoubt? doubt}) jointShotFromMarks(
  Map<String, PostureMark> marks,
  JointView view, {
  required bool left,
  required double width,
  required double height,
}) {
  final l = marks['leftShoulder'], r = marks['rightShoulder'];
  // Facing the camera, the patient's left is to the right of the photo.
  // Where the detector has it the other way, it took the front for the back.
  final swap = view == JointView.front && l != null && r != null && l.x < r.x;
  PostureMark? at(JointPart p) {
    final own = p.near == left;
    return marks['${own != swap ? 'left' : 'right'}${p.mark}'];
  }

  final points = <JointPart, PosturePoint>{};
  for (final p in JointPart.values) {
    if (at(p) case final m?) {
      final x = m.x / width, y = m.y / height;
      points[p] = PosturePoint(
        x.clamp(0.0, 1.0).toDouble(),
        y.clamp(0.0, 1.0).toDouble(),
        sure: m.sure && x >= 0 && x <= 1 && y >= 0 && y <= 1,
      );
    }
  }
  return (
    shot: JointShot(
      view: view,
      left: left,
      width: width,
      height: height,
      points: points,
    ),
    doubt: _doubt(marks, view, left),
  );
}

JointShotDoubt? _doubt(
  Map<String, PostureMark> marks,
  JointView view,
  bool left,
) {
  final l = marks['leftShoulder'], r = marks['rightShoulder'];
  final hl = marks['leftHip'], hr = marks['rightHip'];
  if (l == null || r == null || hl == null || hr == null) return null;
  final trunk = math.sqrt(
    math.pow((l.x + r.x - hl.x - hr.x) / 2, 2) +
        math.pow((l.y + r.y - hl.y - hr.y) / 2, 2),
  );
  if (trunk == 0) return null;
  // How wide the shoulders look: about 0.7 of the trunk from the front, under
  // 0.2 from the side, and over 0.3 once the camera is 30 degrees off.
  final wide =
      math.sqrt(math.pow(l.x - r.x, 2) + math.pow(l.y - r.y, 2)) / trunk;
  if (view == JointView.front) {
    return wide < 0.5 ? JointShotDoubt.notFront : null;
  }
  if (wide > 0.25) return JointShotDoubt.notSide;
  // With the left side nearest the camera the face points to the left.
  final nose = marks['nose'], ear = marks[left ? 'leftEar' : 'rightEar'];
  return nose != null && ear != null && (nose.x < ear.x) != left
      ? JointShotDoubt.otherSide
      : null;
}

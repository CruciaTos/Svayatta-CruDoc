/// Finds body points on a posture photo, on the device itself. The model is
/// part of the app; the photo is not sent anywhere for this.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:doctor_management_app/features/therapy/data/posture/page_posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

abstract class PostureDetector {
  /// Gets ready ahead of the first photo, where that takes time.
  void warmUp();

  /// The points of the person on the photo at [path], in its pixels. Looks
  /// while the photo's [size], the right way up, is still being found. Null
  /// when nobody was found.
  Future<Map<String, PostureMark>?> marks(String path, Future<ui.Size> size);

  /// The same, as the points the posture check measures.
  Future<PostureReading?> read(
    String path,
    PostureView view,
    Future<ui.Size> size,
  ) async {
    final found = await marks(path, size);
    if (found == null) return null;
    final ui.Size(:width, :height) = await size;
    return postureFromMarks(found, view, width, height);
  }

  Future<void> close();
}

/// The detector for this device, or null where there is none: the physio then
/// places the points by hand. The caller closes it.
PostureDetector? createPostureDetector() {
  if (kIsWeb) return null;
  if (Platform.isAndroid || Platform.isIOS) return MlKitPostureDetector();
  if (Platform.isWindows) return PagePostureDetector();
  return null;
}

class MlKitPostureDetector extends PostureDetector {
  final _detector = PoseDetector(
    options: PoseDetectorOptions(
      model: PoseDetectionModel.accurate,
      mode: PoseDetectionMode.single,
    ),
  );

  @override
  void warmUp() {}

  @override
  Future<Map<String, PostureMark>?> marks(
    String path,
    Future<ui.Size> size,
  ) async {
    try {
      // The second look is made ready during the first.
      final copy = _mirrorFile(path, size);
      final Map<String, PostureMark>? plain;
      try {
        plain = await _find(path, 1);
      } catch (_) {
        unawaited(copy.then((c) => _remove(c?.file)));
        rethrow;
      }
      final mirror = await copy;
      final ui.Size(:width, :height) = await size;
      var marks = plain;
      if (mirror != null) {
        try {
          if (plain != null) {
            marks = steadyMarks(
              plain,
              await _find(mirror.file.path, mirror.scale),
              width,
              height,
            );
          }
        } catch (e) {
          debugPrint('[Posture] no second look: $e');
        } finally {
          unawaited(_remove(mirror.file));
        }
      }
      return marks;
    } catch (e) {
      debugPrint('[Posture] ML Kit failed: $e');
      return null;
    }
  }

  Future<Map<String, PostureMark>?> _find(String path, double scale) async {
    final poses = await _detector
        .processImage(InputImage.fromFilePath(path))
        .timeout(const Duration(seconds: 30));
    if (poses.isEmpty) return null;
    return {
      for (final e in poses.first.landmarks.entries)
        e.key.name: (
          x: e.value.x / scale,
          y: e.value.y / scale,
          sure: e.value.likelihood >= 0.6,
        ),
    };
  }

  static Future<void> _remove(File? file) async {
    try {
      await file?.delete();
    } on FileSystemException {
      // The system clears this folder itself.
    }
  }

  /// The photo mirrored, in a file of its own, or null when that failed: the
  /// first look then counts as it is.
  Future<({File file, double scale})?> _mirrorFile(
    String path,
    Future<ui.Size> size,
  ) async {
    try {
      final ui.Size(:width, :height) = await size;
      final scale = math.min(1.0, 1280 / math.max(width, height));
      final file = File(
        p.join(
          (await getTemporaryDirectory()).path,
          'posture_${DateTime.now().microsecondsSinceEpoch}.png',
        ),
      );
      await file.writeAsBytes(
        await _mirrored(
          path,
          (width * scale).round(),
          (height * scale).round(),
        ),
      );
      return (file: file, scale: scale);
    } catch (e) {
      debugPrint('[Posture] no mirrored photo: $e');
      return null;
    }
  }

  static Future<Uint8List> _mirrored(String path, int width, int height) async {
    final codec = await ui.instantiateImageCodec(
      await File(path).readAsBytes(),
      targetWidth: width,
      targetHeight: height,
    );
    final image = (await codec.getNextFrame()).image;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..translate(width.toDouble(), 0)
      ..scale(-1, 1)
      ..drawImage(image, ui.Offset.zero, ui.Paint());
    final picture = recorder.endRecording();
    final flipped = await picture.toImage(width, height);
    final bytes = await flipped.toByteData(format: ui.ImageByteFormat.png);
    flipped.dispose();
    picture.dispose();
    image.dispose();
    codec.dispose();
    return bytes!.buffer.asUint8List();
  }

  @override
  Future<void> close() => _detector.close();
}

typedef PostureMark = ({double x, double y, bool sure});

/// What was found on a photo ([plain]) and on the same photo mirrored
/// ([mirror]), put together, in pixels of the photo as it is.
///
/// A detector leans a little to one side: on a test photo of someone standing
/// it put one hip 2 degrees too high, and the limit is 3. The mirrored photo
/// leans the other way, so the middle of the two is level. Where the two
/// do not agree, or nobody was found the second time, the point is a guess.
Map<String, PostureMark> steadyMarks(
  Map<String, PostureMark> plain,
  Map<String, PostureMark>? mirror,
  double width,
  double height,
) {
  if (mirror == null) {
    return {
      for (final e in plain.entries)
        e.key: (x: e.value.x, y: e.value.y, sure: false),
    };
  }
  String other(String name) => name.startsWith('left')
      ? 'right${name.substring(4)}'
      : name.startsWith('right')
      ? 'left${name.substring(5)}'
      : name;
  double gap(PostureMark a, PostureMark b) =>
      math.sqrt(math.pow(width - b.x - a.x, 2) + math.pow(b.y - a.y, 2));
  double gaps(String Function(String) as) => plain.entries.fold(0, (sum, e) {
    final b = mirror[as(e.key)];
    return b == null ? sum : sum + gap(e.value, b);
  });
  // In a mirror the left ear is the right one, unless one of the two looks
  // took the front of the body for the back. Which is which is known from
  // the view later on.
  final name = gaps(other) <= gaps((n) => n) ? other : (String n) => n;
  final xs = plain.values.map((m) => m.x), ys = plain.values.map((m) => m.y);
  final wide = xs.isEmpty ? 0.0 : xs.reduce(math.max) - xs.reduce(math.min);
  final tall = ys.isEmpty ? 0.0 : ys.reduce(math.max) - ys.reduce(math.min);
  // About 9 cm on a grown person. Clear photos stay well under it.
  final apart = 0.05 * math.sqrt(wide * wide + tall * tall);
  return {
    for (final MapEntry(key: part, value: a) in plain.entries)
      part: switch (mirror[name(part)]) {
        final b? when gap(a, b) <= apart => (
          x: (a.x + width - b.x) / 2,
          y: (a.y + b.y) / 2,
          sure: a.sure && b.sure,
        ),
        _ => (x: a.x, y: a.y, sure: false),
      },
  };
}

/// Turns a detector's [marks] (by ML Kit's landmark names, in pixels) into
/// the points this app measures.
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
        l != null && r != null && (l.x > r.x) != (view == PostureView.front);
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

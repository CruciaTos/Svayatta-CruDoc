import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/posture/joint_shot.dart';
import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart'
    show PosturePoint;
import 'package:doctor_management_app/features/therapy/presentation/widgets/photo_points.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_photo_source.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// An angle taken over from photos, and how many it was measured on. [alone]
/// is what the first one said by itself, when there are two.
typedef JointPhotoAngle = ({int degrees, int photos, int? alone});

/// Measures [move] on one side from one or two photos. Null when it was left
/// without using an angle. The photos are not kept.
Future<JointPhotoAngle?> measureFromPhotos(
  BuildContext context, {
  required JointMove move,
  required String title,
  required bool left,
  PostureDetector? Function() detector = createPostureDetector,
  Future<String?> Function(BuildContext) pick = pickPhysioPhoto,
}) => Navigator.of(context, rootNavigator: true).push(
  CruPageRoute<JointPhotoAngle>(
    builder: (_) => Theme(
      data: Theme.of(context),
      child: JointPhotoScreen(
        move: move,
        title: title,
        left: left,
        detector: detector,
        pick: pick,
      ),
    ),
  ),
);

class _Photo {
  _Photo(this.path);

  final String path;
  bool failed = false;
  bool nobody = false;
  JointShot? shot;
  JointShotDoubt? doubt;
}

class JointPhotoScreen extends StatefulWidget {
  const JointPhotoScreen({
    super.key,
    required this.move,
    required this.title,
    required this.left,
    required this.detector,
    required this.pick,
  });

  final JointMove move;
  final String title;
  final bool left;
  final PostureDetector? Function() detector;
  final Future<String?> Function(BuildContext) pick;

  @override
  State<JointPhotoScreen> createState() => _JointPhotoScreenState();
}

class _JointPhotoScreenState extends State<JointPhotoScreen> {
  final _photos = <JointView, _Photo>{};
  late JointView _view = widget.move.view;
  bool _busy = false;
  late final _detector = widget.detector();
  Timer? _warmUp;

  @override
  void initState() {
    super.initState();
    _warmUp = Timer(
      const Duration(milliseconds: 700),
      () => _detector?.warmUp(),
    );
  }

  @override
  void dispose() {
    _warmUp?.cancel();
    _photos.values.forEach(_forget);
    unawaited(
      _detector?.close().catchError(
        (Object e) => debugPrint('joint detector close failed: $e'),
      ),
    );
    super.dispose();
  }

  /// A phone's picker hands over a copy of its own. On a computer it is the
  /// clinic's file, and that one stays.
  static void _forget(_Photo photo) {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    unawaited(
      File(photo.path).delete().then<void>(
        (_) {},
        onError: (Object e) => debugPrint('joint photo not removed: $e'),
      ),
    );
  }

  Future<void> _add() async {
    if (_busy) return;
    final view = _view;
    setState(() => _busy = true);
    try {
      final path = await widget.pick(context);
      if (path == null || !mounted) return;
      final photo = _Photo(path);
      final before = _photos[view];
      setState(() => _photos[view] = photo);
      if (before != null && before.path != path) _forget(before);
      await _find(photo, view);
    } catch (e) {
      debugPrint('joint photo failed: $e');
      if (mounted) recToast(context, "Couldn't open the photo. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find(_Photo photo, JointView view) async {
    final size = photoSize(photo.path);
    final looking = _detector?.marks(photo.path, size);
    final double width, height;
    try {
      Size(:width, :height) = await size;
    } catch (e) {
      debugPrint('joint photo unreadable: $e');
      photo.failed = true;
      return;
    }
    Map<String, PostureMark>? marks;
    try {
      marks = await looking;
    } catch (e) {
      debugPrint('joint points not found: $e');
    }
    photo.nobody = marks == null;
    final (:shot, :doubt) = jointShotFromMarks(
      marks ?? const {},
      view,
      left: widget.left,
      width: width,
      height: height,
    );
    photo.doubt = doubt;
    photo.shot = JointShot(
      view: view,
      left: widget.left,
      width: width,
      height: height,
      points: {
        // Somewhere to take hold of every point that was not found.
        for (final (i, p) in JointPart.values.indexed)
          p:
              shot.points[p] ??
              PosturePoint(
                p.near == widget.left ? 0.6 : 0.4,
                0.15 + 0.09 * i,
                sure: false,
              ),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final move = widget.move;
    final main = _photos[move.view]?.shot;
    final second = _photos[move.view.other]?.shot;
    final one = main == null ? null : angleFromOne(move, main);
    final pair = main == null || second == null
        ? null
        : angleFromTwo(
            move,
            move.view == JointView.front ? main : second,
            move.view == JointView.front ? second : main,
          );
    final result = switch (pair) {
      JointPairAngle(:final angle) => (
        degrees: angle.round(),
        photos: 2,
        alone: one?.round(),
      ),
      // Two photos that do not agree are not an answer, and neither is the
      // half of them that happens to give one.
      JointPairDiffers() => null,
      _ => one == null ? null : (degrees: one.round(), photos: 1, alone: null),
    };
    final photo = _photos[_view];

    final panel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(CruSpace.s16),
            children: _panel(c, photo, result, pair, one),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s8,
              CruSpace.s16,
              CruSpace.s16,
            ),
            child: Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: photo == null ? 'Add photo' : 'Retake',
                    kind: photo == null && result == null
                        ? CruButtonKind.primary
                        : CruButtonKind.secondary,
                    large: true,
                    expand: true,
                    onPressed: _busy ? null : _add,
                  ),
                ),
                if (photo != null || result != null) ...[
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: CruButton(
                      label: result == null
                          ? 'Use angle'
                          : 'Use ${result.degrees}°',
                      large: true,
                      expand: true,
                      onPressed: result == null || _busy
                          ? null
                          : () => Navigator.of(context).pop(result),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s16,
                CruSpace.s8,
                CruSpace.s16,
                CruSpace.s8,
              ),
              child: Row(
                children: [
                  PhysioRoundButton(
                    icon: CruIcons.chevronLeft,
                    label: 'Back',
                    size: CruSize.actionButton,
                    floating: true,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        widget.title,
                        style: CruType.title2.tint(c.label),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s16,
                0,
                CruSpace.s16,
                CruSpace.s8,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: CruSegmentedControl<JointView>(
                    expand: true,
                    segments: [
                      for (final (i, v) in [move.view, move.view.other].indexed)
                        CruSegment(
                          v,
                          '${i + 1}. '
                          '${v == JointView.side ? 'From the side' : 'From the front'}',
                        ),
                    ],
                    selected: _view,
                    onChanged: (v) => setState(() => _view = v),
                  ),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final picture = _picture(c, photo);
                  return box.maxWidth >= 760
                      ? Row(
                          children: [
                            Expanded(flex: 3, child: picture),
                            Expanded(flex: 2, child: panel),
                          ],
                        )
                      : Column(
                          children: [
                            Expanded(flex: 3, child: picture),
                            Expanded(flex: 2, child: panel),
                          ],
                        );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _picture(CruColors c, _Photo? photo) {
    if (photo == null) {
      // The side figure faces right, as from the patient's right.
      return Padding(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Transform.flip(
          flipX: _view == JointView.side && widget.left,
          child: Image.asset(
            'assets/images/posture/${_view.name}.webp',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            opacity: const AlwaysStoppedAnimation(0.9),
          ),
        ),
      );
    }
    if (photo.failed) {
      return Center(
        child: Text(
          "This photo couldn't be opened.",
          style: CruType.body.tint(c.label2),
        ),
      );
    }
    final shot = photo.shot;
    if (shot == null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(photo.path),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox(),
          ),
          Center(
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: c.surface,
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: CruSpace.s16,
                  vertical: CruSpace.s8,
                ),
                child: Text(
                  'Finding the points…',
                  style: CruType.body.tint(c.label),
                ),
              ),
            ),
          ),
        ],
      );
    }
    final shown = widget.move.shown(shot.view, both: _photos.length > 1);
    return PhotoPoints<JointPart>(
      path: photo.path,
      photo: Size(shot.width, shot.height),
      label: 'Photo with ${shown.length} points',
      points: {for (final p in shown) p: ?shot.points[p]},
      onMoved: (p, x, y) =>
          setState(() => photo.shot = photo.shot?.moved(p, x, y)),
      painter: (held) => _JointPainter(
        shot: shot,
        shown: shown,
        move: widget.move,
        held: held,
        colors: c,
      ),
    );
  }

  List<Widget> _panel(
    CruColors c,
    _Photo? photo,
    JointPhotoAngle? result,
    JointPair? pair,
    double? one,
  ) {
    final side = widget.left ? 'left' : 'right';
    final shot = photo?.shot;
    final missing = shot == null
        ? const <JointPart>[]
        : shot.missing(widget.move.shown(shot.view, both: _photos.length > 1));
    final says = <(String, bool)>[
      if (photo == null)
        (
          _view == JointView.side
              ? 'Stand with the $side side to the camera and hold the position.'
              : 'Face the camera and hold the same position.',
          false,
        )
      else if (photo.nobody)
        (
          'No one was found on this photo. Drag the points into place, or take '
              'it again.',
          true,
        )
      else if (shot != null) ...[
        if (photo.doubt case final d?)
          (
            switch (d) {
              JointShotDoubt.otherSide =>
                'This looks like the ${widget.left ? 'right' : 'left'} side. '
                    'The $side side has to be nearest the camera.',
              JointShotDoubt.notSide =>
                'This is not straight from the side. Turn the patient until one '
                    'shoulder hides the other.',
              JointShotDoubt.notFront =>
                'This does not look like a photo from the front.',
            },
            true,
          ),
        if (missing.isNotEmpty)
          (
            'Still to place: '
                '${[for (final p in missing) p.label].join(', ')}',
            true,
          )
        else if (photo.doubt == null)
          ('Check that each point is on its joint.', false),
      ],
      ...switch (pair) {
        JointPairDiffers(:final part) => [
          (
            'The ${part.label} is not at the same height in the two photos. '
                'Check the points, or take both again without moving in '
                'between.',
            true,
          ),
        ],
        JointPairLying() => [
          (
            'The second photo only helps when the patient stands or sits '
                'upright. The angle is from the first one.',
            true,
          ),
        ],
        JointPairMissing(:final view) when view != _view => [
          ('Some points on the other photo are still to be placed.', true),
        ],
        _ => const <(String, bool)>[],
      },
    ];
    return [
      Text(
        result == null ? '–' : '${result.degrees}°',
        style: CruType.largeTitle.tabular.tint(
          result == null ? c.label2 : c.label,
        ),
      ),
      Text(switch (result?.photos) {
        2 => 'From both photos',
        1 => _photos.length > 1 ? 'From one photo' : 'From one photo so far',
        _ => 'No angle yet',
      }, style: CruType.body.tint(c.label2)),
      if (pair case JointPairAngle(:final angle, :final aside)
          when one != null && (one - angle).abs() >= 5)
        Padding(
          padding: const EdgeInsets.only(top: CruSpace.s4),
          child: Text(
            'One photo alone said ${one.round()}°. The limb was '
            '${aside.round()}° out of its plane.',
            style: CruType.callout.tabular.tint(c.label2),
          ),
        ),
      const SizedBox(height: CruSpace.s16),
      for (final (text, warn) in says) ...[
        Text(text, style: CruType.body.tint(warn ? c.amberText : c.label)),
        const SizedBox(height: CruSpace.s12),
      ],
      if (result?.photos == 1 && _photos.length < 2) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: CruLink(
            label: widget.move.view.other == JointView.front
                ? 'Add a front photo'
                : 'Add a side photo',
            onPressed: () => setState(() => _view = widget.move.view.other),
          ),
        ),
        const SizedBox(height: CruSpace.s12),
      ],
      Text(
        'Phone upright at hip height, about 3 metres away, whole body in the '
        'picture. This is an estimate, not a goniometer reading. The photos '
        'are not kept.',
        style: CruType.callout.tint(c.label2),
      ),
    ];
  }
}

class _JointPainter extends CustomPainter {
  _JointPainter({
    required this.shot,
    required this.shown,
    required this.move,
    required this.held,
    required this.colors,
  });

  final JointShot shot;
  final List<JointPart> shown;
  final JointMove move;
  final JointPart? held;
  final CruColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(JointPart p) {
      final v = shot.points[p]!;
      return Offset(v.x * size.width, v.y * size.height);
    }

    // A dark edge under every line keeps it readable on any photo.
    void line(JointPart a, JointPart b, Color color, double width) {
      final sure = shot.at(a) != null && shot.at(b) != null;
      for (final (tint, w) in [
        (CruBrand.ink900.withValues(alpha: 0.35), width + 1.5),
        (color, width),
      ]) {
        canvas.drawLine(
          at(a),
          at(b),
          Paint()
            ..color = tint.withValues(alpha: tint.a * (sure ? 1 : 0.4))
            ..strokeWidth = w
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    if (move.trunk) {
      line(JointPart.shoulder, JointPart.hip, CruBrand.white, 2);
      if (shown.contains(JointPart.otherShoulder)) {
        line(JointPart.otherShoulder, JointPart.otherHip, CruBrand.white, 2);
      }
    }
    for (var i = 1; i < move.limb.length; i++) {
      line(move.limb[i - 1], move.limb[i], colors.accent, 4);
    }
    for (final part in shown) {
      final radius = part == held ? 8.0 : 5.0;
      canvas.drawCircle(
        at(part),
        radius + 1.5,
        Paint()..color = CruBrand.ink900.withValues(alpha: 0.4),
      );
      if (shot.at(part) != null) {
        canvas.drawCircle(at(part), radius, Paint()..color = CruBrand.white);
        canvas.drawCircle(at(part), radius - 2, Paint()..color = colors.accent);
      } else {
        canvas.drawCircle(
          at(part),
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = colors.amber,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_JointPainter old) =>
      old.shot != shot ||
      old.held != held ||
      old.shown.length != shown.length ||
      old.colors != colors;
}

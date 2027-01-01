import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/therapy/domain/posture_models.dart'
    show PosturePoint;
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The photo's size the way it is shown, so a turned phone photo has its
/// width and height the right way round. Uses the very picture that
/// [Image.file] shows, so a large photo is opened once.
Future<Size> photoSize(String path) {
  final size = Completer<Size>();
  final photo = FileImage(File(path)).resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  void done() => photo.removeListener(listener);
  listener = ImageStreamListener(
    (info, _) {
      if (!size.isCompleted) {
        size.complete(
          Size(info.image.width.toDouble(), info.image.height.toDouble()),
        );
      }
      info.dispose();
      done();
    },
    onError: (e, _) {
      if (!size.isCompleted) size.completeError(e);
      done();
    },
  );
  photo.addListener(listener);
  return size.future;
}

/// A photo with points on it that can be dragged into place.
class PhotoPoints<T extends Object> extends StatefulWidget {
  const PhotoPoints({
    super.key,
    required this.path,
    required this.photo,
    required this.label,
    required this.points,
    required this.onMoved,
    required this.painter,
  });

  final String path;

  /// The photo's size in pixels.
  final Size photo;
  final String label;
  final Map<T, PosturePoint> points;

  /// Where a point was put, 0 to 1 across and down.
  final void Function(T point, double x, double y) onMoved;

  /// Draws the points. It is told which one is under the finger.
  final CustomPainter Function(T? held) painter;

  @override
  State<PhotoPoints<T>> createState() => _PhotoPointsState<T>();
}

class _PhotoPointsState<T extends Object> extends State<PhotoPoints<T>> {
  T? _held;

  /// From the finger to the point it took hold of, so it does not jump.
  Offset _grip = Offset.zero;

  void _grab(Offset at, Size size) {
    T? best;
    var near = 36.0;
    for (final MapEntry(key: part, value: p) in widget.points.entries) {
      final d = (Offset(p.x * size.width, p.y * size.height) - at).distance;
      if (d < near) {
        near = d;
        best = part;
      }
    }
    if (best == null) return;
    final p = widget.points[best]!;
    HapticFeedback.selectionClick();
    setState(() {
      _held = best;
      _grip = Offset(p.x * size.width, p.y * size.height) - at;
    });
  }

  void _drag(Offset at, Size size) {
    final part = _held;
    if (part == null) return;
    final to = at + _grip;
    widget.onMoved(part, to.dx / size.width, to.dy / size.height);
  }

  void _drop() {
    if (_held != null) setState(() => _held = null);
  }

  /// A tap says the point is right where it is.
  void _confirm(Offset at, Size size) {
    _grab(at, size);
    _drag(at, size);
    _drop();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = math.min(
        box.maxWidth / widget.photo.width,
        box.maxHeight / widget.photo.height,
      );
      final size = widget.photo * scale;
      final held = widget.points[_held];
      final at = held == null
          ? null
          : Offset(held.x * size.width, held.y * size.height);
      const lens = 104.0;
      return Center(
        child: SizedBox.fromSize(
          size: size,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _confirm(d.localPosition, size),
            onPanDown: (d) => _grab(d.localPosition, size),
            onPanUpdate: (d) => _drag(d.localPosition, size),
            onPanEnd: (_) => _drop(),
            onPanCancel: _drop,
            child: Semantics(
              label: widget.label,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Image.file(File(widget.path), fit: BoxFit.fill),
                  ),
                  Positioned.fill(
                    child: CustomPaint(painter: widget.painter(_held)),
                  ),
                  // Under a finger the point cannot be seen, so it is shown
                  // larger in the corner away from it.
                  if (at != null)
                    Positioned(
                      left: at.dx > size.width / 2 ? CruSpace.s8 : null,
                      right: at.dx > size.width / 2 ? null : CruSpace.s8,
                      top: CruSpace.s8,
                      child: IgnorePointer(
                        child: RawMagnifier(
                          size: const Size.square(lens),
                          magnificationScale: 2,
                          focalPointOffset:
                              at -
                              Offset(
                                at.dx > size.width / 2
                                    ? CruSpace.s8 + lens / 2
                                    : size.width - CruSpace.s8 - lens / 2,
                                CruSpace.s8 + lens / 2,
                              ),
                          decoration: const MagnifierDecoration(
                            shape: CircleBorder(
                              side: BorderSide(color: CruBrand.white, width: 2),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

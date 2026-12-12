import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'package:image/image.dart' as img;

import 'package:doctor_management_app/features/scan/data/docscan/page_render.dart';

/// The part of a photo the crop page keeps, and how a finger moves it.
/// Everything here is in fractions of the picture (0..1 on both sides), so
/// the same rectangle fits the picture on screen and the full-resolution one.

/// The part of the crop rectangle under a finger.
enum CropHandle {
  topLeft,
  top,
  topRight,
  right,
  bottomRight,
  bottom,
  bottomLeft,
  left,

  /// The inside: the whole rectangle moves.
  move,
}

/// The least a side may keep, as a fraction of the picture's side.
const double kCropMinSide = 0.1;

/// The whole picture.
const Rect kCropWhole = Rect.fromLTRB(0, 0, 1, 1);

/// [r] kept inside the picture, no smaller than [min] on either side.
Rect cropSanitized(Rect r, {double min = kCropMinSide}) {
  final w = r.width.clamp(min, 1.0), h = r.height.clamp(min, 1.0);
  final l = r.left.clamp(0.0, 1.0 - w), t = r.top.clamp(0.0, 1.0 - h);
  return Rect.fromLTWH(l, t, w, h);
}

/// [start] after [handle] was dragged by [delta] (fractions of the picture)
/// from where the finger first touched. Never leaves the picture and never
/// gets smaller than [min] on a side; a side that has reached its limit stops
/// while the finger goes on.
Rect dragCrop(
  Rect start,
  CropHandle handle,
  Offset delta, {
  double min = kCropMinSide,
}) {
  var l = start.left, t = start.top, r = start.right, b = start.bottom;
  if (handle == CropHandle.move) {
    final dx = delta.dx.clamp(-l, 1.0 - r);
    final dy = delta.dy.clamp(-t, 1.0 - b);
    return Rect.fromLTRB(l + dx, t + dy, r + dx, b + dy);
  }
  final left =
      handle == CropHandle.left ||
      handle == CropHandle.topLeft ||
      handle == CropHandle.bottomLeft;
  final right =
      handle == CropHandle.right ||
      handle == CropHandle.topRight ||
      handle == CropHandle.bottomRight;
  final top =
      handle == CropHandle.top ||
      handle == CropHandle.topLeft ||
      handle == CropHandle.topRight;
  final bottom =
      handle == CropHandle.bottom ||
      handle == CropHandle.bottomLeft ||
      handle == CropHandle.bottomRight;
  if (left) l = (l + delta.dx).clamp(0.0, r - min);
  if (right) r = (r + delta.dx).clamp(l + min, 1.0);
  if (top) t = (t + delta.dy).clamp(0.0, b - min);
  if (bottom) b = (b + delta.dy).clamp(t + min, 1.0);
  return Rect.fromLTRB(l, t, r, b);
}

/// What [at] (screen pixels) takes hold of on the crop rectangle [rect]
/// (screen pixels), or null when it is out of reach. [reach] is the radius of
/// a touch target: 22 makes the 44-pixel ones. Corners win over edges, edges
/// over the inside.
CropHandle? hitCrop(Rect rect, Offset at, {double reach = 22}) {
  double dist(Offset a) => (a - at).distance;
  final corners = {
    CropHandle.topLeft: rect.topLeft,
    CropHandle.topRight: rect.topRight,
    CropHandle.bottomRight: rect.bottomRight,
    CropHandle.bottomLeft: rect.bottomLeft,
  };
  CropHandle? best;
  var bestDist = double.infinity;
  for (final e in corners.entries) {
    final d = dist(e.value);
    if (d <= reach && d < bestDist) {
      best = e.key;
      bestDist = d;
    }
  }
  if (best != null) return best;

  // An edge answers all along its length.
  final horizontal = at.dx >= rect.left - reach && at.dx <= rect.right + reach;
  final vertical = at.dy >= rect.top - reach && at.dy <= rect.bottom + reach;
  final edges = <CropHandle, double>{
    if (horizontal) CropHandle.top: (at.dy - rect.top).abs(),
    if (horizontal) CropHandle.bottom: (at.dy - rect.bottom).abs(),
    if (vertical) CropHandle.left: (at.dx - rect.left).abs(),
    if (vertical) CropHandle.right: (at.dx - rect.right).abs(),
  };
  for (final e in edges.entries) {
    if (e.value <= reach && e.value < bestDist) {
      best = e.key;
      bestDist = e.value;
    }
  }
  if (best != null) return best;
  return rect.contains(at) ? CropHandle.move : null;
}

/// [r] as pixels of a [width]×[height] picture: left, top, width, height,
/// at least one pixel each and inside the picture.
(int, int, int, int) cropPixels(Rect r, int width, int height) {
  final x = (r.left * width).round().clamp(0, math.max(0, width - 1)).toInt();
  final y = (r.top * height).round().clamp(0, math.max(0, height - 1)).toInt();
  final w = ((r.right * width).round() - x).clamp(1, width - x).toInt();
  final h = ((r.bottom * height).round() - y).clamp(1, height - y).toInt();
  return (x, y, w, h);
}

/// Whether [r] is, for all practical purposes, the whole picture.
bool cropIsWhole(Rect r, {double slack = 0.005}) =>
    r.left <= slack &&
    r.top <= slack &&
    r.right >= 1 - slack &&
    r.bottom >= 1 - slack;

/// What the crop is cut from, and where: [original] is a picture file,
/// [turns] quarter turns clockwise to turn it the way it is seen (a camera
/// photo is stored upright and turned as the phone was held), then
/// [left]..[bottom] the fractions of that to keep.
typedef CropJob = ({
  Uint8List original,
  int turns,
  double left,
  double top,
  double right,
  double bottom,
});

/// The kept part of [job], decoded at full resolution (EXIF turns applied,
/// capped at 3000 px like every imported photo), cut, and encoded the way
/// every kept page is: 2000 px on the long edge at quality 72, with a thumb.
/// Runs in an isolate (`compute`). Null for a picture that cannot be read.
CapturedPage? cropPicture(CropJob job) {
  final decoded = img.decodeImage(job.original);
  if (decoded == null) return null;
  var photo = img.bakeOrientation(decoded);
  if (math.max(photo.width, photo.height) > 3000) {
    photo = _fit(photo, 3000);
  }
  final turns = job.turns % 4;
  if (turns != 0) photo = img.copyRotate(photo, angle: 90 * turns);
  final (x, y, w, h) = cropPixels(
    Rect.fromLTRB(job.left, job.top, job.right, job.bottom),
    photo.width,
    photo.height,
  );
  final cut = _fit(
    img.copyCrop(photo, x: x, y: y, width: w, height: h),
    PageRender.maxLongEdge,
  );
  return CapturedPage(
    jpeg: img.encodeJpg(cut, quality: PageRender.jpegQuality),
    thumb: img.encodeJpg(_fit(cut, PageRender.thumbLongEdge), quality: 70),
    width: cut.width,
    height: cut.height,
  );
}

img.Image _fit(img.Image image, int longEdge) {
  final long = math.max(image.width, image.height);
  if (long <= longEdge) return image;
  final scale = longEdge / long;
  return img.copyResize(
    image,
    width: math.max(1, (image.width * scale).round()),
    height: math.max(1, (image.height * scale).round()),
    interpolation: img.Interpolation.average,
  );
}

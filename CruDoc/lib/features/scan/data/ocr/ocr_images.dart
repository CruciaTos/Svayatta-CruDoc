/// Picture work the on-device readers need: a page's size, a turned copy and
/// a contrast-enhanced copy. Pure Dart; the callers run it on a background
/// isolate.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// What to do to a page before reading it again.
typedef OcrPrepareJob = ({Uint8List jpeg, int turns, bool enhance});

/// The size of [jpeg] as shown (its EXIF turn applied), without decoding the
/// pixels. Null when it is not a readable JPEG.
({int width, int height})? ocrPageSize(Uint8List jpeg) {
  try {
    final info = img.JpegDecoder().startDecode(jpeg);
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    final orientation = img.decodeJpgExif(jpeg)?.imageIfd.orientation ?? 1;
    // 5 to 8 lie on their side.
    return orientation >= 5 && orientation <= 8
        ? (width: info.height, height: info.width)
        : (width: info.width, height: info.height);
  } catch (_) {
    return null;
  }
}

/// [OcrPrepareJob.jpeg] turned that many quarter turns clockwise and, when
/// asked, enhanced. Null when the picture cannot be decoded. Top-level so it
/// runs on a background isolate.
Uint8List? prepareOcrPage(OcrPrepareJob job) {
  final decoded = img.decodeJpg(job.jpeg);
  if (decoded == null) return null;
  var page = img.bakeOrientation(decoded);
  final quarter = job.turns % 4;
  if (quarter != 0) page = img.copyRotate(page, angle: 90 * quarter);
  if (job.enhance) page = enhanceForReading(page);
  return img.encodeJpg(page, quality: 92);
}

/// A grey copy of [source] for faint, dim or soft pages: uneven light is
/// evened out against the paper around each spot, edges are sharpened and
/// the contrast is stretched.
img.Image enhanceForReading(img.Image source) {
  final rgb = source.format == img.Format.uint8 && source.numChannels == 3
      ? source
      : source.convert(format: img.Format.uint8, numChannels: 3);
  final width = rgb.width;
  final height = rgb.height;
  final bytes = rgb.toUint8List();
  final grey = Uint8List(width * height);
  for (var i = 0, j = 0; i < grey.length; i++, j += 3) {
    grey[i] = (bytes[j] * 77 + bytes[j + 1] * 150 + bytes[j + 2] * 29) >> 8;
  }
  _flattenLight(grey, width, height);
  final sharp = _sharpen(grey, width, height);
  _stretch(sharp);
  return img.Image.fromBytes(
    width: width,
    height: height,
    bytes: sharp.buffer,
    numChannels: 1,
  );
}

/// Divides each pixel by the brightness of the paper around it.
void _flattenLight(Uint8List grey, int width, int height) {
  final cell = math.max(16, math.max(width, height) ~/ 48);
  final cols = (width + cell - 1) ~/ cell;
  final rows = (height + cell - 1) ~/ cell;
  final paper = Float64List(cols * rows);
  for (var cy = 0; cy < rows; cy++) {
    final y1 = math.min(height, (cy + 1) * cell);
    for (var cx = 0; cx < cols; cx++) {
      final x1 = math.min(width, (cx + 1) * cell);
      var sum = 0;
      var count = 0;
      for (var y = cy * cell; y < y1; y++) {
        for (var x = cx * cell; x < x1; x++) {
          sum += grey[y * width + x];
          count++;
        }
      }
      final mean = sum / count;
      // The paper is the brighter part of the cell; ink pulls the mean down.
      var bright = 0;
      var brightCount = 0;
      for (var y = cy * cell; y < y1; y++) {
        for (var x = cx * cell; x < x1; x++) {
          final v = grey[y * width + x];
          if (v >= mean) {
            bright += v;
            brightCount++;
          }
        }
      }
      paper[cy * cols + cx] = brightCount == 0 ? mean : bright / brightCount;
    }
  }
  final smooth = Float64List(cols * rows);
  for (var cy = 0; cy < rows; cy++) {
    for (var cx = 0; cx < cols; cx++) {
      var sum = 0.0;
      var count = 0;
      for (var y = math.max(0, cy - 1); y <= math.min(rows - 1, cy + 1); y++) {
        for (
          var x = math.max(0, cx - 1);
          x <= math.min(cols - 1, cx + 1);
          x++
        ) {
          sum += paper[y * cols + x];
          count++;
        }
      }
      // A floor keeps the dark table around a page from turning into noise.
      smooth[cy * cols + cx] = math.max(40, sum / count);
    }
  }
  for (var y = 0; y < height; y++) {
    final fy = ((y + 0.5) / cell - 0.5).clamp(0.0, rows - 1.0);
    final y0 = fy.floor();
    final y1 = math.min(rows - 1, y0 + 1);
    final ty = fy - y0;
    for (var x = 0; x < width; x++) {
      final fx = ((x + 0.5) / cell - 0.5).clamp(0.0, cols - 1.0);
      final x0 = fx.floor();
      final x1 = math.min(cols - 1, x0 + 1);
      final tx = fx - x0;
      final top =
          smooth[y0 * cols + x0] * (1 - tx) + smooth[y0 * cols + x1] * tx;
      final bottom =
          smooth[y1 * cols + x0] * (1 - tx) + smooth[y1 * cols + x1] * tx;
      final light = top * (1 - ty) + bottom * ty;
      final i = y * width + x;
      final v = (grey[i] * 230 / light).round();
      grey[i] = v > 255 ? 255 : v;
    }
  }
}

/// An unsharp mask: each pixel pushed away from its neighbourhood's mean.
Uint8List _sharpen(Uint8List grey, int width, int height) {
  const radius = 2;
  const amount = 1.2;
  final across = Uint16List(grey.length);
  for (var y = 0; y < height; y++) {
    final row = y * width;
    var sum = 0;
    for (var k = -radius; k <= radius; k++) {
      sum += grey[row + k.clamp(0, width - 1)];
    }
    for (var x = 0; x < width; x++) {
      across[row + x] = sum;
      sum +=
          grey[row + math.min(width - 1, x + radius + 1)] -
          grey[row + math.max(0, x - radius)];
    }
  }
  const area = (2 * radius + 1) * (2 * radius + 1);
  final out = Uint8List(grey.length);
  final sums = Int32List(width);
  for (var k = -radius; k <= radius; k++) {
    final row = k.clamp(0, height - 1) * width;
    for (var x = 0; x < width; x++) {
      sums[x] += across[row + x];
    }
  }
  for (var y = 0; y < height; y++) {
    final row = y * width;
    final add = math.min(height - 1, y + radius + 1) * width;
    final drop = math.max(0, y - radius) * width;
    for (var x = 0; x < width; x++) {
      final v = grey[row + x];
      final sharp = (v + amount * (v - sums[x] / area)).round();
      out[row + x] = sharp < 0 ? 0 : (sharp > 255 ? 255 : sharp);
      sums[x] += across[add + x] - across[drop + x];
    }
  }
  return out;
}

/// Spreads the darkest ink to black and the usual paper to white.
void _stretch(Uint8List grey) {
  final histogram = Int32List(256);
  for (final v in grey) {
    histogram[v]++;
  }
  int level(double share) {
    final target = grey.length * share;
    var seen = 0;
    for (var i = 0; i < 256; i++) {
      seen += histogram[i];
      if (seen >= target) return i;
    }
    return 255;
  }

  final low = level(0.01);
  final high = level(0.80);
  // A flat picture (a blank page) is left alone rather than made into noise.
  if (high - low < 12) return;
  final map = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    final v = ((i - low) * 255 / (high - low)).round();
    map[i] = v < 0 ? 0 : (v > 255 ? 255 : v);
  }
  for (var i = 0; i < grey.length; i++) {
    grey[i] = map[grey[i]];
  }
}

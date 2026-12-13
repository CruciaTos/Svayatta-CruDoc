// Headless benchmark of CruDoc's own live page finder (ScanEngine /
// DocumentDetector), driven with the same YuvFrame the camera feeds it.
//
// Build + run (pure Dart, no Flutter engine needed):
//   dart compile exe --packages=.dart_tool/package_config.json \
//       test/tool/page_finder_bench/bench.dart -o <scratch>/bench.exe
//   bench.exe <data_dir> <out_dir>
//
// <data_dir> comes from gen.py (labels.json + frames/*.jpg, sensor-oriented
// 1920x1080 luma, rotation 90 exactly like the app on a typical Android).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:doctor_management_app/features/scan/data/docscan/detector.dart';
import 'package:doctor_management_app/features/scan/data/docscan/geometry.dart';
import 'package:doctor_management_app/features/scan/data/docscan/page_render.dart';
import 'package:doctor_management_app/features/scan/data/docscan/pixels.dart';
import 'package:doctor_management_app/features/scan/data/docscan/scan_engine.dart';

const sw = 1920, sh = 1080; // sensor
const uw = 1080, uh = 1920; // upright

Uint8List loadY(String path) {
  final im = img.decodeJpg(File(path).readAsBytesSync())!;
  final out = Uint8List(sw * sh);
  var i = 0;
  for (final p in im) {
    out[i++] = p.r.toInt();
  }
  return out;
}

YuvFrame frameOf(Uint8List y) => YuvFrame(
  sensorWidth: sw,
  sensorHeight: sh,
  rotation: 90,
  fullRange: true,
  y: y,
  yRowStride: sw,
  u: Uint8List(sw * sh ~/ 2)..fillRange(0, sw * sh ~/ 2, 128),
  uOffset: 0,
  uRowStride: sw ~/ 2,
  uPixelStride: 1,
  v: Uint8List(sw * sh ~/ 2)..fillRange(0, sw * sh ~/ 2, 128),
  vOffset: 0,
  vRowStride: sw ~/ 2,
  vPixelStride: 1,
);

List<List<double>>? q2l(Quad? q) =>
    q == null ? null : [for (final p in q.corners) [p.x, p.y]];

/// Shifted by (dx, dy) sensor pixels (content moves by +dx, +dy), plus
/// independent sensor noise of [sigma] grey levels.
Uint8List jittered(
  Uint8List base,
  double dx,
  double dy,
  math.Random rnd,
  double sigma,
) {
  final out = Uint8List(base.length);
  final ix = dx.floor(), iy = dy.floor();
  final fx = dx - ix, fy = dy - iy;
  for (var y = 0; y < sh; y++) {
    final y0 = (y - iy - 1).clamp(0, sh - 1), y1 = (y - iy).clamp(0, sh - 1);
    for (var x = 0; x < sw; x++) {
      final x0 = (x - ix - 1).clamp(0, sw - 1), x1 = (x - ix).clamp(0, sw - 1);
      // sample at (x - dx): between x0 (weight fx) and x1 (weight 1-fx)
      final a = base[y0 * sw + x0], b = base[y0 * sw + x1];
      final c = base[y1 * sw + x0], d = base[y1 * sw + x1];
      final top = a * fx + b * (1 - fx), bot = c * fx + d * (1 - fx);
      var v = top * fy + bot * (1 - fy);
      if (sigma > 0) {
        v += (rnd.nextDouble() + rnd.nextDouble() + rnd.nextDouble() - 1.5) *
            2 *
            sigma;
      }
      out[y * sw + x] = v < 0 ? 0 : (v > 255 ? 255 : v.round());
    }
  }
  return out;
}

Map<String, dynamic> runEngine(
  ScanEngine eng,
  List<YuvFrame> frames,
  List<List<double>> shifts, // upright shifts of the true content per frame
  List<int> tags,
) {
  final rows = <Map<String, dynamic>>[];
  var t = 0;
  for (var k = 0; k < frames.length; k++) {
    final f = frames[k];
    final sw0 = Stopwatch()..start();
    final u = eng.process(f, nowMs: t, quarterTurns: 0);
    sw0.stop();
    final pageQuad = u.page?.source?.quad;
    // Raw per-frame detection (what capture judges), measured separately.
    final fac = PageRender.detectFactor(f);
    final det = DocumentDetector.detect(f.downsample(fac));
    rows.add({
      'k': k,
      'tag': tags[k],
      'ms': sw0.elapsedMicroseconds / 1000.0,
      'phase': u.phase.index,
      'hint': u.hint.index,
      'progress': u.progress,
      'quad': u.quad == null
          ? null
          : [for (final p in u.quad!.corners) [p.x * uw, p.y * uh]],
      'raw': det.found ? q2l(f.fromSmall(det.quad!, fac)) : null,
      'rawStatus': det.status.index,
      'captured': u.page != null,
      'capQuad': q2l(pageQuad),
      'shift': shifts[k],
    });
    t += 66; // the app analyses at most ~15 frames a second
  }
  return {'rows': rows};
}

void main(List<String> args) {
  final data = args[0], out = args[1];
  Directory(out).createSync(recursive: true);
  final labels =
      (jsonDecode(File('$data/labels.json').readAsStringSync())
              as Map<String, dynamic>)['frames']
          as List;

  // ---------------------------------------------------------- static ----
  final statics = <Map<String, dynamic>>[];
  final warm = frameOf(loadY('$data/${labels.first['file']}'));
  for (var i = 0; i < 5; i++) {
    DocumentDetector.detect(warm.downsample(PageRender.detectFactor(warm)));
  }
  for (final l in labels) {
    final f = frameOf(loadY('$data/${l['file']}'));
    final fac = PageRender.detectFactor(f);
    final s1 = Stopwatch()..start();
    final small = f.downsample(fac);
    final msDown = s1.elapsedMicroseconds / 1000.0;
    s1.reset();
    final det = DocumentDetector.detect(small);
    final msDet = s1.elapsedMicroseconds / 1000.0;
    List<List<double>>? raw, fin;
    double msFin = 0;
    if (det.quad != null) {
      final q = f.fromSmall(det.quad!, fac);
      raw = q2l(q);
      if (det.found) {
        s1.reset();
        fin = q2l(PageRender.finalCorners(f, q, fac));
        msFin = s1.elapsedMicroseconds / 1000.0;
      }
    }
    statics.add({
      'id': l['id'],
      'status': det.status.name,
      'support': det.support,
      'minSide': det.minSide,
      'raw': raw,
      'final': fin,
      'msDown': msDown,
      'msDetect': msDet,
      'msFinal': msFin,
    });
  }
  File('$out/static.json').writeAsStringSync(jsonEncode(statics));
  stdout.writeln('static done: ${statics.length}');

  // --------------------------------------------------------- stability ----
  final runs = <Map<String, dynamic>>[];
  const nFrames = 60;
  for (final amp in [3.0, 8.0]) {
    for (final l in labels.where((l) => l['stable'] == true)) {
      final base = loadY('$data/${l['file']}');
      final rnd = math.Random(l['id'].hashCode ^ amp.toInt());
      var dx = 0.0, dy = 0.0;
      final frames = <YuvFrame>[];
      final shifts = <List<double>>[];
      for (var k = 0; k < nFrames; k++) {
        dx = (dx + (rnd.nextDouble() - 0.5) * 2 * amp * 0.45).clamp(-amp, amp);
        dy = (dy + (rnd.nextDouble() - 0.5) * 2 * amp * 0.45).clamp(-amp, amp);
        frames.add(frameOf(jittered(base, dx, dy, rnd, 3.0)));
        shifts.add([-dy, dx]); // sensor -> upright (rotation 90)
      }
      final r = runEngine(
        ScanEngine(),
        frames,
        shifts,
        List.filled(nFrames, 0),
      );
      runs.add({'id': l['id'], 'amp': amp, ...r});
      stdout.writeln('stable ${l['id']} amp=$amp');
    }
  }
  File('$out/stable.json').writeAsStringSync(jsonEncode(runs));

  // ----------------------------------------------- leave and return ----
  final lr = <Map<String, dynamic>>[];
  for (final l in labels.where((l) => l['empty_file'] != null)) {
    final page = loadY('$data/${l['file']}');
    final empty = loadY('$data/${l['empty_file']}');
    final rnd = math.Random(7);
    final frames = <YuvFrame>[];
    final tags = <int>[]; // 1 page in view, 0 empty
    for (var k = 0; k < 35 + 12 + 40; k++) {
      final withPage = k < 35 || k >= 47;
      frames.add(frameOf(jittered(withPage ? page : empty, 0.0, 0.0, rnd, 3.0)));
      tags.add(withPage ? 1 : 0);
    }
    final r = runEngine(
      ScanEngine(),
      frames,
      List.filled(frames.length, [0.0, 0.0]),
      tags,
    );
    lr.add({'id': l['id'], ...r});
    stdout.writeln('leave/return ${l['id']}');
  }
  File('$out/leave_return.json').writeAsStringSync(jsonEncode(lr));
}

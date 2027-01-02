import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'package:doctor_management_app/features/mobile/plant/fish_clips.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';

/// A fish drawn once, as small pictures of each run of its day (see
/// [FishReel]), so that moving it costs a picture put down, not a fish drawn
/// again.
///
/// Every run starts and ends on the same pose, so they are cut together with
/// no fading. The fish is baked a few pictures at a time, while the real
/// drawing (posed the same way) fills in for the ones that are not ready.
class FishSprites {
  FishSprites._(this.look, this.sleepy, this.scale);

  /// The fish's middle, where it turns: facing left is facing right mirrored
  /// about this (see [paintFishShape]).
  static const pivot = 2.0;

  /// What each picture covers, in the fish's own units. It reaches the same
  /// way on both sides of the [pivot]: a turn ends facing the other way, and
  /// every picture must sit on the same grid of pixels as the one it is cut
  /// to.
  static const box = Rect.fromLTRB(-19, -17, 23, 17);

  // The runs it needs all the time. The others (see FishClips.onDemand) are
  // baked only when one is on its way, and forgotten when it has not been
  // wanted for a while.
  static const _order = [
    FishReel.cruise,
    FishReel.turn,
    FishReel.blink,
    FishReel.dart,
  ];

  static const _keepFor = 45.0;
  static final _clock = Stopwatch()..start();
  static double get _now => _clock.elapsedMilliseconds / 1000;

  static FishSprites? _current;

  /// The pictures for [look], or null for the one that has a moving glint
  /// and has to be drawn live. [sleepy] fish have heavy lids.
  static FishSprites? of(FishLook look, {required bool sleepy}) {
    if (look.kind == FishKind.golden) return null;
    final dpr = ui.PlatformDispatcher.instance.views.isEmpty
        ? 2.6
        : ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    // The fish is drawn up to 1.3 times its size on the card.
    // A whole number of pixels across, so that a picture mirrored about the
    // middle lands on exactly the pixels of the fish drawn facing the other way.
    final scale = ((dpr * 1.3).clamp(2.5, 4.0) * box.width).round() / box.width;
    final now = _current;
    if (now != null &&
        now.look == look &&
        now.sleepy == sleepy &&
        (now.scale - scale).abs() < 0.01) {
      return now;
    }
    now?._dispose();
    return _current = FishSprites._(look, sleepy, scale);
  }

  final FishLook look;
  final bool sleepy;

  /// Pixels to a unit of the fish.
  final double scale;

  final Map<FishReel, List<ui.Image?>> _reels = {
    for (final r in FishReel.values) r: List.filled(FishClips.frames(r), null),
  };
  var _reel = 0, _frame = 0;

  /// How many pictures of each run that is baked on demand are done, and when
  /// each was last wanted.
  final _done = <FishReel, int>{};
  final _wanted = <FishReel, double>{};
  static final _paint = Paint()..filterQuality = FilterQuality.medium;

  /// Bakes more pictures, one at least, and more only while [budget] lasts,
  /// so no frame is held up for long. A run that is baked on demand is baked
  /// when it is the one [wanted].
  void bake(Duration budget, {FishReel? wanted}) {
    final clock = Stopwatch()..start();
    _forget();
    while (_reel < _order.length) {
      final reel = _order[_reel];
      final images = _reels[reel]!;
      images[_frame] = _render(reel, _frame, images.length);
      if (++_frame == images.length) {
        _frame = 0;
        _reel++;
      }
      if (clock.elapsed >= budget) return;
    }
    if (wanted == null || !FishClips.onDemand(wanted)) return;
    _wanted[wanted] = _now;
    final images = _reels[wanted]!;
    var i = _done[wanted] ?? 0;
    while (i < images.length) {
      images[i] = _render(wanted, i, images.length);
      _done[wanted] = ++i;
      if (clock.elapsed >= budget) return;
    }
  }

  /// Lets go of the on-demand runs nobody has wanted for a while.
  void _forget() {
    final now = _now;
    for (final reel in _wanted.keys.toList()) {
      if (now - _wanted[reel]! < _keepFor) continue;
      final images = _reels[reel]!;
      for (var i = 0; i < images.length; i++) {
        images[i]?.dispose();
        images[i] = null;
      }
      _wanted.remove(reel);
      _done.remove(reel);
    }
  }

  ui.Image _render(FishReel reel, int i, int of) {
    // A looping run's last picture is followed by its first; any other run
    // ends on the home pose, so its last picture is the end of it.
    final p = FishClips.loops(reel) ? i / of : i / (of - 1);
    final pose = FishClips.pose(reel, p);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale);
    canvas.translate(-box.left, -box.top);
    paintFishShape(
      canvas,
      look,
      seconds: 1,
      unwell: false,
      effort: pose.effort,
      beat: pose.cycle,
      gaze: pose.gaze,
      wide: pose.wide,
      munch: pose.munch,
      faces: pose.faces,
      joy: pose.joy,
      droop: sleepy ? 0.9 : 0,
      cycle: pose.cycle,
      blink: pose.blink,
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (box.width * scale).round(),
      (box.height * scale).round(),
    );
    picture.dispose();
    return image;
  }

  /// The picture [p] (0 to 1) of the way through [reel], or null if it is
  /// not baked yet.
  ui.Image? frame(FishReel reel, double p) {
    final images = _reels[reel]!;
    if (FishClips.onDemand(reel)) _wanted[reel] = _now;
    final n = images.length;
    final i = FishClips.loops(reel)
        ? (p * n).floor() % n
        : (p * (n - 1)).round().clamp(0, n - 1);
    return images[i];
  }

  /// Puts [image] down at the fish's own origin, mirrored if [flip].
  void draw(Canvas canvas, ui.Image image, {required bool flip}) {
    canvas.save();
    if (flip) {
      canvas.translate(pivot, 0);
      canvas.scale(-1, 1);
      canvas.translate(-pivot, 0);
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      box,
      _paint,
    );
    canvas.restore();
  }

  void _dispose() {
    for (final images in _reels.values) {
      for (final image in images) {
        image?.dispose();
      }
    }
  }
}

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';

/// Which run of pictures a frame comes from.
enum FishReel { cruise, turn, turnJoy, sprint, joy, glee, blink }

/// One picture to put down, and how much of the final look it makes up; the
/// weights of all the layers of a frame add up to one.
typedef SpriteLayer = ({ui.Image image, bool flip, double weight});

/// A fish drawn once, as small pictures of each moment of its swim, so that
/// moving it costs a picture put down, not a fish drawn again.
///
/// Every reel is one beat of the tail, [beatFrames] pictures round, except
/// the turn, which is the one turn from facing right to facing left (mirror
/// it for the other way). The fish is baked a few pictures at a time, while
/// the real drawing fills in for the ones that are not ready.
class FishSprites {
  FishSprites._(this.look, this.sleepy, this.scale);

  static const beatFrames = 36;
  static const turnFrames = 44;

  /// A turn runs from this many seconds before the route reverses to this
  /// many after: the head starts first and the tail finishes last.
  static const turnFrom = -0.7, turnTo = 0.74;

  /// What each picture covers, in the fish's own units.
  static const box = Rect.fromLTRB(-19, -17, 15, 17);

  static const _order = [
    FishReel.cruise,
    FishReel.turn,
    FishReel.sprint,
    FishReel.joy,
    FishReel.glee,
    FishReel.blink,
    FishReel.turnJoy,
  ];

  static FishSprites? _current;

  /// The pictures for [look], or null for the one that has a moving glint
  /// and has to be drawn live. [sleepy] fish have heavy lids.
  static FishSprites? of(FishLook look, {required bool sleepy}) {
    if (look.kind == FishKind.golden) return null;
    final dpr = ui.PlatformDispatcher.instance.views.isEmpty
        ? 2.6
        : ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    // The fish is drawn up to 1.3 times its size on the card.
    final scale = (dpr * 1.3).clamp(2.5, 4.0);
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
    for (final r in FishReel.values)
      r: List.filled(
        r == FishReel.turn || r == FishReel.turnJoy ? turnFrames : beatFrames,
        null,
      ),
  };
  var _reel = 0, _frame = 0;
  static final _paint = Paint()..filterQuality = FilterQuality.medium;

  /// Bakes more pictures, one at least, and more only while [budget] lasts,
  /// so no frame is held up for long.
  void bake(Duration budget) {
    final clock = Stopwatch()..start();
    while (_reel < _order.length) {
      final reel = _order[_reel];
      final images = _reels[reel]!;
      images[_frame] = _render(reel, _frame, images.length);
      if (++_frame == images.length) {
        _frame = 0;
        _reel++;
      }
      if (clock.elapsed >= budget) break;
    }
  }

  ui.Image _render(FishReel reel, int i, int of) {
    final p = i / of;
    final cycle = 2 * math.pi * p;
    var faces = const [1.0, 1.0, 1.0, 1.0];
    var effort = 0.5, joy = 0.0;
    var blink = 0.0;
    var beat = cycle;
    switch (reel) {
      case FishReel.cruise:
        break;
      case FishReel.blink:
        blink = 1;
      case FishReel.sprint:
        effort = 1.5;
      case FishReel.joy:
        joy = 1;
      case FishReel.glee:
        effort = 1.5;
        joy = 1;
      case FishReel.turn || FishReel.turnJoy:
        // One beat of the tail goes by while it turns, as when cruising.
        joy = reel == FishReel.turnJoy ? 1 : 0;
        final tau = turnFrom + (turnTo - turnFrom) * i / (of - 1);
        faces = [for (final lead in _leads) _turnFace(tau + lead)];
    }
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale);
    canvas.translate(-box.left, -box.top);
    paintFishShape(
      canvas,
      look,
      seconds: 1,
      unwell: false,
      effort: effort,
      beat: beat,
      faces: faces,
      joy: joy,
      droop: sleepy ? 0.9 : 0,
      cycle: cycle,
      blink: blink,
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      (box.width * scale).ceil(),
      (box.height * scale).ceil(),
    );
    picture.dispose();
    return image;
  }

  /// How far ahead of the middle each part turns; see the swim.
  static const _leads = [0.2, 0.07, -0.08, -0.24];

  /// A part's facing [x] seconds after the route reverses, turning from
  /// right to left.
  static double _turnFace(double x) =>
      x <= -0.5 ? 1 : (x >= 0.5 ? -1 : -math.sin(math.pi * x));

  /// The picture of the beat at [phase] (radians) from [reel], or null if
  /// it is not baked yet.
  ui.Image? beat(FishReel reel, double phase) {
    final images = _reels[reel]!;
    final i = (phase / (2 * math.pi) * images.length).floor() % images.length;
    return images[i];
  }

  /// The picture [progress] (0 to 1) of the way through a turn, from the
  /// [reel] of turns that is wanted.
  ui.Image? turn(FishReel reel, double progress) {
    final images = _reels[reel]!;
    final i = (progress * (images.length - 1)).round().clamp(
      0,
      images.length - 1,
    );
    return images[i];
  }

  /// Puts [image] down at the fish's own origin, mirrored if [flip].
  void draw(Canvas canvas, ui.Image image, {required bool flip}) {
    canvas.save();
    if (flip) canvas.scale(-1, 1);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      box,
      _paint,
    );
    canvas.restore();
  }

  /// Puts down several pictures at once, each as much as its weight, so one
  /// look melts into the next instead of jumping.
  void drawMix(Canvas canvas, List<SpriteLayer> layers) {
    if (layers.length == 1) {
      draw(canvas, layers.first.image, flip: layers.first.flip);
      return;
    }
    canvas.saveLayer(const Rect.fromLTRB(-19, -17, 19, 17), Paint());
    for (final l in layers) {
      canvas.save();
      if (l.flip) canvas.scale(-1, 1);
      canvas.drawImageRect(
        l.image,
        Rect.fromLTWH(
          0,
          0,
          l.image.width.toDouble(),
          l.image.height.toDouble(),
        ),
        box,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.plus
          ..color = Color.fromRGBO(255, 255, 255, l.weight.clamp(0.0, 1.0)),
      );
      canvas.restore();
    }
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

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/features/mobile/plant/ambient_clock.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_clips.dart'
    show FishVisit;
import 'package:doctor_management_app/features/mobile/plant/fish_director.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_cuttings.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_paint.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vases.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';
import 'package:doctor_management_app/shared/widgets/still_layer.dart';

/// How far a far vine sinks into the wall, so it reads as behind.
const double _distance = 0.14;

/// The money plant in its bowl, drawn over a whole card whose bottom strip
/// is [ground] tall. Without a [plant] yet, just the bowl of water.
///
/// Most of it holds still and is kept as an image; only the fish and a few
/// swaying vines are drawn afresh, on the [AmbientClock].
///
/// With [onSnip] it can be touched: a leaf comes away with the end of its
/// vine, and in the water the fish comes to the finger, or to food after two
/// quick taps.
class MoneyPlantArt extends StatefulWidget {
  const MoneyPlantArt({
    super.key,
    required this.plant,
    required this.now,
    required this.ground,
    required this.night,
    required this.wall,
    this.onSnip,
  });

  final MoneyPlant? plant;
  final DateTime now;
  final double ground;

  /// Cuts a vine so far (0 to 1) along it; true when something came off.
  final bool Function(int vine, double at)? onSnip;

  /// 0 in daylight, 1 in the dead of night.
  final double night;

  /// The colour of the wall behind.
  final Color wall;

  @override
  State<MoneyPlantArt> createState() => _MoneyPlantArtState();
}

class _MoneyPlantArtState extends State<MoneyPlantArt>
    with TickerProviderStateMixin {
  late final _cuttings = PlantCuttings(this);

  /// The spring of a vine that lost its end, or of all of them when the
  /// plant is only brushed.
  late final _spring =
      AnimationController(vsync: this, duration: _SwayPainter.springFor)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _sprung = null);
          }
        });
  int? _sprung;

  late final _ripple = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  Offset _touched = Offset.zero;

  /// Runs while a second tap would still make it two quick ones.
  Timer? _second;
  static const _quick = Duration(milliseconds: 260);

  PlantGeometry? _shape;
  bool _moving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(MoneyPlantArt old) {
    super.didUpdateWidget(old);
    _sync();
    _dropCuttings(old.plant, widget.plant);
  }

  /// Motion stops on low-end phones, with reduced motion and while the
  /// card is on a page that is out of sight.
  void _sync() {
    _moving =
        !LowEndMode.enabled.value &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!_moving) {
      _cuttings.clear();
      _spring.reset();
      _ripple.reset();
      _sprung = null;
    }
  }

  /// When a vine has just been cut, lets its end fall and the rest spring.
  void _dropCuttings(MoneyPlant? before, MoneyPlant? after) {
    final shape = _shape;
    if (!_moving || before == null || after == null || shape == null) return;
    if (before.seed != after.seed || before.vase != after.vase) return;
    final random = math.Random();
    final pieces = <PlantCutting>[];
    int? sprung;
    for (var i = 0; i < shape.vines.length; i++) {
      final vine = shape.vines[i];
      final was = before.grownAt(i, widget.now) * vine.length;
      final left = after.grownAt(i, widget.now) * vine.length;
      if (left >= was) continue;
      if (left > 0) sprung ??= i;
      final sway = vine.plan.sway;
      PlantCutting piece(
        PlantStrand strand, {
        List<(PlantStrand, double)> shoots = const [],
      }) => PlantCutting(
        strand,
        strand.shown(left),
        strand.shown(was),
        shoots: shoots,
        fade: vine.plan.far ? _distance : 0,
        // Behind the bowl, or in front of it.
        table: shape.foot.dy - (vine.plan.far ? 6 : 0),
        width: shape.card.width,
        random: random,
        shift: sway == null
            ? null
            : (along) =>
                  _swayAt(sway, along, was, AmbientClock.instance.value, 0),
      );

      // The end goes in one piece, with every shoot that grew off it; the
      // ones just below the cut lose only their tips.
      pieces.add(
        piece(
          vine.strands.first,
          shoots: [
            for (final shoot in vine.strands.skip(1))
              if (shoot.birth >= left && shoot.shown(was) > 0)
                (shoot, shoot.shown(was)),
          ],
        ),
      );
      for (final shoot in vine.strands.skip(1)) {
        if (shoot.birth >= left) continue;
        if (shoot.shown(was) - shoot.shown(left) > 4) pieces.add(piece(shoot));
      }
    }
    if (pieces.isEmpty) return;
    _cuttings.add(pieces);
    _sprung = sprung;
    _spring.forward(from: 0);
  }

  /// What a finger at [p] is on: the water, or a vine.
  _Touch? _touchAt(Offset p) {
    final plant = widget.plant, shape = _shape;
    if (plant == null || shape == null) return null;
    final at = p - shape.foot;
    // The glass comes first, so a tap on the bowl never costs a leaf.
    if (plant.vase.shape.has(at)) return (water: at, vine: null, at: null);
    final vine = shape.touchAt(p, [
      for (var i = 0; i < shape.vines.length; i++)
        plant.grownAt(i, widget.now) * shape.vines[i].length,
    ]);
    if (vine == null) return null;
    return (water: null, vine: vine.vine, at: vine.at);
  }

  void _tap(Offset p) {
    final touch = _touchAt(p);
    if (touch == null) return;
    if (touch.water case final at?) return _tapWater(at);
    final along = touch.at;
    _snip(
      touch.vine!,
      along == null ? null : along / _shape!.vines[touch.vine!].length,
      p,
    );
  }

  /// Cuts [vine], or only brushes the leaves where there is nothing to cut.
  void _snip(int vine, double? at, Offset p) {
    if (at != null && widget.onSnip!(vine, at)) {
      HapticFeedback.lightImpact();
      // The fish turns to see what that was.
      if (_moving) {
        FishCheer.visit(
          FishVisit.watch,
          fishPoint(widget.plant!.vase, p - _shape!.foot),
        );
      }
      return;
    }
    HapticFeedback.selectionClick();
    if (_moving) _spring.forward(from: 0);
  }

  void _tapWater(Offset at) {
    HapticFeedback.selectionClick();
    if (!_moving) return;
    setState(() => _touched = at);
    _ripple.forward(from: 0);
    final plant = widget.plant!;
    if (!plant.fish || plant.overgrownAt(widget.now)) return;
    final there = fishPoint(plant.vase, at);
    if (_second?.isActive ?? false) {
      _second!.cancel();
      FishCheer.feed(there.dx * 0.8);
    } else {
      _second = Timer(_quick, () => FishCheer.visit(FishVisit.greet, there));
    }
  }

  /// For a screen reader, which cannot point at a leaf: cuts the vine that
  /// has run furthest.
  void _trim() {
    final plant = widget.plant, shape = _shape;
    if (plant == null || shape == null) return;
    final order = [for (var i = 0; i < shape.vines.length; i++) i]
      ..sort((a, b) {
        double grown(int i) =>
            plant.grownAt(i, widget.now) * shape.vines[i].length;
        return grown(b).compareTo(grown(a));
      });
    for (final i in order) {
      if (!widget.onSnip!(i, 0)) continue;
      HapticFeedback.lightImpact();
      return;
    }
  }

  @override
  void dispose() {
    _second?.cancel();
    _cuttings.dispose();
    _spring.dispose();
    _ripple.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final card = box.biggest;
        final plant = widget.plant;
        PlantGeometry? shape;
        if (plant != null) {
          shape = _shape;
          if (shape == null ||
              shape.seed != plant.seed ||
              shape.card != card ||
              shape.vase != plant.vase ||
              shape.ground != widget.ground) {
            shape = _shape = PlantGeometry(
              plant.seed,
              card,
              widget.ground,
              vase: plant.vase,
            );
          }
        }
        final scene = _Scene(
          foot: plantBowlFoot(card, widget.ground),
          plant: plant,
          shape: shape,
          grown: [
            if (plant != null && shape != null)
              for (var i = 0; i < shape.vines.length; i++)
                plant.grownAt(i, widget.now) * shape.vines[i].length,
          ],
          cut: [
            if (plant != null && shape != null)
              for (var i = 0; i < shape.vines.length; i++)
                plant.cutAt(i) * shape.vines[i].length,
          ],
          sprung: _sprung,
          stage: plant?.stageAt(widget.now) ?? 0,
          night: widget.night,
          wall: widget.wall,
        );
        final back = CustomPaint(painter: _BackPainter(scene));
        final front = CustomPaint(painter: _FrontPainter(scene));
        final fish = plant != null && plant.fish;
        final sprung = _sprung;
        final wild = sprung != null && vinePlans[sprung].far;
        final picture = Stack(
          fit: StackFit.expand,
          children: [
            // Wild vines are behind the bowl: what is cut off one is seen
            // through the glass, and it springs where it grows.
            RepaintBoundary(
              child: CustomPaint(
                painter: _CuttingsPainter(scene, _cuttings, behind: true),
              ),
            ),
            if (wild)
              RepaintBoundary(
                child: CustomPaint(painter: _WildPainter(scene, _spring)),
              ),
            // The fish swims between the back of the bowl and the glass;
            // without one, both are one image.
            if (fish) ...[
              StillLayer(child: back),
              RepaintBoundary(
                child: CustomPaint(
                  painter: _FishPainter(
                    scene,
                    SmoothClock.instance,
                    unwell: plant.overgrownAt(widget.now),
                    moving: _moving,
                  ),
                ),
              ),
              StillLayer(child: front),
            ] else
              StillLayer(
                child: Stack(fit: StackFit.expand, children: [back, front]),
              ),
            RepaintBoundary(
              child: CustomPaint(
                painter: _RipplePainter(
                  scene,
                  _ripple,
                  _touched,
                  bubbles: !fish,
                ),
              ),
            ),
            RepaintBoundary(
              child: CustomPaint(
                painter: _SwayPainter(
                  scene,
                  AmbientClock.instance,
                  _spring,
                  moving: _moving,
                ),
              ),
            ),
            RepaintBoundary(
              child: CustomPaint(painter: _CuttingsPainter(scene, _cuttings)),
            ),
          ],
        );
        if (widget.onSnip == null || plant == null) return picture;
        return Semantics(
          button: true,
          label: 'Trim the money plant',
          onTap: _trim,
          child: GestureDetector(
            excludeFromSemantics: true,
            onTapUp: (tap) => _tap(tap.localPosition),
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(child: picture),
                // Takes a touch only where there is something to touch; the
                // rest goes to the card.
                CustomPaint(painter: _TouchPainter((p) => _touchAt(p) != null)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What a finger is on: a point in the [water], from the bowl's foot, or a
/// [vine], [at] how far along it (null where it is not for cutting).
typedef _Touch = ({Offset? water, int? vine, double? at});

/// Draws nothing; says where a touch lands on something.
class _TouchPainter extends CustomPainter {
  const _TouchPainter(this.has);

  final bool Function(Offset p) has;

  @override
  bool hitTest(Offset position) => has(position);

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool shouldRepaint(_TouchPainter old) => false;
}

/// Only leaves of [plant], in daylight. A young plant has shorter vines.
void paintPlantSprig(
  Canvas canvas,
  MoneyPlant plant,
  DateTime now,
  PlantSprig sprig,
) {
  final full = (plant.stageAt(now) / plantStartStage).clamp(0.35, 1.0);
  for (final vine in PlantGeometry.sprig(plant.seed, sprig).vines) {
    paintVine(canvas, vine, vine.length * full, plant.variety);
  }
}

/// What every layer draws from.
@immutable
class _Scene {
  const _Scene({
    required this.foot,
    required this.plant,
    required this.shape,
    required this.grown,
    required this.cut,
    required this.sprung,
    required this.stage,
    required this.night,
    required this.wall,
  });

  final Offset foot;
  final MoneyPlant? plant;

  PlantVase get vase => plant?.vase ?? PlantVase.round;

  /// All of the vase, with its edge.
  Rect get bowl => vase.shape.glass.getBounds().inflate(4).shift(foot);
  final PlantGeometry? shape;

  /// The length of each vine, in pixels.
  final List<double> grown;

  /// How much of each its last cut left.
  final List<double> cut;

  /// The vine that is springing from a cut. It is not in the still pictures.
  final int? sprung;
  final int stage;
  final double night;
  final Color wall;

  void vines(
    Canvas canvas,
    bool Function(int vine, VinePlan plan) which, {
    Offset Function(int vine, double along, double length)? shift,
    double Function(int vine, double along, double length)? rock,
  }) {
    final shape = this.shape;
    final plant = this.plant;
    if (shape == null || plant == null) return;
    for (var i = 0; i < shape.vines.length; i++) {
      final vine = shape.vines[i];
      if (!which(i, vine.plan)) continue;
      paintVine(
        canvas,
        vine,
        grown[i],
        plant.variety,
        cut: cut[i],
        fade: vine.plan.far ? _distance : 0,
        into: wall,
        shift: shift == null ? null : (along) => shift(i, along, grown[i]),
        rock: rock == null ? null : (along) => rock(i, along, grown[i]),
      );
    }
  }

  void atBowl(Canvas canvas, VoidCallback draw) {
    canvas.save();
    canvas.translate(foot.dx, foot.dy);
    draw();
    canvas.restore();
  }

  bool sameAs(_Scene o) =>
      o.foot == foot &&
      o.shape == shape &&
      o.vase == vase &&
      o.plant?.variety == plant?.variety &&
      o.sprung == sprung &&
      listEquals(o.cut, cut) &&
      o.stage == stage &&
      o.night == night &&
      o.wall == wall &&
      listEquals(o.grown, grown);
}

/// The far vines, then the back of the bowl.
class _BackPainter extends CustomPainter {
  const _BackPainter(this.scene);

  final _Scene scene;

  @override
  void paint(Canvas canvas, Size size) {
    paintDimmed(canvas, size, scene.night, () {
      scene.vines(canvas, (i, p) => p.far && i != scene.sprung);
      final seed = scene.plant?.seed;
      final bed = seed == null ? PlantBed.sand : PlantBed.of(seed);
      scene.atBowl(
        canvas,
        () => paintBowlBack(canvas, scene.vase, scene.stage, bed),
      );
    });
  }

  @override
  bool shouldRepaint(_BackPainter old) => !old.scene.sameAs(scene);
}

class _FishPainter extends CustomPainter {
  _FishPainter(
    this.scene,
    this.seconds, {
    required this.unwell,
    required this.moving,
  }) : super(repaint: moving ? seconds : null);

  final _Scene scene;
  final ValueListenable<double> seconds;
  final bool unwell;
  final bool moving;

  @override
  void paint(Canvas canvas, Size size) {
    final foot = scene.foot;
    // A leap goes up out of the bowl, to about the card's heading row.
    final top = math.min(56 - foot.dy, -112.0);
    // The dimming only covers the bowl, so while it leaps it covers the way up.
    final leaping = moving && FishDirector.instance.move.airborne;
    final area = leaping
        ? Rect.fromLTRB(
            foot.dx - 64,
            foot.dy + top - 28,
            foot.dx + 64,
            foot.dy + 6,
          )
        : scene.bowl;
    paintDimmed(canvas, size, scene.night, area: area, () {
      scene.atBowl(
        canvas,
        // Held still, it is caught side on.
        () => paintFish(
          canvas,
          FishLook.of(scene.plant!.seed),
          moving ? seconds.value + 1.4 : 1.4,
          vase: scene.vase,
          unwell: unwell,
          night: scene.night,
          still: !moving,
          leapTop: top,
        ),
      );
    });
  }

  @override
  bool shouldRepaint(_FishPainter old) =>
      old.unwell != unwell || old.moving != moving || !old.scene.sameAs(scene);
}

/// The glass, the vines that hold still, and the leaves at the mouth.
class _FrontPainter extends CustomPainter {
  const _FrontPainter(this.scene);

  final _Scene scene;

  @override
  void paint(Canvas canvas, Size size) {
    final variety = scene.plant?.variety;
    paintDimmed(canvas, size, scene.night, () {
      scene.atBowl(
        canvas,
        () => paintBowlFront(canvas, scene.vase, variety?.stem, scene.stage),
      );
      scene.vines(
        canvas,
        (i, p) => !p.far && p.sway == null && i != scene.sprung,
      );
      if (variety != null) {
        scene.atBowl(
          canvas,
          () => paintCrown(canvas, scene.vase, variety, scene.stage),
        );
      }
    });
  }

  @override
  bool shouldRepaint(_FrontPainter old) => !old.scene.sameAs(scene);
}

/// Where a vine's swing is at [seconds], [late] radians behind its root: one
/// slow wave with a quicker, smaller one in it, so it never quite repeats.
double _wave(VineSway sway, double seconds, double late) {
  final a = 2 * math.pi * seconds / sway.seconds + sway.phase - late;
  return 0.8 * math.sin(a) + 0.2 * math.sin(a * 2.3 + 1);
}

/// How far from its place a swaying vine is, [along] it, when it is [length]
/// long: the root stays put, and the swing runs out along it to its tip.
Offset _swayAt(
  VineSway sway,
  double along,
  double length,
  double seconds,
  double spring,
) {
  final free = length <= 0 ? 0.0 : math.min(1.0, along / length);
  // A long vine swings further than a shoot.
  final reach = sway.reach * math.min(1, length / 90) * free * free;
  return Offset(
    reach * (1.15 * _wave(sway, seconds, free * 1.1) + 0.5 * spring),
    reach * (0.3 * _wave(sway, seconds, free * 1.1 + 1.3) - 0.9 * spring),
  );
}

/// How far a vine that has lost its end springs, [along] it: up, now that
/// there is less of it to carry, and back from the cut.
Offset _springAt(PlantVine vine, double along, double length, double spring) {
  final free = length <= 0 ? 0.0 : math.min(1.0, along / length);
  final reach = math.min(10.0, 4 + length / 22) * free * free;
  final back = vine.strands.first.headingAt(length) * -0.5;
  return (const Offset(0, -1) + back) * (reach * spring);
}

/// The vines that move, each at its own slow pace, as if in a light draught;
/// the leaves rock a little after the stem. A touch makes them spring, the
/// one that was cut most of all.
class _SwayPainter extends CustomPainter {
  _SwayPainter(this.scene, this.seconds, this.touch, {required this.moving})
    : super(repaint: moving ? Listenable.merge([seconds, touch]) : null);

  final _Scene scene;
  final ValueListenable<double> seconds;

  /// Runs from the moment the plant is touched.
  final Animation<double> touch;
  final bool moving;

  static const springFor = Duration(milliseconds: 1500);

  /// How far a spring from a touch has it, -1 to 1, over by the end.
  static double springOf(Animation<double> touch) {
    final t = touch.value * springFor.inMilliseconds / 1000;
    return math.exp(-3.2 * t) * math.sin(12 * t) * (1 - touch.value);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final spring = moving ? springOf(touch) : 0.0;
    final now = seconds.value;
    final sprung = scene.sprung;
    final shape = scene.shape;
    Offset shift(int i, double along, double length) {
      final sway = vinePlans[i].sway;
      return (sway == null
              ? Offset.zero
              : _swayAt(sway, along, length, now, i == sprung ? 0 : spring)) +
          (i == sprung
              ? _springAt(shape!.vines[i], along, length, spring)
              : Offset.zero);
    }

    double rock(int i, double along, double length) {
      final sway = vinePlans[i].sway;
      return (sway == null ? 0 : 0.1 * _wave(sway, now, 1.3 + along * 0.035)) +
          (i == sprung ? 0.3 : 0.12) * spring;
    }

    paintDimmed(canvas, size, scene.night, () {
      if (sprung != null &&
          !vinePlans[sprung].far &&
          vinePlans[sprung].sway == null) {
        // It belongs in the still picture, behind the leaves at the mouth.
        scene.vines(canvas, (i, _) => i == sprung, shift: shift, rock: rock);
        scene.atBowl(
          canvas,
          () =>
              paintCrown(canvas, scene.vase, scene.plant!.variety, scene.stage),
        );
      }
      scene.vines(
        canvas,
        (_, p) => p.sway != null,
        shift: moving ? shift : null,
        rock: moving ? rock : null,
      );
    });
  }

  @override
  bool shouldRepaint(_SwayPainter old) =>
      old.moving != moving || !old.scene.sameAs(scene);
}

/// A wild vine, springing from a cut.
class _WildPainter extends CustomPainter {
  _WildPainter(this.scene, this.touch) : super(repaint: touch);

  final _Scene scene;
  final Animation<double> touch;

  @override
  void paint(Canvas canvas, Size size) {
    final spring = _SwayPainter.springOf(touch);
    paintDimmed(canvas, size, scene.night, () {
      scene.vines(
        canvas,
        (i, _) => i == scene.sprung,
        shift: (i, along, length) =>
            _springAt(scene.shape!.vines[i], along, length, spring),
        rock: (_, _, _) => 0.3 * spring,
      );
    });
  }

  @override
  bool shouldRepaint(_WildPainter old) => !old.scene.sameAs(scene);
}

/// The cut ends on their way down.
class _CuttingsPainter extends CustomPainter {
  _CuttingsPainter(this.scene, this.cuttings, {this.behind = false})
    : super(repaint: cuttings);

  final _Scene scene;
  final PlantCuttings cuttings;

  /// Only what is to be seen through the bowl.
  final bool behind;

  @override
  void paint(Canvas canvas, Size size) {
    final variety = scene.plant?.variety;
    if (variety == null || cuttings.isEmpty) return;
    final glass = scene.vase.shape.glass.shift(scene.foot);
    paintDimmed(canvas, size, scene.night, () {
      canvas.save();
      canvas.clipPath(
        behind
            ? glass
            : Path.combine(
                PathOperation.difference,
                Path()..addRect(Offset.zero & size),
                glass,
              ),
      );
      cuttings.paint(canvas, variety, scene.wall, near: false);
      canvas.restore();
      if (!behind) cuttings.paint(canvas, variety, scene.wall, near: true);
    });
  }

  @override
  bool shouldRepaint(_CuttingsPainter old) =>
      !cuttings.isEmpty && !old.scene.sameAs(scene);
}

/// The water answering a finger.
class _RipplePainter extends CustomPainter {
  _RipplePainter(this.scene, this.age, this.at, {required this.bubbles})
    : super(repaint: age);

  final _Scene scene;
  final Animation<double> age;
  final Offset at;
  final bool bubbles;

  @override
  void paint(Canvas canvas, Size size) {
    if (!age.isAnimating) return;
    paintDimmed(
      canvas,
      size,
      scene.night,
      area: scene.bowl,
      () => scene.atBowl(
        canvas,
        () => paintRipple(
          canvas,
          scene.vase.shape,
          at,
          age.value,
          bubbles: bubbles,
        ),
      ),
    );
  }

  @override
  bool shouldRepaint(_RipplePainter old) => old.at != at;
}

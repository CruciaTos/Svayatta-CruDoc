import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/features/mobile/plant/ambient_clock.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_director.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_paint.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';
import 'package:doctor_management_app/shared/widgets/still_layer.dart';

/// How far a far vine sinks into the wall, so it reads as behind.
const double _distance = 0.14;

/// The money plant in its bowl, drawn over a whole card whose bottom strip
/// is [ground] tall. Without a [plant] yet, just the bowl of water.
///
/// Most of it holds still and is kept as an image; only the fish and a few
/// swaying vines are drawn afresh, on the [AmbientClock].
class MoneyPlantArt extends StatefulWidget {
  const MoneyPlantArt({
    super.key,
    required this.plant,
    required this.now,
    required this.ground,
    required this.night,
    required this.wall,
  });

  final MoneyPlant? plant;
  final DateTime now;
  final double ground;

  /// 0 in daylight, 1 in the dead of night.
  final double night;

  /// The colour of the wall behind.
  final Color wall;

  @override
  State<MoneyPlantArt> createState() => _MoneyPlantArtState();
}

class _MoneyPlantArtState extends State<MoneyPlantArt>
    with SingleTickerProviderStateMixin {
  late final _fall =
      AnimationController(vsync: this, duration: _FallPainter.length)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _pieces = const []);
          }
        });
  List<_Piece> _pieces = const [];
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
      _fall.reset();
      _pieces = const [];
    }
  }

  /// When vines have just been cut, lets the cut ends fall.
  void _dropCuttings(MoneyPlant? before, MoneyPlant? after) {
    final shape = _shape;
    if (!_moving || before == null || after == null || shape == null) return;
    final random = math.Random();
    final pieces = <_Piece>[];
    for (var i = 0; i < shape.vines.length; i++) {
      final vine = shape.vines[i];
      final was = before.grownAt(i, widget.now) * vine.length;
      final left = after.grownAt(i, widget.now) * vine.length;
      if (left >= was) continue;
      for (final strand in vine.strands) {
        final end = strand.shown(was);
        for (var from = strand.shown(left); from < end - 2; from += 40) {
          pieces.add(
            _Piece(
              strand,
              from,
              math.min(end, from + 40),
              end,
              drift: Offset(
                (random.nextDouble() - 0.5) * 60,
                -40 * random.nextDouble(),
              ),
              spin: (random.nextDouble() - 0.5) * 2.4,
              late: random.nextDouble() * 0.22,
              flutter: random.nextDouble() * 2 * math.pi,
            ),
          );
        }
      }
    }
    if (pieces.isEmpty) return;
    _pieces = pieces;
    _fall.forward(from: 0);
  }

  @override
  void dispose() {
    _fall.dispose();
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
              shape.ground != widget.ground) {
            shape = _shape = PlantGeometry(plant.seed, card, widget.ground);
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
          stage: plant?.stageAt(widget.now) ?? 0,
          night: widget.night,
          wall: widget.wall,
        );
        final back = CustomPaint(painter: _BackPainter(scene));
        final front = CustomPaint(painter: _FrontPainter(scene));
        return Stack(
          fit: StackFit.expand,
          children: [
            // The fish swims between the back of the bowl and the glass;
            // without one, both are one image.
            if (plant != null && plant.fish) ...[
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
                painter: _SwayPainter(
                  scene,
                  AmbientClock.instance,
                  _fall,
                  moving: _moving,
                ),
              ),
            ),
            if (_pieces.isNotEmpty)
              RepaintBoundary(
                child: CustomPaint(
                  painter: _FallPainter(scene, _fall, _pieces),
                ),
              ),
          ],
        );
      },
    );
  }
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
    required this.stage,
    required this.night,
    required this.wall,
  });

  final Offset foot;
  final MoneyPlant? plant;
  final PlantGeometry? shape;

  /// The length of each vine, in pixels.
  final List<double> grown;
  final int stage;
  final double night;
  final Color wall;

  void vines(
    Canvas canvas,
    bool Function(VinePlan plan) which, {
    Offset Function(VinePlan plan, double along, double length)? shift,
    double Function(VinePlan plan, double along, double length)? rock,
  }) {
    final shape = this.shape;
    final plant = this.plant;
    if (shape == null || plant == null) return;
    for (var i = 0; i < shape.vines.length; i++) {
      final vine = shape.vines[i];
      if (!which(vine.plan)) continue;
      paintVine(
        canvas,
        vine,
        grown[i],
        plant.variety,
        fade: vine.plan.far ? _distance : 0,
        into: wall,
        shift: shift == null
            ? null
            : (along) => shift(vine.plan, along, grown[i]),
        rock: rock == null ? null : (along) => rock(vine.plan, along, grown[i]),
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
      o.plant?.variety == plant?.variety &&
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
      scene.vines(canvas, (p) => p.far && p.sway == null);
      final seed = scene.plant?.seed;
      final bed = seed == null ? PlantBed.sand : PlantBed.of(seed);
      scene.atBowl(canvas, () => paintBowlBack(canvas, scene.stage, bed));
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
    final bowl = Rect.fromCircle(
      center: foot + const Offset(0, -36),
      radius: 42,
    );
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
        : bowl;
    paintDimmed(canvas, size, scene.night, area: area, () {
      scene.atBowl(
        canvas,
        // Held still, it is caught side on.
        () => paintFish(
          canvas,
          FishLook.of(scene.plant!.seed),
          moving ? seconds.value + 1.4 : 1.4,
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
        () => paintBowlFront(canvas, variety?.stem, scene.stage),
      );
      scene.vines(canvas, (p) => !p.far && p.sway == null);
      if (variety != null) {
        scene.atBowl(canvas, () => paintCrown(canvas, variety, scene.stage));
      }
    });
  }

  @override
  bool shouldRepaint(_FrontPainter old) => !old.scene.sameAs(scene);
}

/// The few vines that move, each at its own slow pace, as if in a light
/// draught: the root stays put, the swing runs out along the vine to its
/// tip, and the leaves rock a little after it. A snip makes them spring.
class _SwayPainter extends CustomPainter {
  _SwayPainter(this.scene, this.seconds, this.snip, {required this.moving})
    : super(repaint: moving ? Listenable.merge([seconds, snip]) : null);

  final _Scene scene;
  final ValueListenable<double> seconds;

  /// Runs while cuttings fall.
  final Animation<double> snip;
  final bool moving;

  /// Where a vine's swing is, [late] radians behind its root: one slow wave
  /// with a quicker, smaller one in it, so it never quite repeats.
  double _wave(VineSway sway, double late) {
    final a = 2 * math.pi * seconds.value / sway.seconds + sway.phase - late;
    return 0.8 * math.sin(a) + 0.2 * math.sin(a * 2.3 + 1);
  }

  /// How far the spring from a snip has it, -1 to 1, soon over.
  double get _spring {
    final t = snip.value * _FallPainter.length.inMilliseconds / 1000;
    return math.exp(-3.6 * t) * math.sin(13 * t);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final spring = moving ? _spring : 0.0;
    paintDimmed(canvas, size, scene.night, () {
      scene.vines(
        canvas,
        (p) => p.sway != null,
        shift: !moving
            ? null
            : (plan, along, length) {
                final sway = plan.sway!;
                final free = length <= 0 ? 0.0 : along / length;
                // A long vine swings further than a shoot.
                final reach =
                    sway.reach * math.min(1, length / 90) * free * free;
                final swing = _wave(sway, free * 1.1);
                return Offset(
                  reach * (1.15 * swing + 0.8 * spring),
                  reach * (0.3 * _wave(sway, free * 1.1 + 1.3) - 1.4 * spring),
                );
              },
        rock: !moving
            ? null
            : (plan, along, length) =>
                  0.1 * _wave(plan.sway!, 1.3 + along * 0.035) + 0.16 * spring,
      );
    });
  }

  @override
  bool shouldRepaint(_SwayPainter old) =>
      old.moving != moving || !old.scene.sameAs(scene);
}

/// A cut-off length of vine on its way down.
class _Piece {
  const _Piece(
    this.strand,
    this.from,
    this.to,
    this.end, {
    required this.drift,
    required this.spin,
    required this.late,
    required this.flutter,
  });

  final PlantStrand strand;
  final double from;
  final double to;

  /// How long the strand was before the cut.
  final double end;

  /// Its speed as it comes away.
  final Offset drift;
  final double spin;

  /// Seconds before it lets go.
  final double late;

  /// Where it is in its swing from side to side as it lets go.
  final double flutter;
}

class _FallPainter extends CustomPainter {
  _FallPainter(this.scene, this.fall, this.pieces) : super(repaint: fall);

  final _Scene scene;
  final Animation<double> fall;
  final List<_Piece> pieces;

  static const length = Duration(milliseconds: 1900);

  /// Leaves are light: they reach this speed, and then the air holds them.
  static const double _speed = 165, _catch = 3.2;

  @override
  void paint(Canvas canvas, Size size) {
    final variety = scene.plant?.variety;
    if (variety == null) return;
    final fade = ((fall.value - 0.6) / 0.4).clamp(0.0, 1.0);
    paintDimmed(canvas, size, scene.night, () {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = Colors.black.withValues(alpha: 1 - fade),
      );
      for (final p in pieces) {
        final t = math.max(
          0.0,
          fall.value * length.inMilliseconds / 1000 - p.late,
        );
        final middle = p.strand.pointAt((p.from + p.to) / 2);
        // Slips from side to side as it comes down, tipping with each slip.
        final slowed = (1 - math.exp(-_catch * t)) / _catch;
        final grip = math.min(1.0, t * 2.5);
        final slip = 5.2 * t + p.flutter;
        final moved =
            middle +
            p.drift * slowed +
            Offset(
              9 * grip * (math.sin(slip) - math.sin(p.flutter)),
              _speed * (t - slowed) - 3 * grip * math.cos(2 * slip),
            );
        canvas.save();
        canvas.translate(moved.dx, moved.dy);
        canvas.rotate(p.spin * t + 0.45 * grip * math.cos(slip));
        canvas.translate(-middle.dx, -middle.dy);
        paintStem(
          canvas,
          p.strand,
          p.from,
          p.to,
          Paint()
            ..color = variety.stem
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
        for (final leaf in p.strand.leaves) {
          if (leaf.at < p.from || leaf.at >= p.to) continue;
          paintVineLeaf(canvas, leaf, p.end, variety, variety.stem);
        }
        canvas.restore();
      }
      canvas.restore();
    });
  }

  @override
  bool shouldRepaint(_FallPainter old) => old.pieces != pieces;
}

/// Finds the vase in a test.
const Key plantVaseKey = ValueKey('money-plant-vase');

/// The tap on the vase that trims the plant.
class PlantCareTarget extends StatelessWidget {
  const PlantCareTarget({
    super.key,
    required this.ground,
    required this.onTrim,
  });

  /// The height of the card's bottom strip.
  final double ground;

  /// Trims; true when something was cut.
  final bool Function() onTrim;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final foot = plantBowlFoot(box.biggest, ground);
      return Stack(
        children: [
          Positioned.fromRect(
            rect: Rect.fromLTRB(
              foot.dx - 46,
              foot.dy - 76,
              foot.dx + 40,
              foot.dy + 8,
            ),
            child: Semantics(
              button: true,
              label: 'Trim the money plant',
              child: GestureDetector(
                key: plantVaseKey,
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  // A tap on the bowl startles the fish.
                  FishCheer.react(FishReaction.startle);
                  if (onTrim()) HapticFeedback.lightImpact();
                },
              ),
            ),
          ),
        ],
      );
    },
  );
}

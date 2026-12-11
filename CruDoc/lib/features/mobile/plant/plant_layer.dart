import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_paint.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// How far a far vine sinks into the wall, so it reads as behind.
const double _distance = 0.14;

/// The money plant in its bowl, drawn over a whole card whose bottom strip
/// is [ground] tall. Without a [plant] yet, just the bowl of water.
///
/// Most of it is still and painted once; the fish and a few swaying vines
/// repaint on their own.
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
    with TickerProviderStateMixin {
  late final Ticker _ticker = createTicker(
    (time) => _seconds.value = time.inMicroseconds / 1e6,
  );
  final _seconds = ValueNotifier<double>(0);
  late final _fall =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1100),
      )..addStatusListener((status) {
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

  /// Motion stops on low-end phones and with reduced motion.
  void _sync() {
    _moving =
        !LowEndMode.enabled.value && !MediaQuery.disableAnimationsOf(context);
    final run = _moving && widget.plant != null;
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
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
      if (before.regrown[i] == after.regrown[i]) continue;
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
                (random.nextDouble() - 0.5) * 70,
                -45 * random.nextDouble(),
              ),
              spin: (random.nextDouble() - 0.5) * 4.5,
              late: random.nextDouble() * 0.16,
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
    _ticker.dispose();
    _fall.dispose();
    _seconds.dispose();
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
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: CustomPaint(painter: _BackPainter(scene))),
            if (plant != null && plant.fish)
              RepaintBoundary(
                child: CustomPaint(
                  painter: _FishPainter(
                    scene,
                    _seconds,
                    unwell: plant.overgrownAt(widget.now),
                    moving: _moving,
                  ),
                ),
              ),
            RepaintBoundary(child: CustomPaint(painter: _FrontPainter(scene))),
            RepaintBoundary(
              child: CustomPaint(
                painter: _SwayPainter(scene, _seconds, moving: _moving),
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
    paintDimmed(canvas, size, scene.night, () {
      scene.atBowl(
        canvas,
        // Held still, it is caught side on.
        () => paintGoldfish(
          canvas,
          moving ? seconds.value + 1.4 : 1.4,
          unwell: unwell,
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

/// The few vines that move, each at its own slow pace. The root stays put.
class _SwayPainter extends CustomPainter {
  _SwayPainter(this.scene, this.seconds, {required this.moving})
    : super(repaint: moving ? seconds : null);

  final _Scene scene;
  final ValueListenable<double> seconds;
  final bool moving;

  @override
  void paint(Canvas canvas, Size size) {
    paintDimmed(canvas, size, scene.night, () {
      scene.vines(
        canvas,
        (p) => p.sway != null,
        shift: !moving
            ? null
            : (plan, along, length) {
                final sway = plan.sway!;
                final free = length <= 0 ? 0.0 : along / length;
                final swing = math.sin(
                  2 * math.pi * seconds.value / sway.seconds + sway.phase,
                );
                // A long vine swings further than a shoot.
                final size = sway.reach * math.min(1, length / 90);
                return Offset(swing * size * free * free, 0);
              },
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
}

class _FallPainter extends CustomPainter {
  _FallPainter(this.scene, this.fall, this.pieces) : super(repaint: fall);

  final _Scene scene;
  final Animation<double> fall;
  final List<_Piece> pieces;

  static const double _gravity = 480;

  @override
  void paint(Canvas canvas, Size size) {
    final variety = scene.plant?.variety;
    if (variety == null) return;
    final fade = ((fall.value - 0.4) / 0.6).clamp(0.0, 1.0);
    paintDimmed(canvas, size, scene.night, () {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = Colors.black.withValues(alpha: 1 - fade),
      );
      for (final p in pieces) {
        final t = math.max(0.0, fall.value * 1.1 - p.late);
        final middle = p.strand.pointAt((p.from + p.to) / 2);
        final moved = middle + p.drift * t + Offset(0, 0.5 * _gravity * t * t);
        canvas.save();
        canvas.translate(moved.dx, moved.dy);
        canvas.rotate(p.spin * t);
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

/// The tap on the vase: trims the long vines, and says what kind of plant
/// it is. Laid over the card, it takes only the taps on the bowl.
class PlantCareTarget extends StatefulWidget {
  const PlantCareTarget({
    super.key,
    required this.plant,
    required this.ground,
    required this.onTrim,
  });

  final MoneyPlant plant;

  /// The height of the card's bottom strip.
  final double ground;

  /// Trims; true when something was cut.
  final bool Function() onTrim;

  @override
  State<PlantCareTarget> createState() => _PlantCareTargetState();
}

class _PlantCareTargetState extends State<PlantCareTarget> {
  Timer? _hide;
  bool _named = false;

  void _tap() {
    if (widget.onTrim()) HapticFeedback.lightImpact();
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _named = false);
    });
    setState(() => _named = true);
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final variety = widget.plant.variety;
    return LayoutBuilder(
      builder: (context, box) {
        final foot = plantBowlFoot(box.biggest, widget.ground);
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
                  onTap: _tap,
                ),
              ),
            ),
            // Beside the vase and above the cup, clear of the numbers.
            Positioned(
              left: foot.dx + 42,
              top: foot.dy - 50,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _named ? 1 : 0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: ExcludeSemantics(
                    excluding: !_named,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: c.surface,
                        shape: StadiumBorder(
                          side: BorderSide(color: c.cardBorder),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: CruSpace.s12,
                          vertical: CruSpace.s4,
                        ),
                        child: Text(
                          '${variety.label} · ${variety.rarity.label}',
                          style: CruType.micro.w600.tint(c.label),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

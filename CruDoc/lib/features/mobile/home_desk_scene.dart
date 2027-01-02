import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/hero_stat_card.dart';
import 'package:doctor_management_app/features/mobile/plant/ambient_clock.dart';
import 'package:doctor_management_app/features/mobile/plant/cat_cup.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_layer.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_paint.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vases.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';

/// The light the desk is in at a given moment. It moves through the day as
/// the real one does: night, dawn, sunrise, a white morning, a warming
/// afternoon, sunset and dusk, each blending into the next.
@immutable
class DeskLight {
  const DeskLight._(
    this.wallTop,
    this.wallBottom,
    this.desk,
    this.front,
    this.night,
  );

  final Color wallTop;
  final Color wallBottom;
  final Color desk;

  /// The desk's front edge.
  final Color front;

  /// 0 in daylight, 1 in the dead of night.
  final double night;

  factory DeskLight.at(DateTime t) {
    final hour = t.hour + t.minute / 60;
    var (from, before) = _day.first;
    for (final (to, after) in _day.skip(1)) {
      if (hour <= to) {
        final p = (hour - from) / (to - from);
        return DeskLight._(
          Color.lerp(before.wallTop, after.wallTop, p)!,
          Color.lerp(before.wallBottom, after.wallBottom, p)!,
          Color.lerp(before.desk, after.desk, p)!,
          Color.lerp(before.front, after.front, p)!,
          before.night + (after.night - before.night) * p,
        );
      }
      (from, before) = (to, after);
    }
    return before;
  }

  /// Whether text on it has to be light.
  bool get dark =>
      Color.lerp(wallTop, wallBottom, 0.5)!.computeLuminance() < 0.2;

  static const _midnight = DeskLight._(
    Color(0xFF0F121E),
    Color(0xFF1D2033),
    Color(0xFF2E2B39),
    Color(0xFF25222E),
    1,
  );
  static const _dawn = DeskLight._(
    Color(0xFF3F3D63),
    Color(0xFF8C6A82),
    Color(0xFF6A5266),
    Color(0xFF574357),
    0.6,
  );
  static const _sunrise = DeskLight._(
    Color(0xFFFCE7E4),
    Color(0xFFFFEBDB),
    Color(0xFFF6DED1),
    Color(0xFFEFD3C4),
    0,
  );
  static const _morning = DeskLight._(
    Color(0xFFFFFFFF),
    Color(0xFFFFFCF7),
    Color(0xFFF3EEE5),
    Color(0xFFE9E1D3),
    0,
  );
  static const _afternoon = DeskLight._(
    Color(0xFFFFFBF5),
    Color(0xFFFDF2E4),
    Color(0xFFF7E9D6),
    Color(0xFFF0DFC7),
    0,
  );
  static const _evening = DeskLight._(
    Color(0xFFFFF7ED),
    Color(0xFFFCEAD7),
    Color(0xFFF5E0C8),
    Color(0xFFEDD3B6),
    0,
  );
  static const _sunset = DeskLight._(
    Color(0xFFFCE3D6),
    Color(0xFFF8D2BA),
    Color(0xFFEBC4AA),
    Color(0xFFE1B49A),
    0.1,
  );
  static const _dusk = DeskLight._(
    Color(0xFF433B62),
    Color(0xFF855D79),
    Color(0xFF654A60),
    Color(0xFF523D52),
    0.65,
  );

  /// The hour at which each light is at its fullest.
  static const _day = [
    (0.0, _midnight),
    (5.0, _midnight),
    (5.75, _dawn),
    (6.5, _sunrise),
    (8.5, _morning),
    (11.5, _morning),
    (14.5, _afternoon),
    (17.25, _evening),
    (18.5, _sunset),
    (19.25, _dusk),
    (20.5, _midnight),
    (24.0, _midnight),
  ];

  @override
  bool operator ==(Object other) =>
      other is DeskLight &&
      other.wallTop == wallTop &&
      other.wallBottom == wallBottom &&
      other.desk == desk &&
      other.front == front &&
      other.night == night;

  @override
  int get hashCode => Object.hash(wallTop, wallBottom, desk, front, night);
}

/// Home's glance card sits on a doctor's desk: a money plant in a glass
/// bowl with a cup of chai against it, kept to the left so the rest stays
/// open. Drawn in code behind the numbers, so it is sharp at any size.
///
/// The plant grows over the days and, left alone, takes the whole card;
/// touching a leaf calls [onSnip] with its vine and how far along it (0 to 1)
/// to cut, which returns true if it cut anything. The fish and the cat answer
/// a touch too. The numbers lie over it all, so a tap on them is theirs.
HeroScene homeDeskScene(
  DeskLight light, {
  required DateTime now,
  MoneyPlant? plant,
  bool Function(int vine, double at)? onSnip,
}) {
  final shown = plant?.checkedAt(now);
  final overgrown = shown?.overgrownAt(now) ?? false;
  return HeroScene(
    ground: light.front,
    height: 72,
    backdrop: _DeskBackdrop(light: light),
    art: (strip) => _DeskThings(
      light: light,
      plant: shown,
      now: now,
      strip: strip,
      onSnip: onSnip,
    ),
    backing: HeroTextBacking(
      wall: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [light.wallTop, light.wallBottom],
      ),
      // Very faint; a little more with leaves right behind the numbers.
      strength: overgrown ? 0.75 : 0.45,
      solid: overgrown,
    ),
  );
}

/// The desk with the plant and the cup as they are now, on its own.
class DeskPlantPicture extends StatelessWidget {
  const DeskPlantPicture({super.key, required this.plant, required this.now});

  final MoneyPlant plant;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final light = DeskLight.at(now);
    return AspectRatio(
      aspectRatio: plantReferenceCard.aspectRatio,
      child: FittedBox(
        child: SizedBox.fromSize(
          size: plantReferenceCard,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                top: 0,
                right: 0,
                bottom: plantReferenceGround,
                child: _DeskBackdrop(light: light),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: plantReferenceGround,
                child: ColoredBox(color: light.front),
              ),
              _DeskThings(
                light: light,
                plant: plant,
                now: now,
                strip: plantReferenceGround,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the cup and its steam are, on a card whose bottom strip is
/// [strip] tall.
Offset _cupFoot(Size card, double strip, PlantVase vase) =>
    // A little nearer than the vase, so it overlaps its side.
    plantBowlFoot(card, strip) + Offset(vase.shape.widest + 11, 5);

class _DeskBackdrop extends StatefulWidget {
  const _DeskBackdrop({required this.light});

  final DeskLight light;

  @override
  State<_DeskBackdrop> createState() => _DeskBackdropState();
}

class _DeskBackdropState extends State<_DeskBackdrop>
    with SingleTickerProviderStateMixin {
  late final _fall = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );
  final _random = math.Random();
  Timer? _next;
  List<_Meteor> _meteors = const [];
  bool _moving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_DeskBackdrop old) {
    super.didUpdateWidget(old);
    if (old.light != widget.light) _sync();
  }

  /// Motion stops on low-end phones and with reduced motion.
  void _sync() {
    _moving =
        !LowEndMode.enabled.value && !MediaQuery.disableAnimationsOf(context);
    // Meteors only once it is properly dark.
    if (_moving && widget.light.night > 0.9) {
      // The first one comes soon after the card appears, so it gets seen.
      if (_next == null) _wait(Duration(seconds: 6 + _random.nextInt(15)));
    } else {
      _next?.cancel();
      _next = null;
      _fall.reset();
    }
  }

  void _wait(Duration time) {
    _next = Timer(time, () {
      if (!mounted) return;
      setState(() => _meteors = _shower());
      _fall.forward(from: 0);
      // Then every five to six minutes.
      _wait(Duration(seconds: 300 + _random.nextInt(61)));
    });
  }

  /// One meteor, sometimes two, never in the same place twice.
  List<_Meteor> _shower() {
    final leftward = _random.nextBool();
    _Meteor one(double delay) {
      final slope = 0.35 + _random.nextDouble() * 0.45;
      return _Meteor(
        start: Offset(
          leftward
              ? 0.4 + _random.nextDouble() * 0.55
              : 0.05 + _random.nextDouble() * 0.55,
          0.03 + _random.nextDouble() * 0.3,
        ),
        angle: leftward ? math.pi - slope : slope,
        travel: 90 + _random.nextDouble() * 80,
        tail: 28 + _random.nextDouble() * 26,
        delay: delay,
      );
    }

    return [
      one(0),
      if (_random.nextBool()) one(0.2 + _random.nextDouble() * 0.2),
    ];
  }

  @override
  void dispose() {
    _next?.cancel();
    _fall.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = widget.light;
    return ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: CustomPaint(painter: _SkyPainter(light))),
          if (light.night > 0.9)
            RepaintBoundary(
              child: CustomPaint(painter: _MeteorPainter(_fall, _meteors)),
            ),
          RepaintBoundary(child: CustomPaint(painter: _DeskPainter(light))),
        ],
      ),
    );
  }
}

/// The wall behind the desk; as it darkens, a few faint stars come out.
class _SkyPainter extends CustomPainter {
  const _SkyPainter(this.light);

  final DeskLight light;

  static const _stars = [
    (0.08, 0.30, 0.9),
    (0.22, 0.12, 0.7),
    (0.37, 0.34, 1.1),
    (0.44, 0.07, 0.7),
    (0.58, 0.22, 0.8),
    (0.67, 0.09, 1.0),
    (0.81, 0.40, 0.7),
    (0.93, 0.13, 0.9),
    (0.30, 0.55, 0.6),
    (0.72, 0.58, 0.6),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [light.wallTop, light.wallBottom],
        ).createShader(rect),
    );
    final out = ((light.night - 0.5) * 2).clamp(0.0, 1.0);
    if (out == 0) return;
    final star = Paint()..color = Colors.white.withValues(alpha: 0.5 * out);
    for (final (x, y, r) in _stars) {
      canvas.drawCircle(Offset(x * size.width, y * size.height), r, star);
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.light != light;
}

class _Meteor {
  const _Meteor({
    required this.start,
    required this.angle,
    required this.travel,
    required this.tail,
    required this.delay,
  });

  /// Where it appears, as fractions of the card.
  final Offset start;
  final double angle;
  final double travel;
  final double tail;

  /// When it sets off, as a fraction of the fall.
  final double delay;
}

class _MeteorPainter extends CustomPainter {
  _MeteorPainter(this.fall, this.meteors) : super(repaint: fall);

  final Animation<double> fall;
  final List<_Meteor> meteors;

  /// How much of the whole fall one meteor takes.
  static const _life = 0.55;

  @override
  void paint(Canvas canvas, Size size) {
    for (final m in meteors) {
      final p = (fall.value - m.delay) / _life;
      if (p <= 0 || p >= 1) continue;
      // Fades in, then out.
      final glow = math.sin(math.pi * p);
      final way = Offset.fromDirection(m.angle);
      final head =
          Offset(m.start.dx * size.width, m.start.dy * size.height) +
          way * (m.travel * p);
      final end = head - way * (m.tail * glow + 4);
      canvas.drawLine(
        end,
        head,
        Paint()
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            colors: [
              const Color(0x00FFFFFF),
              Colors.white.withValues(alpha: 0.8 * glow),
            ],
            transform: GradientRotation(m.angle),
          ).createShader(Rect.fromPoints(end, head)),
      );
      canvas.drawCircle(
        head,
        1.4,
        Paint()..color = Colors.white.withValues(alpha: glow),
      );
    }
  }

  @override
  bool shouldRepaint(_MeteorPainter old) => old.meteors != meteors;
}

/// What stands on the desk: the money plant, then the chai in front of it.
class _DeskThings extends StatefulWidget {
  const _DeskThings({
    required this.light,
    required this.plant,
    required this.now,
    required this.strip,
    this.onSnip,
  });

  final DeskLight light;
  final MoneyPlant? plant;
  final DateTime now;
  final double strip;

  /// Null for a picture that is only looked at.
  final bool Function(int vine, double at)? onSnip;

  @override
  State<_DeskThings> createState() => _DeskThingsState();
}

class _DeskThingsState extends State<_DeskThings>
    with SingleTickerProviderStateMixin {
  bool _moving = false;

  /// Runs while the cat enjoys being touched.
  late final _pet = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  void _touchCat() {
    HapticFeedback.selectionClick();
    if (_moving) _pet.forward(from: 0);
  }

  @override
  void dispose() {
    _pet.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _moving =
        !LowEndMode.enabled.value &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!_moving) _pet.reset();
  }

  @override
  Widget build(BuildContext context) {
    final light = widget.light;
    final vase = widget.plant?.vase ?? PlantVase.round;
    final cup = RepaintBoundary(
      child: CustomPaint(
        painter: _CupPainter(
          light.night,
          widget.strip,
          widget.plant == null ? CatCup.peach : CatCup.of(widget.plant!.seed),
          _pet,
          vase,
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        MoneyPlantArt(
          plant: widget.plant,
          now: widget.now,
          ground: widget.strip,
          night: light.night,
          wall: light.wallBottom,
          onSnip: widget.onSnip,
        ),
        // Only for fun, so a screen reader passes it by.
        if (widget.onSnip == null)
          cup
        else
          GestureDetector(
            excludeFromSemantics: true,
            onTap: _touchCat,
            child: cup,
          ),
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _SteamPainter(
                AmbientClock.instance,
                _pet,
                light.night,
                widget.strip,
                vase,
                moving: _moving,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Two wisps drifting up from the chai, and a puff when the cat is touched.
class _SteamPainter extends CustomPainter {
  _SteamPainter(
    this.seconds,
    this.pet,
    this.night,
    this.strip,
    this.vase, {
    required this.moving,
  }) : super(repaint: moving ? Listenable.merge([seconds, pet]) : null);

  final ValueListenable<double> seconds;
  final Animation<double> pet;
  final double night;
  final double strip;
  final PlantVase vase;
  final bool moving;

  @override
  void paint(Canvas canvas, Size size) {
    // The top of the cup.
    final from = _cupFoot(size, strip, vase) + const Offset(0, -28);
    final color = Color.lerp(
      const Color(0xFFDC9570),
      const Color(0xFFFFE6D6),
      night,
    )!;
    // One drift up every five seconds.
    final drift = moving ? seconds.value / 5 % 1 : 0.0;
    for (final (x, height, offset) in const [
      (-6.0, 26.0, 0.0),
      (5.0, 34.0, 0.45),
    ]) {
      final root = from + Offset(x, -3);
      final path = Path()..moveTo(root.dx, root.dy);
      for (var i = 1; i <= 16; i++) {
        final u = i / 16;
        // The wave travels upward and widens as it rises.
        final sway = math.sin(2 * math.pi * (u * 1.2 - drift + offset)) * 5 * u;
        path.lineTo(root.dx + sway, root.dy - height * u);
      }
      final breathe = 0.75 + 0.25 * math.sin(2 * math.pi * (drift + offset));
      final area = Rect.fromLTRB(
        root.dx - 6,
        root.dy - height,
        root.dx + 6,
        root.dy,
      );
      Paint wisp(Color c, double width, double alpha) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            c.withValues(alpha: alpha * breathe),
            c.withValues(alpha: 0),
          ],
        ).createShader(area);
      // A soft white body, which is what shows in front of the leaves, with
      // a warm thread in it to show against the wall. Two faint strokes
      // stand in for a blur, which would cost far more.
      final white = 0.95 - 0.5 * night;
      canvas.drawPath(path, wisp(Colors.white, 6.5, white * 0.35));
      canvas.drawPath(path, wisp(Colors.white, 4, white * 0.6));
      canvas.drawPath(path, wisp(color, 1.8, 0.7 - 0.25 * night));
    }
    if (pet.isAnimating) _puff(canvas, from, color, pet.value * 2.2);
  }

  /// A cloud of soft round puffs, swelling and thinning as they rise, [t]
  /// seconds after they set off.
  void _puff(Canvas canvas, Offset from, Color warm, double t) {
    for (final (x, rise, size, late) in const [
      (-5.0, 24.0, 6.0, 0.10),
      (4.0, 30.0, 7.0, 0.18),
      (-1.0, 38.0, 8.0, 0.32),
      (6.5, 20.0, 5.0, 0.42),
      (-6.0, 34.0, 6.5, 0.55),
    ]) {
      final p = (t - late) / 1.5;
      if (p <= 0 || p >= 1) continue;
      final out = 1 - (1 - p) * (1 - p);
      final at =
          from +
          Offset(
            x * (0.5 + 0.9 * out) + 2 * math.sin(p * 5 + x),
            -3 - rise * out,
          );
      final r = size * (0.35 + 0.65 * out);
      final fade = math.min(1.0, p * 6) * (1 - p) * (1 - p);
      // Warm at the edge to show on the wall, white in the middle.
      canvas.drawCircle(
        at,
        r,
        Paint()..color = warm.withValues(alpha: 0.42 * fade),
      );
      canvas.drawCircle(
        at,
        r * 0.78,
        Paint()
          ..color = Colors.white.withValues(alpha: (0.75 - 0.4 * night) * fade),
      );
    }
  }

  @override
  bool shouldRepaint(_SteamPainter old) =>
      old.night != night ||
      old.strip != strip ||
      old.vase != vase ||
      old.moving != moving;
}

/// The top of the desk, along the bottom of the wall.
class _DeskPainter extends CustomPainter {
  const _DeskPainter(this.light);

  final DeskLight light;

  /// How much of the desk's top shows below the wall.
  static const double _depth = 26;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Rect.fromLTRB(0, size.height - _depth, size.width, size.height),
      Paint()..color = light.desk,
    );
  }

  @override
  bool shouldRepaint(_DeskPainter old) => old.light != light;
}

/// The cup of chai, which is a cat.
class _CupPainter extends CustomPainter {
  _CupPainter(this.night, this.strip, this.cat, this.pet, this.vase)
    : super(repaint: pet);

  final double night;
  final double strip;
  final CatCup cat;
  final PlantVase vase;

  /// Runs while the cat is being touched: its ears twitch, one and then the
  /// other, and it shuts its eyes a while, and winks them open.
  final Animation<double> pet;

  static double _smooth(double x) {
    final c = x.clamp(0.0, 1.0).toDouble();
    return c * c * (3 - 2 * c);
  }

  static double _blink(double t) => math.max(
    _smooth(t / 0.12) * (1 - _smooth((t - 1.15) / 0.14)),
    _smooth((t - 1.5) / 0.08) * (1 - _smooth((t - 1.62) / 0.1)),
  );

  /// A quick shiver that dies away, from [at].
  static double _twitch(double t, double at) {
    final e = t - at;
    return e <= 0 ? 0 : 0.42 * math.sin(26 * e) * math.exp(-6 * e);
  }

  /// The foot of the cup when it was last drawn.
  Offset? _foot;

  /// Only the cup itself takes a touch, not the rest of the card.
  @override
  bool hitTest(Offset position) {
    final foot = _foot;
    return foot != null &&
        Rect.fromLTRB(
          foot.dx - 21,
          foot.dy - 40,
          foot.dx + 29,
          foot.dy + 4,
        ).contains(position);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final foot = _foot = _cupFoot(size, strip, vase);
    final cupArea = Rect.fromLTRB(
      foot.dx - 28,
      foot.dy - 42,
      foot.dx + 32,
      foot.dy + 8,
    );
    paintDimmed(canvas, size, night, area: cupArea, () {
      canvas.save();
      canvas.translate(foot.dx, foot.dy);
      canvas.scale(1.2);
      final t = pet.isAnimating ? pet.value * 2.2 : 0.0;
      paintCatCup(
        canvas,
        cat,
        blink: _blink(t),
        ears: (_twitch(t, 0.02) + _twitch(t, 0.9), _twitch(t, 0.2)),
      );
      canvas.restore();
    });
  }

  @override
  bool shouldRepaint(_CupPainter old) =>
      old.night != night ||
      old.strip != strip ||
      old.cat != cat ||
      old.vase != vase;
}

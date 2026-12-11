import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/still_layer.dart';

/// One smaller number beside the hero ("Waiting 2").
class HeroStat {
  const HeroStat(this.label, this.value, {this.color, this.detail, this.onTap});
  final String label;
  final String value;

  /// Tints the value (amber for waiting, green for money in).
  final Color? color;

  /// Quiet note after the value ("~12m").
  final String? detail;
  final VoidCallback? onTap;
}

/// A part of the tick bar: [count] ticks' worth in [color].
class HeroBarPart {
  const HeroBarPart(this.count, this.color);
  final num count;
  final Color color;
}

/// A picture the card sits in: [backdrop] fills the card behind the
/// numbers and [height] below them; the bar rests on a strip of [ground].
class HeroScene {
  const HeroScene({
    required this.backdrop,
    required this.ground,
    required this.height,
    this.art,
    this.overlay,
    this.backing,
  });
  final Widget backdrop;
  final Color ground;
  final double height;

  /// Drawn over the whole card, strip included, behind the numbers and the
  /// bar. Given the strip's height.
  final Widget Function(double strip)? art;

  /// Laid over everything, for parts of the picture that can be tapped.
  /// Given the strip's height.
  final Widget Function(double strip)? overlay;

  /// Keeps the numbers readable when the picture runs behind them.
  final HeroTextBacking? backing;
}

/// What goes between each piece of the card's text and the picture: the
/// picture sinks into the wall just around the letters.
class HeroTextBacking {
  const HeroTextBacking({
    required this.wall,
    this.strength = 0.6,
    this.solid = false,
  });

  /// The wall's own colours, top to bottom of the part above the strip, so
  /// nothing shows where there is only wall behind the text.
  final Gradient wall;

  /// How far what is behind sinks into the wall, 0 to 1.
  final double strength;

  /// Writes everything in the strongest colour, giving up the greys and
  /// tints that get lost against a busy picture.
  final bool solid;
}

/// A glance card with one big number and the rest small beside it, plus
/// an optional bar showing how the hero number splits up: thin ticks, or
/// one block for each thing counted ([blocks]).
class HeroStatCard extends StatelessWidget {
  const HeroStatCard({
    super.key,
    required this.label,
    required this.value,
    this.suffix,
    this.caption,
    this.stats = const [],
    this.bar,
    this.barTotal,
    this.onTap,
    this.semanticLabel,
    this.minHeight,
    this.blocks = false,
    this.scene,
  });

  /// Draws the bar as one block per unit of [barTotal].
  final bool blocks;
  final HeroScene? scene;

  /// Makes the numbers' area (above the tick bar) at least this tall; the
  /// hero and the stats spread out to fill it, text keeps its size.
  final double? minHeight;

  final String label;
  final String value;

  /// Quieter text after the value ("/12").
  final String? suffix;
  final String? caption;
  final List<HeroStat> stats;

  /// Filled parts of the bar; the rest of [barTotal] stays faint.
  final List<HeroBarPart>? bar;
  final num? barTotal;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final shape = cruShape(
      CruRadius.card,
      side: BorderSide(color: c.cardBorder),
    );
    final scene = this.scene;
    final numbers = LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 560;
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight ?? 0),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: wide ? 3 : 5, child: _hero(context)),
                if (stats.isNotEmpty) ...[
                  const SizedBox(width: CruSpace.s16),
                  // A line would cut across the picture.
                  Container(
                    width: 1,
                    color: scene == null ? c.separator : null,
                  ),
                  const SizedBox(width: CruSpace.s16),
                  Expanded(
                    flex: wide ? 4 : 5,
                    child: wide ? _statsRow(context) : _statsColumn(context),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    final progress = bar == null ? null : _bar(context);
    final Widget card;
    if (scene == null) {
      card = DecoratedBox(
        decoration: ShapeDecoration(color: c.surface, shape: shape),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s20,
            vertical: CruSpace.s18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              numbers,
              if (progress != null) ...[
                const SizedBox(height: CruSpace.s16),
                progress,
              ],
            ],
          ),
        ),
      );
    } else {
      // The picture runs edge to edge, so only the numbers and the bar are
      // padded; the border goes on top of it.
      final picture = scene;
      final strip =
          CruSpace.s12 + (progress == null ? 0 : _barHeight) + CruSpace.s16;
      final around = EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s18,
        CruSpace.s20,
        picture.height,
      );
      final backing = picture.backing;
      card = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(shape: shape),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                right: 0,
                bottom: strip,
                child: picture.backdrop,
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: strip,
                child: ColoredBox(color: picture.ground),
              ),
              if (picture.art != null)
                Positioned.fill(
                  child: IgnorePointer(child: picture.art!(strip)),
                ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: around,
                    child: backing == null
                        ? numbers
                        : _BackedText(
                            backing: backing,
                            around: around,
                            child: numbers,
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      CruSpace.s20,
                      CruSpace.s12,
                      CruSpace.s20,
                      CruSpace.s16,
                    ),
                    // Its shadows are soft blurs, and the picture around
                    // it moves.
                    child: progress == null
                        ? null
                        : StillLayer(child: progress),
                  ),
                ],
              ),
              if (picture.overlay != null)
                Positioned.fill(child: picture.overlay!(strip)),
            ],
          ),
        ),
      );
    }
    return Semantics(
      container: true,
      label: semanticLabel,
      child: onTap == null
          ? card
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: card,
            ),
    );
  }

  double get _barHeight => blocks ? 18 : 26;

  bool get _solid => scene?.backing?.solid ?? false;

  Widget _bar(BuildContext context) {
    final label = context.cru.label;
    final empty = label.withValues(alpha: 0.12);
    return SizedBox(
      height: _barHeight,
      child: CustomPaint(
        painter: blocks
            ? _BlockBarPainter(
                parts: bar!,
                total: barTotal ?? 0,
                empty: empty,
                // A dark card needs a deeper shadow to show.
                hollow: Colors.black.withValues(
                  alpha: label.computeLuminance() > 0.5 ? 0.22 : 0.08,
                ),
              )
            : _TickBarPainter(parts: bar!, total: barTotal ?? 0, empty: empty),
      ),
    );
  }

  Widget _hero(BuildContext context) {
    final c = context.cru;
    final quiet = _solid ? c.label : c.label2;
    // With a picture to stand against, the number is the headline, so it
    // is set larger.
    final big = scene != null;
    final number = big
        ? CruType.hero.copyWith(
            fontSize: CruType.hero.fontSize! * 1.35,
            letterSpacing: -3,
          )
        : CruType.hero;
    final rest = big ? CruType.title : CruType.title2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      // With a picture and no caption, the number stays up by its label
      // and leaves the picture room.
      mainAxisAlignment: scene != null && caption == null
          ? MainAxisAlignment.start
          : MainAxisAlignment.spaceBetween,
      children: [
        // Over a picture, the label sits on the stats' first line.
        if (big) const SizedBox(height: CruSpace.s16),
        Text(
          label.toUpperCase(),
          style: (big ? CruType.subhead : CruType.micro).w600
              .tint(quiet)
              .copyWith(letterSpacing: 0.8),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: CruSpace.s6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: value, style: number.tint(c.label)),
                if (suffix != null)
                  TextSpan(
                    text: suffix,
                    // Darker over a picture, where faint text gets lost.
                    style: rest.w500.tabular.tint(big ? quiet : c.label3),
                  ),
              ],
            ),
            maxLines: 1,
          ),
        ),
        if (caption != null) ...[
          const SizedBox(height: CruSpace.s6),
          Text(
            caption!,
            style: CruType.caption.tabular.tint(quiet),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }

  /// Phone: label left, value right, one row each.
  Widget _statsColumn(BuildContext context) {
    final c = context.cru;
    final quiet = _solid ? c.label : c.label2;
    final faint = _solid ? c.label : c.label3;
    // With a picture, the rows sit one top margin down, and the label
    // drops to the same line (see _hero).
    final pictured = scene != null;
    return Column(
      mainAxisAlignment: pictured
          ? MainAxisAlignment.start
          : MainAxisAlignment.spaceEvenly,
      children: [
        for (final s in stats)
          _tap(
            s,
            Padding(
              padding: pictured
                  ? const EdgeInsets.only(top: CruSpace.s16)
                  : const EdgeInsets.symmetric(vertical: CruSpace.s4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: Text(
                      s.label,
                      style: CruType.caption.tint(quiet),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (s.detail != null) ...[
                    Text(s.detail!, style: CruType.micro.tabular.tint(faint)),
                    const SizedBox(width: CruSpace.s6),
                  ],
                  Text(
                    s.value,
                    style: CruType.title2.tabular.tint(
                      _solid ? c.label : s.color ?? c.label,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Wide: value over label, side by side.
  Widget _statsRow(BuildContext context) {
    final c = context.cru;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final s in stats)
          Expanded(
            child: _tap(
              s,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: s.value,
                          style: CruType.title.tabular.tint(s.color ?? c.label),
                        ),
                        if (s.detail != null)
                          TextSpan(
                            text: '  ${s.detail}',
                            style: CruType.micro.tabular.tint(c.label3),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: CruSpace.s2),
                  Text(
                    s.label,
                    style: CruType.caption.tint(c.label2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _tap(HeroStat s, Widget child) => s.onTap == null
      ? child
      : GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: s.onTap,
          child: child,
        );
}

/// The numbers over a picture. Just around each run of text the picture
/// sinks into the wall, feathering out like a drop shadow in the wall's own
/// colour. It follows the letters, so each number and label gets its own.
class _BackedText extends SingleChildRenderObjectWidget {
  const _BackedText({
    required this.backing,
    required this.around,
    required super.child,
  });

  final HeroTextBacking backing;

  /// From the text's box out to the edges of the wall.
  final EdgeInsets around;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBackedText(backing, around);

  @override
  void updateRenderObject(BuildContext context, _RenderBackedText object) {
    object
      ..around = around
      ..backing = backing;
  }
}

class _RenderBackedText extends RenderProxyBox {
  _RenderBackedText(this._backing, this._around);

  HeroTextBacking _backing;
  set backing(HeroTextBacking value) {
    _backing = value;
    markNeedsPaint();
  }

  EdgeInsets _around;
  set around(EdgeInsets value) {
    if (value == _around) return;
    _around = value;
    markNeedsPaint();
  }

  /// The glow, kept as an image: blurring it afresh on every frame is far
  /// too much work for something that only changes with the text.
  ui.Image? _glow;

  /// How far the glow reaches past the text's box.
  static const double _reach = 32;

  @override
  void markNeedsPaint() {
    _glow?.dispose();
    _glow = null;
    super.markNeedsPaint();
  }

  /// Where every run of text under here sits.
  List<Rect> _text() {
    final found = <Rect>[];
    void look(RenderObject object) {
      if (object is RenderParagraph) {
        final place = object.getTransformTo(this);
        final all = TextSelection(
          baseOffset: 0,
          extentOffset: object.text.toPlainText().length,
        );
        for (final box in object.getBoxesForSelection(all)) {
          // The letters, without the room a line leaves above and below.
          final line = box.toRect();
          found.add(
            MatrixUtils.transformRect(
              place,
              Rect.fromLTRB(
                line.left,
                line.top + line.height * 0.18,
                line.right,
                line.bottom - line.height * 0.24,
              ),
            ),
          );
        }
      }
      object.visitChildren(look);
    }

    visitChildren(look);
    return found;
  }

  static Path _hug(List<Rect> text, double spread) {
    final path = Path();
    for (final r in text) {
      final wide = r.inflate(spread);
      path.addRRect(
        RRect.fromRectAndRadius(
          wide,
          Radius.circular(math.min(16, wide.height / 2)),
        ),
      );
    }
    return path;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    final glow = _glow ??= _drawGlow();
    if (glow != null) {
      context.canvas.drawImageRect(
        glow,
        Offset.zero & (size + const Offset(_reach * 2, _reach * 2)),
        (offset & size).inflate(_reach),
        Paint()..filterQuality = FilterQuality.low,
      );
    }
    context.paintChild(child, offset);
  }

  /// A gradient of wall colour round each run of text: fullest behind the
  /// letters and fading out to nothing, so it has no edge. One pixel to a
  /// point is plenty for something this soft.
  ui.Image? _drawGlow() {
    final text = _text();
    if (_backing.strength <= 0 || text.isEmpty) return null;
    final area = (Offset.zero & size).inflate(_reach);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.translate(_reach, _reach);
    canvas.saveLayer(
      area,
      Paint()
        ..color = Colors.black.withValues(alpha: _backing.strength)
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: 8,
          sigmaY: 8,
          tileMode: TileMode.decal,
        ),
    );
    canvas.drawPath(
      _hug(text, 4),
      Paint()
        ..shader = _backing.wall.createShader(
          _around.inflateRect(Offset.zero & size),
        ),
    );
    canvas.restore();
    final picture = recorder.endRecording();
    final image = picture.toImageSync(area.width.ceil(), area.height.ceil());
    picture.dispose();
    return image;
  }

  @override
  void dispose() {
    _glow?.dispose();
    _glow = null;
    super.dispose();
  }
}

/// Thin vertical ticks across the width, like a barcode: the first ones
/// coloured by part, the rest faint.
class _TickBarPainter extends CustomPainter {
  _TickBarPainter({
    required this.parts,
    required this.total,
    required this.empty,
  });

  final List<HeroBarPart> parts;
  final num total;
  final Color empty;

  static const double _tick = 2.5;
  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final n = ((size.width + _gap) / (_tick + _gap)).floor();
    if (n <= 0) return;
    final step = n > 1 ? (size.width - _tick) / (n - 1) : 0.0;
    final filledTotal = parts.fold<num>(0, (a, p) => a + p.count);
    final denom = math.max(total, filledTotal).toDouble();

    // How many ticks each part gets; at least one when it has any.
    final counts = <int>[];
    for (final p in parts) {
      if (denom <= 0 || p.count <= 0) {
        counts.add(0);
      } else {
        counts.add(math.max(1, (p.count / denom * n).round()));
      }
    }

    final paint = Paint()
      ..strokeWidth = _tick
      ..strokeCap = StrokeCap.round;
    var i = 0;
    for (var k = 0; k < parts.length; k++) {
      paint.color = parts[k].color;
      for (var j = 0; j < counts[k] && i < n; j++, i++) {
        _line(canvas, size, i * step, paint, full: true);
      }
    }
    paint.color = empty;
    for (; i < n; i++) {
      _line(canvas, size, i * step, paint, full: false);
    }
  }

  void _line(
    Canvas canvas,
    Size size,
    double x0,
    Paint p, {
    required bool full,
  }) {
    final x = x0 + _tick / 2;
    final inset = full ? _tick / 2 : size.height * 0.22;
    canvas.drawLine(Offset(x, inset), Offset(x, size.height - inset), p);
  }

  @override
  bool shouldRepaint(_TickBarPainter old) =>
      old.total != total || old.empty != empty || old.parts != parts;
}

/// One block for each unit of [total], coloured by part in order; the rest
/// stay faint. Blocks get thinner as the total grows.
class _BlockBarPainter extends CustomPainter {
  _BlockBarPainter({
    required this.parts,
    required this.total,
    required this.empty,
    required this.hollow,
  });

  final List<HeroBarPart> parts;
  final num total;
  final Color empty;

  /// The shadow inside an empty block, so it reads as a slot still to be
  /// filled on any background.
  final Color hollow;

  @override
  void paint(Canvas canvas, Size size) {
    final filled = parts.fold<int>(0, (a, p) => a + p.count.round());
    final n = math.max(total.round(), filled);
    if (n <= 0) return;
    // Past this many, gaps would eat the blocks.
    final gap = n > 40 ? 1.0 : (n > 20 ? 2.5 : 4.0);
    final width = math.max(0.5, (size.width - gap * (n - 1)) / n);
    final step = n > 1 ? (size.width - width) / (n - 1) : 0.0;
    final radius = Radius.circular(math.min(6, width / 2));
    final colors = [
      for (final p in parts)
        for (var j = 0; j < p.count.round(); j++) p.color,
    ];
    final paint = Paint();
    final shadow = Paint()
      ..color = hollow
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    for (var i = 0; i < n; i++) {
      final isEmpty = i >= colors.length;
      paint.color = isEmpty ? empty : colors[i];
      final block = RRect.fromRectAndRadius(
        Rect.fromLTWH(i * step, 0, width, size.height),
        radius,
      );
      canvas.drawRRect(block, paint);
      if (!isEmpty) continue;
      // Everything around a slightly lowered copy of the block, seen only
      // inside it: a shadow under its top edge and down its sides.
      canvas.save();
      canvas.clipRRect(block);
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(block.outerRect.inflate(8))
          ..addRRect(block.shift(const Offset(0, 1.5))),
        shadow,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BlockBarPainter old) =>
      old.total != total ||
      old.empty != empty ||
      old.hollow != hollow ||
      old.parts != parts;
}

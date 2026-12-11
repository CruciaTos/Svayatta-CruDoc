import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/mobile/home_desk_scene.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/plant/cat_cup.dart';
import 'package:doctor_management_app/features/mobile/plant/gold_shine.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_varieties.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Everything a bowl plant can come with, and how likely each one is. The
/// user's own plant, fish, cup and bed are marked "Yours".
class PlantCollectionPage extends StatelessWidget {
  const PlantCollectionPage({super.key, required this.plant});

  final MoneyPlant plant;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final now = DateTime.now();
    final mySeed = plant.seed;
    final myFish = plant.fish ? FishLook.of(mySeed) : null;
    final myCup = CatCup.of(mySeed);
    final myBed = PlantBed.of(mySeed);

    final plants = [
      for (final v in PlantVariety.values)
        _Tile(
          mine: v == plant.variety,
          art: RepaintBoundary(
            child: DeskPlantPicture(
              plant: MoneyPlant(
                seed: mySeed,
                variety: v,
                born: now.subtract(plantStage * 60),
              ),
              now: now,
            ),
          ),
          name: v.label,
          detail:
              '${v.rarity.label} · ${v.weight.toStringAsFixed(v.weight % 1 == 0 ? 0 : 1)}%',
        ),
    ];
    final fish = [
      for (final look in FishLook.all)
        _Tile(
          mine: look == myFish,
          gold: look.kind == FishKind.golden,
          art: _Art(
            frame: const Rect.fromLTRB(-17, -14, 17, 14),
            draw: (canvas) =>
                paintFishShape(canvas, look, seconds: 1, unwell: false),
          ),
          name: look.label,
          detail:
              '1 in ${(2000 * FishLook.countOf(look.kind) / look.kind.weight).round()}',
        ),
    ];
    final cups = [
      for (final cup in CatCup.all)
        _Tile(
          mine: cup.name == myCup.name,
          art: _Art(
            frame: const Rect.fromLTRB(-20, -31, 24, 5),
            draw: (canvas) => paintCatCup(canvas, cup),
          ),
          name: '${cup.name} cat',
          detail: '1 in ${CatCup.all.length}',
        ),
    ];
    final beds = [
      for (final bed in PlantBed.values)
        _Tile(
          mine: bed == myBed,
          art: _Art(
            frame: const Rect.fromLTRB(-36, -16, 36, 4),
            backdrop: const Color(0xFFCDEBF1),
            draw: (canvas) => paintBed(canvas, bed),
          ),
          name: bed.label,
          detail: '1 in ${PlantBed.values.length}',
        ),
    ];

    return SingleChildScrollView(
      padding: CruSpace.mainPaddingPhone,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Every kind',
              style: CruType.largeTitle.copyWith(fontSize: 28).tint(c.label),
            ),
          ),
          const SizedBox(height: CruSpace.s16),
          _Section(
            title: 'Plants',
            tiles: plants,
            artHeight: (w) => w / plantReferenceCard.aspectRatio,
          ),
          _Section(title: 'Fish', tiles: fish),
          _Section(title: 'Cups', tiles: cups),
          _Section(title: 'Bowl beds', tiles: beds),
          const SizedBox(height: CruSpace.s8),
        ],
      ),
    );
  }
}

/// One kind of thing: a single variant big in the middle, the rest a
/// sideways swipe away. Opens on the user's own.
class _Section extends StatefulWidget {
  const _Section({required this.title, required this.tiles, this.artHeight});

  final String title;
  final List<_Tile> tiles;

  /// The art's height for a given art width; fixed when null.
  final double Function(double width)? artHeight;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  static const _fraction = 0.84;
  // Name, detail and the "Yours" pill, kept the same on every page so the
  // row doesn't jump while swiping.
  static const _textHeight = 76.0;

  late final int _start = math.max(0, widget.tiles.indexWhere((t) => t.mine));
  late final PageController _pages = PageController(
    viewportFraction: _fraction,
    initialPage: _start,
  );
  late int _page = _start;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s16),
      child: MobileRowGroup(
        title: widget.title,
        indent: CruSpace.s16,
        header: LayoutBuilder(
          builder: (context, box) {
            final artWidth =
                box.maxWidth * _fraction - CruSpace.s8 * 2 - CruSpace.s16;
            final art = widget.artHeight?.call(artWidth) ?? 140.0;
            return Column(
              children: [
                SizedBox(
                  height: art + CruSpace.s16 + CruSpace.s8 + _textHeight,
                  child: PageView.builder(
                    controller: _pages,
                    itemCount: widget.tiles.length,
                    onPageChanged: (i) => setState(() => _page = i),
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s4,
                      ),
                      child: widget.tiles[i].sized(art),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: CruSpace.s12),
                  child: Text(
                    '${_page + 1} of ${widget.tiles.length}',
                    style: MobileType.caption
                        .copyWith(fontFeatures: CruType.tabular)
                        .tint(c.label3),
                  ),
                ),
              ],
            );
          },
        ),
        children: const [],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.art,
    required this.name,
    required this.detail,
    required this.mine,
    this.gold = false,
    this.artHeight = 140,
  });

  /// The same tile with its art [height] tall.
  _Tile sized(double height) => _Tile(
    art: art,
    name: name,
    detail: detail,
    mine: mine,
    gold: gold,
    artHeight: height,
  );

  final double artHeight;
  final Widget art;
  final String name;
  final String detail;
  final bool mine;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final nameStyle = MobileType.row.copyWith(fontWeight: FontWeight.w600);
    final name = Text(
      this.name,
      style: nameStyle.tint(c.label),
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: BoxDecoration(
            color: c.inset,
            borderRadius: BorderRadius.circular(CruRadius.control),
          ),
          padding: const EdgeInsets.all(CruSpace.s8),
          child: SizedBox(
            height: artHeight,
            width: double.infinity,
            child: Center(child: art),
          ),
        ),
        const SizedBox(height: CruSpace.s8),
        gold ? GoldShine(child: name) : name,
        const SizedBox(height: CruSpace.s2),
        Text(
          detail,
          style: MobileType.caption
              .copyWith(fontFeatures: CruType.tabular)
              .tint(c.label3),
          textAlign: TextAlign.center,
        ),
        if (mine) ...[
          const SizedBox(height: CruSpace.s4),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: CruSpace.s8,
              vertical: CruSpace.s2,
            ),
            decoration: BoxDecoration(
              color: c.greenTint,
              borderRadius: BorderRadius.circular(CruSpace.s32),
            ),
            child: Text(
              'Yours',
              style: MobileType.caption
                  .copyWith(fontWeight: FontWeight.w600)
                  .tint(c.greenText),
            ),
          ),
        ],
      ],
    );
  }
}

/// A painter's drawing, scaled to fit [frame] in a fixed-height box.
class _Art extends StatelessWidget {
  const _Art({required this.frame, required this.draw, this.backdrop});

  final Rect frame;
  final void Function(Canvas canvas) draw;

  /// Behind the drawing, for art that expects the bowl's water.
  final Color? backdrop;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.expand(
      child: CustomPaint(painter: _ArtPainter(frame, draw, backdrop)),
    ),
  );
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.frame, this.draw, this.backdrop);

  final Rect frame;
  final void Function(Canvas canvas) draw;
  final Color? backdrop;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(
      size.width / frame.width,
      size.height / frame.height,
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-frame.center.dx, -frame.center.dy);
    if (backdrop != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(frame, const Radius.circular(6)),
        Paint()..color = backdrop!,
      );
      canvas.clipRRect(
        RRect.fromRectAndRadius(frame, const Radius.circular(6)),
      );
    }
    draw(canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArtPainter old) => false;
}

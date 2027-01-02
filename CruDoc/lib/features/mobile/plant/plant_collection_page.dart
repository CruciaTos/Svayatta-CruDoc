import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/mobile/home_desk_scene.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/plant/cat_cup.dart';
import 'package:doctor_management_app/features/mobile/plant/gold_shine.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_beds.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_fish.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_paint.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_varieties.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vases.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A chance in percent, short: whole numbers plain, else two decimals (two
/// significant ones below 1, so it never reads "0%").
String _percent(double p) {
  final decimals = p >= 1 ? 2 : 1 - (math.log(p) / math.ln10).floor();
  var text = p.toStringAsFixed(decimals);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  }
  return '$text%';
}

/// Everything a bowl plant can come with, and how likely each one is. The
/// user's own plant, fish, cup and bed are marked "Yours". The vase is theirs
/// to choose.
class PlantCollectionPage extends ConsumerWidget {
  const PlantCollectionPage({super.key, required this.plant});

  final MoneyPlant plant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plant = ref.watch(moneyPlantProvider).value ?? this.plant;
    final c = context.cru;
    final now = DateTime.now();
    final mySeed = plant.seed;
    final myFish = plant.fish ? FishLook.of(mySeed) : null;
    final myCup = CatCup.of(mySeed);
    final myBed = PlantBed.of(mySeed);

    final vases = [
      for (final vase in PlantVase.values)
        _Tile(
          mine: vase == plant.vase,
          art: _Art(
            // The same for each, so that a big one looks big.
            frame: const Rect.fromLTRB(-52, -106, 52, 6),
            draw: (canvas) {
              paintBowlBack(canvas, vase, 40, myBed);
              paintBowlFront(canvas, vase, plant.variety.stem, 40);
              paintCrown(canvas, vase, plant.variety, 40);
            },
          ),
          name: vase.label,
          detail: vase == plant.vase ? 'On your desk' : 'Tap to use',
          onTap: vase == plant.vase
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  ref.read(moneyPlantProvider.notifier).choose(vase);
                },
        ),
    ];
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
                vase: plant.vase,
              ),
              now: now,
            ),
          ),
          name: v.label,
          detail: _percent(v.weight.toDouble()),
        ),
    ];
    final fish = [
      for (final look in FishLook.all)
        _Tile(
          mine: look == myFish,
          gold: look.kind == FishKind.golden,
          art: _Art(
            frame: const Rect.fromLTRB(-19.5, -15, 13.5, 15),
            draw: (canvas) => paintFishShape(
              canvas,
              look,
              seconds: 1,
              unwell: false,
              beat: 0,
              cycle: 0,
            ),
          ),
          name: look.label,
          detail: _percent(
            100 * look.kind.weight / (2000 * FishLook.countOf(look.kind)),
          ),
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
          detail: _percent(100 / CatCup.all.length),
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
          detail: _percent(100 / PlantBed.values.length),
        ),
    ];

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        CruSpace.s8,
        CruSpace.s8,
        CruSpace.s8,
        MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: CruSpace.s8),
            child: Semantics(
              header: true,
              child: Text(
                'Every kind',
                style: CruType.largeTitle.copyWith(fontSize: 28).tint(c.label),
              ),
            ),
          ),
          const SizedBox(height: CruSpace.s8),
          _Section(title: 'Vases', tiles: vases),
          _Section(
            title: 'Plants',
            tiles: plants,
            artHeight: (w) => w / plantReferenceCard.aspectRatio,
          ),
          _Section(title: 'Fish', tiles: fish),
          _Section(title: 'Cups', tiles: cups),
          _Section(title: 'Bowl beds', tiles: beds),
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
  static const _fraction = 0.88;

  late final int _start = math.max(0, widget.tiles.indexWhere((t) => t.mine));
  late final PageController _pages = PageController(
    viewportFraction: _fraction,
    initialPage: _start,
  );

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Name, detail and the "Yours" pill, kept the same on every page so the
    // row doesn't jump while swiping.
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle s) => scaler.scale(s.fontSize!) * s.height!;
    final textHeight =
        line(MobileType.row) +
        line(MobileType.caption) * 2 +
        CruSpace.s2 + // between name and detail
        CruSpace.s4 + // above the pill
        CruSpace.s4 + // inside the pill
        CruSpace.s2; // rounding room
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s8),
      child: MobileCard(
        padding: const EdgeInsets.all(CruSpace.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: MobileType.groupLabel.tint(c.label)),
            const SizedBox(height: CruSpace.s8),
            LayoutBuilder(
              builder: (context, box) {
                // The page less the tile's side gap and the art's padding.
                final artWidth =
                    box.maxWidth * _fraction -
                    CruSpace.s4 * 2 -
                    CruSpace.s8 * 2;
                final art = widget.artHeight?.call(artWidth) ?? 140.0;
                return SizedBox(
                  height: art + CruSpace.s8 * 2 + CruSpace.s8 + textHeight,
                  child: PageView.builder(
                    controller: _pages,
                    itemCount: widget.tiles.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s4,
                      ),
                      child: widget.tiles[i].sized(art),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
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
    this.onTap,
    this.gold = false,
    this.artHeight = 140,
  });

  /// The same tile with its art [height] tall.
  _Tile sized(double height) => _Tile(
    art: art,
    name: name,
    detail: detail,
    mine: mine,
    onTap: onTap,
    gold: gold,
    artHeight: height,
  );

  final double artHeight;
  final Widget art;
  final String name;
  final String detail;
  final bool mine;

  /// Makes it theirs, where they have the choice.
  final VoidCallback? onTap;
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
    final tile = Column(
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
    if (onTap == null) return tile;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: tile,
      ),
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

import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureType;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:doctor_management_app/features/mobile/display_corners.dart';
import 'package:doctor_management_app/features/mobile/island_models.dart';
import 'package:doctor_management_app/features/mobile/island_surface.dart';

/// The kind of front camera at the top of the screen. Each has its own island
/// position, resting shape and way of opening.
enum IslandCutout {
  /// A round hole near the middle: a pill around it, opening evenly.
  punchCenter,

  /// A hole in the top-left corner: a pill that unrolls rightwards.
  punchLeft,

  /// A hole in the top-right corner: a pill that unrolls leftwards.
  punchRight,

  /// A wide floating cutout (Dynamic Island, dual camera): spreads, then
  /// drops.
  pill,

  /// A cutout joined to the top edge: the island hangs below it and is
  /// pulled down out of it.
  notch,

  /// No camera in the screen, or one that can't be made sense of.
  none,
}

/// Where the phone's island sits and how its shapes are sized, worked out
/// from the real top cutout.
///
/// Pure: [resolve] needs no BuildContext, so each phone's numbers are easy to
/// check.
class IslandGeometry {
  const IslandGeometry._({
    required this.kind,
    required this.screen,
    required this.cornerRadius,
    required this.cameraRect,
    required this.attached,
    required this.g,
    required this.h,
    required this.idleHeight,
    required this.restTop,
    required this.restAnchorX,
    required this.restAlign,
    required this.restWidth,
    required this.restMaxWidth,
    required this.cameraGap,
    required this.bandGap,
    required this.cameraInset,
    required this.grownTop,
    required this.grownLeft,
    required this.grownWidth,
    required this.rTop,
    required this.rBot,
    required this.restRBot,
    required this.bandTop,
    required this.bandLead,
    required this.bandTrail,
    required this.bandMinHeight,
    required this.reserveTop,
    required this.useSuperellipse,
  });

  final IslandCutout kind;
  final Size screen;

  /// The display's corner radius, `R`.
  final double cornerRadius;

  /// What nothing of the island's content may cover, in screen coordinates.
  final Rect? cameraRect;

  /// The shape hangs from the top edge of the screen (square top corners).
  final bool attached;

  /// The gap between a floating shape and the screen's edges.
  final double g;

  /// Height of the resting shape when it shows something, and when idle.
  final double h;
  final double idleHeight;

  /// Resting shape: top, and the x it is pinned to. [restAlign] says which
  /// point of the shape sits there: -1 its left edge, 0 its middle, 1 its
  /// right edge.
  final double restTop;
  final double restAnchorX;
  final double restAlign;

  /// The resting shape's smallest and largest width.
  final double restWidth;
  final double restMaxWidth;

  /// Empty middle of a pill that wraps the camera. 0 when the camera isn't
  /// in the middle.
  final double cameraGap;

  /// Empty middle of a grown shape's header row: [cameraGap], or 0 when the
  /// camera is so wide that the labels go under it instead.
  final double bandGap;

  /// Corner holes: space the resting pill keeps clear at its camera end.
  final double cameraInset;

  /// Grown shape: top, left and width. Centred on the screen.
  final double grownTop;
  final double grownLeft;
  final double grownWidth;

  /// Grown shape's corner radii (top is 0 when [attached]).
  final double rTop;
  final double rBot;

  /// Bottom corner radius of an attached resting shape.
  final double restRBot;

  /// Header row of a grown shape: distance from the shape's top to the
  /// labels, extra room kept at either end for a corner camera, and the
  /// least height that keeps the body below the camera.
  final double bandTop;
  final double bandLead;
  final double bandTrail;
  final double bandMinHeight;

  /// How much further than the system's top inset the pages must start so
  /// the resting shape never covers them.
  final double reserveTop;

  /// Continuous (squircle) corners, as on iOS; circular on Android.
  final bool useSuperellipse;

  bool get isCorner =>
      kind == IslandCutout.punchLeft || kind == IslandCutout.punchRight;

  double get grownMinHeight => attached ? h : math.max(h, rTop + rBot);

  /// Content padding inside grown shapes; clears the corner curve at band
  /// height.
  static const double contentPadding = 24;

  /// Taken off the concentric top radius; negative adds. Pixel 8a:
  /// 48.8 − 6 + 2 = 44.8 dp, picked by eye.
  static const double cornerTrim = -2;

  /// The least width a header label gets beside a middle camera.
  static const double minLabelWidth = 110;

  /// Space between a band label and the camera.
  static const double bandMargin = 8;

  /// The height of the text row an island hanging below a notch adds.
  static const double notchLip = 18;

  /// The resting shape at its smallest.
  Rect get restRect => Rect.fromLTWH(
    restAnchorX - restWidth * (restAlign + 1) / 2,
    restTop,
    restWidth,
    h,
  );

  /// The resting shape.
  IslandShape restShape() => IslandShape(
    width: kind == IslandCutout.notch ? restWidth : null,
    minWidth: restWidth,
    minHeight: idleHeight,
    top: restTop,
    anchorX: restAnchorX,
    align: restAlign,
    rTop: 0,
    rBot: restRBot,
    stadium: !attached,
    motion: _motion(opening: false),
  );

  IslandShape grownShape() => IslandShape(
    width: grownWidth,
    minHeight: grownMinHeight,
    top: grownTop,
    anchorX: grownLeft + grownWidth * (restAlign + 1) / 2,
    align: restAlign,
    rTop: rTop,
    rBot: rBot,
    motion: _motion(opening: true),
  );

  /// How the shape travels to the grown (opening) or resting state. Each
  /// cutout leads with a different side, so the island always seems to come
  /// out of its own camera.
  IslandMotion _motion({required bool opening}) => switch (kind) {
    // Blooms evenly around the hole.
    IslandCutout.punchCenter =>
      opening ? const IslandMotion(240) : const IslandMotion(220),
    // Already wide: finishes spreading, then drops. Closes upward first.
    IslandCutout.pill =>
      opening
          ? const IslandMotion(250, x: (0, 0.65), y: (0.25, 1))
          : const IslandMotion(220, x: (0.25, 1), y: (0, 0.7)),
    // Unrolls out of the corner, then opens down; rolls back the other way.
    IslandCutout.punchLeft || IslandCutout.punchRight =>
      opening
          ? const IslandMotion(250, x: (0, 0.7), y: (0.3, 1))
          : const IslandMotion(230, x: (0.3, 1), y: (0, 0.7)),
    // Pulled down out of the notch, then widens; narrows before retracting.
    IslandCutout.notch =>
      opening
          ? const IslandMotion(250, x: (0.3, 1), y: (0, 0.7))
          : const IslandMotion(220, x: (0, 0.65), y: (0.25, 1)),
    // A short drop from the top edge.
    IslandCutout.none =>
      opening
          ? const IslandMotion(230, x: (0, 0.8), y: (0.1, 1))
          : const IslandMotion(200),
  };

  /// The geometry for this screen right now.
  static IslandGeometry of(BuildContext context) {
    final pad = MediaQuery.viewPaddingOf(context);
    return resolve(
      screen: MediaQuery.sizeOf(context),
      viewPadding: pad,
      features: MediaQuery.displayFeaturesOf(context),
      platform: defaultTargetPlatform,
      cornerRadius: DisplayCorners.resolve(pad.top),
      outlines: DisplayCorners.cutouts.value,
      model: DisplayCorners.model.value,
    );
  }

  /// [outlines] are the true shapes of the cutouts, where the platform can
  /// say (Android 12+). [features] only give a box running from the screen
  /// edge to the cutout's far side, which can't tell a notch from a hole.
  static IslandGeometry resolve({
    required Size screen,
    required EdgeInsets viewPadding,
    required List<DisplayFeature> features,
    required TargetPlatform platform,
    required double cornerRadius,
    List<Rect> outlines = const [],
    String? model,
  }) {
    final barTop = viewPadding.top;
    final width = screen.width;
    final ios = platform == TargetPlatform.iOS;
    final portrait = screen.width < screen.height;

    // Top-edge cutouts only; the one nearest the middle.
    Rect? box;
    for (final f in features) {
      if (f.type != DisplayFeatureType.cutout) continue;
      final b = f.bounds;
      // Anchored at the edge or floating inside the status bar. Side and
      // bottom cutouts don't affect the island.
      if (b.isEmpty || b.top >= barTop || b.bottom > barTop + 4) continue;
      if (box == null ||
          (b.center.dx - width / 2).abs() < (box.center.dx - width / 2).abs()) {
        box = b;
      }
    }
    Rect? outline;
    if (box != null) {
      for (final o in outlines) {
        // Only an outline inside this box belongs to it (a stale one from
        // another rotation or fold state doesn't).
        if (!o.isEmpty && box.inflate(2).contains(o.center)) outline = o;
      }
    }
    // A listed model is known better than anything the system says.
    final known = portrait ? islandModels[model] : null;
    if (known != null) {
      box = outline = Rect.fromLTWH(
        known.left ?? (width - known.width) / 2,
        known.top,
        known.width,
        known.height,
      );
    }
    // iOS reports no cutouts; for an unlisted iPhone the safe area gives
    // them away.
    if (box == null && ios && portrait) {
      if (barTop >= 51) {
        box = outline = Rect.fromLTWH((width - 126) / 2, 11, 126, 37);
      } else if (barTop >= 44) {
        // Notch widths vary by model; the widest is assumed, so the shape
        // is never narrower than the real one.
        final w = width >= 414 ? 230.0 : 210.0;
        box = outline = Rect.fromLTWH((width - w) / 2, 0, w, barTop - 13);
      }
    }

    var kind = IslandCutout.none;
    if (box != null) {
      final shape = outline ?? box;
      final off = shape.center.dx - width / 2;
      final wide = shape.width > shape.height * 1.4;
      if (shape.width > width * 0.6) {
        kind = IslandCutout.none;
      } else if (off.abs() > width * 0.15) {
        kind = off < 0 ? IslandCutout.punchLeft : IslandCutout.punchRight;
      } else if (wide && shape.top <= 1) {
        kind = IslandCutout.notch;
      } else if (wide) {
        kind = IslandCutout.pill;
      } else {
        kind = IslandCutout.punchCenter;
      }
    }

    // A hole's box reaches up to the screen edge; a round hole is as tall as
    // it is wide, so only that square at the box's bottom is the camera.
    Rect? hole = outline ?? box;
    if (outline == null && hole != null && hole.height > hole.width) {
      hole = Rect.fromLTWH(
        hole.left,
        hole.bottom - hole.width,
        hole.width,
        hole.width,
      );
    }

    IslandGeometry floating({
      required IslandCutout kind,
      required Rect? camera,
      required double g,
      required double h,
      required double restTop,
      required double anchorX,
      required double restWidth,
      required double grownTop,
      required double grownLeft,
      double align = 0,
      double cameraGap = 0,
      double cameraInset = 0,
      bool labelsBelow = false,
      double bandLead = 0,
      double bandTrail = 0,
    }) {
      final grownWidth = width - 2 * grownLeft;
      // Concentric with the display corner (outer = inner + gap), plus a
      // small optical adjustment tuned by eye on the Pixel 8a.
      final rTop = math.max(cornerRadius - grownLeft - cornerTrim, 12.0);
      return IslandGeometry._(
        kind: kind,
        screen: screen,
        cornerRadius: cornerRadius,
        cameraRect: camera,
        attached: false,
        g: g,
        h: h,
        idleHeight: h,
        restTop: restTop,
        restAnchorX: anchorX,
        restAlign: align,
        restWidth: restWidth,
        // A wide camera still leaves room for a name on either side of it.
        restMaxWidth: math.max(
          restWidth,
          math.min(
            grownWidth - 16,
            math.max(grownWidth * 0.6, cameraGap + 176),
          ),
        ),
        cameraGap: cameraGap,
        bandGap: labelsBelow ? 0 : cameraGap,
        cameraInset: cameraInset,
        grownTop: grownTop,
        grownLeft: grownLeft,
        grownWidth: grownWidth,
        rTop: rTop,
        rBot: math.min(rTop, 28.0),
        restRBot: h / 2,
        bandTop: labelsBelow && camera != null
            ? math.max(contentPadding, camera.bottom - grownTop + 10)
            : contentPadding,
        bandLead: bandLead,
        bandTrail: bandTrail,
        bandMinHeight: camera == null || labelsBelow
            ? 0
            : math.max(0, camera.bottom + 4 - grownTop),
        reserveTop: math.max(0, restTop + h - barTop),
        useSuperellipse: ios,
      );
    }

    /// Hanging from the top edge: below a notch, or where there is no camera.
    IslandGeometry hanging({
      required IslandCutout kind,
      required Rect? camera,
      required double h,
      required double idleHeight,
      required double anchorX,
      required double restWidth,
      required double restMaxWidth,
      required double restRBot,
      required double bandTop,
    }) {
      const side = 8.0;
      return IslandGeometry._(
        kind: kind,
        screen: screen,
        cornerRadius: cornerRadius,
        cameraRect: camera,
        attached: true,
        g: side,
        h: h,
        idleHeight: idleHeight,
        restTop: 0,
        restAnchorX: anchorX,
        restAlign: 0,
        restWidth: restWidth,
        restMaxWidth: restMaxWidth,
        cameraGap: 0,
        bandGap: 0,
        cameraInset: 0,
        grownTop: 0,
        grownLeft: side,
        grownWidth: width - 2 * side,
        rTop: 0,
        rBot: (cornerRadius - side).clamp(20.0, 32.0),
        restRBot: restRBot,
        bandTop: bandTop,
        bandLead: 0,
        bandTrail: 0,
        bandMinHeight: 0,
        reserveTop: math.max(0, h - barTop),
        useSuperellipse: ios,
      );
    }

    switch (kind) {
      case IslandCutout.punchCenter:
      case IslandCutout.pill:
        // A pill's true outline sizes the shape. A hole keeps the box the
        // system reports (the look tuned on the Pixel 8a) and only uses the
        // outline to be sure the camera is covered.
        final c = kind == IslandCutout.pill ? outline ?? box! : box!;
        final cover = hole!;
        final g = math.max(2.0, math.min(c.top.clamp(6.0, 12.0), cover.top));
        final h = math.max(
          (2 * (c.center.dy - g)).clamp(30.0, 40.0),
          cover.bottom - g + 1,
        );
        final gap = c.width;
        final labelRoom =
            (width - 2 * g - gap) / 2 - bandMargin - contentPadding;
        return floating(
          kind: kind,
          camera: c.expandToInclude(cover),
          g: g,
          h: h,
          restTop: g,
          anchorX: c.center.dx,
          restWidth: gap + h,
          grownTop: g,
          grownLeft: g,
          cameraGap: gap,
          labelsBelow: labelRoom < minLabelWidth,
        );

      case IslandCutout.punchLeft:
      case IslandCutout.punchRight:
        final c = hole!;
        final left = kind == IslandCutout.punchLeft;
        final h = math.max(c.height + 2, (c.height + 10).clamp(30.0, 44.0));
        final top = math.max(2.0, c.center.dy - h / 2);
        // The pill's outer end wraps the camera, as close to the edge as it
        // needs to be.
        final edge = left
            ? math.max(4.0, c.center.dx - math.max(h, c.width + 8) / 2)
            : math.min(width - 4, c.center.dx + math.max(h, c.width + 8) / 2);
        final side = math.max(
          4.0,
          math.min(
            top.clamp(6.0, 12.0),
            left ? c.left - 2 : width - c.right - 2,
          ),
        );
        final grownTop = math.min(top, side);
        final inner = left ? c.right : width - c.left;
        final lead = math.max(0.0, inner + bandMargin - side - contentPadding);
        return floating(
          kind: kind,
          camera: c,
          g: side,
          h: h,
          restTop: top,
          anchorX: edge,
          align: left ? -1 : 1,
          restWidth: math.max(h, c.width + 8),
          grownTop: grownTop,
          grownLeft: side,
          cameraInset: left ? c.right + 6 - edge : edge - c.left + 6,
          bandLead: left ? lead : 0,
          bandTrail: left ? 0 : lead,
        );

      case IslandCutout.notch:
        final c = outline ?? box!;
        final w = math.min(c.width + 16, width - 16);
        return hanging(
          kind: kind,
          camera: c,
          h: c.bottom + notchLip,
          idleHeight: c.bottom + 6,
          anchorX: c.center.dx,
          restWidth: w,
          restMaxWidth: w,
          restRBot: 16,
          bandTop: c.bottom + 10,
        );

      case IslandCutout.none:
        // Android's status bar is hidden while the island shows, so the top
        // edge is free. iOS keeps its clock there, and an unreadable cutout
        // must be cleared: both float below.
        if (!ios && box == null) {
          return hanging(
            kind: kind,
            camera: null,
            h: 28,
            idleHeight: 14,
            anchorX: width / 2,
            restWidth: 64,
            restMaxWidth: width * 0.55,
            restRBot: 14,
            bandTop: contentPadding,
          );
        }
        final top = math.max(barTop, box?.bottom ?? 0) + 6;
        return floating(
          kind: kind,
          camera: null,
          g: 8,
          h: 34,
          restTop: top,
          anchorX: width / 2,
          restWidth: 34,
          grownTop: top,
          grownLeft: 8,
        );
    }
  }
}

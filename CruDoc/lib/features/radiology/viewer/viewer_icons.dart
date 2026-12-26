import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Stroke icons for the 2D viewer's tools (24-unit viewBox, Calm Clinical
/// style).
abstract final class RadViewerIcons {
  static const select = CruIconData.glyph(PhosphorIconsRegular.cursor);

  /// Cursor offset: cursor arrow with an upward offset arrow.
  static const cursorOffset = CruIconData.glyph(
    PhosphorIconsRegular.cursorClick,
  );

  static const pan = CruIconData.glyph(PhosphorIconsRegular.arrowsOutCardinal);

  static const zoom = CruIconData.glyph(
    PhosphorIconsRegular.magnifyingGlassPlus,
  );

  /// Brightness / contrast: a half-hatched circle.
  static const window = CruIconData.glyph(PhosphorIconsRegular.circleHalf);

  static const length = CruIconData.glyph(PhosphorIconsRegular.lineSegment);

  static const angle = CruIconData.glyph(PhosphorIconsRegular.angle);

  static const polygon = CruIconData.glyph(PhosphorIconsRegular.polygon);

  static const ellipse = CruIconData.glyph(PhosphorIconsRegular.circle);

  static const rect = CruIconData.glyph(PhosphorIconsRegular.rectangle);

  static const polyline = CruIconData.glyph(PhosphorIconsRegular.lineSegments);

  static const arrow = CruIconData.glyph(PhosphorIconsRegular.arrowUpLeft);

  static const text = CruIconData.glyph(PhosphorIconsRegular.textT);

  static const pen = CruIcons.pen;

  static const tooth = CruIconData.glyph(PhosphorIconsRegular.tooth);

  /// Mark a finding: a tag on the image.
  static const finding = CruIconData.glyph(PhosphorIconsRegular.boundingBox);

  /// Bone level: a line to measure down to.
  static const boneLevel = CruIconData.glyph(
    PhosphorIconsRegular.arrowsVertical,
  );

  /// Calibrate: a ruler.
  static const calibrate = CruIconData.glyph(PhosphorIconsRegular.ruler);

  /// Magnifier loupe.
  static const loupe = CruIconData.glyph(PhosphorIconsRegular.magnifyingGlass);

  static const fit = CruIconData.glyph(PhosphorIconsRegular.cornersOut);

  static const rotate = CruIconData.glyph(PhosphorIconsRegular.arrowClockwise);

  static const flipH = CruIconData.glyph(PhosphorIconsRegular.flipHorizontal);

  static const flipV = CruIconData.glyph(PhosphorIconsRegular.flipVertical);

  static const invert = CruIconData.glyph(PhosphorIconsRegular.circleHalfTilt);

  static const reset = CruIconData.glyph(
    PhosphorIconsRegular.arrowCounterClockwise,
  );

  static const layout1x1 = CruIconData.glyph(PhosphorIconsRegular.square);
  static const layout1x2 = CruIconData.glyph(PhosphorIconsRegular.columns);
  static const layout2x1 = CruIconData.glyph(PhosphorIconsRegular.rows);
  static const layout2x2 = CruIconData.glyph(PhosphorIconsRegular.gridFour);
  static const layout1p3 = CruIconData.glyph(PhosphorIconsRegular.layout);

  static const link = CruIconData.glyph(PhosphorIconsRegular.link);

  /// Compare with an earlier study: a split view.
  static const compare = CruIconData.glyph(
    PhosphorIconsRegular.squareSplitHorizontal,
  );

  /// Key image: a bookmark.
  static const keyImage = CruIconData.glyph(
    PhosphorIconsRegular.bookmarkSimple,
  );

  static const undo = CruIconData.glyph(PhosphorIconsRegular.arrowUUpLeft);
  static const redo = CruIconData.glyph(PhosphorIconsRegular.arrowUUpRight);

  /// Cephalometric tracing: a profile.
  // Kept drawn: no Phosphor match.
  static const ceph = CruIconData(
    'M14.5 3.5C10 3.5 6.5 6.5 6.5 11L4.5 14l2 .8V18a2 2 0 0 0 2 2H11v1.5'
    'M14.5 3.5c3.3 0 5.5 2.7 5.5 6 0 3.5-2.5 5-2.5 8v4',
  );

  /// Compare / subtract: two overlapping squares.
  static const subtract = CruIconData.glyph(PhosphorIconsRegular.subtract);

  /// Reading mode: arrows to the corners.
  static const readingMode = CruIconData.glyph(PhosphorIconsRegular.arrowsOut);

  static const thumbnails = CruIcons.sidebar;

  static const panel = CruIconData.glyph(PhosphorIconsRegular.sidebarSimple);

  static const keyboard = CruIconData.glyph(PhosphorIconsRegular.keyboard);

  static const export = CruIcons.download;

  static const file = CruIconData.glyph(PhosphorIconsRegular.file);

  static const frames = CruIconData.glyph(PhosphorIconsRegular.stackSimple);

  static const info = CruIconData.glyph(PhosphorIconsRegular.info);

  static const sliders = CruIcons.settings;
}

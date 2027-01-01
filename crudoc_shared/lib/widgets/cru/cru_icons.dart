import 'package:crudoc_shared/widgets/cru/cru_tone_tile.dart';
import 'package:flutter/widgets.dart';
import 'phosphor_icons.dart';

export 'phosphor_icons.dart';

/// Stroke icons from the Calm Clinical reference (24-unit viewBox,
/// round caps and joins). Painted from their SVG path data, so they look
/// the same in the app and in golden tests without an icon font.
@immutable
class CruIconData {
  const CruIconData(
    this.path, {
    this.circles = const [],
    this.rects = const [],
    this.filled = false,
    this.viewBox = 24,
    this.subject,
  }) : glyph = null;

  /// A glyph from a real icon font (Phosphor). Preferred over drawn paths.
  const CruIconData.glyph(IconData this.glyph, {this.subject})
    : path = '',
      circles = const [],
      rects = const [],
      filled = false,
      viewBox = 24;

  /// Set for font icons; then [path], [circles] and [rects] are unused.
  final IconData? glyph;

  /// SVG path data (M L H V C S A Z, absolute and relative).
  final String path;

  /// (cx, cy, r) circles.
  final List<(double, double, double)> circles;

  /// (x, y, w, h, rx) rounded rectangles.
  final List<(double, double, double, double, double)> rects;

  /// Fill instead of stroke (the "more" dots).
  final bool filled;

  final double viewBox;

  /// What it stands for, where the picture alone does not say: a drawn icon,
  /// or a glyph that means something else here than in [_subjects].
  final TileTone? subject;

  /// Its colour on an icon tile: the same picture has the same one everywhere.
  TileTone get tone => subject ?? _toneOf[glyph?.codePoint] ?? TileTone.papers;
}

/// What each picture is about, and so its colour. One that is not here is a
/// plain tool (search, edit, print, lock): [TileTone.papers].
const _subjects = <TileTone, List<IconData>>{
  TileTone.people: [
    PhosphorIconsRegular.users,
    PhosphorIconsRegular.user,
    PhosphorIconsRegular.userPlus,
    PhosphorIconsRegular.userCheck,
    PhosphorIconsRegular.userSwitch,
    PhosphorIconsRegular.calendarBlank,
    PhosphorIconsRegular.clock,
    PhosphorIconsRegular.clockCounterClockwise,
    PhosphorIconsRegular.listDashes,
    PhosphorIconsRegular.squaresFour,
    PhosphorIconsRegular.house,
    PhosphorIconsRegular.arrowUpRight,
  ],
  TileTone.body: [
    PhosphorIconsRegular.tooth,
    PhosphorIconsRegular.pulse,
    PhosphorIconsRegular.heart,
    PhosphorIconsRegular.heartbeat,
    PhosphorIconsRegular.chartLineUp,
    PhosphorIconsRegular.stethoscope,
    PhosphorIconsRegular.thermometer,
    PhosphorIconsRegular.firstAid,
    PhosphorIconsRegular.smiley,
    PhosphorIconsRegular.personSimple,
    PhosphorIconsRegular.genderFemale,
    PhosphorIconsRegular.snowflake,
    PhosphorIconsRegular.fire,
    PhosphorIconsRegular.lightning,
    PhosphorIconsRegular.hammer,
    PhosphorIconsRegular.handPointing,
  ],
  TileTone.treatment: [
    PhosphorIconsRegular.clipboardText,
    PhosphorIconsRegular.barbell,
    PhosphorIconsRegular.waveSine,
    PhosphorIconsRegular.target,
    PhosphorIconsRegular.repeat,
    PhosphorIconsRegular.listBullets,
  ],
  TileTone.supplies: [
    PhosphorIconsRegular.pill,
    PhosphorIconsRegular.package,
    PhosphorIconsRegular.flask,
    PhosphorIconsRegular.shoppingCart,
  ],
  TileTone.files: [
    PhosphorIconsRegular.camera,
    PhosphorIconsRegular.image,
    PhosphorIconsRegular.scan,
    PhosphorIconsRegular.bone,
    PhosphorIconsRegular.cube,
    PhosphorIconsRegular.videoCamera,
    PhosphorIconsRegular.musicNote,
    PhosphorIconsRegular.folder,
    PhosphorIconsRegular.folderPlus,
    PhosphorIconsRegular.folderOpen,
    PhosphorIconsRegular.uploadSimple,
    PhosphorIconsRegular.downloadSimple,
    PhosphorIconsRegular.trayArrowDown,
    PhosphorIconsRegular.arrowsDownUp,
    PhosphorIconsRegular.hardDrives,
    PhosphorIconsRegular.cloud,
    PhosphorIconsRegular.wifiHigh,
  ],
  TileTone.messages: [
    PhosphorIconsRegular.whatsappLogo,
    PhosphorIconsRegular.chatCircle,
    PhosphorIconsRegular.chatText,
    PhosphorIconsRegular.envelope,
    PhosphorIconsRegular.envelopeSimple,
    PhosphorIconsRegular.megaphone,
    PhosphorIconsRegular.bell,
    PhosphorIconsRegular.bellRinging,
    PhosphorIconsRegular.phone,
    PhosphorIconsRegular.microphone,
    PhosphorIconsRegular.paperPlaneRight,
    PhosphorIconsRegular.shareNetwork,
    PhosphorIconsRegular.export,
  ],
  TileTone.money: [
    PhosphorIconsRegular.currencyInr,
    PhosphorIconsRegular.wallet,
    PhosphorIconsRegular.bank,
    PhosphorIconsRegular.receipt,
    PhosphorIconsRegular.qrCode,
    // Done.
    PhosphorIconsRegular.check,
    PhosphorIconsRegular.checks,
  ],
  TileTone.attention: [
    PhosphorIconsRegular.warning,
    PhosphorIconsRegular.flag,
    PhosphorIconsRegular.radioactive,
  ],
  TileTone.ai: [PhosphorIconsRegular.sparkle, PhosphorIconsRegular.starFour],
};

final _toneOf = <int?, TileTone>{
  for (final MapEntry(key: tone, value: icons) in _subjects.entries)
    for (final icon in icons) icon.codePoint: tone,
};

abstract final class CruIcons {
  // Phosphor icons (regular weight). Names stay the app's own, so a
  // swap only touches this list.
  static const plus = CruIconData.glyph(PhosphorIconsRegular.plus);
  static const minus = CruIconData.glyph(PhosphorIconsRegular.minus);
  static const copy = CruIconData.glyph(PhosphorIconsRegular.copy);
  static const chevronsUpDown = CruIconData.glyph(
    PhosphorIconsRegular.caretUpDown,
  );
  static const chevronDown = CruIconData.glyph(PhosphorIconsRegular.caretDown);
  static const chevronLeft = CruIconData.glyph(PhosphorIconsRegular.caretLeft);
  static const chevronRight = CruIconData.glyph(
    PhosphorIconsRegular.caretRight,
  );
  static const dashboard = CruIconData.glyph(PhosphorIconsRegular.squaresFour);
  static const queue = CruIconData.glyph(PhosphorIconsRegular.listDashes);
  static const calendar = CruIconData.glyph(PhosphorIconsRegular.calendarBlank);
  static const patients = CruIconData.glyph(PhosphorIconsRegular.users);
  static const mic = CruIconData.glyph(PhosphorIconsRegular.microphone);
  static const box = CruIconData.glyph(PhosphorIconsRegular.package);
  static const rupee = CruIconData.glyph(PhosphorIconsRegular.currencyInr);
  static const megaphone = CruIconData.glyph(PhosphorIconsRegular.megaphone);
  static const search = CruIconData.glyph(PhosphorIconsRegular.magnifyingGlass);
  static const home = CruIconData.glyph(PhosphorIconsRegular.house);
  static const user = CruIconData.glyph(PhosphorIconsRegular.user);
  static const userPlus = CruIconData.glyph(PhosphorIconsRegular.userPlus);
  static const clock = CruIconData.glyph(PhosphorIconsRegular.clock);
  static const warning = CruIconData.glyph(PhosphorIconsRegular.warning);
  static const check = CruIconData.glyph(PhosphorIconsRegular.check);
  static const checkDouble = CruIconData.glyph(PhosphorIconsRegular.checks);
  static const info = CruIconData.glyph(PhosphorIconsRegular.info);
  static const send = CruIconData.glyph(PhosphorIconsRegular.paperPlaneRight);
  static const more = CruIconData.glyph(PhosphorIconsRegular.dotsThree);
  static const flask = CruIconData.glyph(PhosphorIconsRegular.flask);
  static const phone = CruIconData.glyph(PhosphorIconsRegular.phone);
  static const sparkle = CruIconData.glyph(PhosphorIconsRegular.sparkle);
  static const moon = CruIconData.glyph(PhosphorIconsRegular.moon);
  static const sun = CruIconData.glyph(PhosphorIconsRegular.sun);
  static const pen = CruIconData.glyph(PhosphorIconsRegular.pencilSimple);
  static const qrCode = CruIconData.glyph(PhosphorIconsRegular.qrCode);
  static const bank = CruIconData.glyph(PhosphorIconsRegular.bank);
  static const wallet = CruIconData.glyph(PhosphorIconsRegular.wallet);
  static const arrowUp = CruIconData.glyph(PhosphorIconsRegular.arrowUp);
  static const arrowDown = CruIconData.glyph(PhosphorIconsRegular.arrowDown);
  static const settings = CruIconData.glyph(PhosphorIconsRegular.gear);
  static const help = CruIconData.glyph(PhosphorIconsRegular.question);
  static const logout = CruIconData.glyph(PhosphorIconsRegular.signOut);
  static const sidebar = CruIconData.glyph(PhosphorIconsRegular.sidebarSimple);
  static const otherScreen = CruIconData.glyph(
    PhosphorIconsRegular.monitorArrowUp,
  );
  static const whatsapp = CruIconData.glyph(PhosphorIconsRegular.whatsappLogo);
  static const share = CruIconData.glyph(PhosphorIconsRegular.shareNetwork);
  static const close = CruIconData.glyph(PhosphorIconsRegular.x);
  static const arrowUpRight = CruIconData.glyph(
    PhosphorIconsRegular.arrowUpRight,
  );
  static const importExport = CruIconData.glyph(
    PhosphorIconsRegular.arrowsDownUp,
  );
  static const download = CruIconData.glyph(
    PhosphorIconsRegular.downloadSimple,
  );
  static const sparkleSingle = CruIconData.glyph(PhosphorIconsRegular.starFour);
  static const autoMode = CruIconData.glyph(PhosphorIconsRegular.circleHalf);
  static const play = CruIconData.glyph(PhosphorIconsRegular.play);
  static const fileText = CruIconData.glyph(PhosphorIconsRegular.fileText);
  static const userCheck = CruIconData.glyph(PhosphorIconsRegular.userCheck);
  static const scan = CruIconData.glyph(PhosphorIconsRegular.scan);
}

/// Makes every [CruIcon] below it [scale] times larger (the dental
/// chairside mode enlarges the main area's text and icons together).
class CruIconScale extends InheritedWidget {
  const CruIconScale({super.key, required this.scale, required super.child});

  final double scale;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CruIconScale>()?.scale ?? 1;

  @override
  bool updateShouldNotify(CruIconScale old) => old.scale != scale;
}

/// Paints a [CruIconData].
class CruIcon extends StatelessWidget {
  const CruIcon(
    this.icon, {
    super.key,
    this.size = 20,
    this.color,
    this.strokeWidth = 1.7,
    this.semanticLabel,
  });

  final CruIconData icon;
  final double size;

  /// Defaults to the ambient [IconTheme] colour.
  final Color? color;

  /// In viewBox units (the reference's `stroke-width`).
  final double strokeWidth;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final resolved =
        color ?? IconTheme.of(context).color ?? const Color(0xFF000000);
    final glyph = icon.glyph;
    if (glyph != null) {
      return Icon(
        glyph,
        size: size * CruIconScale.of(context),
        color: resolved,
        semanticLabel: semanticLabel,
      );
    }
    final painted = CustomPaint(
      size: Size.square(size * CruIconScale.of(context)),
      painter: _CruIconPainter(icon, resolved, strokeWidth),
    );
    if (semanticLabel == null) return ExcludeSemantics(child: painted);
    return Semantics(label: semanticLabel, child: painted);
  }
}

class _CruIconPainter extends CustomPainter {
  _CruIconPainter(this.icon, this.color, this.strokeWidth);

  final CruIconData icon;
  final Color color;
  final double strokeWidth;

  static final Map<CruIconData, Path> _cache = {};

  static Path _pathFor(CruIconData icon) {
    return _cache.putIfAbsent(icon, () {
      final path = icon.path.isEmpty ? Path() : parseSvgPath(icon.path);
      for (final (cx, cy, r) in icon.circles) {
        path.addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
      }
      for (final (x, y, w, h, rx) in icon.rects) {
        path.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(rx),
          ),
        );
      }
      return path;
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / icon.viewBox;
    canvas.save();
    canvas.scale(scale);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (icon.filled) {
      paint.style = PaintingStyle.fill;
    } else {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    canvas.drawPath(_pathFor(icon), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CruIconPainter old) =>
      old.icon != icon || old.color != color || old.strokeWidth != strokeWidth;
}

final RegExp _token = RegExp(
  r'[MmLlHhVvCcSsAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?',
);

/// Parses the subset of SVG path syntax the reference icons use.
Path parseSvgPath(String data) {
  final tokens = _token.allMatches(data).map((m) => m.group(0)!).toList();
  final path = Path();
  var i = 0;
  var cmd = '';
  var cur = Offset.zero;
  var start = Offset.zero;
  Offset? lastCtrl;

  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double next() => double.parse(tokens[i++]);

  while (i < tokens.length) {
    if (isCmd(tokens[i])) {
      cmd = tokens[i++];
    }
    final rel = cmd == cmd.toLowerCase();
    Offset pt(double x, double y) => rel ? cur + Offset(x, y) : Offset(x, y);

    switch (cmd.toUpperCase()) {
      case 'M':
        cur = pt(next(), next());
        start = cur;
        path.moveTo(cur.dx, cur.dy);
        // Further pairs are implicit line-tos.
        cmd = rel ? 'l' : 'L';
        lastCtrl = null;
      case 'L':
        cur = pt(next(), next());
        path.lineTo(cur.dx, cur.dy);
        lastCtrl = null;
      case 'H':
        final x = next();
        cur = Offset(rel ? cur.dx + x : x, cur.dy);
        path.lineTo(cur.dx, cur.dy);
        lastCtrl = null;
      case 'V':
        final y = next();
        cur = Offset(cur.dx, rel ? cur.dy + y : y);
        path.lineTo(cur.dx, cur.dy);
        lastCtrl = null;
      case 'C':
        final c1 = pt(next(), next());
        final c2 = pt(next(), next());
        final end = pt(next(), next());
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
        lastCtrl = c2;
        cur = end;
      case 'S':
        final c1 = lastCtrl == null ? cur : cur * 2 - lastCtrl;
        final c2 = pt(next(), next());
        final end = pt(next(), next());
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
        lastCtrl = c2;
        cur = end;
      case 'A':
        final rx = next();
        final ry = next();
        final rotation = next();
        final largeArc = next() != 0;
        final sweep = next() != 0;
        final end = pt(next(), next());
        path.arcToPoint(
          end,
          radius: Radius.elliptical(rx, ry),
          // Path.arcToPoint takes degrees, same as SVG.
          rotation: rotation,
          largeArc: largeArc,
          clockwise: sweep,
        );
        cur = end;
        lastCtrl = null;
      case 'Z':
        path.close();
        cur = start;
        lastCtrl = null;
      default:
        throw FormatException('Unsupported SVG path command "$cmd"', data);
    }
  }
  return path;
}

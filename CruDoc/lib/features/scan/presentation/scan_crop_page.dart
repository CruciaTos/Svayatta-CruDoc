import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/ios_style.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/scan/data/docscan/page_crop.dart';
import 'package:doctor_management_app/features/scan/data/docscan/page_render.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// How the crop page ended. A page closed without a choice (X, back) pops
/// null instead.
class CropResult {
  /// The part kept, cut out and encoded.
  const CropResult.done(CapturedPage this.page) : skipAll = false;

  /// The whole photo is used: nothing was cut (also what Done means when the
  /// rectangle still holds everything).
  const CropResult.skip({this.skipAll = false}) : page = null;

  final CapturedPage? page;

  /// Skip every photo still waiting, not only this one.
  final bool skipAll;

  bool get cropped => page != null;
}

/// Full-screen rectangular crop of one photo: the picture on black, a
/// rectangle with a handle on each corner and edge (free proportions, at
/// least a tenth of each side), everything outside dimmed. Done cuts the
/// picture at full resolution and returns it; X or back changes nothing.
class ScanCropPage extends StatefulWidget {
  const ScanCropPage({
    super.key,
    required this.display,
    required this.width,
    required this.height,
    this.original,
    this.turns = 0,
    this.skippable = false,
    this.position = 0,
    this.total = 1,
    this.closeLabel = 'Cancel',
  });

  /// The picture shown (upright).
  final Uint8List display;
  final int width;
  final int height;

  /// What is cut from, when that has more detail than [display]: a camera
  /// photo before it was shrunk. Turned [turns] quarter turns clockwise to
  /// match [display]. Null: [display] itself.
  final Uint8List? original;
  final int turns;

  /// Offers Skip (keep the whole photo) and, with several photos waiting,
  /// Skip all.
  final bool skippable;

  /// This is photo [position] (from 0) of [total] waiting.
  final int position;
  final int total;

  /// What the X does, for people using a screen reader.
  final String closeLabel;

  /// Opens the page over everything. Null when it was closed without a
  /// choice.
  static Future<CropResult?> open(
    BuildContext context, {
    required Uint8List display,
    required int width,
    required int height,
    Uint8List? original,
    int turns = 0,
    bool skippable = false,
    int position = 0,
    int total = 1,
    String closeLabel = 'Cancel',
  }) {
    Widget pageBuilder(BuildContext _) => ScanCropPage(
      display: display,
      width: width,
      height: height,
      original: original,
      turns: turns,
      skippable: skippable,
      position: position,
      total: total,
      closeLabel: closeLabel,
    );
    if (iosStyle) {
      return Navigator.of(context, rootNavigator: true).push<CropResult>(
        CupertinoPageRoute<CropResult>(
          fullscreenDialog: true,
          builder: pageBuilder,
        ),
      );
    }
    return Navigator.of(context, rootNavigator: true).push<CropResult>(
      PageRouteBuilder<CropResult>(
        fullscreenDialog: true,
        transitionDuration: CruMotion.of(context, CruMotion.fast),
        reverseTransitionDuration: CruMotion.of(context, CruMotion.fast),
        pageBuilder: (ctx, _, _) => pageBuilder(ctx),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation.drive(CurveTween(curve: CruMotion.curve)),
          child: child,
        ),
      ),
    );
  }

  @override
  State<ScanCropPage> createState() => _ScanCropPageState();
}

class _ScanCropPageState extends State<ScanCropPage>
    with SingleTickerProviderStateMixin {
  /// Room around the picture, so a handle on its edge can still be grabbed.
  static const _margin = 24.0;

  Rect _crop = kCropWhole;
  bool _working = false;

  // The one finger on the rectangle.
  int? _pointer;
  CropHandle? _grab;
  Rect _from = kCropWhole;
  Offset _down = Offset.zero;

  late final AnimationController _reset = AnimationController(
    vsync: this,
    duration: CruMotion.fast,
  );
  Rect _resetFrom = kCropWhole;

  @override
  void initState() {
    super.initState();
    _reset.addListener(() {
      final t = CruMotion.curve.transform(_reset.value);
      setState(() => _crop = Rect.lerp(_resetFrom, kCropWhole, t)!);
    });
  }

  @override
  void dispose() {
    _reset.dispose();
    super.dispose();
  }

  Rect _pictureRect(Size area) {
    final room = Size(
      math.max(1, area.width - _margin * 2),
      math.max(1, area.height - _margin * 2),
    );
    final scale = math.min(
      room.width / widget.width,
      room.height / widget.height,
    );
    return Rect.fromCenter(
      center: area.center(Offset.zero),
      width: widget.width * scale,
      height: widget.height * scale,
    );
  }

  Rect _onScreen(Rect picture) => Rect.fromLTRB(
    picture.left + _crop.left * picture.width,
    picture.top + _crop.top * picture.height,
    picture.left + _crop.right * picture.width,
    picture.top + _crop.bottom * picture.height,
  );

  void _pointerDown(PointerDownEvent e, Rect picture) {
    if (_working || _pointer != null) return;
    final handle = hitCrop(_onScreen(picture), e.localPosition);
    if (handle == null) return;
    _reset.stop();
    _pointer = e.pointer;
    _grab = handle;
    _from = _crop;
    _down = e.localPosition;
  }

  void _pointerMove(PointerMoveEvent e, Rect picture) {
    final grab = _grab;
    if (e.pointer != _pointer || grab == null) return;
    final d = e.localPosition - _down;
    setState(
      () => _crop = dragCrop(
        _from,
        grab,
        Offset(d.dx / picture.width, d.dy / picture.height),
      ),
    );
  }

  void _pointerUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _grab = null;
  }

  void _resetCrop() {
    if (_working || cropIsWhole(_crop, slack: 0)) return;
    MobileHaptics.select();
    _resetFrom = _crop;
    _reset.forward(from: 0);
  }

  void _close() {
    if (_working) return;
    Navigator.of(context).pop();
  }

  void _skip({bool all = false}) {
    if (_working) return;
    Navigator.of(context).pop(CropResult.skip(skipAll: all));
  }

  Future<void> _done() async {
    if (_working) return;
    _reset.stop();
    if (cropIsWhole(_crop)) return _skip();
    MobileHaptics.commit();
    setState(() => _working = true);
    CapturedPage? page;
    try {
      page = await compute(cropPicture, (
        original: widget.original ?? widget.display,
        turns: widget.original == null ? 0 : widget.turns,
        left: _crop.left,
        top: _crop.top,
        right: _crop.right,
        bottom: _crop.bottom,
      ));
    } catch (e) {
      debugPrint('[Crop] could not crop: ${e.runtimeType}');
    }
    if (!mounted) return;
    if (page == null) {
      setState(() => _working = false);
      mobileSay(context, "Couldn't crop this photo. Try again.");
      return;
    }
    Navigator.of(context).pop(CropResult.done(page));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final multiple = widget.total > 1;
    final whole = cropIsWhole(_crop, slack: 0);
    return PopScope(
      canPop: !_working,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Column(
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s12,
                  CruSpace.s8,
                  CruSpace.s12,
                  CruSpace.s8,
                ),
                child: SizedBox(
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _RoundButton(
                          semanticLabel: widget.closeLabel,
                          onTap: _working ? null : _close,
                          child: const CruIcon(
                            CruIcons.close,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Text(
                        multiple
                            ? '${widget.position + 1} of ${widget.total}'
                            : 'Crop',
                        style: MobileType.headline
                            .tint(Colors.white)
                            .copyWith(fontFeatures: CruType.tabular),
                      ),
                      if (widget.skippable &&
                          multiple &&
                          widget.position < widget.total - 1)
                        Align(
                          alignment: Alignment.centerRight,
                          child: _Capsule(
                            label: 'Skip all',
                            fill: Colors.white.withValues(alpha: 0.16),
                            ink: Colors.white,
                            onTap: _working ? null : () => _skip(all: true),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final area = box.biggest;
                  final picture = _pictureRect(area);
                  return Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => _pointerDown(e, picture),
                    onPointerMove: (e) => _pointerMove(e, picture),
                    onPointerUp: _pointerUp,
                    onPointerCancel: _pointerUp,
                    child: Stack(
                      children: [
                        Positioned.fromRect(
                          rect: picture,
                          child: Semantics(
                            image: true,
                            label: 'Photo to crop',
                            child: Image.memory(
                              widget.display,
                              fit: BoxFit.fill,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _CropPainter(
                              picture: picture,
                              crop: _onScreen(picture),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s20,
                  CruSpace.s12,
                  CruSpace.s20,
                  CruSpace.s20,
                ),
                child: Row(
                  children: [
                    _Capsule(
                      label: 'Reset',
                      fill: Colors.white.withValues(alpha: 0.16),
                      ink: Colors.white,
                      onTap: _working || whole ? null : _resetCrop,
                    ),
                    if (widget.skippable) ...[
                      const SizedBox(width: CruSpace.s8),
                      _Capsule(
                        label: 'Skip',
                        fill: Colors.white.withValues(alpha: 0.16),
                        ink: Colors.white,
                        onTap: _working ? null : _skip,
                      ),
                    ],
                    const Spacer(),
                    _Capsule(
                      label: 'Done',
                      fill: c.accent,
                      ink: Colors.white,
                      onTap: _working ? null : _done,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The dimming outside the rectangle, its border, a thirds guide, and a
/// handle on each corner and edge. The handles are drawn inside the
/// rectangle, so they never leave the picture.
class _CropPainter extends CustomPainter {
  const _CropPainter({required this.picture, required this.crop});

  final Rect picture;
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(picture)
        ..addRect(crop),
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );

    final guide = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = crop.left + crop.width * i / 3;
      final y = crop.top + crop.height * i / 3;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), guide);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), guide);
    }

    canvas.drawRect(
      crop,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: 0.9),
    );

    const thick = 3.0, inset = thick / 2;
    final bar = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = thick
      ..strokeCap = StrokeCap.round;
    final arm = math.min(22.0, crop.shortestSide / 3);
    final l = crop.left + inset, t = crop.top + inset;
    final r = crop.right - inset, b = crop.bottom - inset;
    canvas
      ..drawPath(
        Path()
          ..moveTo(l, t + arm)
          ..lineTo(l, t)
          ..lineTo(l + arm, t),
        bar,
      )
      ..drawPath(
        Path()
          ..moveTo(r - arm, t)
          ..lineTo(r, t)
          ..lineTo(r, t + arm),
        bar,
      )
      ..drawPath(
        Path()
          ..moveTo(r, b - arm)
          ..lineTo(r, b)
          ..lineTo(r - arm, b),
        bar,
      )
      ..drawPath(
        Path()
          ..moveTo(l + arm, b)
          ..lineTo(l, b)
          ..lineTo(l, b - arm),
        bar,
      );
    // The edges' handles, in the middle of each side.
    final half = math.min(14.0, math.min(crop.width, crop.height) / 6);
    final cx = crop.center.dx, cy = crop.center.dy;
    canvas
      ..drawLine(Offset(cx - half, t), Offset(cx + half, t), bar)
      ..drawLine(Offset(cx - half, b), Offset(cx + half, b), bar)
      ..drawLine(Offset(l, cy - half), Offset(l, cy + half), bar)
      ..drawLine(Offset(r, cy - half), Offset(r, cy + half), bar);
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.picture != picture || old.crop != crop;
}

class _Capsule extends StatelessWidget {
  const _Capsule({
    required this.label,
    required this.fill,
    required this.ink,
    required this.onTap,
  });

  final String label;
  final Color fill;
  final Color ink;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, _) => Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s20),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(CruRadius.full),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(label, style: MobileType.subhead.tint(ink)),
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.semanticLabel,
    required this.onTap,
    required this.child,
  });

  final String semanticLabel;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      builder: (context, _) => Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: 0.45),
          ),
          child: child,
        ),
      ),
    );
  }
}

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Draws [child] once into an image and shows that until something in it
/// changes. For drawings that hold still but cost a lot, next to ones that
/// move: without this the phone redraws every shape on every frame.
///
/// There must be no [RepaintBoundary] inside, or its changes would go
/// unnoticed.
class StillLayer extends SingleChildRenderObjectWidget {
  const StillLayer({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStill(MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderStill).pixelRatio = MediaQuery.devicePixelRatioOf(
        context,
      );
}

class _RenderStill extends RenderProxyBox {
  _RenderStill(this._pixelRatio);

  double _pixelRatio;
  set pixelRatio(double value) {
    if (value == _pixelRatio) return;
    _pixelRatio = value;
    markNeedsPaint();
  }

  ui.Image? _image;

  @override
  bool get isRepaintBoundary => true;

  /// Anything inside that changes passes through here.
  @override
  void markNeedsPaint() {
    _image?.dispose();
    _image = null;
    super.markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) return;
    var image = _image;
    if (image == null) {
      final layer = OffsetLayer();
      final inner = PaintingContext(layer, Offset.zero & size);
      super.paint(inner, Offset.zero);
      // The only way to finish a painting context made by hand.
      // ignore: invalid_use_of_protected_member
      inner.stopRecordingIfNeeded();
      image = _image = layer.toImageSync(
        Offset.zero & size,
        pixelRatio: _pixelRatio,
      );
      layer.dispose();
    }
    context.canvas.drawImageRect(
      image,
      Offset.zero & (size * _pixelRatio),
      offset & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  void dispose() {
    _image?.dispose();
    _image = null;
    super.dispose();
  }
}

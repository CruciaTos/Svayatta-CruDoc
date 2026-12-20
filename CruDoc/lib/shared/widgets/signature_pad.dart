import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';

/// Holds the strokes of a [SignaturePad].
class SignatureController extends ChangeNotifier {
  final List<List<Offset>> _strokes = [];
  Size _size = const Size(560, 160);

  bool get isEmpty => _strokes.every((s) => s.length < 2);

  void clear() {
    _strokes.clear();
    notifyListeners();
  }

  void _start(Offset p) {
    _strokes.add([p]);
    notifyListeners();
  }

  void _add(Offset p) {
    if (_strokes.isEmpty) return;
    _strokes.last.add(p);
    notifyListeners();
  }

  /// The signature as a transparent PNG at twice the pad's size.
  Future<Uint8List?> toPng() async {
    if (isEmpty) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(2);
    _paint(canvas, const Color(0xFF111111));
    final image = await recorder.endRecording().toImage(
      (_size.width * 2).round(),
      (_size.height * 2).round(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  }

  void _paint(Canvas canvas, Color color) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in _strokes) {
      if (s.length < 2) continue;
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final pt in s.skip(1)) {
        path.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(path, p);
    }
  }
}

/// Sign with a mouse, pen or finger.
class SignaturePad extends StatelessWidget {
  const SignaturePad({super.key, required this.controller, this.height = 160});

  final SignatureController controller;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return LayoutBuilder(
      builder: (context, box) {
        controller._size = Size(box.maxWidth, height);
        return Container(
          height: height,
          decoration: ShapeDecoration(
            color: c.surface,
            shape: cruShape(
              CruRadius.control,
              side: BorderSide(color: c.hairline),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(CruRadius.control),
            // A RawGestureDetector with a greedy pan recognizer: on a phone or
            // tablet the finger must draw on the pad, not scroll the dialog it
            // sits inside, so the pad has to win the gesture arena outright.
            child: VoiceHoldOff(
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: <Type, GestureRecognizerFactory>{
                  _SignPanRecognizer:
                      GestureRecognizerFactoryWithHandlers<_SignPanRecognizer>(
                        () => _SignPanRecognizer(),
                        (r) {
                          r.onStart = (d) => controller._start(d.localPosition);
                          r.onUpdate = (d) => controller._add(d.localPosition);
                        },
                      ),
                },
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => CustomPaint(
                    size: Size(box.maxWidth, height),
                    painter: _PadPainter(controller, c.label),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A pan recognizer that takes the gesture arena the moment a finger lands,
/// instead of waiting to be chosen.
///
/// The pad sits inside the consent dialog's [SingleChildScrollView]. Left to
/// the usual rules, both this recognizer and the scroll view's own vertical
/// drag wait for the touch slop, and the scrollable is the one that wins, so
/// a downward stroke scrolls the dialog. Accepting after a rejection (what
/// this did before) is too late: the scrollable has already won and is
/// scrolling, which is why the page moved under the finger *and* drew.
///
/// Claiming at pointer-down rejects the scrollable outright, so a finger on
/// the pad only ever draws. Scrolling still works everywhere else in the
/// dialog, which is what a signature pad should do.
class _SignPanRecognizer extends PanGestureRecognizer {
  _SignPanRecognizer() {
    // Begin the stroke where the finger landed, not a slop-width later.
    dragStartBehavior = DragStartBehavior.down;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }

  @override
  void rejectGesture(int pointer) => acceptGesture(pointer);
}

class _PadPainter extends CustomPainter {
  _PadPainter(this.controller, this.color) : super(repaint: controller);

  final SignatureController controller;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => controller._paint(canvas, color);

  @override
  bool shouldRepaint(_PadPainter old) => true;
}

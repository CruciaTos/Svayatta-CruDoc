import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_controller.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One hold-to-talk session: where the finger was, and whether it was on
/// the page rather than a bottom bar.
@immutable
class VoiceHoldSession {
  const VoiceHoldSession(this.at, {required this.onPage});

  /// Global position of the hold; the sweep starts here.
  final Offset at;
  final bool onPage;
}

/// Phone voice, switched on by holding the bottom bar (or the page, on a
/// screen without one) and off by a tap, or when the speaker goes quiet.
/// VoiceOverlay owns the microphone and registers itself with [attach].
abstract final class VoiceHold {
  /// The session in progress; null while voice is off.
  static final ValueNotifier<VoiceHoldSession?> session = ValueNotifier(null);

  static VoidCallback? _start;
  static VoidCallback? _stop;
  static ValueListenable<double>? _level;
  static final ValueNotifier<double> _silent = ValueNotifier(0);

  /// Mic loudness, 0–1.
  static ValueListenable<double> get level => _level ?? _silent;

  static bool get available => _start != null;

  /// The bottom bars in the tree, to tell whether one is on screen.
  static final Set<State> _bars = {};

  /// The finger that landed on a [VoiceHoldOff] surface.
  static int? _offPointer;

  static void attach({
    required VoidCallback start,
    required VoidCallback stop,
    required ValueListenable<double> level,
  }) {
    _start = start;
    _stop = stop;
    _level = level;
  }

  static void detach() {
    _start = null;
    _stop = null;
    _level = null;
  }

  static void begin(Offset at, {required bool onPage}) {
    final start = _start;
    if (start == null || session.value != null) return;
    MobileHaptics.commit();
    session.value = VoiceHoldSession(at, onPage: onPage);
    start();
  }

  /// A tap: send what was heard and switch off.
  static void stop() {
    if (session.value == null) return;
    MobileHaptics.tap();
    session.value = null;
    _stop?.call();
  }

  /// The recognizer finished by itself.
  static void ended() => session.value = null;

  static HitTestResult _hit(Offset at, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, at, viewId);
    return result;
  }

  /// A bar that can be touched right now: not covered by a page or sheet,
  /// and not slid away.
  static bool _barOnScreen(int viewId) {
    for (final bar in _bars) {
      final box = bar.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final centre = box.localToGlobal(box.size.center(Offset.zero));
      if (_hit(centre, viewId).path.any((e) => e.target == box)) return true;
    }
    return false;
  }

  /// Holding a button or a text field is that control's business.
  static bool _onControl(Offset at, int viewId) {
    for (final entry in _hit(at, viewId).path) {
      final target = entry.target;
      if (target is RenderEditable) return true;
      if (target is RenderSemanticsAnnotations) {
        final p = target.properties;
        if (p.button == true || p.textField == true || p.slider == true) {
          return true;
        }
      }
    }
    return false;
  }
}

/// A hold on a bottom bar. Quicker than the system's long press, so it
/// wins over a button's tooltip.
class _BarHold extends LongPressGestureRecognizer {
  _BarHold() : super(duration: const Duration(milliseconds: 420));

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      VoiceHold.available &&
      VoiceHold.session.value == null &&
      super.isPointerAllowed(event);
}

/// A hold on the page's background. Slower than the system's long press,
/// so anything with its own long press wins.
class _PageHold extends LongPressGestureRecognizer {
  _PageHold() : super(duration: const Duration(milliseconds: 600));

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      VoiceHold.available &&
      VoiceHold.session.value == null &&
      !TutorialController.isShowing &&
      event.pointer != VoiceHold._offPointer &&
      super.isPointerAllowed(event) &&
      !VoiceHold._onControl(event.position, event.viewId) &&
      !VoiceHold._barOnScreen(event.viewId);
}

/// Wraps the whole app: on a screen without a bottom bar, holding the
/// background starts voice.
class VoiceHoldPage extends StatelessWidget {
  const VoiceHoldPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    gestures: {
      _PageHold: GestureRecognizerFactoryWithHandlers<_PageHold>(
        _PageHold.new,
        (r) =>
            r.onLongPressStart = (d) =>
                VoiceHold.begin(d.globalPosition, onPage: true),
      ),
    },
    child: child,
  );
}

/// A surface where a still finger means something else (drawing, an image
/// viewer, the camera): holding it never starts voice.
class VoiceHoldOff extends StatelessWidget {
  const VoiceHoldOff({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) => VoiceHold._offPointer = e.pointer,
    child: child,
  );
}

/// The inside of a bottom bar: hold it to talk. A violet wave sweeps out
/// from the finger and the bar listens until it is tapped.
class VoiceHoldBar extends StatefulWidget {
  const VoiceHoldBar({super.key, required this.child});

  final Widget child;

  @override
  State<VoiceHoldBar> createState() => _VoiceHoldBarState();
}

class _VoiceHoldBarState extends State<VoiceHoldBar> {
  @override
  void initState() {
    super.initState();
    VoiceHold._bars.add(this);
  }

  @override
  void dispose() {
    VoiceHold._bars.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    gestures: {
      _BarHold: GestureRecognizerFactoryWithHandlers<_BarHold>(
        _BarHold.new,
        (r) =>
            r.onLongPressStart = (d) =>
                VoiceHold.begin(d.globalPosition, onPage: false),
      ),
    },
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: _HoldReveal(
            onPage: false,
            builder: (context, wave) => ClipPath(
              clipper: const ShapeBorderClipper(shape: StadiumBorder()),
              child: CustomPaint(
                painter: _BarWave(wave, context.cru.ai),
                child: ClipPath(
                  clipper: _CircleClip(wave),
                  child: const _BarListening(),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// The same wave over a whole page, for a hold on a screen without a bar.
/// A tap anywhere stops.
class VoiceHoldScrim extends StatelessWidget {
  const VoiceHoldScrim({super.key});

  @override
  Widget build(BuildContext context) => _HoldReveal(
    onPage: true,
    builder: (context, wave) => CustomPaint(
      painter: _PageWave(wave, context.cru.ai),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewPaddingOf(context).bottom + CruSpace.s24,
          ),
          child: Opacity(
            opacity: wave.t,
            child: Material(
              type: MaterialType.transparency,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: context.cru.ai,
                  shape: const StadiumBorder(),
                ),
                child: const SizedBox(height: 52, width: 232, child: _Label()),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// One frame of the sweep.
@immutable
class _Wave {
  const _Wave({
    required this.from,
    required this.t,
    required this.flow,
    required this.loud,
  });

  /// Where the finger was, in this widget's coordinates.
  final Offset from;

  /// 0 just touched, 1 the wave has covered everything.
  final double t;

  /// Loops 0–1 while listening.
  final double flow;
  final double loud;

  /// The wave's radius at [t] on a surface of [size].
  double radius(Size size) {
    final dx = math.max(from.dx, size.width - from.dx);
    final dy = math.max(from.dy, size.height - from.dy);
    return math.sqrt(dx * dx + dy * dy) * t;
  }
}

/// Runs the sweep for the bar (or page) sessions: out from the finger when
/// one starts, back into it when it ends. While on, a tap stops it.
class _HoldReveal extends StatefulWidget {
  const _HoldReveal({required this.onPage, required this.builder});

  final bool onPage;
  final Widget Function(BuildContext context, _Wave wave) builder;

  @override
  State<_HoldReveal> createState() => _HoldRevealState();
}

class _HoldRevealState extends State<_HoldReveal>
    with TickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 260),
  )..addStatusListener(_onStatus);
  late final AnimationController _flow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  Offset _from = Offset.zero;

  bool get _mine => VoiceHold.session.value?.onPage == widget.onPage;

  @override
  void initState() {
    super.initState();
    VoiceHold.session.addListener(_sync);
  }

  @override
  void dispose() {
    VoiceHold.session.removeListener(_sync);
    _sweep.dispose();
    _flow.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) _flow.stop();
    if (mounted) setState(() {});
  }

  void _sync() {
    if (!mounted) return;
    if (_mine) {
      final at = VoiceHold.session.value!.at;
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize) _from = box.globalToLocal(at);
      if (MediaQuery.disableAnimationsOf(context)) {
        _sweep.value = 1;
      } else {
        _sweep.forward();
        _flow.repeat();
      }
    } else if (!_sweep.isDismissed) {
      _sweep.reverse();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_sweep.isDismissed) return const SizedBox.expand();
    return IgnorePointer(
      ignoring: !_mine,
      child: Semantics(
        button: true,
        label: 'Stop voice',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: VoiceHold.stop,
          // A swipe while listening must not move the bar underneath.
          onHorizontalDragStart: (_) {},
          child: AnimatedBuilder(
            animation: Listenable.merge([_sweep, _flow, VoiceHold.level]),
            builder: (context, _) => widget.builder(
              context,
              _Wave(
                from: _from,
                t: Curves.easeOutCubic.transform(_sweep.value),
                flow: _flow.value,
                loud: VoiceHold.level.value,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The bar filling with violet from the finger, a bright edge leading it,
/// then a light drifting across that swells with the voice.
class _BarWave extends CustomPainter {
  const _BarWave(this.wave, this.color);

  final _Wave wave;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = wave.radius(size);
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: wave.from, radius: radius)),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [Color.lerp(color, Colors.black, 0.3)!, color],
        ).createShader(rect),
    );
    final light = Rect.fromCircle(
      center: Offset(size.width * (1.6 * wave.flow - 0.3), size.height / 2),
      radius: size.height * (1.3 + wave.loud),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.16 + 0.24 * wave.loud),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(light),
    );
    canvas.restore();
    if (wave.t >= 1) return;
    final fade = 1 - wave.t;
    for (final (at, strength) in const [(1.0, 0.85), (0.7, 0.4)]) {
      canvas.drawCircle(
        wave.from,
        radius * at,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2 + 18 * fade
          ..color = Colors.white.withValues(alpha: strength * fade),
      );
    }
  }

  @override
  bool shouldRepaint(_BarWave old) => true;
}

/// Over a page: a ring running out from the finger, leaving a violet glow
/// along the foot of the screen.
class _PageWave extends CustomPainter {
  const _PageWave(this.wave, this.color);

  final _Wave wave;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final foot = Rect.fromLTRB(0, size.height * 0.6, size.width, size.height);
    canvas.drawRect(
      foot,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: (0.28 + 0.2 * wave.loud) * wave.t),
          ],
        ).createShader(foot),
    );
    if (wave.t >= 1) return;
    final radius = wave.radius(size);
    if (radius <= 0) return;
    final circle = Rect.fromCircle(center: wave.from, radius: radius);
    canvas.drawCircle(
      wave.from,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: 0),
            color.withValues(alpha: 0.4 * (1 - wave.t)),
          ],
          stops: const [0.6, 1],
        ).createShader(circle),
    );
  }

  @override
  bool shouldRepaint(_PageWave old) => true;
}

/// Shows its child only inside the wave, so the words arrive with it.
class _CircleClip extends CustomClipper<Path> {
  const _CircleClip(this.wave);

  final _Wave wave;

  @override
  Path getClip(Size size) => Path()
    ..addOval(Rect.fromCircle(center: wave.from, radius: wave.radius(size)));

  @override
  bool shouldReclip(_CircleClip old) => true;
}

class _BarListening extends StatelessWidget {
  const _BarListening();

  @override
  Widget build(BuildContext context) => const SizedBox.expand(child: _Label());
}

/// Sound bars and how to stop.
class _Label extends StatelessWidget {
  const _Label();

  static const _shape = [0.45, 0.8, 1.0, 0.7, 0.5];

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      ValueListenableBuilder<double>(
        valueListenable: VoiceHold.level,
        builder: (context, v, _) => SizedBox(
          height: 22,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, s) in _shape.indexed) ...[
                if (i > 0) const SizedBox(width: 3),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 90),
                  width: 3,
                  height: 6 + 16 * s * (0.35 + 0.65 * v),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(CruRadius.full),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(width: CruSpace.s12),
      Text('Tap to stop', style: MobileType.button.tint(Colors.white)),
    ],
  );
}

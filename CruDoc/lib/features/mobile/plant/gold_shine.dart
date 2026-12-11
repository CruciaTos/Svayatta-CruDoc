import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';

const _gold = Color(0xFFB8890F);
const _goldOnDark = Color(0xFFD9AE35);
const _glint = Color(0xFFF4D571);

/// Turns the text in [child] golden, with a faint glint that crosses it now
/// and then. For the goldfish, which few people get.
class GoldShine extends StatefulWidget {
  const GoldShine({super.key, required this.child});

  final Widget child;

  @override
  State<GoldShine> createState() => _GoldShineState();
}

class _GoldShineState extends State<GoldShine>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (LowEndMode.enabled.value || MediaQuery.disableAnimationsOf(context)) {
      _sweep.value = 0;
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gold = Theme.of(context).brightness == Brightness.dark
        ? _goldOnDark
        : _gold;
    return AnimatedBuilder(
      animation: _sweep,
      child: widget.child,
      builder: (context, child) {
        // It crosses in the first part of each turn, then rests off the end.
        final across = (_sweep.value / 0.4).clamp(0.0, 1.0);
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            colors: [gold, _glint, gold],
            stops: const [0.38, 0.5, 0.62],
            transform: _Slide(across * 1.4 - 0.7),
          ).createShader(bounds),
          child: child,
        );
      },
    );
  }
}

/// Moves a gradient sideways by a share of the width it fills.
class _Slide extends GradientTransform {
  const _Slide(this.share);

  final double share;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * share, 0, 0);
}

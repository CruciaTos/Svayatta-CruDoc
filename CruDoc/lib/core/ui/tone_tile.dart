import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The large tile over what an empty page says.
class EmptyTile extends StatelessWidget {
  const EmptyTile(this.icon, {super.key});

  final CruIconData icon;

  @override
  Widget build(BuildContext context) => ToneTile(icon: icon, size: 60);
}

/// A page lit from the top by its part's colour.
class ToneWashPage extends StatelessWidget {
  const ToneWashPage({super.key, required this.tone, required this.child});

  final TileTone tone;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          (c.isEvening ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarContrastEnforced: false,
              ),
      child: Material(
        color: c.canvas,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.4],
              colors: [
                Color.alphaBlend(tone.light.withValues(alpha: 0.24), c.canvas),
                c.canvas,
              ],
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

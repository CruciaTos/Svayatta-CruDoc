import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The colour of the page around a widget, for its empty state and tiles.
class PageTone extends InheritedWidget {
  const PageTone({super.key, required this.tone, required super.child});

  final TileTone tone;

  static TileTone of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageTone>()?.tone ??
      TileTone.story;

  @override
  bool updateShouldNotify(PageTone oldWidget) => tone != oldWidget.tone;
}

/// What an empty page says, under a tile in the page's colour.
class EmptyTile extends StatelessWidget {
  const EmptyTile(this.icon, {super.key});

  final CruIconData icon;

  @override
  Widget build(BuildContext context) =>
      ToneTile(icon: icon, tone: PageTone.of(context), size: 60);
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
          child: PageTone(tone: tone, child: child),
        ),
      ),
    );
  }
}

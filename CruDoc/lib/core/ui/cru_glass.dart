import 'dart:ui';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/ui/ios_style.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';

/// Frosted translucent bar background on iPhone when Low-end mode is off;
/// passes [child] through on its solid background everywhere else.
class CruGlass extends StatelessWidget {
  const CruGlass({
    super.key,
    required this.child,
    this.radius,
    this.topHairline = false,
    this.bottomHairline = false,
    this.fallbackColor,
    this.fallbackDecoration,
  });

  final Widget child;
  final BorderRadius? radius;
  final bool topHairline;
  final bool bottomHairline;
  final Color? fallbackColor;
  final Decoration? fallbackDecoration;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: LowEndMode.enabled,
      builder: (context, _, _) {
        final c = context.cru;
        if (!iosGlass) {
          Widget fallback = child;
          if (fallbackDecoration != null) {
            fallback = DecoratedBox(
              decoration: fallbackDecoration!,
              child: fallback,
            );
          } else if (fallbackColor != null) {
            fallback = ColoredBox(color: fallbackColor!, child: fallback);
          }
          if (radius != null &&
              (fallbackDecoration != null || fallbackColor != null)) {
            fallback = ClipRRect(borderRadius: radius!, child: fallback);
          }
          return fallback;
        }

        Widget body = child;
        if (topHairline || bottomHairline) {
          body = DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(
                top: topHairline
                    ? BorderSide(color: c.cardBorder, width: 0.5)
                    : BorderSide.none,
                bottom: bottomHairline
                    ? BorderSide(color: c.cardBorder, width: 0.5)
                    : BorderSide.none,
              ),
            ),
            child: body,
          );
        }

        return ClipRRect(
          borderRadius: radius ?? BorderRadius.zero,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface.withValues(alpha: 0.72),
              ),
              child: body,
            ),
          ),
        );
      },
    );
  }
}

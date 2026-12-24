import 'package:flutter/material.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A round button floating over the page: white for back, more and photo;
/// [primary] fills it for the page's one "add".
class FloatingRound extends StatelessWidget {
  const FloatingRound({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = CruSize.actionButton,
    this.iconSize = 22,
    this.primary = false,
  });

  final CruIconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool primary;

  /// The soft lift under everything that floats.
  static List<BoxShadow> lift(CruColors c) => [
    BoxShadow(
      color: CruBrand.ink900.withValues(alpha: c.isEvening ? 0.4 : 0.14),
      blurRadius: 18,
      offset: const Offset(0, 6),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fill = primary ? c.primaryButtonFill : c.surface;
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      tooltip: label,
      builder: (context, hovered) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: hovered ? cruHoverShade(fill, c) : fill,
          // At night the shadow alone doesn't lift it off the page.
          border: c.isEvening && !primary
              ? Border.all(color: c.separator)
              : null,
          boxShadow: lift(c),
        ),
        child: CruIcon(
          icon,
          size: iconSize,
          color: primary ? c.primaryButtonText : c.label,
        ),
      ),
    );
  }
}

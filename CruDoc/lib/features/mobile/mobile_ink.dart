import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

// What sits on the phone's ink cards, and on the home visit card once it has
// grown to the full screen.

/// The home-visit card colours.
abstract final class VisitInk {
  // WhatsApp's deep teal-greens, dark to light like the blue card.
  static const gradient = [Color(0xFF075E54), Color(0xFF128C7E)];
  static const border = Color(0xFF5CC9A7);
  static const accent = Color(0xFFCFF3E6);
}

/// A whole page in shades of its card's colour: light at the top, deep at the
/// bottom, with two soft glows, the way Apple Music fills the screen from the
/// cover.
class InkPage {
  const InkPage._(this._ground, this._glow, this._low, this.colors);

  final List<Color> _ground;
  final Color _glow, _low;
  final CruColors colors;

  static final blue = InkPage._(
    const [Color(0xFF20439C), Color(0xFF142B6D), Color(0xFF0B1840)],
    const Color(0xFF4F8DF7),
    const Color(0xFF1B6FC2),
    CruColors.shades(
      deep: const Color(0xFF0B1840),
      soft: const Color(0xFFC0D3FF),
      chosen: const Color(0xFFA6C3FF),
      button: MobileBlue.neon,
      buttonText: Colors.white,
    ),
  );

  static final visit = InkPage._(
    const [Color(0xFF0A5E54), Color(0xFF074038), Color(0xFF042825)],
    const Color(0xFF2FB594),
    const Color(0xFF12808C),
    CruColors.shades(
      deep: const Color(0xFF042825),
      soft: const Color(0xFFBFEBDD),
      chosen: const Color(0xFF8FE0C6),
      button: const Color(0xFF3CC6A2),
      buttonText: const Color(0xFF042825),
    ),
  );

  Widget wash() => Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: _ground,
            stops: const [0, 0.45, 1],
          ),
        ),
      ),
      // Any brighter and the small text over them drops below 4.5:1.
      _spot(_glow, const Alignment(0.9, -1.05), 0.3),
      _spot(_low, const Alignment(-1.1, 0.75), 0.26),
    ],
  );

  static Widget _spot(Color c, Alignment at, double alpha) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: at,
        radius: 1.1,
        colors: [
          c.withValues(alpha: alpha),
          c.withValues(alpha: 0),
        ],
      ),
    ),
  );
}

/// A small see-through pill on the ink card.
class MobileInkPill extends StatelessWidget {
  const MobileInkPill(this.text, {super.key, required this.color, this.icon});

  final String text;
  final Color color;
  final CruIconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s10),
      decoration: ShapeDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            CruIcon(icon!, size: 14, strokeWidth: 2.2, color: color),
            const SizedBox(width: CruSpace.s6),
          ],
          Text(text, style: MobileType.caption.w600.tabular.tint(color)),
        ],
      ),
    );
  }
}

/// The ink card's action: see-through with a white border, not a white
/// block.
class MobileInkButton extends StatelessWidget {
  const MobileInkButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.quiet = false,
  });

  /// The lesser choice beside the main one: lower, with no outline.
  final bool quiet;

  final String label;
  final CruIconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: () {
        MobileHaptics.commit();
        onPressed();
      },
      semanticLabel: label,
      builder: (context, _) => Container(
        height: quiet ? 44 : 52,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s20),
        decoration: ShapeDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          shape: StadiumBorder(
            side: quiet
                ? BorderSide.none
                : BorderSide(
                    color: Colors.white.withValues(alpha: 0.85),
                    width: 1.4,
                  ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(icon, size: 16, strokeWidth: 2.4, color: Colors.white),
            const SizedBox(width: CruSpace.s8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileType.callout.copyWith(
                  fontSize: 16,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

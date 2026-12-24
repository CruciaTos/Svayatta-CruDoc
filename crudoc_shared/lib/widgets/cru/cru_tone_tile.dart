import 'package:flutter/material.dart';

import 'package:crudoc_shared/theme/cru_theme.dart';
import 'package:crudoc_shared/widgets/cru/cru_card.dart';
import 'package:crudoc_shared/widgets/cru/cru_icons.dart';

/// The colours that tell parts of a page apart: on icon tiles, and as the
/// soft light at the top of a page.
enum TileTone {
  story(Color(0xFF4FA3F7), Color(0xFF2F7FE0)),
  health(Color(0xFFEE86AE), Color(0xFFD14F84)),
  safety(Color(0xFFF5AE58), Color(0xFFE08429)),
  range(Color(0xFF45C1E0), Color(0xFF1E93B8)),
  nerves(Color(0xFFEFC050), Color(0xFFCF9216)),
  tests(Color(0xFF9DB1CC), Color(0xFF647C9E)),
  opinion(Color(0xFF7590FA), Color(0xFF4059D6)),
  treat(Color(0xFF45CBA6), Color(0xFF1F9C7B)),

  /// Allergies and deleting for good only.
  allergy(Color(0xFFF27E82), Color(0xFFD23B42)),

  /// AI only.
  ai(Color(0xFFB794F0), Color(0xFF8250CB));

  const TileTone(this.light, this.deep);
  final Color light;
  final Color deep;

  /// The light it throws on a page.
  Color wash(CruColors c) => Color.alphaBlend(
    light.withValues(alpha: c.isEvening ? 0.16 : 0.2),
    c.surface,
  );
}

/// A white glyph on its part's colour.
class ToneTile extends StatelessWidget {
  const ToneTile({
    super.key,
    required this.icon,
    required this.tone,
    this.size = CruSize.iconTile,
  });

  final CruIconData icon;
  final TileTone tone;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: ShapeDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [tone.light, tone.deep],
      ),
      shape: cruShape(size * CruRadius.iconTile / CruSize.iconTile),
    ),
    child: CruIcon(
      icon,
      size: size * 20 / CruSize.iconTile,
      strokeWidth: 2,
      color: CruBrand.white,
    ),
  );
}

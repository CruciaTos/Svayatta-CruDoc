import 'package:flutter/material.dart';

import 'package:crudoc_shared/theme/cru_theme.dart';
import 'package:crudoc_shared/widgets/cru/cru_card.dart';
import 'package:crudoc_shared/widgets/cru/cru_icons.dart';

/// The colours that tell parts of a page apart: on icon tiles, and as the
/// soft light at the top of a page. On an icon the colour says what the thing
/// is about, by the second set of names below: use those for icons. Both ends of each stay fully saturated: a
/// greyer, darker end looks muddy.
enum TileTone {
  story(Color(0xFF45A1FF), Color(0xFF0A6CFF)),
  health(Color(0xFFFF7DB0), Color(0xFFF2307F)),
  safety(Color(0xFFFFB13D), Color(0xFFFF7A00)),
  range(Color(0xFF3CCBFF), Color(0xFF0A9BEF)),
  nerves(Color(0xFFFFD03B), Color(0xFFF5A300)),
  tests(Color(0xFF8E9DB8), Color(0xFF5C6D8E)),
  opinion(Color(0xFF8583FF), Color(0xFF5046F0)),
  treat(Color(0xFF45DB74), Color(0xFF12AE4B)),

  /// Messages.
  chat(Color(0xFF2FDCC6), Color(0xFF00A99B)),

  /// Allergies and deleting for good only.
  allergy(Color(0xFFFF7A70), Color(0xFFF0323C)),

  /// AI only.
  ai(Color(0xFFBF85FF), Color(0xFF8A3FF5));

  const TileTone(this.light, this.deep);
  final Color light;
  final Color deep;

  /// Blue: people and their visits.
  static const people = story;

  /// Pink: the body, and examining it.
  static const body = health;

  /// Indigo: treatment.
  static const treatment = opinion;

  /// Yellow: medicines, stock and lab work.
  static const supplies = nerves;

  /// Cyan: pictures and files.
  static const files = range;

  /// Teal: messages, calls and voice.
  static const messages = chat;

  /// Green: money, and what is done.
  static const money = treat, done = treat;

  /// Slate: paperwork, settings and plain tools.
  static const papers = tests;

  /// Orange: pain, warnings and what is waiting.
  static const attention = safety;

  /// The light it throws on a page.
  Color wash(CruColors c) => Color.alphaBlend(
    light.withValues(alpha: c.isEvening ? 0.16 : 0.2),
    c.surface,
  );
}

/// A glyph in its part's colour on a white tile. The thin outline keeps the
/// tile's shape on a white card.
class ToneTile extends StatelessWidget {
  const ToneTile({
    super.key,
    required this.icon,
    this.tone,
    this.size = CruSize.iconTile,
  });

  final CruIconData icon;

  /// Only to say a state (waiting, done, allergy) or to match a page; left out,
  /// the icon's own colour.
  final TileTone? tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final tone = this.tone ?? icon.tone;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: c.isEvening ? c.inset : CruBrand.white,
        shape: cruShape(
          size * CruRadius.iconTile / CruSize.iconTile,
          side: BorderSide(color: c.cardBorder),
        ),
      ),
      child: CruIcon(
        icon,
        size: size * 20 / CruSize.iconTile,
        strokeWidth: 2,
        color: c.isEvening ? tone.light : tone.deep,
      ),
    );
  }
}

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Dental stroke icons in the Calm Clinical style (24-unit viewBox).
abstract final class DentalIcons {
  static const tooth = CruIconData.glyph(PhosphorIconsRegular.tooth);

  /// The tooth chart: upper and lower teeth in two rows.
  // Kept drawn: no Phosphor match.
  static const chart = CruIconData(
    '',
    subject: TileTone.body,
    rects: [
      (3, 5.5, 3.5, 5.5, 1.5),
      (7.83, 5.5, 3.5, 5.5, 1.5),
      (12.67, 5.5, 3.5, 5.5, 1.5),
      (17.5, 5.5, 3.5, 5.5, 1.5),
      (3, 13, 3.5, 5.5, 1.5),
      (7.83, 13, 3.5, 5.5, 1.5),
      (12.67, 13, 3.5, 5.5, 1.5),
      (17.5, 13, 3.5, 5.5, 1.5),
    ],
  );

  /// Sterilization: a shield with a tick.
  static const shield = CruIconData.glyph(PhosphorIconsRegular.shieldCheck);

  /// Treatment plans: a clipboard.
  static const plan = CruIconData.glyph(PhosphorIconsRegular.clipboardText);

  /// Back to the starting view.
  static const reset = CruIconData.glyph(PhosphorIconsRegular.arrowCounterClockwise);

  /// Procedures: a list.
  static const procedures = CruIconData.glyph(PhosphorIconsRegular.listBullets);
}

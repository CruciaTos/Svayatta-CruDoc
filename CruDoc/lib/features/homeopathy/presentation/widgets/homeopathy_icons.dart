import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Stroke icons for the homeopathy case sheet, drawn like [CruIcons]
/// (24-unit viewBox, round caps), so the sections match the rest of the app.
abstract final class HomeopathyIcons {
  /// A. Case overview.
  static const clipboard = CruIconData.glyph(PhosphorIconsRegular.clipboardText);

  /// B. Chief complaint: where it hurts.
  static const target = CruIconData.glyph(PhosphorIconsRegular.target);

  /// C. Modalities: what makes it better or worse.
  static const sliders = CruIconData.glyph(PhosphorIconsRegular.sliders);

  /// D. Generals and thermal state.
  static const thermometer = CruIconData.glyph(PhosphorIconsRegular.thermometer);

  /// E. Physical symptoms by system.
  static const pulse = CruIconData.glyph(PhosphorIconsRegular.pulse);

  /// F. Female history; Female & endocrine questionnaire.
  static const female = CruIconData.glyph(PhosphorIconsRegular.genderFemale);

  /// G. Mental & emotional state.
  static const heart = CruIconData.glyph(PhosphorIconsRegular.heart);

  /// Detailed personality (Q1–Q18).
  static const person = CruIconData.glyph(PhosphorIconsRegular.user);

  /// H. Dreams & sleep.
  static const moon = CruIconData.glyph(
    PhosphorIconsRegular.moon,
    subject: TileTone.body, // sleep
  );

  /// Childhood history; Children questionnaire.
  static const child = CruIconData.glyph(PhosphorIconsRegular.smiley);

  /// I. Sexual history (locked until opened).
  static const lock = CruIconData.glyph(PhosphorIconsRegular.lock);

  /// J. Past medical & family history.
  static const history = CruIconData.glyph(PhosphorIconsRegular.clockCounterClockwise);

  /// K. Physical examination.
  static const stethoscope = CruIconData.glyph(PhosphorIconsRegular.stethoscope);

  /// L. Investigations & lab reports.
  static const flask = CruIconData.glyph(PhosphorIconsRegular.flask);

  /// M. Strange, rare & peculiar symptoms.
  static const star = CruIconData.glyph(PhosphorIconsRegular.star);

  /// N. Repertorization & remedy.
  static const pill = CruIconData.glyph(PhosphorIconsRegular.pill);

  /// O. Follow-up.
  static const refresh = CruIconData.glyph(PhosphorIconsRegular.arrowsClockwise);

  /// Acute questionnaire.
  static const bolt = CruIconData.glyph(PhosphorIconsRegular.lightning);

  /// Unlock a protected section.
  static const eye = CruIconData.glyph(PhosphorIconsRegular.eye);

  /// Email on the contact card.
  static const mail = CruIconData.glyph(PhosphorIconsRegular.envelopeSimple);
}

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Icons for the To-do page (24-unit stroke paths, like CruIcons).
abstract final class TodoIcons {
  /// A ticked box: the page's own icon.
  static const check = CruIconData.glyph(PhosphorIconsRegular.checkSquare);

  /// A push pin.
  static const pin = CruIconData.glyph(PhosphorIconsRegular.pushPin);

  /// The same pin, filled (pinned).
  static const pinFilled = CruIconData.glyph(PhosphorIconsFill.pushPin);

  /// Circular arrows: repeats.
  static const repeat = CruIconData.glyph(PhosphorIconsRegular.repeat);
}

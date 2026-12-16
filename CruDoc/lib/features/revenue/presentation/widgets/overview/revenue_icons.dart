import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Icons the Revenue design uses that `CruIcons` doesn't have yet
/// (requested in design/clinic-redesign/NEEDS.md, Builder 4). Paths are
/// copied from html/Revenue.dc.html.
abstract final class RevenueIcons {
  /// Receipt: "Record expense" and money-out rows.
  static const CruIconData receipt = CruIconData.glyph(PhosphorIconsRegular.receipt);

  /// Chat bubble: "Send reminders on WhatsApp".
  static const CruIconData chat = CruIconData.glyph(PhosphorIconsRegular.chatCircle);
}

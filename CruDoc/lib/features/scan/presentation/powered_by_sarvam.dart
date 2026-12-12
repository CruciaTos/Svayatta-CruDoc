import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Sarvam AI's attribution, as its brand guidelines ask: the original
/// logomark (black on light, white on dark, never altered) beside the
/// wording "Powered by Sarvam AI", small and quiet. With [link] it opens
/// sarvam.ai. [label] stays "Powered by Sarvam AI" except where Sarvam's
/// reading is shown ("Read by Sarvam AI").
class PoweredBySarvam extends StatelessWidget {
  const PoweredBySarvam({
    super.key,
    this.label = 'Powered by Sarvam AI',
    this.color,
    this.onDark = false,
    this.link = false,
  });

  final String label;

  /// The words' colour; the surface's secondary ink when null.
  final Color? color;

  /// On a dark surface: the white mark.
  final bool onDark;

  /// Tapping opens sarvam.ai.
  final bool link;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? context.cru.label2;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          onDark
              ? 'assets/images/sarvam/sarvam_white.png'
              : 'assets/images/sarvam/sarvam_black.png',
          width: 14,
          height: 14,
          fit: BoxFit.contain,
          semanticLabel: 'Sarvam AI',
        ),
        const SizedBox(width: CruSpace.s6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CruType.caption.tint(ink),
          ),
        ),
      ],
    );
    if (!link) return row;
    return CruPressable(
      onTap: () => launchUrl(
        Uri.parse('https://www.sarvam.ai'),
        mode: LaunchMode.externalApplication,
      ),
      semanticLabel: '$label. Opens sarvam.ai',
      builder: (context, _) => row,
    );
  }
}

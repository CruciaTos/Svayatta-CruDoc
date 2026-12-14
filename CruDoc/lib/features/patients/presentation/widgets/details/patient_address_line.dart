import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/utils/maps_link.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The patient's home address, for the details header: typed text as text, a
/// Maps link as "Maps location" that opens the link. Nothing at all when no
/// address is saved.
class PatientAddressLine extends StatelessWidget {
  const PatientAddressLine({
    super.key,
    required this.address,
    required this.style,
    this.linkColor,
    this.maxLines = 2,
  });

  final String address;
  final TextStyle style;

  /// Colour of the "Maps location" link; defaults to the accent text colour.
  final Color? linkColor;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final text = address.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    if (!looksLikeMapsLink(text)) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }
    final color = linkColor ?? context.cru.accentText;
    return CruPressable(
      onTap: () => launchUrl(
        Uri.parse(normalizedMapsLink(text)),
        mode: LaunchMode.externalApplication,
      ),
      scaleOnPress: false,
      semanticLabel: 'Open home location in Maps',
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text('Maps location', style: style.copyWith(color: color)),
      ),
    );
  }
}

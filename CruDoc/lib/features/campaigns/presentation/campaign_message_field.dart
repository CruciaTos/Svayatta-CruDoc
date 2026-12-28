import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/campaigns/data/services/campaign_tokens.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The message box, with the buttons that drop a name into it.
///
/// What the doctor writes is plain English: `Dear [Patient name],`. The
/// brackets are coloured so it is clear they stand for something, and
/// [campaignMessageForStorage] turns them into the `{{patient_name}}` the
/// sender understands.
class CampaignMessageField extends StatelessWidget {
  const CampaignMessageField({
    super.key,
    required this.controller,
    this.maxLines = 5,
    this.onInsert,
  });

  final CampaignMessageController controller;
  final int maxLines;

  /// Called after a name is dropped in, so a parent can rebuild its preview.
  final VoidCallback? onInsert;

  void _insert(CampaignToken token) {
    final text = controller.text;
    final selection = controller.selection;
    final piece = token.display;
    if (selection.start >= 0) {
      controller.value = TextEditingValue(
        text: text.replaceRange(selection.start, selection.end, piece),
        selection: TextSelection.collapsed(
          offset: selection.start + piece.length,
        ),
      );
    } else {
      controller.text = text.isEmpty ? piece : '$text $piece';
    }
    onInsert?.call();
  }

  @override
  Widget build(BuildContext context) {
    return CruTextField(
      label: 'Message',
      controller: controller,
      maxLines: maxLines,
      hint:
          'Dear [Patient name],\n\nWe are holding a free checkup camp at '
          '[Clinic name] this Sunday.',
      help: 'The names in blue fill in for each patient.',
      validator: (v) => (v ?? '').trim().isEmpty ? 'Write the message.' : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final token in kCampaignTokens) ...[
            if (token != kCampaignTokens.first)
              const SizedBox(width: CruSpace.s6),
            CruCapsuleButton(
              label: token.chip,
              semanticLabel: 'Insert ${token.name}',
              icon: CruIcons.plus,
              onPressed: () => _insert(token),
            ),
          ],
        ],
      ),
    );
  }
}

/// Paints the known `[tokens]` in the accent, so they read as one piece
/// rather than as words the patient will be sent.
class CampaignMessageController extends TextEditingController {
  CampaignMessageController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final matches = campaignTokenMatches(text);
    if (matches.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final accent = context.cru.accent;
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in matches) {
      if (m.start > at) {
        spans.add(TextSpan(text: text.substring(at, m.start), style: style));
      }
      spans.add(
        TextSpan(
          text: m[0],
          style: (style ?? const TextStyle()).copyWith(
            color: accent,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      at = m.end;
    }
    if (at < text.length) {
      spans.add(TextSpan(text: text.substring(at), style: style));
    }
    return TextSpan(style: style, children: spans);
  }
}

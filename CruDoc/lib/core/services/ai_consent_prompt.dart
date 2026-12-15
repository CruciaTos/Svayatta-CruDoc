import 'package:flutter/material.dart' hide showDialog;

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

bool _askingAiConsent = false;

/// Prompts once after the first sign-in for consent to send data to cloud AI
/// providers, if the doctor has not answered yet.
Future<void> askAiConsentOnce(BuildContext context) async {
  if (_askingAiConsent || !context.mounted) return;
  _askingAiConsent = true;
  try {
    final consent = await AiConsent.read();
    if (consent != null || !context.mounted) return;
    final allowed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PatientDialog(
        title: 'Use AI features?',
        cancelLabel: 'Not now',
        confirmLabel: 'Allow',
        onConfirm: () => Navigator.of(ctx).pop(true),
        body: Text(
          'CruDoc can use AI to write session notes from your recordings, '
          'understand voice commands, read scanned pages and X-rays, and '
          'fill forms. When you use these, the audio, text or image you give '
          'it, which can include patient details, is sent for processing to '
          "Google's Gemini, to Sarvam AI (Indian languages and scanned "
          "pages), and to CruDoc's own assistant server. You can change this "
          'any time in Settings > AI assistance.',
          style: CruType.text.tint(ctx.cru.label2),
        ),
      ),
    );
    await AiConsent.set(allowed ?? false);
  } finally {
    _askingAiConsent = false;
  }
}

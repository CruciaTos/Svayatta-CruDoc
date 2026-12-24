import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';

/// "Tell patient", for the notice after [visit] is cancelled: opens WhatsApp
/// with the message written. Null without a number to send it to.
SnackBarAction? tellCancelledAction(
  WidgetRef ref, {
  required Visit visit,
  required Patient? patient,
}) {
  if (patient == null ||
      !WhatsAppTemplateService.isValidWhatsAppPhone(patient.phone)) {
    return null;
  }
  final url = WhatsAppTemplateService.buildDirectWhatsAppUrl(
    rawPhone: patient.phone,
    message: WhatsAppTemplateService.buildCancellationMessage(
      visit: visit,
      patient: patient,
      clinicName: ref.read(activeClinicProvider).value?.name ?? 'your clinic',
    ),
  );
  if (url == null) return null;
  return SnackBarAction(
    label: 'Tell patient',
    onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication),
  );
}

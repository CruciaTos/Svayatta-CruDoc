import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/messaging/data/providers/reminder_settings_providers.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';

/// Who tells patients an urgent patient made them much later: the server by
/// itself (the default), or the doctor from a list. One choice per clinic,
/// at `clinics/{tenant}/doc_settings/messages`, which all its staff can read.

const _field = 'delayMessagesByHand';

String? get _tenant {
  final t = ClinicSession.instance.tenantId;
  return t == null || t.isEmpty || t == kLocalDoctorId ? null : t;
}

DocumentReference<Map<String, dynamic>> _clinic(String tenant) =>
    FirebaseFirestore.instance.collection('clinics').doc(tenant);

/// Whether the clinic sends these by hand. Absent means it does not.
final delayMessagesByHandProvider = StreamProvider<bool>((ref) {
  ref.watch(clinicAccessProvider);
  final tenant = _tenant;
  if (tenant == null) return Stream.value(false);
  return _clinic(tenant)
      .collection('doc_settings')
      .doc('messages')
      .snapshots()
      .map((s) => s.data()?[_field] == true);
});

Future<void> setDelayMessagesByHand(bool byHand) async {
  final tenant = _tenant;
  if (tenant == null) return;
  // Offline, the write stays queued and never completes: don't wait.
  await _clinic(tenant)
      .collection('doc_settings')
      .doc('messages')
      .set({_field: byHand}, SetOptions(merge: true))
      .timeout(const Duration(seconds: 4), onTimeout: () {});
}

/// What the server can send with for this clinic.
typedef SendChannels = ({bool whatsApp, bool email});

/// The clinic's channels, not the signed-in person's. One that can't be read
/// (no permission, offline and never seen) counts as missing, so nobody is
/// said to have been messaged when they may not be.
final sendChannelsProvider = FutureProvider.autoDispose<SendChannels>((
  ref,
) async {
  final tenant = _tenant;
  if (tenant == null || !PlanModules.instance.isOn(kMessagingModule)) {
    return (whatsApp: false, email: false);
  }
  Future<bool> ready(Future<bool> Function() read) async {
    try {
      return await read().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('channel unknown: $e');
      return false;
    }
  }

  final (whatsApp, email) = await (
    ready(() async {
      final c = await ref
          .read(whatsAppCampaignServiceProvider)
          .watchConnection(tenant)
          .first;
      return c?.canSend ?? false;
    }),
    ready(() async {
      final s = await _clinic(
        tenant,
      ).collection('messaging_status').doc('gmail').get();
      return s.data()?['state'] == 'connected';
    }),
  ).wait;
  return (whatsApp: whatsApp, email: email);
});

final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Whether the server has a way to reach [patient].
bool canReach(SendChannels channels, Patient? patient) =>
    patient != null &&
    (channels.whatsApp &&
            WhatsAppTemplateService.buildDirectWhatsAppUrl(
                  rawPhone: patient.phone,
                  message: '',
                ) !=
                null ||
        channels.email && _email.hasMatch(patient.email.trim()));

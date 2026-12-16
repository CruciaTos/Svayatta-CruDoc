import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';

/// Client access to the per-clinic WhatsApp campaign backend.
///
/// WhatsApp campaigns are never sent from the client: it reads whether the
/// clinic's own number is connected (a server-written mirror) and hands a
/// campaign to the `enqueueCampaign` callable, which queues it on the outbox
/// and sends it server-side as the clinic. See functions/src/whatsapp-outbox.ts.
class WhatsAppCampaignService {
  WhatsAppCampaignService({
    FirebaseFirestore? firestore,
    CallableClient? functions,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       // CallableClient: the cloud_functions plugin has no Windows build.
       _functions = functions ?? CallableClient();

  final FirebaseFirestore _firestore;
  final CallableClient _functions;

  static const _connectionsCollection = 'whatsapp_connections';

  /// Live connection status for a clinic's own WhatsApp number.
  ///
  /// Emits null when the clinic has never connected a number.
  Stream<WhatsAppConnection?> watchConnection(String doctorId) {
    return _firestore
        .collection(_connectionsCollection)
        .doc(doctorId)
        .snapshots()
        .map(
          (snap) => snap.exists && snap.data() != null
              ? WhatsAppConnection.fromMap(snap.data()!)
              : null,
        );
  }

  /// Queues a WhatsApp campaign for server-side sending.
  ///
  /// Throws [CallableException] — notably `failed-precondition` when
  /// the clinic's number is not connected — which the caller surfaces.
  Future<WhatsAppEnqueueResult> enqueueCampaign({
    required String campaignId,
    required String message,
    required String clinicName,
    required String clinicPhone,
    required List<WhatsAppCampaignRecipient> recipients,
  }) async {
    // The server takes at most 1000 recipients a call; re-sends are idempotent.
    var queued = 0, alreadyQueued = 0;
    final skipped = <String, int>{};
    for (var i = 0; i < recipients.length || i == 0; i += 1000) {
      final res = await _functions.call('enqueueCampaign', {
        'campaignId': campaignId,
        'message': message,
        'clinicName': clinicName,
        'clinicPhone': clinicPhone,
        'recipients': [
          for (final r in recipients.skip(i).take(1000)) r.toMap(),
        ],
      });
      final part =
          WhatsAppEnqueueResult.fromMap(Map<String, dynamic>.from(res as Map));
      queued += part.queued;
      alreadyQueued += part.alreadyQueued;
      part.skipped.forEach((k, n) => skipped[k] = (skipped[k] ?? 0) + n);
    }
    return WhatsAppEnqueueResult(
      queued: queued,
      alreadyQueued: alreadyQueued,
      skipped: skipped,
    );
  }
}

/// One campaign recipient as the callable expects it.
class WhatsAppCampaignRecipient {
  const WhatsAppCampaignRecipient({
    required this.phone,
    required this.firstName,
    this.patientId,
  });

  final String? patientId;
  final String phone;
  final String firstName;

  factory WhatsAppCampaignRecipient.fromPatient(Patient p) =>
      WhatsAppCampaignRecipient(
        patientId: p.id,
        phone: p.phone,
        firstName: p.firstName,
      );

  Map<String, dynamic> toMap() => {
    'patientId': patientId,
    'phone': phone,
    'firstName': firstName,
  };
}

/// The clinic's WhatsApp connection, mirrored from the server.
class WhatsAppConnection {
  const WhatsAppConnection({
    required this.connected,
    required this.status,
    this.displayPhoneNumber,
    this.verifiedName,
    this.needsReauth = false,
  });

  final bool connected;

  /// connected | reauth_required | disconnected | pending_register
  final String status;
  final String? displayPhoneNumber;
  final String? verifiedName;
  final bool needsReauth;

  bool get canSend => connected && !needsReauth;

  factory WhatsAppConnection.fromMap(Map<String, dynamic> map) {
    return WhatsAppConnection(
      connected: map['connected'] as bool? ?? false,
      status: map['status'] as String? ?? 'disconnected',
      displayPhoneNumber: map['displayPhoneNumber'] as String?,
      verifiedName: map['verifiedName'] as String?,
      needsReauth: map['needsReauth'] as bool? ?? false,
    );
  }
}

/// The result the `enqueueCampaign` callable returns.
class WhatsAppEnqueueResult {
  const WhatsAppEnqueueResult({
    required this.queued,
    required this.alreadyQueued,
    required this.skipped,
  });

  /// Newly queued messages.
  final int queued;

  /// Messages a prior call already queued (idempotent re-send).
  final int alreadyQueued;

  /// Skip reason → count (invalid_or_missing_phone, no_patient_name,
  /// opted_out, duplicate).
  final Map<String, int> skipped;

  int get totalSkipped => skipped.values.fold(0, (s, n) => s + n);

  factory WhatsAppEnqueueResult.fromMap(Map<String, dynamic> map) {
    final rawSkipped = map['skipped'];
    final skipped = <String, int>{};
    if (rawSkipped is Map) {
      rawSkipped.forEach((key, value) {
        skipped['$key'] = (value as num?)?.toInt() ?? 0;
      });
    }
    return WhatsAppEnqueueResult(
      queued: (map['queued'] as num?)?.toInt() ?? 0,
      alreadyQueued: (map['alreadyQueued'] as num?)?.toInt() ?? 0,
      skipped: skipped,
    );
  }
}

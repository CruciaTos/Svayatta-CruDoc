import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// A WhatsApp follow-up the server could not finish: the clinic has to
/// reach the patient itself (followup_requests, status needs_clinic).
@immutable
class FollowUpNeedsClinic {
  const FollowUpNeedsClinic({
    required this.id,
    required this.patientId,
    required this.reason,
    required this.targetDate,
    required this.at,
  });

  final String id;
  final String patientId;

  /// no_free_slot, send_failed, send_rejected, patient_declined or
  /// unresolved_replies.
  final String reason;

  /// The follow-up day the patient was being booked for.
  final DateTime? targetDate;

  /// When it was handed to the clinic.
  final DateTime at;

  /// One plain line, no jargon.
  String get line {
    final day = targetDate == null
        ? null
        : DateFormat('EEE d MMM').format(targetDate!);
    return switch (reason) {
      'patient_declined' => 'Declined the follow-up',
      'no_free_slot' =>
        day == null ? 'No free time for the follow-up' : 'No free time on $day',
      'send_failed' || 'send_rejected' => "Couldn't send the WhatsApp",
      _ => "Didn't pick a time",
    };
  }

  static FollowUpNeedsClinic? fromDoc(
    QueryDocumentSnapshot<Map<String, dynamic>> d,
  ) {
    final m = d.data();
    if (m['clinicHandledAt'] != null) return null;
    final patientId = m['patientId'];
    if (patientId is! String || patientId.isEmpty) return null;
    final ts = m['updatedAt'];
    final target = m['targetDate'];
    return FollowUpNeedsClinic(
      id: d.id,
      patientId: patientId,
      reason: (m['needsClinicReason'] as String?) ?? '',
      targetDate: target is String ? DateTime.tryParse(target) : null,
      at: ts is Timestamp ? ts.toDate() : DateTime.now(),
    );
  }
}

/// Follow-ups waiting on this clinic. Empty while offline or when the
/// rules refuse the read.
final followUpsNeedingClinicProvider =
    StreamProvider<List<FollowUpNeedsClinic>>((ref) async* {
      final clinicId = ref.watch(clinicAccessProvider).value?.clinicId;
      if (clinicId == null || clinicId.isEmpty) {
        yield const [];
        return;
      }
      try {
        yield* FirebaseFirestore.instance
            .collection('followup_requests')
            .where('doctorId', isEqualTo: clinicId)
            .where('status', isEqualTo: 'needs_clinic')
            .snapshots()
            .map((s) {
              final list = [
                for (final d in s.docs) ?FollowUpNeedsClinic.fromDoc(d),
              ]..sort((a, b) => b.at.compareTo(a.at));
              return list;
            });
      } catch (_) {
        yield const [];
      }
    });

/// Marks one handled so it leaves Notifications and the bell dot.
Future<void> markFollowUpHandled(String requestId) {
  return FirebaseFirestore.instance
      .collection('followup_requests')
      .doc(requestId)
      .update({
        'clinicHandledAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
}

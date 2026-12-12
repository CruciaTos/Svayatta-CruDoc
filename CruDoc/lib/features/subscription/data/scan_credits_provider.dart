import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// The clinic's Sarvam page credits, live. `scan_credits/{clinicId}` is
/// written only by the server (a purchase adds, each page read takes one);
/// no document means no credits.
final scanCreditsProvider = StreamProvider<int>((ref) {
  final access = ref.watch(clinicAccessProvider).value;
  final clinic = access?.clinicId ?? ClinicSession.instance.tenantId;
  if (clinic == null) return Stream.value(0);
  return FirebaseFirestore.instance
      .collection('scan_credits')
      .doc(clinic)
      .snapshots()
      .map((snap) => (snap.data()?['balance'] as num?)?.toInt() ?? 0);
});

/// A balance below this gets "N credits left" in the island after a read.
const scanCreditsLow = 10;

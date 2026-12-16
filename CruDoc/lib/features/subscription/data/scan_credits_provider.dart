import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// Raw Sarvam page credits stream (`null` when `scan_credits/{clinicId}` does
/// not exist yet). Shared so advisor and UI listen once.
final scanCreditsMaybeProvider = StreamProvider<int?>((ref) {
  final access = ref.watch(clinicAccessProvider).value;
  final clinic = access?.clinicId ?? ClinicSession.instance.tenantId;
  if (clinic == null || clinic.isEmpty) return Stream.value(null);
  return FirebaseFirestore.instance
      .collection('scan_credits')
      .doc(clinic)
      .snapshots()
      .map((snap) {
        if (!snap.exists) return null;
        return (snap.data()?['balance'] as num?)?.toInt() ?? 0;
      });
});

/// The clinic's Sarvam page credits, live. `scan_credits/{clinicId}` is
/// written only by the server (a purchase adds, each page read takes one);
/// no document means no credits.
final scanCreditsProvider = FutureProvider<int>((ref) async {
  final int? balance = await ref.watch(scanCreditsMaybeProvider.future);
  return balance ?? 0;
});

/// A balance below this gets "N credits left" in the island after a read.
const scanCreditsLow = 10;

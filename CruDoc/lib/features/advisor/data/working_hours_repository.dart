import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';

/// The clinic's working hours at `clinics/{tenant}/doc_settings/hours`,
/// with a copy on the device. A doctor without a clinic account keeps only
/// the device copy.
class WorkingHoursRepository {
  WorkingHoursRepository._();
  static final instance = WorkingHoursRepository._();

  String? get _tenant {
    final t = ClinicSession.instance.tenantId;
    if (t == null || t.isEmpty || t == kLocalDoctorId) return null;
    return t;
  }

  String _key(String? tenant) => 'advisor.hours.${tenant ?? 'local'}';

  DocumentReference<Map<String, dynamic>> _doc(String tenant) =>
      FirebaseFirestore.instance
          .collection('clinics')
          .doc(tenant)
          .collection('doc_settings')
          .doc('hours');

  Future<WorkingHours?> _cached(String? tenant) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(tenant));
      if (raw == null) return null;
      return WorkingHours.fromMap(jsonDecode(raw) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('working hours cache unreadable: $e');
      return null;
    }
  }

  Future<void> _cache(String? tenant, WorkingHours hours) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(tenant), jsonEncode(hours.toMap()));
    } catch (e) {
      debugPrint('working hours not cached: $e');
    }
  }

  /// The cached working hours on this device, or null if none saved yet.
  Future<WorkingHours?> cachedOnce() => _cached(_tenant);

  /// The saved hours (null when none were ever saved): the device copy
  /// first, then the clinic's.
  Stream<WorkingHours?> watch() async* {
    final tenant = _tenant;
    yield await _cached(tenant);
    if (tenant == null) return;
    try {
      await for (final snap in _doc(tenant).snapshots()) {
        final data = snap.data();
        if (data == null) continue;
        final hours = WorkingHours.fromMap(data);
        await _cache(tenant, hours);
        yield hours;
      }
    } catch (e) {
      // Offline or not allowed: the device copy stands.
      debugPrint('working hours stream failed: $e');
    }
  }

  /// Throws when the clinic refuses the write.
  Future<void> save(WorkingHours hours) async {
    final tenant = _tenant;
    if (tenant != null) {
      // Offline, the write stays queued and never completes: don't wait.
      await _doc(tenant)
          .set(hours.toMap(), SetOptions(merge: false))
          .timeout(const Duration(seconds: 4), onTimeout: () {});
    }
    await _cache(tenant, hours);
  }
}

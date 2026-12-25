/// What this device remembers about visits still to be paid for, the
/// notifications about them, and "No charge".
library;

import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notifications.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/revenue/domain/collect_due.dart';

/// The tracked visits, on this device only.
class CollectStore {
  CollectStore._();
  static const _key = 'payments.collectDue';

  static Future<List<CollectDue>> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const [];
      final cutoff = DateTime.now().subtract(collectKeep);
      return [
        for (final item in jsonDecode(raw) as List)
          if (CollectDue.fromJson(item) case final d?
              when d.finishedAt.isAfter(cutoff))
            d,
      ];
    } catch (e) {
      debugPrint('collect dues read failed: $e');
      return const [];
    }
  }

  static Future<void> put(CollectDue due) async => _write([
    for (final d in await read())
      if (d.visitId != due.visitId) d,
    due,
  ]);

  static Future<void> remove(String visitId) async => _write([
    for (final d in await read())
      if (d.visitId != visitId) d,
  ]);

  static Future<void> _write(List<CollectDue> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final d in list) d.toJson()]),
      );
    } catch (e) {
      debugPrint('collect dues save failed: $e');
    }
  }
}

int _nowId(String visitId) => stableAdvisorNoticeId('collect.now:$visitId');
int _laterId(String visitId) => stableAdvisorNoticeId('collect.later:$visitId');

Map<String, String> _data(CollectDue due) => {
  'type': kCollectNoticeType,
  'visitId': due.visitId,
};

/// The notifications about a visit's money. Each id is per visit, so showing
/// one again replaces it.
class CollectNotices {
  CollectNotices._();

  /// Phones keep a scheduled notification when the app is closed and can
  /// take it back. Elsewhere the watcher times it while the app runs.
  static bool get canSchedule =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// "Collect payment from …", now.
  static Future<void> now(CollectDue due) {
    final n = collectNotice(due);
    return PushNotifications.instance.show(
      id: _nowId(due.visitId),
      title: n.title,
      body: n.body,
      data: _data(due),
      actions: n.actions,
      forceSystemNotification: true,
    );
  }

  /// The one 20 minutes after finishing: scheduled on a phone.
  static Future<void> schedule(CollectDue due, {bool whatsApp = false}) async {
    final when = collectReminderAt(due, DateTime.now());
    if (!canSchedule || when == null) return;
    final n = collectNotice(due, reminder: true, whatsApp: whatsApp);
    await PushNotifications.instance.schedule(
      id: _laterId(due.visitId),
      title: n.title,
      body: n.body,
      when: when,
      data: _data(due),
      actions: n.actions,
    );
  }

  /// The same one, shown now (a device that cannot schedule).
  static Future<void> remind(CollectDue due, {bool whatsApp = false}) {
    final n = collectNotice(due, reminder: true, whatsApp: whatsApp);
    return PushNotifications.instance.show(
      id: _laterId(due.visitId),
      title: n.title,
      body: n.body,
      data: _data(due),
      actions: n.actions,
      forceSystemNotification: true,
    );
  }

  static Future<void> cancel(String visitId) async {
    await PushNotifications.instance.cancel(_nowId(visitId));
    await PushNotifications.instance.cancel(_laterId(visitId));
  }

  /// On sign-out: these name patients. Signing in again sets back the ones
  /// still owed.
  static Future<void> cancelAll() async {
    for (final due in await CollectStore.read()) {
      await cancel(due.visitId);
    }
  }
}

/// `clinics/{clinicId}/money/nudge_{visitId}`: the server says there that a
/// WhatsApp reminder is waiting; the app says `off` to stop it. Null without
/// a cloud clinic.
DocumentReference<Map<String, dynamic>>? _nudge(String visitId) {
  final tenant = ClinicSession.instance.tenantId;
  if (tenant == null || tenant.isEmpty || tenant == kLocalDoctorId) {
    return null;
  }
  return FirebaseFirestore.instance
      .collection('clinics')
      .doc(tenant)
      .collection('money')
      .doc('nudge_$visitId');
}

/// Whether the server will send this visit's WhatsApp reminder.
Stream<bool> watchCollectWhatsApp(String visitId) {
  try {
    final doc = _nudge(visitId);
    if (doc == null) return const Stream.empty();
    return doc.snapshots().map(
      (s) => s.data()?['state'] == 'waiting' && s.data()?['off'] != true,
    );
  } catch (e) {
    debugPrint('payment reminder state unavailable: $e');
    return const Stream.empty();
  }
}

/// "Don't send". Throws when it could not be saved.
Future<void> setCollectReminderOff(String visitId) async {
  final doc = _nudge(visitId);
  if (doc == null) return;
  // Offline the future only completes on reconnect, but the write is queued.
  await doc
      .set({'off': true}, SetOptions(merge: true))
      .timeout(const Duration(seconds: 4), onTimeout: () {});
}

/// Marks [visit] as paid nothing: no payment, receipt or revenue entry.
/// Returns how to take it back.
Future<Future<void> Function()> noChargeVisit(
  VisitRepository repo,
  Visit visit,
) async {
  await repo.updateVisit(visit.id, {
    'isPaid': true,
    'amountCharged': 0.0,
    'updatedAt': DateTime.now(),
  });
  return () => repo.updateVisit(visit.id, {
    'isPaid': visit.isPaid,
    'amountCharged': visit.amountCharged,
    'updatedAt': DateTime.now(),
  });
}

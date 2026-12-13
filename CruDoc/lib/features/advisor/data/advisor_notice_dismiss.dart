import 'dart:convert';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';

/// Runs in its own isolate when Dismiss is tapped on a suggestion's
/// notification; the app stays closed. Writes what the sheet's Dismiss does.
@pragma('vm:entry-point')
Future<void> onAdvisorNotificationAction(NotificationResponse response) async {
  if (response.actionId != kAdviceDismissAction) return;
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    final data = jsonDecode(response.payload ?? '');
    if (data is! Map) return;
    final id = data['adviceId'];
    final kind = data['kind'];
    if (id is! String || id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final dismissed = prefs.getStringList('advisor.dismissed') ?? const [];
    if (dismissed.contains(id)) return;
    await prefs.setStringList('advisor.dismissed', [...dismissed, id]);
    if (kind is! String) return;
    final raw = prefs.getString('advisor.kindDismissStreaks');
    final streaks = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map;
    streaks[kind] = ((streaks[kind] as num?)?.toInt() ?? 0) + 1;
    await prefs.setString('advisor.kindDismissStreaks', jsonEncode(streaks));
  } catch (e) {
    debugPrint('[AdvisorNotifications] dismiss failed: $e');
  }
}

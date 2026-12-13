import 'dart:convert';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_background.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_hours_reply.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';

/// Runs in its own isolate for the buttons that work with the app closed
/// ([kAdviceBackgroundActions]). A tapped button's notification is replaced
/// by what was done, with Undo.
@pragma('vm:entry-point')
Future<void> onAdvisorNotificationAction(NotificationResponse response) async {
  final action = response.actionId;
  if (!kAdviceBackgroundActions.contains(action)) return;
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final id = response.id ?? 0;
  Map<String, String> data = const {};
  try {
    data = Map<String, String>.from(jsonDecode(response.payload ?? '') as Map);
    switch (action) {
      case kAdviceDismissAction:
        await _dismiss(data);
      case kAdviceLaterAction:
        await _later(id, data);
      case kAdviceUndoAction:
        await _undo(id, data);
      default:
        await _save(id, action!, response.input ?? '', data);
    }
  } catch (e) {
    debugPrint('[AdvisorNotifications] $action failed: $e');
    if (action == kAdviceDismissAction) return;
    await _say(id, "Couldn't do that", 'Open CruDoc and try there.', {
      'type': 'advisor',
      'adviceId': data['adviceId'] ?? '',
    });
  }
}

Future<void> _say(
  int id,
  String title,
  String body,
  Map<String, String> data, [
  List<NoticeAction> actions = const [],
]) => PushNotifications.instance.show(
  id: id,
  title: title,
  body: body,
  data: {...data, 'type': 'advisor'},
  actions: actions,
  forceSystemNotification: true,
  requestPermissions: false,
);

Future<void> _dismiss(Map<String, String> data) async {
  final id = data['adviceId'];
  final kind = data['kind'];
  if (id == null || id.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final dismissed = prefs.getStringList('advisor.dismissed') ?? const [];
  if (dismissed.contains(id)) return;
  await prefs.setStringList('advisor.dismissed', [...dismissed, id]);
  if (kind == null) return;
  final raw = prefs.getString('advisor.kindDismissStreaks');
  final streaks = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map;
  streaks[kind] = ((streaks[kind] as num?)?.toInt() ?? 0) + 1;
  await prefs.setString('advisor.kindDismissStreaks', jsonEncode(streaks));
}

Future<void> _later(int id, Map<String, String> data) async {
  await PushNotifications.instance.cancel(id);
  await PushNotifications.instance.schedule(
    id: id,
    title: data['title'] ?? 'Clinic suggestion',
    body: data['body'] ?? '',
    when: DateTime.now().add(const Duration(hours: 1)),
    data: data,
    actions: decodeNoticeActions(data['actions']),
    requestPermissions: false,
  );
}

/// The hours "Correct", "Change" and "Use N min" save.
Future<void> _save(
  int id,
  String action,
  String input,
  Map<String, String> data,
) async {
  final current = await advisorLocalHours();
  if (current == null) throw StateError('not signed in');
  final WorkingHours next;
  final String title;
  final String body;
  switch (action) {
    case kAdviceHoursOkAction:
      next = current.copyWith(confirmed: true);
      title = 'Clinic hours confirmed';
      body = describeHours(next.clinic);
    case kAdviceHoursReplyAction:
      final week = parseHoursReply(input, current.clinic);
      if (week == null) {
        return _say(
          id,
          "Didn't get that",
          'Try "7am to 8pm weekdays" or "Sunday closed".',
          data,
          decodeNoticeActions(data['actions']),
        );
      }
      next = current.copyWith(clinic: week, confirmed: true);
      title = 'Clinic hours saved';
      body = describeHours(week);
    default:
      final treatment = data['treatment']?.trim().toLowerCase();
      final minutes = int.tryParse(data['minutes'] ?? '');
      if (treatment == null || minutes == null) throw StateError('no length');
      next = current.copyWith(
        lengths: {...current.lengths, treatment: minutes},
      );
      title = 'Visit length saved';
      body = '$treatment: $minutes min';
  }
  await WorkingHoursRepository.instance.save(next);
  await _say(
    id,
    title,
    body,
    {...data, 'before': jsonEncode(current.toMap())},
    [(id: kAdviceUndoAction, label: 'Undo', hint: null)],
  );
}

Future<void> _undo(int id, Map<String, String> data) async {
  final before = WorkingHours.fromMap(
    jsonDecode(data['before'] ?? '') as Map<String, dynamic>,
  );
  if (await advisorLocalHours() == null) throw StateError('not signed in');
  await WorkingHoursRepository.instance.save(before);
  await _say(id, 'Undone', 'Nothing was changed.', {'adviceId': ''});
}

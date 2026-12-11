import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/callable_client.dart';

/// Asks the server to message a patient on WhatsApp shortly before their
/// follow-up. The server (`scheduleFollowUp`) is idempotent; the last value
/// sent per visit is remembered here so it is only called when it changes.
abstract final class FollowUpAskService {
  static String _key(String visitId) => 'followup.ask.$visitId';

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// The day the ask goes out: five days before the follow-up, but never
  /// before today. Must match the server.
  static DateTime askDate(DateTime followUp, DateTime today) {
    final t = DateTime(today.year, today.month, today.day);
    final f = DateTime(followUp.year, followUp.month, followUp.day);
    final ask = DateTime(f.year, f.month, f.day - 5);
    return ask.isBefore(t) ? t : ask;
  }

  /// "YYYY-MM-DD|on" or "|off" as last sent for [visitId]; null if never.
  static Future<String?> lastSent(String visitId) async =>
      (await SharedPreferences.getInstance()).getString(_key(visitId));

  /// The date last sent with the ask on, when the last call turned it on.
  static Future<DateTime?> lastOnDate(String visitId) async {
    final v = await lastSent(visitId);
    if (v == null || !v.endsWith('|on')) return null;
    return DateTime.tryParse(v.split('|').first);
  }
}

/// Sets or clears the WhatsApp ask for [visitId] on [targetDate] (the
/// follow-up day). Calls the server only when (date, enabled) differs from
/// what was last sent. Throws when the call fails.
Future<void> setFollowUpAsk({
  required String patientId,
  required String visitId,
  required DateTime targetDate,
  required bool enabled,
  Future<dynamic> Function(String name, Map<String, dynamic> data)? call,
}) async {
  final day = FollowUpAskService._day(targetDate);
  final value = '$day|${enabled ? 'on' : 'off'}';
  final prefs = await SharedPreferences.getInstance();
  final key = FollowUpAskService._key(visitId);
  if (prefs.getString(key) == value) return;
  await (call ?? CallableClient().call)('scheduleFollowUp', {
    'patientId': patientId,
    'visitId': visitId,
    'targetDate': day,
    'enabled': enabled,
  });
  await prefs.setString(key, value);
}

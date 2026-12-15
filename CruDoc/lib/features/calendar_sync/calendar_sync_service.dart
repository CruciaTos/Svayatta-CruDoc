import 'dart:convert';
import 'dart:io' show Platform;

import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';

/// Keeps the clinic's upcoming visits in one calendar on this phone or
/// tablet (Google, iCloud, Outlook, Samsung: whatever accounts the device
/// has). Per device: what was written here is remembered here, so another
/// device never deletes events this one made.
///
/// Privacy: the title is "CruDoc visit" unless the person turns on patient
/// names; nothing clinical ever goes into the calendar.
class CalendarSync {
  CalendarSync._();
  static final CalendarSync instance = CalendarSync._();

  /// Android and iOS only: other platforms have no device calendar here.
  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static const _kEnabled = 'calendar_sync.enabled';
  static const _kCalendarId = 'calendar_sync.calendarId';
  static const _kCalendarName = 'calendar_sync.calendarName';
  static const _kAccount = 'calendar_sync.account';
  static const _kShowNames = 'calendar_sync.showNames';
  static const _kMap = 'calendar_sync.map';

  /// Visits further ahead than this are added once they come closer.
  static const horizon = Duration(days: 60);

  final DeviceCalendarPlugin _plugin = DeviceCalendarPlugin();
  bool _running = false;
  List<VisitWithPatient>? _pending;

  // ---------------------------------------------------------------- settings

  Future<CalendarSyncSettings> loadSettings() async {
    final p = await SharedPreferences.getInstance();
    return CalendarSyncSettings(
      enabled: p.getBool(_kEnabled) ?? false,
      calendarId: p.getString(_kCalendarId),
      calendarName: p.getString(_kCalendarName),
      account: p.getString(_kAccount),
      showNames: p.getBool(_kShowNames) ?? false,
    );
  }

  Future<void> saveSettings(CalendarSyncSettings s) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kEnabled, s.enabled);
    await p.setBool(_kShowNames, s.showNames);
    for (final (key, value) in [
      (_kCalendarId, s.calendarId),
      (_kCalendarName, s.calendarName),
      (_kAccount, s.account),
    ]) {
      if (value == null) {
        await p.remove(key);
      } else {
        await p.setString(key, value);
      }
    }
  }

  // ------------------------------------------------------------- permission

  /// True once the person has allowed calendar access (asks if needed).
  Future<bool> ensurePermission() async {
    final has = await _plugin.hasPermissions();
    if (has.isSuccess && has.data == true) return true;
    final asked = await _plugin.requestPermissions();
    return asked.isSuccess && asked.data == true;
  }

  /// The calendars CruDoc can write to, grouped by account in the sheet.
  Future<List<Calendar>> writableCalendars() async {
    final res = await _plugin.retrieveCalendars();
    if (!res.isSuccess || res.data == null) return const [];
    return [
      for (final cal in res.data!)
        if (cal.isReadOnly != true && cal.id != null) cal,
    ];
  }

  // ------------------------------------------------------------------- sync

  /// Brings the calendar in line with [items] (the upcoming visits). Runs
  /// one at a time; a call while one runs is folded into one more pass.
  Future<void> reconcile(
    List<VisitWithPatient> items,
    CalendarSyncSettings s,
  ) async {
    if (!supported || !s.enabled || s.calendarId == null) return;
    if (_running) {
      _pending = items;
      return;
    }
    _running = true;
    try {
      await _reconcileOnce(items, s);
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        await _reconcileOnce(next, await loadSettings());
      }
    } catch (e) {
      debugPrint('[CalendarSync] reconcile failed: $e');
    } finally {
      _running = false;
    }
  }

  Future<void> _reconcileOnce(
    List<VisitWithPatient> items,
    CalendarSyncSettings s,
  ) async {
    if (!s.enabled || s.calendarId == null) return;
    final calendarId = s.calendarId!;
    final now = DateTime.now();
    final until = now.add(horizon);
    final map = await _loadMap();

    final wanted = <String, VisitWithPatient>{};
    for (final item in items) {
      final v = item.visit;
      if (v.status != VisitStatus.scheduled) continue;
      if (v.scheduledEnd.isBefore(now) || v.scheduledStart.isAfter(until)) {
        continue;
      }
      wanted[v.id] = item;
    }

    // Add or move what is wanted.
    for (final MapEntry(key: id, value: item) in wanted.entries) {
      final v = item.visit;
      final title = _title(item, s.showNames);
      final hash = '$title|${v.scheduledStart.millisecondsSinceEpoch}|'
          '${v.durationMinutes}';
      final known = map[id];
      if (known != null && known.hash == hash) continue;

      String? eventId = await _write(calendarId, known?.eventId, title, v);
      // Deleted by the person in their calendar app: write it again once.
      if (eventId == null && known != null) {
        eventId = await _write(calendarId, null, title, v);
      }
      if (eventId != null) {
        map[id] = _Mapped(eventId, hash, v.scheduledStart);
      }
    }

    // Remove what is no longer wanted: cancelled, deleted, moved out of
    // range. Past events stay in the calendar as a record.
    for (final id in map.keys.toList()) {
      if (wanted.containsKey(id)) continue;
      final known = map.remove(id)!;
      if (known.start.isAfter(now)) {
        await _plugin.deleteEvent(calendarId, known.eventId);
      }
    }
    await _saveMap(map);
  }

  Future<String?> _write(
    String calendarId,
    String? eventId,
    String title,
    Visit v,
  ) async {
    final event = Event(
      calendarId,
      eventId: eventId,
      title: title,
      description: 'Added by CruDoc',
      start: tz.TZDateTime.from(v.scheduledStart, tz.local),
      end: tz.TZDateTime.from(v.scheduledEnd, tz.local),
    );
    final res = await _plugin.createOrUpdateEvent(event);
    if (res == null || !res.isSuccess) return null;
    final id = res.data;
    return (id == null || id.isEmpty) ? null : id;
  }

  String _title(VisitWithPatient item, bool showNames) {
    final name = item.patient?.fullName.trim() ?? '';
    return showNames && name.isNotEmpty ? 'Visit · $name' : 'CruDoc visit';
  }

  /// Removes every future event CruDoc added on this device from
  /// [calendarId], and forgets them.
  Future<void> removeAll(String calendarId) async {
    final map = await _loadMap();
    final now = DateTime.now();
    for (final known in map.values) {
      if (known.start.isAfter(now)) {
        await _plugin.deleteEvent(calendarId, known.eventId);
      }
    }
    await _saveMap(const {});
  }

  /// Forces every event to be rewritten on the next pass (the title
  /// changed, e.g. patient names turned on or off).
  Future<void> markAllStale() async {
    final map = await _loadMap();
    await _saveMap({
      for (final e in map.entries)
        e.key: _Mapped(e.value.eventId, '', e.value.start),
    });
  }

  // ---------------------------------------------------------------- storage

  Future<Map<String, _Mapped>> _loadMap() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_kMap);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in decoded.entries)
          if (e.value is Map)
            e.key: _Mapped.fromJson(Map<String, dynamic>.from(e.value as Map)),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveMap(Map<String, _Mapped> map) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
      _kMap,
      jsonEncode({for (final e in map.entries) e.key: e.value.toJson()}),
    );
  }
}

/// Where this device writes visits, and how they are titled.
@immutable
class CalendarSyncSettings {
  const CalendarSyncSettings({
    this.enabled = false,
    this.calendarId,
    this.calendarName,
    this.account,
    this.showNames = false,
  });

  final bool enabled;
  final String? calendarId;
  final String? calendarName;
  final String? account;
  final bool showNames;

  bool get connected => enabled && calendarId != null;

  CalendarSyncSettings copyWith({
    bool? enabled,
    String? calendarId,
    String? calendarName,
    String? account,
    bool? showNames,
    bool clearCalendar = false,
  }) => CalendarSyncSettings(
    enabled: enabled ?? this.enabled,
    calendarId: clearCalendar ? null : (calendarId ?? this.calendarId),
    calendarName: clearCalendar ? null : (calendarName ?? this.calendarName),
    account: clearCalendar ? null : (account ?? this.account),
    showNames: showNames ?? this.showNames,
  );
}

class _Mapped {
  const _Mapped(this.eventId, this.hash, this.start);

  final String eventId;
  final String hash;
  final DateTime start;

  factory _Mapped.fromJson(Map<String, dynamic> j) => _Mapped(
    j['e'] as String? ?? '',
    j['h'] as String? ?? '',
    DateTime.fromMillisecondsSinceEpoch((j['s'] as num?)?.toInt() ?? 0),
  );

  Map<String, Object> toJson() => {
    'e': eventId,
    'h': hash,
    's': start.millisecondsSinceEpoch,
  };
}

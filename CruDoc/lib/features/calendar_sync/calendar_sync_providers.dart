import 'dart:async';

import 'package:device_calendar/device_calendar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_service.dart';

/// This device's calendar connection (stored on the device).
final calendarSyncSettingsProvider =
    NotifierProvider<CalendarSyncSettingsNotifier, CalendarSyncSettings>(
      CalendarSyncSettingsNotifier.new,
    );

class CalendarSyncSettingsNotifier extends Notifier<CalendarSyncSettings> {
  CalendarSync get _sync => CalendarSync.instance;

  @override
  CalendarSyncSettings build() {
    if (CalendarSync.supported) {
      _sync.loadSettings().then((s) => state = s);
    }
    return const CalendarSyncSettings();
  }

  /// Starts writing visits to [calendar]. Moving to another calendar first
  /// takes CruDoc's events out of the old one.
  Future<void> connect(Calendar calendar) async {
    final old = state.calendarId;
    if (old != null && old != calendar.id) {
      await _sync.removeAll(old);
    }
    final next = state.copyWith(
      enabled: true,
      calendarId: calendar.id,
      calendarName: calendar.name,
      account: calendar.accountName,
    );
    await _sync.saveSettings(next);
    state = next;
  }

  Future<void> setShowNames(bool show) async {
    if (show == state.showNames) return;
    await _sync.markAllStale();
    final next = state.copyWith(showNames: show);
    await _sync.saveSettings(next);
    state = next;
  }

  /// Stops syncing and removes the future events CruDoc added here.
  Future<void> disconnect() async {
    final old = state.calendarId;
    final next = state.copyWith(enabled: false, clearCalendar: true);
    await _sync.saveSettings(next);
    state = next;
    if (old != null) await _sync.removeAll(old);
  }
}

/// Watched once from the app root: while connected, every change to the
/// upcoming visits (made here or synced from another device) is copied to
/// the calendar, two seconds after things settle.
final calendarSyncRunnerProvider = Provider<void>((ref) {
  if (!CalendarSync.supported) return;
  final settings = ref.watch(calendarSyncSettingsProvider);
  if (!settings.connected) return;

  Timer? debounce;
  ref.onDispose(() => debounce?.cancel());
  ref.listen<AsyncValue<List<VisitWithPatient>>>(
    visitsWithPatientsProvider,
    (_, next) {
      final items = next.value;
      if (items == null) return;
      debounce?.cancel();
      debounce = Timer(
        const Duration(seconds: 2),
        () => CalendarSync.instance.reconcile(items, settings),
      );
    },
    fireImmediately: true,
  );
});

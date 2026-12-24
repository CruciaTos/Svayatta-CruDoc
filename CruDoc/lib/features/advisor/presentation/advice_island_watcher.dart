import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_background.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notifications.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';

/// Announces an urgent suggestion (a notification with buttons on a phone,
/// else the island): once a day each, and at most one every ten minutes.
class AdviceIslandWatcher extends ConsumerStatefulWidget {
  const AdviceIslandWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AdviceIslandWatcher> createState() =>
      _AdviceIslandWatcherState();
}

class _AdviceIslandWatcherState extends ConsumerState<AdviceIslandWatcher> {
  static const _key = 'advisor.announced';
  static const _gap = Duration(minutes: 10);

  Timer? _start;
  DateTime? _last;
  bool _busy = false;
  String? _pendingAdviceId;
  AdviceDo? _pendingDo;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    PushNotifications.instance.setRoute('advisor', _openFromNotification);
    unawaited(PushNotifications.instance.ensureInitialized());
    // Dismiss on a notification is written by another isolate.
    _lifecycle = AppLifecycleListener(onResume: _reloadDismissed);
    // Let the app settle and the island appear first.
    _start = Timer(const Duration(seconds: 5), () {
      ref.listenManual(
        adviceProvider,
        (_, next) => _onAdvice(next),
        fireImmediately: true,
      );
    });
  }

  @override
  void dispose() {
    _start?.cancel();
    _lifecycle?.dispose();
    PushNotifications.instance.clearRoute('advisor', _openFromNotification);
    super.dispose();
  }

  Future<void> _reloadDismissed() async {
    await (await SharedPreferences.getInstance()).reload();
    if (!mounted) return;
    ref.invalidate(dismissedAdviceProvider);
    ref.invalidate(adviceConfidenceFeedbackProvider);
    ref.invalidate(savedHoursProvider);
  }

  AdviceMay get _may => (
    schedule: ref.read(clinicCanProvider(ClinicPermission.schedule)),
    settings: ref.read(clinicCanProvider(ClinicPermission.settings)),
    editPatients: ref.read(clinicCanProvider(ClinicPermission.patientsEdit)),
  );

  void _openFromNotification(Map<String, dynamic> data) {
    final id = data['adviceId'];
    if (id is! String || id.isEmpty || !mounted) return;
    // The button tapped, if it was one that does something.
    final run = AdviceDo.values.asNameMap()[data['do']];
    final current = ref.read(adviceProvider);
    final match = current.where((a) => a.id == id).firstOrNull;
    if (match != null) {
      _pendingAdviceId = null;
      showAdviceSheet(context, match, run: run);
      return;
    }
    if (ref.read(advisorSnapshotProvider) != null) {
      _pendingAdviceId = null;
      if (current.isNotEmpty) showAllAdvice(context);
      return;
    }
    _pendingAdviceId = id;
    _pendingDo = run;
  }

  void _onAdvice(List<Advice> advice) {
    final pending = _pendingAdviceId;
    if (pending != null && mounted && ref.read(advisorSnapshotProvider) != null) {
      _pendingAdviceId = null;
      final match = advice.where((a) => a.id == pending).firstOrNull;
      if (match != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showAdviceSheet(context, match, run: _pendingDo);
        });
      } else if (advice.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showAllAdvice(context);
        });
      }
    }
    unawaited(
      AdvisorNotificationScheduler.sync(
        advice: advice,
        now: DateTime.now(),
        may: _may,
        hours: ref.read(workingHoursProvider),
      ),
    );
    unawaited(_announce(advice));
  }

  Future<void> _announce(List<Advice> advice) async {
    if (_busy) return;
    final last = _last;
    if (last != null && DateTime.now().difference(last) < _gap) return;
    final urgent = advice.where(
      (a) =>
          a.urgency == AdviceUrgency.now &&
          a.confidenceLevel == ConfidenceLevel.sure,
    );
    if (urgent.isEmpty) return;
    _busy = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final today = '${now.year}-${now.month}-${now.day}';
      final stored = prefs.getStringList(_key) ?? const [];
      // The first entry is the day the rest were announced.
      final seen = stored.isNotEmpty && stored.first == today
          ? stored.skip(1).toSet()
          : <String>{};
      final next = urgent.where((a) => !seen.contains(a.id)).firstOrNull;
      if (next == null || !mounted) return;
      if (await PushNotifications.instance.canNotify()) {
        if (!mounted) return;
        _last = now;
        final notice = adviceNotice(next, _may, ref.read(workingHoursProvider));
        await PushNotifications.instance.show(
          id: stableAdvisorNoticeId('instant:${next.id}'),
          title: notice.title,
          body: notice.body,
          data: notice.data,
          actions: notice.actions,
          forceSystemNotification: true,
        );
        await prefs.setStringList(_key, [today, ...seen, next.id]);
        return;
      }
      if (!mounted || !AppNotices.hosted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      _last = now;
      messenger.showIsland(
        SnackBar(
          content: Text(next.title),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: 'View',
            onPressed: () {
              if (mounted) showAdviceSheet(context, next);
            },
          ),
        ),
        waits: true,
      );
      await prefs.setStringList(_key, [today, ...seen, next.id]);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

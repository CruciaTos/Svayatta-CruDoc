import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_background.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';

/// Announces an urgent suggestion in the island: once a day each, and at
/// most one every ten minutes.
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

  @override
  void initState() {
    super.initState();
    PushNotifications.instance.setRoute('advisor', _openFromNotification);
    unawaited(PushNotifications.instance.ensureInitialized());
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
    PushNotifications.instance.clearRoute('advisor', _openFromNotification);
    super.dispose();
  }

  void _openFromNotification(Map<String, dynamic> data) {
    final id = data['adviceId'];
    if (id is! String || id.isEmpty || !mounted) return;
    final current = ref.read(adviceProvider);
    final match = current.where((a) => a.id == id).firstOrNull;
    if (match != null) {
      _pendingAdviceId = null;
      showAdviceSheet(context, match);
      return;
    }
    if (ref.read(advisorSnapshotProvider) != null) {
      _pendingAdviceId = null;
      if (current.isNotEmpty) showAllAdvice(context);
      return;
    }
    _pendingAdviceId = id;
  }

  void _onAdvice(List<Advice> advice) {
    final pending = _pendingAdviceId;
    if (pending != null && mounted && ref.read(advisorSnapshotProvider) != null) {
      _pendingAdviceId = null;
      final match = advice.where((a) => a.id == pending).firstOrNull;
      if (match != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showAdviceSheet(context, match);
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
      ),
    );
    unawaited(_announce(advice));
  }

  Future<void> _announce(List<Advice> advice) async {
    if (_busy || !AppNotices.hosted) return;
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
      );
      await prefs.setStringList(_key, [today, ...seen, next.id]);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

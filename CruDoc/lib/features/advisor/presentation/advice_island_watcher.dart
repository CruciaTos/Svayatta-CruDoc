import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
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

  @override
  void initState() {
    super.initState();
    // Let the app settle and the island appear first.
    _start = Timer(const Duration(seconds: 5), () {
      ref.listenManual(
        adviceProvider,
        (_, next) => _announce(next),
        fireImmediately: true,
      );
    });
  }

  @override
  void dispose() {
    _start?.cancel();
    super.dispose();
  }

  Future<void> _announce(List<Advice> advice) async {
    if (_busy || !AppNotices.hosted) return;
    final last = _last;
    if (last != null && DateTime.now().difference(last) < _gap) return;
    final urgent = advice.where((a) => a.urgency == AdviceUrgency.now);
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

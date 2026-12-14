import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/revenue/data/online_payment_apply.dart';
import 'package:doctor_management_app/features/revenue/data/online_payments_repository.dart';

/// Applies online payments as they arrive, wherever the person is in the app.
/// Only those with billing permission see any (the provider is empty
/// otherwise).
class OnlinePaymentsWatcher extends ConsumerStatefulWidget {
  const OnlinePaymentsWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OnlinePaymentsWatcher> createState() =>
      _OnlinePaymentsWatcherState();
}

class _OnlinePaymentsWatcherState extends ConsumerState<OnlinePaymentsWatcher>
    with WidgetsBindingObserver {
  static const _firstWait = Duration(seconds: 30);
  static const _longestWait = Duration(minutes: 10);

  Timer? _retry;
  Duration _wait = _firstWait;
  bool _busy = false;
  bool _again = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(
      unappliedPaymentsProvider,
      (_, _) => _apply(),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _retry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _apply();
  }

  /// One at a time, oldest first, so two payments on a bill add up.
  Future<void> _apply() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    _retry?.cancel();
    var waiting = false;
    do {
      _again = false;
      if (!mounted) break;
      final list = [...?ref.read(unappliedPaymentsProvider).value];
      final tenant = OnlinePaymentsRepository.instance.tenantOrNull;
      if (list.isEmpty || tenant == null) break;
      list.sort(
        (a, b) => (a.paidAt ?? DateTime(0)).compareTo(b.paidAt ?? DateTime(0)),
      );
      // A later payment on a bill waits behind one that couldn't be applied.
      final held = <String>{};
      for (final request in list) {
        if (held.contains(request.invoiceId)) continue;
        try {
          final invoice = await applyOnlinePayment(request, tenant: tenant);
          if (invoice == null) {
            held.add(request.invoiceId);
          } else {
            _notify(request.amountPaise, invoice.patientName);
          }
        } catch (e) {
          debugPrint('[OnlinePayments] ${request.id}: $e');
          held.add(request.invoiceId);
        }
      }
      waiting = held.isNotEmpty;
    } while (_again);
    _busy = false;
    if (waiting && mounted) {
      _retry = Timer(_wait, _apply);
      _wait = Duration(
        seconds: min(_wait.inSeconds * 2, _longestWait.inSeconds),
      );
    } else {
      _wait = _firstWait;
    }
  }

  void _notify(int paise, String patient) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showIsland(
      SnackBar(
        content: Text(
          [
            '${DashFormat.rupees(paise / 100.0)} paid online',
            if (patient.trim().isNotEmpty) patient.trim(),
          ].join(' · '),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/revenue/data/payment_sms.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/record_collection.dart';
import 'package:doctor_management_app/features/revenue/data/unconfirmed_payments.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/presentation/collected_tick.dart';

/// Bank SMS that came while the collect screen was closed: the phone kept
/// each credit matching a payment still waiting (PaymentSmsReceiver.kt).
/// When CruDoc is opened, or at once if it is in front, each is recorded as
/// it was asked for, with the bank-confirmed tick: straight away when it came
/// from a bank header within 5 minutes of the QR and only one payment fits,
/// otherwise after the doctor says which patient it was.
class BankSmsWatcher extends ConsumerStatefulWidget {
  const BankSmsWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<BankSmsWatcher> createState() => _BankSmsWatcherState();
}

/// The payments [sms] could confirm, newest asked first: same amount, asked
/// for before it came and at most a day earlier.
List<UnconfirmedPayment> matchingPayments(
  List<UnconfirmedPayment> waiting,
  BankSms sms,
) => [
  for (final p in waiting)
    if (p.paise == sms.paise &&
        sms.sent.difference(p.since) >= const Duration(minutes: -1) &&
        sms.sent.difference(p.since) <= const Duration(days: 1))
      p,
]..sort((a, b) => b.since.compareTo(a.since));

/// Whether [sms] may be recorded without asking: one payment fits, it came
/// within [unconfirmedAfter] of the QR, and the sender is a bank header.
bool canRecordUnasked(List<UnconfirmedPayment> candidates, BankSms sms) =>
    candidates.length == 1 &&
    sms.trusted &&
    sms.sent.difference(candidates.first.since) <= unconfirmedAfter;

class _BankSmsWatcherState extends ConsumerState<BankSmsWatcher>
    with WidgetsBindingObserver {
  bool _busy = false;
  bool _again = false;

  @override
  void initState() {
    super.initState();
    if (!PaymentSms.supported) return;
    WidgetsBinding.instance.addObserver(this);
    PaymentSms.watchInbox(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        for (final sms in await PaymentSms.takeInbox()) {
          if (!mounted) return;
          await _offer(sms);
        }
      } while (_again && mounted);
    } finally {
      _busy = false;
    }
  }

  String _who(UnconfirmedPayment p) =>
      p.patientName.trim().isEmpty ? 'your patient' : p.patientName.trim();

  Future<bool> _ask(
    BankSms sms,
    UnconfirmedPayment payment,
    bool others,
  ) async {
    final amount = DashFormat.rupees(sms.paise / 100);
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: Text('$amount received'),
            content: Text(
              [
                'Your bank SMS shows this amount.',
                if (sms.ref case final ref?) 'Ref $ref',
                if (others) 'Other patients are waiting for the same amount.',
                'Is it from ${_who(payment)}?',
              ].join('\n'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Not this one'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Confirm'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _offer(BankSms sms) async {
    final payments = ref.read(unconfirmedPaymentsProvider.notifier);
    final waiting = await ref.read(unconfirmedPaymentsProvider.future);
    final candidates = matchingPayments(waiting, sms);
    if (candidates.isEmpty || !mounted) return;
    if (!await PaymentSms.claim(sms.key) || !mounted) return;
    // Recorded without a question only when one payment fits, in time, from
    // a bank's header. Otherwise the doctor says which patient it was.
    UnconfirmedPayment? payment;
    if (canRecordUnasked(candidates, sms)) {
      payment = candidates.first;
    } else {
      for (final p in candidates) {
        final yes = await _ask(sms, p, candidates.length > 1);
        if (!mounted) return;
        if (yes) {
          payment = p;
          break;
        }
      }
    }
    if (payment == null) return;
    final who = _who(payment);
    var recorded = 0.0;
    var sessions = 0;
    try {
      await recordCollection(
        visits: ref.read(visitRepositoryProvider),
        revenue: ref.read(revenueRepositoryProvider),
        patientId: payment.patientId,
        patientName: payment.patientName,
        single: payment.single,
        singleAmount: payment.paise / 100,
        sessions: payment.single ? const {} : payment.sessions,
        mode: PaymentMode.upi,
        note: [
          if (payment.note.isNotEmpty) payment.note,
          ['Bank SMS', ?sms.ref].join(' '),
        ].join(' · '),
        onDone: (visitId, value) {
          if (value == null) return;
          recorded += value;
          if (visitId != null) sessions++;
        },
      );
      await payments.settled(payment.patientId);
    } catch (e) {
      debugPrint('bank SMS collect failed: $e');
      await PaymentSms.unclaim(sms.key);
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showIsland(
          const SnackBar(
            content: Text("Couldn't record the payment. Collect it again."),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    if (recorded == 0) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showIsland(const SnackBar(content: Text('Already marked as paid.')));
      return;
    }
    await showBankConfirmedTick(
      context,
      amount: DashFormat.rupees(recorded),
      detail: payment.single || sessions == 0
          ? 'Collected from $who'
          : 'Collected from $who · '
                '$sessions ${sessions == 1 ? 'session' : 'sessions'}',
      reference: sms.ref,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

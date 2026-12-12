import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/subscription/data/scan_credits_provider.dart';
import 'package:doctor_management_app/features/subscription/domain/scan_credit_packs.dart';
import 'package:doctor_management_app/features/subscription/presentation/payment_checkout_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

String creditsWord(int n) => n == 1 ? 'credit' : 'credits';

/// The balance now, for a check before sending a page to Sarvam.
Future<int> readScanCredits(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return container.read(scanCreditsProvider.future);
}

/// The lowest warning level already shown this run (10, 5 or 0), so the
/// island speaks once per threshold crossing and not on every read.
int _creditsWarned = 1 << 30;

/// After a read that used [after] credits: "N credits left" in the island
/// when the balance is below [scanCreditsLow], once each time it crosses
/// below 10, below 5 and to 0. Tapping Buy opens the credit packs. The
/// stream may not have caught up with the server yet, so [before] (the
/// balance when sending) is used when given.
Future<void> sayIfCreditsLow(
  BuildContext context, {
  required int after,
  int? before,
}) async {
  final start = before ?? await readScanCredits(context);
  final left = start - after;
  if (left < 0 || !context.mounted) return;
  if (left >= scanCreditsLow) {
    _creditsWarned = 1 << 30;
    return;
  }
  final level = left == 0 ? 0 : (left < 5 ? 5 : scanCreditsLow);
  if (level >= _creditsWarned) return;
  _creditsWarned = level;
  final root = mobileRoot(context);
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showIsland(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          left == 0 ? 'No credits left' : '$left ${creditsWord(left)} left',
        ),
        action: storePurchasesAllowed
            ? SnackBarAction(
                label: 'Buy',
                onPressed: () {
                  if (root.mounted) buyScanCredits(root);
                },
              )
            : null,
      ),
    );
}

/// Asks for a page count, then opens the UPI checkout for it. Does nothing
/// on iPhone, iPad and Mac, where credits can't be bought in the app yet.
Future<void> buyScanCredits(BuildContext context) async {
  if (!storePurchasesAllowed) return;
  final pages = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _BuyPagesSheet(),
  );
  if (pages == null || !context.mounted) return;
  await PaymentCheckoutSheet.show(
    context,
    selectedModules: const [],
    totalAmount: ScanCreditPacks.priceFor(pages).toDouble(),
    pages: pages,
  );
}

/// Shown instead of sending when there are no credits. [buyScanCredits]
/// opens from its button.
Future<void> showNoScanCredits(
  BuildContext context, {
  int? needed,
  int? have,
}) async {
  final canBuy = storePurchasesAllowed;
  final partial = needed != null && have != null && have > 0;
  final buy = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(partial ? 'Not enough credits' : 'No page credits left'),
      content: Text(
        partial
            ? 'You need $needed credits, you have $have.'
            : canBuy
            ? 'Buy pages to read photos and notes with Sarvam AI.'
            : 'Buy credits on Android or the web for now.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(canBuy ? 'Not now' : 'OK'),
        ),
        if (canBuy)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Buy pages'),
          ),
      ],
    ),
  );
  if (buy == true && context.mounted) await buyScanCredits(context);
}

/// "Page credits": the balance, what it is for, and how to buy more.
class PageCreditsCard extends ConsumerWidget {
  const PageCreditsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final balance = ref.watch(scanCreditsProvider).value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      child: MobileCard(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Page credits',
                        style: MobileType.title2.tint(c.label),
                      ),
                      const SizedBox(height: CruSpace.s4),
                      Text(
                        'Sarvam reading of photos and notes',
                        style: MobileType.subhead.tint(c.label2),
                      ),
                    ],
                  ),
                ),
                // Unknown (still loading, or unreadable): no number, but
                // buying stays available.
                if (balance != null) ...[
                  const SizedBox(width: CruSpace.s12),
                  Text(
                    '$balance',
                    style: MobileType.metric.tabular.tint(c.label),
                  ),
                ],
              ],
            ),
            const SizedBox(height: CruSpace.s12),
            if (storePurchasesAllowed)
              Align(
                alignment: Alignment.centerLeft,
                child: CruButton(
                  label: 'Buy pages',
                  onPressed: () => buyScanCredits(context),
                ),
              )
            else
              Text(
                'Buy credits on Android or the web for now',
                style: MobileType.caption.tint(c.label2),
              ),
          ],
        ),
      ),
    );
  }
}

class _BuyPagesSheet extends StatefulWidget {
  const _BuyPagesSheet();

  @override
  State<_BuyPagesSheet> createState() => _BuyPagesSheetState();
}

class _BuyPagesSheetState extends State<_BuyPagesSheet> {
  /// A fixed pack, or null while Custom is chosen.
  int? _pack = 25;
  bool _custom = false;
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  int? get _customPages => int.tryParse(_field.text.trim());

  int? get _pages => _custom ? _customPages : _pack;

  /// Live message under the Custom entry; null when the count is fine or
  /// nothing has been typed yet.
  String? get _problem {
    final text = _field.text.trim();
    if (!_custom || text.isEmpty) return null;
    final n = int.tryParse(text);
    if (n == null) return 'Enter a number of pages';
    if (n < ScanCreditPacks.minPages) {
      return 'At least ${ScanCreditPacks.minPages} pages';
    }
    if (n > ScanCreditPacks.maxPages) {
      return 'At most ${ScanCreditPacks.maxPages} pages';
    }
    return null;
  }

  bool get _ok {
    final n = _pages;
    return n != null && ScanCreditPacks.isValid(n);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final pages = _pages;
    final price = _ok ? ScanCreditPacks.priceFor(pages!) : null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CruRadius.card),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(
          CruSpace.s20,
          CruSpace.s20,
          CruSpace.s20,
          CruSpace.s24,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Buy pages', style: CruType.title2.tint(c.label)),
              const SizedBox(height: CruSpace.s16),
              Wrap(
                spacing: CruSpace.s8,
                runSpacing: CruSpace.s8,
                children: [
                  for (final n in ScanCreditPacks.packs.keys)
                    MobileChip(
                      label: '$n',
                      selected: !_custom && _pack == n,
                      onTap: () => setState(() {
                        _custom = false;
                        _pack = n;
                      }),
                    ),
                  MobileChip(
                    label: 'Custom',
                    selected: _custom,
                    onTap: () => setState(() => _custom = true),
                  ),
                ],
              ),
              if (_custom) ...[
                const SizedBox(height: CruSpace.s12),
                TextField(
                  controller: _field,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText:
                        '${ScanCreditPacks.minPages} to ${ScanCreditPacks.maxPages} pages',
                    errorText: _problem,
                  ),
                ),
              ],
              const SizedBox(height: CruSpace.s16),
              CruButton(
                label: price == null ? 'Pay' : 'Pay ₹$price',
                expand: true,
                large: true,
                onPressed: _ok ? () => Navigator.pop(context, pages) : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

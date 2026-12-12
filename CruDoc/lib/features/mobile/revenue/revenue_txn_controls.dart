import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_day_close_sheet.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_sheet_kit.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Rows shown at first, and added by each "Show more".
const int kTxnPage = 40;

/// An extra filter chip. To add one (a payment mode, say), append a
/// definition to [kTxnExtraChips]: it shows as a chip and, while on, keeps
/// only the rows [test] accepts.
class TxnChipDef {
  const TxnChipDef({required this.id, required this.label, required this.test});

  final String id;
  final String label;
  final bool Function(TxnRow row) test;
}

final List<TxnChipDef> kTxnExtraChips = [
  TxnChipDef(
    id: 'over1000',
    label: 'Over ₹1,000',
    test: (t) => t.entry.amount > 1000,
  ),
  // How it was paid (money in only; untagged entries match none).
  for (final m in PaymentMode.values)
    TxnChipDef(
      id: 'pay_${m.value}',
      label: m.label,
      test: (t) => !t.moneyOut && t.entry.paymentMode == m.value,
    ),
];

/// What the Transactions list is narrowed by, shared by every period page.
class TxnQuery {
  const TxnQuery({
    this.text = '',
    this.chips = const <String>{},
    this.limit = kTxnPage,
  });

  final String text;
  final Set<String> chips;
  final int limit;

  bool get active => text.trim().isNotEmpty || chips.isNotEmpty;

  TxnQuery copyWith({String? text, Set<String>? chips, int? limit}) => TxnQuery(
    text: text ?? this.text,
    chips: chips ?? this.chips,
    limit: limit ?? this.limit,
  );

  static String _plain(String s) =>
      s.toLowerCase().replaceAll(',', '').replaceAll('₹', '');

  /// [rows] that match the search text and every chip that is on.
  List<TxnRow> apply(List<TxnRow> rows) {
    final q = _plain(text.trim());
    final tests = [
      for (final d in kTxnExtraChips)
        if (chips.contains(d.id)) d.test,
    ];
    if (q.isEmpty && tests.isEmpty) return rows;
    return [
      for (final t in rows)
        if (tests.every((f) => f(t)) &&
            (q.isEmpty ||
                _plain(
                  '${t.title} ${t.subtitle} ${t.amount} '
                  '${t.entry.amount.toStringAsFixed(0)} '
                  '${t.entry.amount.toStringAsFixed(2)}',
                ).contains(q)))
          t,
    ];
  }
}

class TxnQueryController extends Notifier<TxnQuery> {
  @override
  TxnQuery build() => const TxnQuery();

  void setText(String v) => state = state.copyWith(text: v, limit: kTxnPage);

  void toggleChip(String id) {
    final next = {...state.chips};
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(chips: next, limit: kTxnPage);
  }

  void resetLimit() => state = state.copyWith(limit: kTxnPage);

  void showMore() => state = state.copyWith(limit: state.limit + kTxnPage);
}

final revenueTxnQueryProvider = NotifierProvider<TxnQueryController, TxnQuery>(
  TxnQueryController.new,
);

/// Search, filter chips and (on Today) "Close the day", pinned above the
/// Transactions group: only the rows below change as they are used.
class RevenueTxnControls extends ConsumerStatefulWidget {
  const RevenueTxnControls({
    super.key,
    required this.period,
    required this.hasTransactions,
  });

  final RevenuePeriod period;

  /// Search and chips only make sense when the period has transactions.
  final bool hasTransactions;

  @override
  ConsumerState<RevenueTxnControls> createState() => _RevenueTxnControlsState();
}

class _RevenueTxnControlsState extends ConsumerState<RevenueTxnControls> {
  late final TextEditingController _text;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: ref.read(revenueTxnQueryProvider).text);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(revenueTxnQueryProvider);
    final filter = ref.watch(
      revenueViewControllerProvider.select((v) => v.filter),
    );
    final view = ref.read(revenueViewControllerProvider.notifier);
    final txn = ref.read(revenueTxnQueryProvider.notifier);
    final today = widget.period == RevenuePeriod.today;

    Widget chip(String label, bool on, VoidCallback tap) => Padding(
      padding: const EdgeInsets.only(right: CruSpace.s8),
      child: MobileChip(label: label, selected: on, onTap: tap),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.hasTransactions) ...[
            MobileSearchField(
              controller: _text,
              hint: 'Search transactions',
              onChanged: txn.setText,
            ),
            const SizedBox(height: CruSpace.s12),
          ],
          Row(
            children: [
              Expanded(
                child: widget.hasTransactions
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            chip('All', filter == TxnFilter.all, () {
                              view.setFilter(TxnFilter.all);
                              txn.resetLimit();
                            }),
                            chip('Money in', filter == TxnFilter.moneyIn, () {
                              view.setFilter(TxnFilter.moneyIn);
                              txn.resetLimit();
                            }),
                            chip('Money out', filter == TxnFilter.moneyOut, () {
                              view.setFilter(TxnFilter.moneyOut);
                              txn.resetLimit();
                            }),
                            for (final d in kTxnExtraChips)
                              chip(
                                d.label,
                                query.chips.contains(d.id),
                                () => txn.toggleChip(d.id),
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (today) ...[
                const SizedBox(width: CruSpace.s8),
                RevenueCapsule(
                  label: 'Close the day',
                  icon: CruIcons.wallet,
                  onTap: () => showDayCloseSheet(context),
                ),
              ],
            ],
          ),
          const SizedBox(height: CruSpace.s12),
        ],
      ),
    );
  }
}

/// "Show 40 more" under the last visible transaction.
class RevenueShowMore extends ConsumerWidget {
  const RevenueShowMore({super.key, required this.total});

  /// Rows that match, shown or not.
  final int total;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(revenueTxnQueryProvider.select((q) => q.limit));
    final left = total - shown;
    if (left <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
      child: Center(
        child: RevenueCapsule(
          label: 'Show ${left < kTxnPage ? left : kTxnPage} more · $left left',
          onTap: ref.read(revenueTxnQueryProvider.notifier).showMore,
        ),
      ),
    );
  }
}

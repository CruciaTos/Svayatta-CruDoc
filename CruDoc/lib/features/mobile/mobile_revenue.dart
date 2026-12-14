import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:doctor_management_app/features/revenue/presentation/online_payments_entries.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_nav_bar.dart';
import 'package:doctor_management_app/features/mobile/mobile_wave.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/features/mobile/revenue/pending_collect.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_entry.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_add_transaction_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/transaction_details.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/payment_mode_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/swipe_pages.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/mobile/mobile_invoices.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_insight_cards.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_breakdown_cards.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_breakdown.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_unbilled_card.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_export_sheet.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_txn_controls.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';

/// The screens inside Revenue, switched from its own bottom bar (like
/// Charting's): the period's money and transactions, who owes, what the
/// numbers say, and where the money comes from.
enum RevenueSection { overview, dues, expenses, insights }

final revenueSectionProvider = StateProvider<RevenueSection>(
  (ref) => RevenueSection.overview,
);

/// Revenue: what came in for the period, who still owes, and every
/// transaction. Recording money is one tap from the header.
class MobileRevenueScreen extends ConsumerWidget {
  const MobileRevenueScreen({
    super.key,
    this.onBack,
    this.scrollController,
    this.cardKey,
  });

  /// Inside More: a back link to More above the header.
  final VoidCallback? onBack;
  final ScrollController? scrollController;

  /// On the period cards, so More can glide its card to them.
  final GlobalKey? cardKey;

  void _add(BuildContext context) => showMobileActionSheet(
    context,
    title: 'Record',
    actions: [
      MobileSheetAction(
        label: 'Payment received',
        icon: CruIcons.arrowDown,
        tone: MobileTone.green,
        onTap: () => showDesktopAddTransactionDialog(
          mobileRoot(context),
          initialKind: TransactionKind.income,
        ),
      ),
      MobileSheetAction(
        label: 'Expense',
        icon: CruIcons.arrowUp,
        tone: MobileTone.slate,
        onTap: () => showDesktopAddTransactionDialog(
          mobileRoot(context),
          initialKind: TransactionKind.expense,
        ),
      ),
      MobileSheetAction(
        label: 'Invoice',
        icon: CruIcons.fileText,
        tone: MobileTone.indigo,
        onTap: () => showDesktopCreateInvoiceDialog(mobileRoot(context)),
      ),
      MobileSheetAction(
        label: 'Export for your CA',
        icon: CruIcons.fileText,
        tone: MobileTone.slate,
        onTap: () => showRevenueExportSheet(context),
      ),
    ],
  );

  /// "‹ More" above the page when it was opened from More.
  Widget _backRow(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      MobileMetrics.gutter - CruSpace.s4,
      MobileMetrics.top(context),
      MobileMetrics.gutter,
      0,
    ),
    child: Align(
      alignment: Alignment.centerLeft,
      child: CruPressable(
        onTap: onBack!,
        semanticLabel: 'Back to More',
        builder: (context, _) => SizedBox(
          height: 36,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CruIcon(
                CruIcons.chevronLeft,
                size: 18,
                strokeWidth: 2.2,
                color: mobileInk(context),
              ),
              const SizedBox(width: CruSpace.s4),
              Text('More', style: MobileType.callout.tint(mobileInk(context))),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Billing staff without revenue see invoices only: no totals or charts.
    if (!ref.watch(clinicCanProvider(ClinicPermission.revenue))) {
      if (onBack == null) return const MobileInvoicesScreen();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _backRow(context),
          const Expanded(child: MobileInvoicesScreen()),
        ],
      );
    }
    final view = ref.watch(revenueViewControllerProvider);
    final o = ref.watch(revenueOverviewProvider);
    final section = ref.watch(revenueSectionProvider);
    // Revenue always opens on Overview, where More's card glides to.
    ref.listen<bool>(mobileRevenueOpenProvider, (_, open) {
      if (!open) {
        ref.read(revenueSectionProvider.notifier).state =
            RevenueSection.overview;
      }
    });
    void setPeriod(RevenuePeriod p) =>
        ref.read(revenueViewControllerProvider.notifier).setPeriod(p);

    // The screens of the bottom bar side by side: a drag from anywhere but
    // the period card slides to the next screen. The card is its own
    // sideways pager for the periods.
    // The bottom clearance is part of each page, so the empty space under a
    // short screen swipes too.
    final clearance = MobileMetrics.bottom(context);
    final pages = SwipePages<RevenueSection>(
      values: RevenueSection.values,
      value: section,
      onChanged: (s) => ref.read(revenueSectionProvider.notifier).state = s,
      builder: (context, s) => Padding(
        padding: EdgeInsets.only(bottom: clearance),
        child: _SectionPage(section: s, cardKey: cardKey),
      ),
    );
    final kids = <Widget>[
      if (onBack != null) _backRow(context),
      MobileHeader(
        pushed: onBack != null,
        title: 'Revenue',
        subtitle: o?.subtitle,
        trailing: MobileCircleButton(
          icon: CruIcons.plus,
          semanticLabel: 'Record a payment, expense or invoice',
          onPressed: () => _add(context),
        ),
      ),
      const SizedBox(height: CruSpace.s16),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
        child: MobileSegmented<RevenuePeriod>(
          values: RevenuePeriod.values,
          label: (p) => switch (p) {
            RevenuePeriod.today => 'Today',
            RevenuePeriod.week => 'Week',
            RevenuePeriod.month => 'Month',
            RevenuePeriod.year => 'Year',
          },
          selected: view.period,
          onBand: true,
          onChanged: setPeriod,
        ),
      ),
      const SizedBox(height: CruSpace.s12),
      pages,
    ];
    final waved = mobileWaveChildren(kids, origin: kids.indexOf(pages));
    return Stack(
      fit: StackFit.expand,
      children: [
        CustomScrollView(
          controller: scrollController,
          slivers: [
            for (final kid in waved.take(waved.length - 1))
              SliverToBoxAdapter(child: kid),
            // The sections fill what is left of the screen (and no more),
            // so a sideways drag works below short content.
            SliverLayoutBuilder(
              builder: (context, sliver) => SliverToBoxAdapter(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: math.max(
                      0,
                      sliver.viewportMainAxisExtent -
                          sliver.precedingScrollExtent,
                    ),
                  ),
                  child: waved.last,
                ),
              ),
            ),
          ],
        ),
        const MobileNavBlur(),
        // Revenue's own bar takes the main nav's place while it is open.
        Positioned(
          left: MobileMetrics.gutter,
          right: MobileMetrics.gutter,
          bottom: MobileMetrics.navBottom(context),
          child: MobileNavBar.selection(
            showLabels: true,
            items: const [
              MobileNavItem('Overview', CruIcons.wallet),
              MobileNavItem('Dues', CruIcons.clock),
              MobileNavItem('Expenses', CruIcons.arrowUp),
              MobileNavItem('Insights', CruIcons.dashboard),
            ],
            selected: section.index,
            onSelect: (i) {
              ref.read(revenueSectionProvider.notifier).state =
                  RevenueSection.values[i];
              if (scrollController?.hasClients ?? false) {
                scrollController!.jumpTo(0);
              }
            },
          ),
        ),
      ],
    );
  }
}

/// One screen of Revenue. On Overview the period card sits on top as its
/// own sideways pager; everything else (and every other screen) does not
/// swipe by period: it follows the period and cross-fades when it changes.
class _SectionPage extends ConsumerWidget {
  const _SectionPage({required this.section, required this.cardKey});

  final RevenueSection section;
  final GlobalKey? cardKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(
      revenueViewControllerProvider.select((v) => v.period),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (section == RevenueSection.overview) _HeroPager(cardKey: cardKey),
        AnimatedSwitcher(
          duration: CruMotion.of(context, CruMotion.standard),
          switchInCurve: CruMotion.curve,
          switchOutCurve: CruMotion.curve,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: _SectionBody(
            key: ValueKey(period),
            section: section,
            period: period,
          ),
        ),
      ],
    );
  }
}

/// The period cards in a row: the only thing that swipes by period.
class _HeroPager extends ConsumerWidget {
  const _HeroPager({required this.cardKey});

  final GlobalKey? cardKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(
      revenueViewControllerProvider.select((v) => v.period),
    );
    return SwipePages<RevenuePeriod>(
      values: RevenuePeriod.values,
      value: period,
      onChanged: (p) =>
          ref.read(revenueViewControllerProvider.notifier).setPeriod(p),
      builder: (context, p) =>
          // On the selected period's card only, so More glides to it.
          _HeroCard(period: p, cardKey: p == period ? cardKey : null),
    );
  }
}

class _HeroCard extends ConsumerWidget {
  const _HeroCard({required this.period, required this.cardKey});

  final RevenuePeriod period;
  final GlobalKey? cardKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = ref.watch(_periodOverviewProvider(period));
    return MobileWaveCard(
      key: cardKey,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
        child: SizedBox(
          height: kMobileRevenueCardHeight,
          child: o == null
              ? const MobileCard(
                  child: MobileLoading('Loading revenue…', height: 200),
                )
              : _Hero(o: o, period: period),
        ),
      ),
    );
  }
}

/// What a screen holds under the period card, for one period.
class _SectionBody extends ConsumerWidget {
  const _SectionBody({super.key, required this.section, required this.period});

  final RevenueSection section;
  final RevenuePeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = ref.watch(_periodOverviewProvider(period));
    final pending = ref.watch(revenuePendingProvider);
    final txnQuery = ref.watch(revenueTxnQueryProvider);
    final shown = o == null ? const <TxnRow>[] : txnQuery.apply(o.transactions);
    final narrowed = o != null && o.periodTransactionCount > 0;
    final overview = section == RevenueSection.overview;
    final dues = section == RevenueSection.dues;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileWaveBelow(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (section == RevenueSection.insights) ...[
                if (o != null) RevenueInsightsSection(overview: o),
                MobileRevenueBreakdown(period: period),
              ],
              if (section == RevenueSection.expenses) ...[
                MobileRevenueBreakdown(
                  period: period,
                  expenses: true,
                  onAddRecurring: (s) => _addRecurring(context, ref, s),
                ),
                _ExpensesList(period: period),
              ],
              if (dues) const MobileUnbilledSection(),
              if (dues && (pending == null || pending.isEmpty))
                const MobileEmpty(
                  icon: CruIcons.check,
                  title: 'Nothing to collect',
                  body: 'No one owes you anything right now.',
                ),
              if (dues && pending != null && pending.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s16),
                MobileRowGroup(
                  title:
                      'To collect · ${DashFormat.rupeesCompact(pending.fold(0.0, (s, g) => s + g.total))}',
                  header: AgingHeader(groups: pending),
                  action:
                      overdueRemindable(pending).length >= 2 &&
                          ref.watch(
                            clinicCanProvider(ClinicPermission.messaging),
                          )
                      ? 'Remind all overdue'
                      : null,
                  onAction: () => showRemindAllSheet(
                    context,
                    groups: overdueRemindable(pending),
                    clinic: ref.read(doctorIdentityProvider).clinicName,
                  ),
                  children: [
                    for (final g in pending.take(5))
                      _PendingRow(
                        group: g,
                        clinic: ref.watch(doctorIdentityProvider).clinicName,
                      ),
                  ],
                ),
              ],
              if (overview) ...[
                const AccountsEntry(
                  padding: EdgeInsets.fromLTRB(
                    CruSpace.s16,
                    CruSpace.s16,
                    CruSpace.s16,
                    0,
                  ),
                ),
                const PaymentRequestsEntry(
                  padding: EdgeInsets.fromLTRB(
                    CruSpace.s16,
                    CruSpace.s16,
                    CruSpace.s16,
                    0,
                  ),
                ),
                const SizedBox(height: CruSpace.s16),
                if (o != null && (narrowed || period == RevenuePeriod.today))
                  RevenueTxnControls(period: period, hasTransactions: narrowed),
                if (o != null && shown.isEmpty)
                  MobileEmpty(
                    icon: CruIcons.wallet,
                    title: narrowed ? 'No matches' : 'No transactions',
                    body: narrowed
                        ? 'Nothing here fits the search or filters.'
                        : 'Nothing was recorded in this period.',
                    action: 'Open invoices',
                    actionIcon: null,
                    onAction: () => openMobileInvoices(context),
                  )
                else
                  MobileRowGroup(
                    title: 'Transactions',
                    action: 'Invoices',
                    onAction: () => openMobileInvoices(context),
                    children: o == null
                        ? const [MobileLoading('Loading transactions…')]
                        : [
                            for (final t in shown.take(txnQuery.limit))
                              _txnRow(context, t),
                            if (shown.length > txnQuery.limit)
                              RevenueShowMore(total: shown.length),
                          ],
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One transaction as a list row (money in green, money out red).
Widget _txnRow(BuildContext context, TxnRow t) {
  final c = context.cru;
  return MobileRow(
    leading: t.moneyOut
        ? Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.redTint, shape: BoxShape.circle),
            child: CruIcon(
              CruIcons.arrowUp,
              size: 18,
              strokeWidth: 1.8,
              color: c.redText,
            ),
          )
        : const MobileIconTile(
            icon: CruIcons.arrowDown,
            tone: MobileTone.green,
          ),
    title: t.title,
    subtitle:
        '${t.dayLabel} · ${t.time} ${t.meridiem}'
        '${t.subtitle.isEmpty ? '' : ' · ${t.subtitle}'}',
    trailing: Text(
      t.amount,
      style: MobileType.callout.tabular.tint(
        t.moneyOut ? c.redText : mobileTone(c, MobileTone.green).$2,
      ),
    ),
    onTap: () => pushMobile(context, TransactionDetailsPage(entry: t.entry)),
  );
}

/// The period's money-out rows, whatever the Overview filter says.
final _periodExpensesProvider = Provider.family<List<TxnRow>?, RevenuePeriod>((
  ref,
  period,
) {
  final async = ref.watch(recentRevenueEntriesProvider);
  final entries = async.hasError ? const <RevenueEntry>[] : async.value;
  if (entries == null) return null;
  final w = RevenueBuilder.window(period, ref.watch(dashboardNowProvider));
  return [
    for (final e in RevenueBuilder.inSpan(entries, w.toDate))
      if (e.kind == TransactionKind.expense) RevenueBuilder.row(e, w.today),
  ];
});

/// Expenses tab: lab bills first (the big one for dentists), then the
/// other expenses.
class _ExpensesList extends ConsumerWidget {
  const _ExpensesList({required this.period});

  final RevenuePeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(_periodExpensesProvider(period));
    if (rows == null) return const MobileLoading('Loading expenses…');
    if (rows.isEmpty) {
      return MobileEmpty(
        icon: CruIcons.wallet,
        title: 'No expenses',
        body: 'Nothing was spent in this period.',
        action: 'Record an expense',
        actionIcon: null,
        onAction: () => showDesktopAddTransactionDialog(
          mobileRoot(context),
          initialKind: TransactionKind.expense,
        ),
      );
    }
    final lab = [
      for (final t in rows)
        if (t.entry.category == 'lab') t,
    ];
    final rest = [
      for (final t in rows)
        if (t.entry.category != 'lab') t,
    ];
    String total(List<TxnRow> l) =>
        DashFormat.rupeesCompact(l.fold(0.0, (s, t) => s + t.entry.amount));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lab.isNotEmpty) ...[
          const SizedBox(height: CruSpace.s16),
          MobileRowGroup(
            title: 'Lab bills · ${total(lab)}',
            children: [for (final t in lab.take(40)) _txnRow(context, t)],
          ),
        ],
        if (rest.isNotEmpty) ...[
          const SizedBox(height: CruSpace.s16),
          MobileRowGroup(
            title: lab.isEmpty
                ? 'Expenses · ${total(rest)}'
                : 'Other expenses · ${total(rest)}',
            children: [for (final t in rest.take(40)) _txnRow(context, t)],
          ),
        ],
      ],
    );
  }
}

/// A recurring-expense suggestion, recorded again for today: tapping the
/// mode it was paid from saves it.
Future<void> _addRecurring(
  BuildContext context,
  WidgetRef ref,
  RecurringSuggestion s,
) async {
  final repository = ref.read(revenueRepositoryProvider);
  final last = await PaymentModeMemory.load();
  if (!context.mounted) return;
  final mode = await showPaymentModeSheet(
    context,
    title: s.description,
    subtitle: '${s.category.label} · ${DashFormat.rupees(s.amount)}',
    selected: last,
    moneyOut: true,
  );
  if (mode == null) return;
  final now = DateTime.now();
  try {
    await repository.createRevenueEntry(
      RevenueEntry(
        id: '',
        date: now,
        description: s.description,
        amount: s.amount,
        type: RevenueType.miscellaneous,
        kind: TransactionKind.expense,
        category: s.category.value,
        paymentMode: mode.value,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await PaymentModeMemory.save(mode);
    if (context.mounted) {
      mobileSay(
        context,
        '${s.category.label} ${DashFormat.rupeesCompact(s.amount)} added.',
      );
    }
  } catch (e, st) {
    debugPrint('recurring expense failed: $e\n$st');
    if (context.mounted) mobileSay(context, "Couldn't add it. Try again.");
  }
}

/// One period's figures, for its page.
final _periodOverviewProvider =
    Provider.family<RevenueOverview?, RevenuePeriod>((ref, period) {
      final async = ref.watch(recentRevenueEntriesProvider);
      final entries = async.hasError ? const <RevenueEntry>[] : async.value;
      if (entries == null) return null;
      return RevenueBuilder.overview(
        entries: entries,
        period: period,
        filter: ref.watch(
          revenueViewControllerProvider.select((v) => v.filter),
        ),
        now: ref.watch(dashboardNowProvider),
      );
    });

/// Every period card's height, whatever its figures: the cards never
/// change size as they slide or as data arrives.
const double kMobileRevenueCardHeight = 236;

/// The selected period's card on its own: More shows it, and tapping it
/// opens Revenue in place.
class MobileRevenueCard extends ConsumerWidget {
  const MobileRevenueCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(
      revenueViewControllerProvider.select((v) => v.period),
    );
    final o = ref.watch(_periodOverviewProvider(period));
    return CruPressable(
      onTap: onTap,
      semanticLabel: 'Open revenue',
      builder: (context, _) => o == null
          ? const SizedBox(
              height: kMobileRevenueCardHeight,
              child: MobileCard(
                child: MobileLoading('Loading revenue…', height: 200),
              ),
            )
          : _Hero(o: o, period: period),
    );
  }
}

/// A period card's colours, dark corner to bright edge, like a payment
/// card: Today green, Week blue, Month violet, Year orange.
List<Color> _cardInks(RevenuePeriod period) => switch (period) {
  RevenuePeriod.today => const [
    Color(0xFF0A0F0C),
    Color(0xFF0C3B27),
    Color(0xFF12A361),
    Color(0xFF45DE9C),
  ],
  RevenuePeriod.week => const [
    Color(0xFF0A0C14),
    Color(0xFF122C6E),
    Color(0xFF2F5BF0),
    Color(0xFF74A0FF),
  ],
  RevenuePeriod.month => const [
    Color(0xFF0E0A14),
    Color(0xFF3C1772),
    Color(0xFF7B40F2),
    Color(0xFFB892FF),
  ],
  RevenuePeriod.year => const [
    Color(0xFF120A08),
    Color(0xFF7A1F0C),
    Color(0xFFF0531B),
    Color(0xFFFF8C40),
  ],
};

/// Each period card's own pattern on its own colour: Today a diagonal
/// sweep with light streaks, Week rippled waves, Month glowing blobs,
/// One period's money as a payment card: what came in, its bars, and
/// expenses and net in the corner where a card number would be.
class _Hero extends StatelessWidget {
  const _Hero({required this.o, required this.period});

  final RevenueOverview o;
  final RevenuePeriod period;

  static const double _radius = 22;

  @override
  Widget build(BuildContext context) {
    final inks = _cardInks(period);
    final pct = o.comparison.percent;
    final up = (pct ?? 0) >= 0;
    final soft = Colors.white.withValues(alpha: 0.72);
    final quiet = Colors.white.withValues(alpha: 0.6);
    final amount = DashFormat.rupees(o.collected).replaceFirst('₹', '');
    return SizedBox(
      height: kMobileRevenueCardHeight,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: cruShape(_radius),
          shadows: [
            BoxShadow(
              color: inks[2].withValues(alpha: 0.28),
              blurRadius: 16,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(_radius),
          // The card's pattern is a picture made once (it never changes),
          // so nothing is drawn for it while the cards slide.
          child: DecoratedBox(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: AssetImage(
                  'assets/images/revenue_cards/${period.name}.webp',
                ),
                fit: BoxFit.cover,
              ),
            ),
            child: DecoratedBox(
              // A soft light from the top right, and a hairline rim.
              decoration: ShapeDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.9, -1.1),
                  radius: 0.9,
                  colors: [
                    Colors.white.withValues(alpha: 0.16),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
                shape: cruShape(
                  _radius,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(switch (period) {
                            RevenuePeriod.today => 'Collected today',
                            RevenuePeriod.week => 'Collected this week',
                            RevenuePeriod.month => 'Collected this month',
                            RevenuePeriod.year => 'Collected this year',
                          }, style: MobileType.caption.w500.tint(soft)),
                        ),
                        if (pct != null)
                          Container(
                            height: 24,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: ShapeDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              shape: const StadiumBorder(),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CruIcon(
                                  up ? CruIcons.arrowUp : CruIcons.arrowDown,
                                  size: 12,
                                  strokeWidth: 2.6,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '${pct.abs()}% vs ${o.comparisonLabel}',
                                  style: MobileType.micro.w600.tabular.tint(
                                    Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: CruSpace.s8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '₹',
                              style: MobileType.metric.copyWith(
                                fontSize: 24,
                                fontWeight: FontWeight.w400,
                                color: soft,
                              ),
                            ),
                            TextSpan(
                              text: amount,
                              style: MobileType.metric.copyWith(
                                fontSize: 38,
                                fontWeight: FontWeight.w400,
                                letterSpacing: -0.6,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // The cash part, under the total like a second balance.
                    Text(
                      'Cash  ${DashFormat.rupees(o.cashCollected)}',
                      style: MobileType.headline.tabular.tint(
                        CruColors.evening.greenText,
                      ),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    // The card's height is fixed, so the bars take what the
                    // text leaves them and the footer never spills out.
                    Expanded(child: _Bars(chart: o.chart, onCard: true)),
                    const SizedBox(height: CruSpace.s16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Expenses  ${DashFormat.rupeesCompact(o.expenses)}',
                                style: MobileType.micro.tabular
                                    .copyWith(letterSpacing: 0.6)
                                    .tint(quiet),
                              ),
                              const SizedBox(height: CruSpace.s2),
                              Text(
                                'Net  ${DashFormat.rupeesCompact(o.collected - o.expenses)}',
                                style: MobileType.caption.w500.tabular
                                    .copyWith(letterSpacing: 0.6)
                                    .tint(Colors.white),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          switch (period) {
                            RevenuePeriod.today => 'TODAY',
                            RevenuePeriod.week => 'WEEK',
                            RevenuePeriod.month => 'MONTH',
                            RevenuePeriod.year => 'YEAR',
                          },
                          style: MobileType.headline.copyWith(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            fontStyle: FontStyle.italic,
                            letterSpacing: 0.4,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The period's bars from the desktop chart data: today in the brand
/// blue, other days a lighter step of it.
class _Bars extends StatelessWidget {
  const _Bars({required this.chart, this.onCard = false});

  final ChartData chart;

  /// On a coloured period card: white bars, softer for past days.
  final bool onCard;

  /// Tallest bar on a period card, when the card has room for it.
  static const double _cardBar = 48;

  @override
  Widget build(BuildContext context) {
    if (!onCard) return _build(context, 60);
    // On a card the bars fill the height they are given (up to
    // [_cardBar]), sitting on the bottom edge.
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: Alignment.bottomCenter,
        child: _build(
          context,
          (box.maxHeight - 4).clamp(0.0, _cardBar).toDouble(),
        ),
      ),
    );
  }

  /// The bars with [h] for the tallest one (plus a 4 px stub under all).
  Widget _build(BuildContext context, double h) {
    final c = context.cru;
    final bars = chart.bars;
    if (bars.isEmpty) return SizedBox(height: h + 4);
    final max = chart.scaleMax <= 0 ? 1.0 : chart.scaleMax;
    final dense = bars.length > 16;
    return SizedBox(
      height: h + 4,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final b in bars)
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: dense ? 1 : 3),
                child: Semantics(
                  label: b.semantic,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: (b.amount / max).clamp(0.0, 1.0)),
                    duration: CruMotion.of(context),
                    curve: CruMotion.curve,
                    builder: (context, t, _) => Container(
                      height: switch (b.kind) {
                        BarKind.past || BarKind.today => 4 + h * t,
                        _ => 4,
                      },
                      decoration: BoxDecoration(
                        color: onCard
                            ? Colors.white.withValues(
                                alpha: switch (b.kind) {
                                  BarKind.today => 1,
                                  BarKind.past => 0.55,
                                  BarKind.emptyPast => 0.2,
                                  BarKind.future => 0.1,
                                },
                              )
                            : switch (b.kind) {
                                BarKind.today => c.barActive,
                                BarKind.past => c.barMuted,
                                BarKind.emptyPast => c.track,
                                BarKind.future => c.track.withValues(
                                  alpha: 0.5,
                                ),
                              },
                        borderRadius: BorderRadius.circular(dense ? 2 : 4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PendingRow extends ConsumerWidget {
  const _PendingRow({required this.group, required this.clinic});

  final PendingGroup group;
  final String? clinic;

  void _sheet(BuildContext context, WidgetRef ref) {
    final p = group.patient;
    showMobileActionSheet(
      context,
      title: group.name,
      subtitle: '${DashFormat.rupees(group.total)} · ${group.detail}',
      leading: MobileAvatar(name: group.name, size: 34),
      actions: [
        if (group.canRemind)
          MobileSheetAction(
            label: 'Remind on WhatsApp',
            icon: CruIcons.whatsapp,
            tone: MobileTone.teal,
            onTap: () => PatientActions.whatsApp(
              context,
              p!,
              message: pendingReminderMessage(
                group,
                clinic,
                ref.read(clinicDocSettingsProvider).value,
              ),
            ),
          ),
        if (p != null && p.phone.trim().isNotEmpty)
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            tone: MobileTone.green,
            onTap: () => PatientActions.call(context, p),
          ),
        if (p != null)
          MobileSheetAction(
            label: 'Open patient',
            icon: CruIcons.user,
            tone: MobileTone.blue,
            onTap: () => openMobilePatient(context, p),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final collect = group.total > 0 && ref.watch(canCollectProvider);
    final narrow = MediaQuery.sizeOf(context).width < 400;
    return MobileRow(
      leading: MobileAvatar(name: group.name, size: 32),
      title: group.name,
      subtitle: group.detail,
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            DashFormat.rupees(group.total),
            style: MobileType.callout.tabular.tint(
              group.overdue ? mobileTone(c, MobileTone.amber).$2 : c.label,
            ),
          ),
          if (group.canRemind || collect) ...[
            const SizedBox(height: CruSpace.s4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (collect) CollectCapsule(group: group),
                if (collect && group.canRemind)
                  const SizedBox(width: CruSpace.s4),
                if (group.canRemind)
                  RemindCapsule(
                    group: group,
                    clinic: clinic,
                    iconOnly: collect && narrow,
                  ),
              ],
            ),
          ],
        ],
      ),
      onTap: () => _sheet(context, ref),
      onLongPress: () => _sheet(context, ref),
    );
  }
}

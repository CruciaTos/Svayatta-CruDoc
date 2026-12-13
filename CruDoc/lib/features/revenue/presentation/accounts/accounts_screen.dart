import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/revenue/data/accounts_repository.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/accounts.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/account_ledger_screen.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_dialogs.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_scaffold.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Every account's balance, moving money, counting cash, and the payments
/// that belong to no account yet. Shows the setup form first.
class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final allowed = ref.watch(clinicCanProvider(ClinicPermission.revenue));
    final book = ref.watch(accountsBookProvider);
    final summary = ref.watch(accountsSummaryProvider);
    final data = book.value;

    final List<Widget> content;
    if (!allowed) {
      content = const [];
    } else if (!book.hasValue) {
      content = [
        book.hasError
            ? Text(
                'Couldn’t load accounts',
                style: CruType.subhead.tint(c.label2),
              )
            : const Center(child: CircularProgressIndicator()),
      ];
    } else if (data == null) {
      content = const [_SetupForm()];
    } else if (summary == null) {
      content = const [Center(child: CircularProgressIndicator())];
    } else {
      final accounts = data.accounts;
      final canCount = accounts.any((a) => a.kind == AccountKind.cash);
      content = [
        _BalancesCard(summary: summary),
        if (accounts.length > 1 || canCount) ...[
          const SizedBox(height: CruSpace.s12),
          Row(
            children: [
              if (accounts.length > 1)
                Expanded(
                  child: CruButton(
                    label: 'Move money',
                    large: true,
                    expand: true,
                    onPressed: () => showMoveMoneyDialog(context),
                  ),
                ),
              if (accounts.length > 1 && canCount)
                const SizedBox(width: CruSpace.s12),
              if (canCount)
                Expanded(
                  child: CruButton(
                    label: 'Count cash',
                    kind: CruButtonKind.secondary,
                    large: true,
                    expand: true,
                    onPressed: () => showCountCashDialog(context),
                  ),
                ),
            ],
          ),
        ],
        if (summary.unassigned.isNotEmpty) ...[
          const SizedBox(height: CruSpace.cardGap),
          _UnassignedCard(summary: summary),
        ],
      ];
    }

    return AccountsScaffold(
      title: 'Accounts',
      action: allowed && data != null
          ? CruCapsuleButton(
              label: 'Add account',
              onPressed: () => showAccountDialog(context),
            )
          : null,
      slivers: [SliverList.list(children: content)],
    );
  }
}

class _BalancesCard extends StatelessWidget {
  const _BalancesCard({required this.summary});

  final AccountsSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruCard(
      semanticLabel: 'Balances',
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s4,
      ),
      child: Column(
        children: [
          for (final s in summary.statements) ...[
            CruPressable(
              semanticLabel:
                  '${s.account.name}, ${formatPaise(s.balancePaise)}',
              onTap: () => pushAccountsPage(
                context,
                AccountLedgerScreen(accountId: s.account.id),
              ),
              builder: (context, hovered) => Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.account.name,
                            style: CruType.callout.tint(c.label),
                          ),
                          Text(
                            'Today: in ${formatPaise(s.todayInPaise)} · '
                            'out ${formatPaise(s.todayOutPaise)}',
                            style: CruType.caption.tabular.tint(c.label2),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: CruSpace.s12),
                    Text(
                      formatPaise(s.balancePaise),
                      style: CruType.headline.tabular.tint(c.label),
                    ),
                    const SizedBox(width: CruSpace.s8),
                    CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
                  ],
                ),
              ),
            ),
            const CruSeparator(),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s16),
            child: Row(
              children: [
                Expanded(
                  child: Text('Total', style: CruType.headline.tint(c.label)),
                ),
                Text(
                  formatPaise(summary.totalPaise),
                  style: CruType.title2.tabular.tint(c.label),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Payments with no mode, or a mode no account takes. Tapping one picks how
/// it was paid.
class _UnassignedCard extends ConsumerWidget {
  const _UnassignedCard({required this.summary});

  final AccountsSummary summary;

  Future<void> _assign(
    BuildContext context,
    WidgetRef ref,
    RevenueEntry entry,
  ) async {
    final repo = ref.read(revenueRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    final mode = await showPickModeDialog(context);
    if (mode == null) return;
    try {
      await repo.updateRevenueEntry(entry.id, {'paymentMode': mode.value});
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn’t save. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    // Changing an entry is a billing write (firestore.rules).
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.billing));
    return CruCard(
      semanticLabel: 'Not assigned to an account',
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Not assigned to an account: '
            '${formatPaise(summary.unassignedInPaise)} in, '
            '${formatPaise(summary.unassignedOutPaise)} out',
            style: CruType.headline.tabular.tint(c.label),
          ),
          const SizedBox(height: CruSpace.s4),
          for (final (i, e) in summary.unassigned.indexed) ...[
            if (i > 0) const CruSeparator(),
            CruPressable(
              onTap: canEdit ? () => _assign(context, ref, e) : null,
              builder: (context, hovered) => MoneyRow(
                title: e.description,
                detail:
                    '${DateFormat('d MMM').format(e.date)} · '
                    '${PaymentMode.fromValue(e.paymentMode)?.label ?? 'No mode'}',
                paise: e.kind == TransactionKind.expense
                    ? -paiseOf(e)
                    : paiseOf(e),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// First run: the cash and bank accounts with what is in them today.
class _SetupForm extends StatefulWidget {
  const _SetupForm();

  @override
  State<_SetupForm> createState() => _SetupFormState();
}

class _SetupFormState extends State<_SetupForm> {
  final _form = GlobalKey<FormState>();
  final _cashName = TextEditingController(text: 'Cash in hand');
  final _bankName = TextEditingController(text: 'Bank account');
  final _cashOpening = TextEditingController();
  final _bankOpening = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _cashName.dispose();
    _bankName.dispose();
    _cashOpening.dispose();
    _bankOpening.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final today = dayOf(DateTime.now());
    try {
      // Fixed ids: setting up again from a second device keeps transfers
      // and counts pointing at the right accounts.
      await AccountsRepository.instance.saveAccounts([
        MoneyAccount(
          id: 'cash',
          name: _cashName.text.trim(),
          kind: AccountKind.cash,
          openingPaise: parsePaise(_cashOpening.text)!,
          openingDate: today,
          modes: const [PaymentMode.cash],
        ),
        MoneyAccount(
          id: 'bank',
          name: _bankName.text.trim(),
          kind: AccountKind.bank,
          openingPaise: parsePaise(_bankOpening.text)!,
          openingDate: today,
          modes: [
            for (final m in PaymentMode.values)
              if (m != PaymentMode.cash) m,
          ],
        ),
      ]);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn’t save. Try again.')),
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return CruCard(
      semanticLabel: 'Set up accounts',
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (name, opening) in [
              (_cashName, _cashOpening),
              (_bankName, _bankOpening),
            ]) ...[
              CruTextField(
                label: 'Name',
                controller: name,
                validator: requiredName,
              ),
              const SizedBox(height: CruSpace.s12),
              MoneyField(
                label: 'Balance at start of today',
                controller: opening,
              ),
              const SizedBox(height: CruSpace.s24),
            ],
            CruButton(
              label: _busy ? 'Saving…' : 'Set up accounts',
              large: true,
              expand: true,
              onPressed: _busy ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}

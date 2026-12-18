import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/revenue/data/accounts_repository.dart';
import 'package:doctor_management_app/features/revenue/domain/accounts.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

String? requiredName(String? v) =>
    (v ?? '').trim().isEmpty ? 'Enter a name' : null;

/// A rupee amount, zero allowed.
class MoneyField extends StatelessWidget {
  const MoneyField({
    super.key,
    required this.label,
    required this.controller,
    this.aboveZero = false,
    this.autofocus = false,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final bool aboveZero;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => CruTextField(
    label: label,
    controller: controller,
    prefix: '₹',
    tabular: true,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
    onChanged: onChanged,
    validator: (v) {
      final paise = parsePaise(v ?? '');
      if (paise == null) return 'Enter an amount';
      if (aboveZero && paise == 0) return 'Must be more than zero';
      return null;
    },
  );
}

Future<void> showMoveMoneyDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _MoveMoneyDialog(),
);

Future<void> showCountCashDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _CountCashDialog(),
);

/// Adds an account, or edits [account].
Future<void> showAccountDialog(BuildContext context, {MoneyAccount? account}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AccountDialog(account: account),
    );

/// How a payment was made, from the modes the accounts take.
Future<PaymentMode?> showPickModeDialog(BuildContext context) =>
    showDialog<PaymentMode>(
      context: context,
      builder: (_) => const _PickModeDialog(),
    );

/// Saving state shared by the three forms: closes on success, says why not.
mixin _Saving<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final form = GlobalKey<FormState>();
  bool busy = false;
  bool dirty = false;
  String? notice;

  Future<void> save(Future<void> Function() write) async {
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      await write();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          notice = 'Couldn’t save. Try again.';
        });
      }
    }
  }

  void edited([Object? _]) => setState(() => dirty = true);
}

class _MoveMoneyDialog extends ConsumerStatefulWidget {
  const _MoveMoneyDialog();

  @override
  ConsumerState<_MoveMoneyDialog> createState() => _MoveMoneyDialogState();
}

class _MoveMoneyDialogState extends ConsumerState<_MoveMoneyDialog>
    with _Saving {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String? _fromId;
  String? _toId;

  /// Null means now.
  DateTime? _date;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts =
        ref.watch(accountsBookProvider).value?.accounts ?? const [];
    if (accounts.length < 2) return const SizedBox.shrink();

    MoneyAccount pick(String? id, AccountKind kind, MoneyAccount? not) {
      for (final a in accounts) {
        if (a.id == id) return a;
      }
      return accounts.firstWhere(
        (a) => a.kind == kind && a.id != not?.id,
        orElse: () => accounts.firstWhere((a) => a.id != not?.id),
      );
    }

    final from = pick(_fromId, AccountKind.cash, null);
    final to = pick(_toId, AccountKind.bank, from);
    final same = from.id == to.id;
    // A date before either account opened would not count in it.
    final first = from.openingDate.isAfter(to.openingDate)
        ? from.openingDate
        : to.openingDate;

    Widget account(
      String label,
      MoneyAccount value,
      ValueChanged<String> set,
    ) => CruDropdownField<MoneyAccount>(
      label: label,
      value: value,
      items: accounts,
      itemLabel: (a) => a.name,
      error: label == 'To' && same ? 'Pick a different account' : null,
      onChanged: (a) {
        set(a.id);
        edited();
      },
    );

    return CruFormDialog(
      title: 'Move money',
      submitLabel: 'Move',
      busy: busy,
      dirty: dirty,
      notice: notice,
      onSubmit: () {
        if (!form.currentState!.validate() || same) return;
        save(
          () => AccountsRepository.instance.addTransfer(
            AccountTransfer(
              id: const Uuid().v4(),
              fromId: from.id,
              toId: to.id,
              paise: parsePaise(_amount.text)!,
              date: _date ?? DateTime.now(),
              note: _note.text.trim(),
              byUid: AccountsRepository.instance.myUid,
            ),
          ),
        );
      },
      body: Form(
        key: form,
        child: CruFormSection(
          first: true,
          children: [
            account('From', from, (id) {
              // Picking the other side swaps them.
              _toId = id == to.id ? from.id : to.id;
              _fromId = id;
            }),
            account('To', to, (id) {
              _fromId = from.id;
              _toId = id;
            }),
            MoneyField(
              label: 'Amount',
              controller: _amount,
              aboveZero: true,
              autofocus: true,
              onChanged: edited,
            ),
            CruMoreFields(
              label: 'Date, note',
              children: [
                CruPickerField(
                  label: 'Date',
                  icon: CruIcons.calendar,
                  value: DateFormat(
                    'd MMM yyyy',
                  ).format(_date ?? DateTime.now()),
                  placeholder: 'Pick a date',
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await pickDate(
                      context,
                      initialDate: _date ?? now,
                      firstDate: dayOf(first.isAfter(now) ? now : first),
                      lastDate: now,
                    );
                    if (picked == null || !mounted) return;
                    _date = dayOf(picked) == dayOf(now)
                        ? null
                        : DateTime(
                            picked.year,
                            picked.month,
                            picked.day,
                            now.hour,
                            now.minute,
                          );
                    edited();
                  },
                ),
                CruTextField(
                  label: 'Note',
                  controller: _note,
                  optional: true,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: edited,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CountCashDialog extends ConsumerStatefulWidget {
  const _CountCashDialog();

  @override
  ConsumerState<_CountCashDialog> createState() => _CountCashDialogState();
}

class _CountCashDialogState extends ConsumerState<_CountCashDialog>
    with _Saving {
  final _counted = TextEditingController();
  String? _accountId;

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final summary = ref.watch(accountsSummaryProvider);
    final cash = [
      for (final s in summary?.statements ?? const <AccountStatement>[])
        if (s.account.kind == AccountKind.cash) s,
    ];
    if (cash.isEmpty) return const SizedBox.shrink();
    final statement = cash.firstWhere(
      (s) => s.account.id == _accountId,
      orElse: () => cash.first,
    );
    final counted = parsePaise(_counted.text);
    final diff = counted == null ? null : counted - statement.balancePaise;

    return CruFormDialog(
      title: 'Count cash',
      submitLabel: diff == null || diff == 0
          ? 'Save count'
          : 'Adjust by ${formatSignedPaise(diff)}',
      busy: busy,
      dirty: dirty,
      notice: notice,
      onSubmit: () {
        if (!form.currentState!.validate()) return;
        save(
          () => AccountsRepository.instance.addCount(
            CashCount(
              id: const Uuid().v4(),
              accountId: statement.account.id,
              date: DateTime.now(),
              countedPaise: counted!,
              adjustPaise: diff!,
              byUid: AccountsRepository.instance.myUid,
            ),
          ),
        );
      },
      body: Form(
        key: form,
        child: CruFormSection(
          first: true,
          children: [
            if (cash.length > 1)
              CruDropdownField<String>(
                label: 'Account',
                value: statement.account.id,
                items: [for (final s in cash) s.account.id],
                itemLabel: (id) =>
                    cash.firstWhere((s) => s.account.id == id).account.name,
                onChanged: (id) {
                  _accountId = id;
                  edited();
                },
              ),
            MoneyField(
              label: 'Counted',
              controller: _counted,
              autofocus: true,
              onChanged: edited,
            ),
            Text(
              [
                'Expected ${formatPaise(statement.balancePaise)}',
                if (diff != null)
                  diff == 0
                      ? 'matches'
                      : diff < 0
                      ? '${formatPaise(-diff)} short'
                      : '${formatPaise(diff)} extra',
              ].join(' · '),
              style: CruType.callout.tabular.tint(
                diff == null || diff == 0 ? c.label2 : c.amberText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountDialog extends ConsumerStatefulWidget {
  const _AccountDialog({this.account});

  final MoneyAccount? account;

  @override
  ConsumerState<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends ConsumerState<_AccountDialog> with _Saving {
  late final _name = TextEditingController(text: widget.account?.name);
  late final _opening = TextEditingController(
    text: _plain(widget.account?.openingPaise),
  );
  late AccountKind _kind = widget.account?.kind ?? AccountKind.bank;
  late final Set<PaymentMode> _modes = {...?widget.account?.modes};

  static String _plain(int? paise) {
    if (paise == null) return '';
    return paise % 100 == 0
        ? '${paise ~/ 100}'
        : (paise / 100).toStringAsFixed(2);
  }

  @override
  void dispose() {
    _name.dispose();
    _opening.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final old = widget.account;
    final accounts =
        ref.watch(accountsBookProvider).value?.accounts ?? const [];

    return CruFormDialog(
      title: old == null ? 'Add account' : 'Edit account',
      submitLabel: old == null ? 'Add' : 'Save',
      busy: busy,
      dirty: dirty,
      notice: notice,
      onSubmit: () {
        if (!form.currentState!.validate()) return;
        save(
          () => AccountsRepository.instance.saveAccounts(
            withAccount(
              accounts,
              MoneyAccount(
                id: old?.id ?? const Uuid().v4(),
                name: _name.text.trim(),
                kind: _kind,
                openingPaise: parsePaise(_opening.text)!,
                openingDate: old?.openingDate ?? dayOf(DateTime.now()),
                modes: [
                  for (final m in PaymentMode.values)
                    if (_modes.contains(m)) m,
                ],
              ),
            ),
          ),
        );
      },
      body: Form(
        key: form,
        child: CruFormSection(
          first: true,
          children: [
            if (old == null)
              CruSegmentedControl<AccountKind>(
                segments: const [
                  CruSegment(AccountKind.bank, 'Bank'),
                  CruSegment(AccountKind.cash, 'Cash'),
                ],
                selected: _kind,
                expand: true,
                onChanged: (k) {
                  _kind = k;
                  edited();
                },
              ),
            CruTextField(
              label: 'Name',
              controller: _name,
              autofocus: old == null,
              textCapitalization: TextCapitalization.words,
              validator: requiredName,
              onChanged: edited,
            ),
            MoneyField(
              label: old == null
                  ? 'Balance at start of today'
                  : 'Balance at start of '
                        '${DateFormat('d MMM yyyy').format(old.openingDate)}',
              controller: _opening,
              onChanged: edited,
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Payments that go here',
                  style: CruType.subhead.w500.tint(c.label2),
                ),
                const SizedBox(height: CruSpace.s8),
                Wrap(
                  spacing: CruSpace.s8,
                  runSpacing: CruSpace.s8,
                  children: [
                    for (final m in PaymentMode.values)
                      CruCapsuleButton(
                        label: m.label,
                        semanticLabel:
                            '${m.label}${_modes.contains(m) ? ', selected' : ''}',
                        icon: _modes.contains(m) ? CruIcons.check : null,
                        kind: _modes.contains(m)
                            ? CruCapsuleKind.tinted
                            : CruCapsuleKind.inset,
                        onPressed: () {
                          if (!_modes.remove(m)) _modes.add(m);
                          edited();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PickModeDialog extends ConsumerWidget {
  const _PickModeDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final book = ref.watch(accountsBookProvider).value ?? const AccountsBook();
    final modes = [
      for (final m in PaymentMode.values)
        if (book.accountFor(m) != null) m,
    ];
    return Dialog(
      backgroundColor: c.surface,
      surfaceTintColor: c.surface.withValues(alpha: 0),
      shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: CruSize.dialog,
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(CruSpace.s20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'How was it paid?',
                  style: CruType.title2.tint(c.label),
                ),
              ),
              const SizedBox(height: CruSpace.s8),
              for (final (i, m) in modes.indexed) ...[
                if (i > 0) const CruSeparator(),
                CruPressable(
                  onTap: () => Navigator.of(context).pop(m),
                  builder: (context, hovered) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            m.label,
                            style: CruType.callout.tint(c.label),
                          ),
                        ),
                        Text(
                          book.accountFor(m)!.name,
                          style: CruType.subhead.tint(c.label2),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

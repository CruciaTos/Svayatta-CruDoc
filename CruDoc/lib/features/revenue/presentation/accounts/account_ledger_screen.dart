import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/revenue/data/accounts_repository.dart';
import 'package:doctor_management_app/features/revenue/domain/accounts.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_dialogs.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_scaffold.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One account's money in and out, newest first, with the running balance.
class AccountLedgerScreen extends ConsumerStatefulWidget {
  const AccountLedgerScreen({super.key, required this.accountId});

  final String accountId;

  @override
  ConsumerState<AccountLedgerScreen> createState() =>
      _AccountLedgerScreenState();
}

class _AccountLedgerScreenState extends ConsumerState<AccountLedgerScreen> {
  PaymentMode? _mode;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final allowed = ref.watch(clinicCanProvider(ClinicPermission.revenue));
    final statement = ref
        .watch(accountsSummaryProvider)
        ?.statement(widget.accountId);
    if (!allowed || statement == null) {
      return const AccountsScaffold(title: 'Account', slivers: []);
    }
    final account = statement.account;

    final modes = [
      for (final m in PaymentMode.values)
        if (statement.lines.any((l) => l.mode == m)) m,
    ];
    final mode = modes.contains(_mode) ? _mode : null;
    final lines = mode == null
        ? statement.lines
        : [
            for (final l in statement.lines)
              if (l.mode == mode) l,
          ];
    var moneyIn = 0;
    var moneyOut = 0;
    for (final l in lines) {
      if (l.deltaPaise > 0) {
        moneyIn += l.deltaPaise;
      } else {
        moneyOut -= l.deltaPaise;
      }
    }
    final date = DateFormat('d MMM yyyy');

    return AccountsScaffold(
      title: account.name,
      action: CruCapsuleButton(
        label: 'Edit',
        semanticLabel: 'Edit ${account.name}',
        onPressed: () => showAccountDialog(context, account: account),
      ),
      slivers: [
        SliverList.list(
          children: [
            Text(
              formatPaise(statement.balancePaise),
              style: CruType.largeTitle.tabular.tint(c.label),
            ),
            if (modes.length > 1) ...[
              const SizedBox(height: CruSpace.s12),
              Wrap(
                spacing: CruSpace.s8,
                runSpacing: CruSpace.s8,
                children: [
                  for (final m in <PaymentMode?>[null, ...modes])
                    CruCapsuleButton(
                      label: m?.label ?? 'All',
                      kind: m == mode
                          ? CruCapsuleKind.tinted
                          : CruCapsuleKind.inset,
                      onPressed: () => setState(() => _mode = m),
                    ),
                ],
              ),
            ],
            if (mode != null) ...[
              const SizedBox(height: CruSpace.s12),
              Text(
                '${mode.label}: in ${formatPaise(moneyIn)} · '
                'out ${formatPaise(moneyOut)}',
                style: CruType.subhead.tabular.tint(c.label2),
              ),
            ],
            const SizedBox(height: CruSpace.s12),
          ],
        ),
        DecoratedSliver(
          decoration: ShapeDecoration(
            color: c.surface,
            shape: cruShape(
              CruRadius.card,
              side: BorderSide(color: c.cardBorder),
            ),
          ),
          sliver: SliverPadding(
            padding: const EdgeInsets.symmetric(
              horizontal: CruSpace.s16,
              vertical: CruSpace.s4,
            ),
            sliver: SliverList.separated(
              // The opening balance closes the unfiltered list.
              itemCount: lines.length + (mode == null ? 1 : 0),
              separatorBuilder: (_, _) => const CruSeparator(),
              itemBuilder: (context, i) {
                if (i == lines.length) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Opening balance · '
                            '${date.format(account.openingDate)}',
                            style: CruType.callout.tint(c.label2),
                          ),
                        ),
                        Text(
                          formatPaise(account.openingPaise),
                          style: CruType.callout.tabular.tint(c.label),
                        ),
                      ],
                    ),
                  );
                }
                final l = lines[i];
                return MoneyRow(
                  title: l.description,
                  detail: [date.format(l.date), ?l.mode?.label].join(' · '),
                  paise: l.deltaPaise,
                  balancePaise: l.balancePaise,
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

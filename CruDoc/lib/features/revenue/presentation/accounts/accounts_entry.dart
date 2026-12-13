import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/revenue/data/accounts_repository.dart';
import 'package:doctor_management_app/features/revenue/domain/accounts.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_scaffold.dart';
import 'package:doctor_management_app/features/revenue/presentation/accounts/accounts_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The way into Accounts, on phone and PC: a card with the total balance, or
/// "Set up accounts". Takes no room for people without revenue access.
class AccountsEntry extends ConsumerWidget {
  const AccountsEntry({super.key, this.padding = EdgeInsets.zero});

  /// Applied only when the card shows.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    if (!ref.watch(clinicCanProvider(ClinicPermission.revenue))) {
      return const SizedBox.shrink();
    }
    final book = ref.watch(accountsBookProvider);
    final total = ref.watch(accountsSummaryProvider)?.totalPaise;
    if (AccountsRepository.instance.tenantOrNull == null ||
        (!book.hasValue && !book.hasError)) {
      return const SizedBox.shrink();
    }

    final failed = !book.hasValue;
    final title = !failed && book.value == null
        ? 'Set up accounts'
        : 'Accounts';
    final trailing = failed
        ? 'Couldn’t load'
        : total == null
        ? null
        : formatPaise(total);

    return Padding(
      padding: padding,
      child: CruPressable(
        semanticLabel: [title, ?trailing].join(', '),
        onTap: () => pushAccountsPage(context, const AccountsScreen()),
        builder: (context, hovered) => CruCard(
          padding: const EdgeInsets.all(CruSpace.s16),
          child: Row(
            children: [
              const CruIconTile(
                icon: CruIcons.wallet,
                tone: CruTileTone.neutral,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Text(title, style: CruType.headline.tint(c.label)),
              ),
              if (trailing != null)
                Text(
                  trailing,
                  style: failed
                      ? CruType.subhead.tint(c.label2)
                      : CruType.headline.tabular.tint(c.label),
                ),
              const SizedBox(width: CruSpace.s8),
              CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
            ],
          ),
        ),
      ),
    );
  }
}

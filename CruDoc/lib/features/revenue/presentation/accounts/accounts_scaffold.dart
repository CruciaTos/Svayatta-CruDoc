import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/revenue/domain/accounts.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';

/// An Accounts page: over the whole phone, or pushed like a transaction's
/// details on a PC.
void pushAccountsPage(BuildContext context, Widget page) {
  if (cruIsPhone(context)) {
    pushMobile<void>(context, page);
  } else {
    Navigator.of(context).push(CruPageRoute<void>(builder: (_) => page));
  }
}

/// Back button, title and an optional action over a scrolling column.
class AccountsScaffold extends StatelessWidget {
  const AccountsScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.action,
  });

  final String title;
  final Widget? action;
  final List<Widget> slivers;

  static const double _maxWidth = 640;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MobileBackdropPage(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      CruSpace.s16,
                      CruSpace.s12,
                      CruSpace.s16,
                      CruSpace.s4,
                    ),
                    child: Row(
                      children: [
                        FloatingRound(
                          icon: CruIcons.chevronLeft,
                          label: 'Back',
                          onTap: () => Navigator.pop(context),
                        ),
                        const SizedBox(width: CruSpace.s12),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              title,
                              style: CruType.title2.tint(c.label),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        ?action,
                      ],
                    ),
                  ),
                  Expanded(
                    child: CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            CruSpace.s16,
                            CruSpace.s12,
                            CruSpace.s16,
                            CruSpace.s24 + MediaQuery.paddingOf(context).bottom,
                          ),
                          sliver: SliverMainAxisGroup(slivers: slivers),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A description and date on the left, the signed amount (and the balance
/// after it) on the right.
class MoneyRow extends StatelessWidget {
  const MoneyRow({
    super.key,
    required this.title,
    required this.detail,
    required this.paise,
    this.balancePaise,
  });

  final String title;
  final String detail;
  final int paise;
  final int? balancePaise;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.callout.tint(c.label),
                ),
                Text(detail, style: CruType.caption.tabular.tint(c.label2)),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatSignedPaise(paise),
                style: CruType.callout.tabular.tint(
                  paise > 0 ? c.greenText : c.label,
                ),
              ),
              if (balancePaise != null)
                Text(
                  formatPaise(balancePaise!),
                  style: CruType.caption.tabular.tint(c.label2),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

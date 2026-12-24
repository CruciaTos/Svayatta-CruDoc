import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A button at the top right of a phone page.
typedef HeaderAction = ({
  CruIconData icon,
  String label,
  VoidCallback? onTap,
  bool primary,
});

/// The top of a phone page: its name, a quiet line under it, and its buttons
/// on the right, so the page itself starts right below.
class PhonePageHeader extends StatelessWidget {
  const PhonePageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.line,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;

  /// In place of [subtitle] (a skeleton while it loads).
  final Widget? line;

  /// Round, the page's one "add" last.
  final List<HeaderAction> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final under =
        line ??
        (subtitle == null || subtitle!.isEmpty
            ? null
            : Text(
                subtitle!,
                style: CruType.subhead.tabular.tint(c.label2),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ));
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                // A long name shrinks a little beside its buttons.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.largeTitle
                        .copyWith(fontSize: 28)
                        .tint(c.label),
                  ),
                ),
              ),
              if (under != null) ...[
                const SizedBox(height: CruSpace.s2),
                under,
              ],
            ],
          ),
        ),
        for (final (i, a) in actions.indexed) ...[
          SizedBox(width: i == 0 ? CruSpace.s12 : CruSpace.s10),
          FloatingRound(
            icon: a.icon,
            label: a.label,
            onTap: a.onTap,
            primary: a.primary,
            iconSize: 20,
          ),
        ],
      ],
    );
  }
}

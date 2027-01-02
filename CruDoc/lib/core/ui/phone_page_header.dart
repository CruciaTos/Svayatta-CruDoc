import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/search_lift.dart';

/// A button at the top right of a phone page.
typedef HeaderAction = ({
  CruIconData icon,
  String label,
  VoidCallback? onTap,
  bool primary,
});

/// A phone page whose back button sits on its title's line: [child] starts at
/// the top, its header leaves room for the button, and the button floats
/// there while the page scrolls under it. Searching fades the button out.
class BackBesideTitle extends StatelessWidget {
  const BackBesideTitle({
    super.key,
    required this.label,
    required this.onBack,
    required this.child,
    this.padding = const EdgeInsets.only(left: CruSpace.s16, top: CruSpace.s8),
  });

  /// For screen readers.
  final String label;
  final VoidCallback onBack;
  final Widget child;

  /// Where [child]'s header starts.
  final EdgeInsets padding;

  /// A title and one line under it; the buttons beside them centre on this.
  static const double rowHeight = 56;

  /// Whether the header built at [context] shares its line with Back.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BackBesideTitleScope>() !=
      null;

  /// The room a header leaves on its left for Back (none elsewhere).
  static double inset(BuildContext context) =>
      of(context) ? CruSize.actionButton + CruSpace.s12 : 0;

  @override
  Widget build(BuildContext context) {
    final lift = SearchLift.maybeOf(context);
    final back = FloatingRound(
      icon: CruIcons.chevronLeft,
      label: label,
      onTap: onBack,
    );
    return Stack(
      children: [
        Positioned.fill(child: _BackBesideTitleScope(child: child)),
        Positioned(
          left: padding.left,
          top: padding.top + (rowHeight - CruSize.actionButton) / 2,
          child: lift == null
              ? back
              : IgnorePointer(
                  ignoring: lift.active,
                  child: FadeTransition(
                    opacity: ReverseAnimation(lift.animation),
                    child: back,
                  ),
                ),
        ),
      ],
    );
  }
}

class _BackBesideTitleScope extends InheritedWidget {
  const _BackBesideTitleScope({required super.child});

  @override
  bool updateShouldNotify(_BackBesideTitleScope old) => false;
}

/// A header's text beside its round [actions], all level with the page's
/// back button when that is on the same line ([BackBesideTitle]).
class PhoneHeaderRow extends StatelessWidget {
  const PhoneHeaderRow({
    super.key,
    required this.text,
    this.actions = const [],
  });

  /// The title and the lines under it.
  final List<Widget> text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final beside = BackBesideTitle.of(context);
    final height = beside ? BackBesideTitle.rowHeight : 0.0;
    return Padding(
      padding: EdgeInsets.only(left: BackBesideTitle.inset(context)),
      child: Row(
        // A long second line hangs below, so the title never moves.
        crossAxisAlignment: beside
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: text,
              ),
            ),
          ),
          for (final a in actions)
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Center(widthFactor: 1, heightFactor: 1, child: a),
            ),
        ],
      ),
    );
  }
}

/// The top of a phone page: its name, a quiet line under it, and its buttons
/// on the right, so the page itself starts right below.
class PhonePageHeader extends StatelessWidget {
  const PhonePageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.line,
    this.beside,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;

  /// In place of [subtitle] (a skeleton while it loads).
  final Widget? line;

  /// A button that keeps its words, before the round ones.
  final Widget? beside;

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
    return PhoneHeaderRow(
      text: [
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
              style: CruType.largeTitle.copyWith(fontSize: 28).tint(c.label),
            ),
          ),
        ),
        if (under != null) ...[const SizedBox(height: CruSpace.s2), under],
      ],
      actions: [
        if (beside != null)
          Padding(
            padding: const EdgeInsets.only(left: CruSpace.s12),
            child: beside,
          ),
        for (final (i, a) in actions.indexed)
          Padding(
            padding: EdgeInsets.only(
              left: i == 0 ? CruSpace.s12 : CruSpace.s10,
            ),
            child: FloatingRound(
              icon: a.icon,
              label: a.label,
              onTap: a.onTap,
              primary: a.primary,
              iconSize: 20,
            ),
          ),
      ],
    );
  }
}

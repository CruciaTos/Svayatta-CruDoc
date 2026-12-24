import 'package:flutter/material.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Room inside a settings card: tighter on the phone.
double settingsInset(BuildContext context) =>
    cruIsPhone(context) ? CruSpace.s16 : CruSpace.s24;

/// A settings card: its tile and name, a line under it, then the content.
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.title,
    this.icon,
    this.tone = TileTone.story,
    this.description,
    this.trailing,
    this.child,
  });

  final String title;
  final CruIconData? icon;
  final TileTone tone;
  final String? description;
  final Widget? trailing;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CruCard(
    semanticLabel: title,
    padding: EdgeInsets.all(settingsInset(context)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsHead(
          title: title,
          icon: icon,
          tone: tone,
          line: description,
          trailing: trailing,
        ),
        if (child != null) ...[const SizedBox(height: CruSpace.s16), child!],
      ],
    ),
  );
}

/// The top of a card: a tile, the name beside it, and a line under both.
class SettingsHead extends StatelessWidget {
  const SettingsHead({
    super.key,
    required this.title,
    this.icon,
    this.tone = TileTone.story,
    this.line,
    this.trailing,
  });

  final String title;
  final CruIconData? icon;
  final TileTone tone;
  final String? line;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (icon != null) ...[
              ToneTile(icon: icon!, tone: tone),
              const SizedBox(width: CruSpace.s12),
            ],
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: CruType.headline.tint(c.label)),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: CruSpace.s12),
              trailing!,
            ],
          ],
        ),
        if (line != null) ...[
          SizedBox(height: icon == null ? CruSpace.s4 : CruSpace.s12),
          Text(line!, style: CruType.text.tint(c.label2)),
        ],
      ],
    );
  }
}

/// Rows in one card with a hairline between them, under a small name on the
/// page.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children});

  final String? title;

  /// [SettingsRow]s, mostly. A row with a tile sets the hairline in line with
  /// its words.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final inset = settingsInset(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s4,
              0,
              CruSpace.s4,
              CruSpace.s10,
            ),
            child: Semantics(
              header: true,
              child: Text(title!, style: CruType.headline.tint(c.label)),
            ),
          ),
        CruCard(
          semanticLabel: title,
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, row) in children.indexed) ...[
                if (i > 0)
                  CruSeparator(
                    indent: switch (row) {
                      SettingsRow(icon: _?) || SettingsChoice(icon: _?) =>
                        inset + CruSize.iconTile + CruSpace.s12,
                      _ => inset,
                    },
                  ),
                row,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One line of a [SettingsGroup]: a tile, what it is, and what stands there
/// or can be done.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.icon,
    this.tone = TileTone.story,
    this.detail,
    this.value,
    this.trailing,
    this.titleColor,
    this.onTap,
    this.chevron = false,
    this.on,
  });

  final String title;
  final CruIconData? icon;
  final TileTone tone;

  /// Under the title.
  final String? detail;

  /// At the end of the line, quieter than the title.
  final String? value;
  final Widget? trailing;
  final Color? titleColor;
  final VoidCallback? onTap;

  /// Opens another page.
  final bool chevron;

  /// Makes the row a switch.
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget row(bool hovered) => Container(
      constraints: const BoxConstraints(minHeight: 56),
      color: hovered ? c.hoverFill : null,
      padding: EdgeInsets.symmetric(
        horizontal: settingsInset(context),
        vertical: CruSpace.s10,
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            ToneTile(icon: icon!, tone: tone),
            const SizedBox(width: CruSpace.s12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: CruType.row.tint(titleColor ?? c.label)),
                if (detail != null && detail!.isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s2),
                  Text(detail!, style: CruType.subhead.tabular.tint(c.label2)),
                ],
              ],
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Text(
                value!,
                textAlign: TextAlign.end,
                style: CruType.text.tabular.tint(c.label2),
              ),
            ),
          ],
          if (trailing != null) ...[
            const SizedBox(width: CruSpace.s12),
            trailing!,
          ],
          if (on != null) ...[
            const SizedBox(width: CruSpace.s12),
            CruSwitch(value: on!, enabled: onTap != null, hovered: hovered),
          ],
          if (chevron) ...[
            const SizedBox(width: CruSpace.s8),
            CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
          ],
        ],
      ),
    );
    if (onTap == null && on == null) return row(false);
    return MergeSemantics(
      child: Semantics(
        toggled: on,
        child: CruPressable(
          onTap: onTap,
          scaleOnPress: false,
          builder: (context, hovered) => row(hovered),
        ),
      ),
    );
  }
}

/// A choice between a few words, on the line with its name; under it where
/// both don't fit.
class SettingsChoice<T> extends StatelessWidget {
  const SettingsChoice({
    super.key,
    required this.title,
    this.icon,
    this.tone = TileTone.story,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
  });

  final String title;
  final CruIconData? icon;
  final TileTone tone;
  final List<T> values;
  final String Function(T) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      alignment: Alignment.center,
      padding: EdgeInsets.symmetric(
        horizontal: settingsInset(context),
        vertical: CruSpace.s10,
      ),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: CruSpace.s12,
          runSpacing: CruSpace.s10,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  ToneTile(icon: icon!, tone: tone),
                  const SizedBox(width: CruSpace.s12),
                ],
                Flexible(child: Text(title, style: CruType.row.tint(c.label))),
              ],
            ),
            CruSegmentedControl<T>(
              semanticLabel: title,
              segments: [for (final v in values) CruSegment(v, labelOf(v))],
              selected: selected,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

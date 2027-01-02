import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/core/ui/phone_page_header.dart';
import 'package:doctor_management_app/core/ui/tone_tile.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/sterilization_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/page_search.dart';
import 'package:doctor_management_app/shared/widgets/search_lift.dart';
import 'package:doctor_management_app/shared/widgets/swipe_pages.dart';
import 'package:doctor_management_app/shared/widgets/page_tabs_scope.dart';

/// Dates and times on the dental screens.
abstract final class DentalFormat {
  static String date(DateTime d) => DateFormat('d MMM yyyy').format(d);
  static String shortDate(DateTime d) => DateFormat('d MMM').format(d);
  static String time(DateTime d) => DateFormat('h:mm a').format(d);

  /// "Today", "Yesterday", "Mon 21 Sep".
  static String day(DateTime d, DateTime now) {
    final a = DateTime(d.year, d.month, d.day);
    final b = DateTime(now.year, now.month, now.day);
    final diff = b.difference(a).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat(
      a.year == b.year ? 'EEE d MMM' : 'EEE d MMM yyyy',
    ).format(d);
  }

  static bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// Fill, ring and number colour of a tooth on the chart.
({Color fill, Color ring, Color text}) toothColors(CruColors c, ToothState s) =>
    switch (s) {
      ToothState.healthy => (fill: c.surface, ring: c.hairline, text: c.label2),
      ToothState.needsCare => (
        fill: c.amberTint,
        ring: c.amberTint,
        text: c.amberText,
      ),
      ToothState.treated => (
        fill: c.greenTint,
        ring: c.greenTint,
        text: c.greenText,
      ),
      ToothState.missing => (fill: c.inset, ring: c.inset, text: c.label3),
      ToothState.notErupted => (
        fill: c.inset,
        ring: c.hairline,
        text: c.label3,
      ),
    };

Widget toothStatePill(CruColors c, ToothState s) {
  final colors = toothColors(c, s);
  return CruPill(
    text: DentalChart.stateLabel(s),
    background: s == ToothState.healthy ? c.inset : colors.fill,
    foreground: s == ToothState.healthy ? c.label2 : colors.text,
  );
}

/// Proposed (grey), Accepted (blue), Done (green), Declined (quiet).
Widget planStatusPill(CruColors c, String status) {
  final s = TreatmentPlanItemStatus.fromString(status);
  return switch (s) {
    TreatmentPlanItemStatus.proposed => CruPill(
      text: 'Proposed',
      background: c.inset,
      foreground: c.label2,
    ),
    TreatmentPlanItemStatus.accepted => CruPill(
      text: 'Accepted',
      background: c.accentTint,
      foreground: c.accentText,
    ),
    TreatmentPlanItemStatus.invoiced => CruPill(
      text: 'Invoiced',
      background: c.greenTint,
      foreground: c.greenText,
    ),
    TreatmentPlanItemStatus.declined => CruPill(
      text: 'Declined',
      background: c.inset,
      foreground: c.label3,
    ),
  };
}

/// Planned (grey), In progress (amber), Completed (green).
Widget procedureStatusPill(CruColors c, String status) {
  final s = DentalProcedureStatus.fromString(status);
  return switch (s) {
    DentalProcedureStatus.planned => CruPill(
      text: 'Planned',
      background: c.inset,
      foreground: c.label2,
    ),
    DentalProcedureStatus.inProgress => CruPill(
      text: 'In progress',
      background: c.amberTint,
      foreground: c.amberText,
    ),
    DentalProcedureStatus.completed => CruPill(
      text: 'Completed',
      background: c.greenTint,
      foreground: c.greenText,
    ),
  };
}

/// Pass (green), BI pending (amber), Fail (neutral with a warning icon:
/// the load isn't safe to use), Incomplete (amber, older entries).
Widget sterilizationPill(CruColors c, String result, {bool biPending = false}) {
  final r = SterilizationResult.fromString(result);
  if (r == SterilizationResult.pass && biPending) {
    return CruPill(
      text: 'BI pending',
      background: c.amberTint,
      foreground: c.amberText,
    );
  }
  return switch (r) {
    SterilizationResult.pass => CruPill(
      text: 'Pass',
      background: c.greenTint,
      foreground: c.greenText,
    ),
    SterilizationResult.fail => CruPill(
      text: 'Fail',
      background: c.inset,
      foreground: c.label,
      icon: CruIcons.warning,
    ),
    SterilizationResult.incomplete => CruPill(
      text: 'Incomplete',
      background: c.amberTint,
      foreground: c.amberText,
    ),
  };
}

/// "passed", "failed", "incomplete".
String sterilizationWord(String result) =>
    switch (SterilizationResult.fromString(result)) {
      SterilizationResult.pass => 'passed',
      SterilizationResult.fail => 'failed',
      SterilizationResult.incomplete => 'incomplete',
    };

/// A date picker in the app's colours.
Future<DateTime?> pickDentalDate(
  BuildContext context, {
  required DateTime initial,
  String? helpText,
  DateTime? last,
}) {
  return pickDate(
    context,
    initialDate: initial,
    firstDate: DateTime(2015),
    lastDate: last ?? DateTime.now().add(const Duration(days: 365)),
    helpText: helpText,
  );
}

/// A selectable chip: inset, or ink with a tick when selected.
class DentalChoiceChip extends StatelessWidget {
  const DentalChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.dot,
    this.tabular = false,
    this.onSurface = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// On a grey stage: a white chip with a hairline instead of inset.
  final bool onSurface;

  /// A small colour dot before the label (tooth states).
  final Color? dot;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    var style = selected ? CruType.subhead.w600 : CruType.subhead.w500;
    if (tabular) style = style.tabular;
    return Semantics(
      selected: selected,
      button: true,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: CruSize.chip,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
          decoration: ShapeDecoration(
            color: selected
                ? c.label
                : hovered
                ? cruHoverShade(onSurface ? c.surface : c.inset, c)
                : onSurface
                ? c.surface
                : c.inset,
            shape: StadiumBorder(
              side: onSurface && !selected
                  ? BorderSide(color: c.hairline)
                  : BorderSide.none,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                CruIcon(
                  CruIcons.check,
                  size: 14,
                  strokeWidth: 2.2,
                  color: c.surface,
                ),
                const SizedBox(width: CruSpace.s6),
              ] else if (dot != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: ShapeDecoration(
                    color: dot,
                    shape: const CircleBorder(),
                  ),
                ),
                const SizedBox(width: CruSpace.s6),
              ],
              Text(
                label,
                maxLines: 1,
                style: style.tint(selected ? c.surface : c.label2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chips that wrap, one per option. With [picker] (single choice, many
/// options) it is one field that opens a list instead, so a long list
/// doesn't bury the form in pills.
class DentalChipWrap<T> extends StatelessWidget {
  const DentalChipWrap({
    super.key,
    required this.options,
    required this.label,
    required this.isSelected,
    required this.onTap,
    this.tabular = false,
    this.picker = false,
    this.pickerTitle,
    this.placeholder = 'Select',
    this.onSurface = false,
  });

  final List<T> options;
  final String Function(T) label;
  final bool Function(T) isSelected;
  final ValueChanged<T> onTap;
  final bool tabular;

  /// One field that opens a list, not chips. Only for a single choice.
  final bool picker;
  final String? pickerTitle;
  final String placeholder;

  /// Picker on a grey stage: white with a hairline instead of inset.
  final bool onSurface;

  @override
  Widget build(BuildContext context) {
    if (picker) {
      final c = context.cru;
      String? current;
      for (final o in options) {
        if (isSelected(o)) {
          current = label(o);
          break;
        }
      }
      return CruPressable(
        semanticLabel:
            '${pickerTitle ?? placeholder}, ${current ?? placeholder}',
        scaleOnPress: false,
        onTap: () => showCruActions(
          context,
          title: pickerTitle,
          actions: [
            for (final o in options)
              CruAction(
                label: isSelected(o) ? '${label(o)}  ✓' : label(o),
                onTap: () => onTap(o),
              ),
          ],
        ),
        builder: (context, hovered) => Container(
          height: CruSize.actionButton,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
          decoration: ShapeDecoration(
            color: hovered
                ? cruHoverShade(onSurface ? c.surface : c.inset, c)
                : onSurface
                ? c.surface
                : c.inset,
            shape: cruShape(
              CruRadius.control,
              side: onSurface ? BorderSide(color: c.hairline) : BorderSide.none,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  current ?? placeholder,
                  style: CruType.input.tint(
                    current == null ? c.label3 : c.label,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              CruIcon(CruIcons.chevronDown, size: 16, color: c.label3),
            ],
          ),
        ),
      );
    }
    return Wrap(
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      children: [
        for (final o in options)
          DentalChoiceChip(
            label: label(o),
            selected: isSelected(o),
            tabular: tabular,
            onTap: () => onTap(o),
          ),
      ],
    );
  }
}

/// Page title, one-line subtitle and the header buttons.
/// The desktop page margins every screen uses (narrower windows get the
/// compact ones).
EdgeInsets desktopPagePadding(BuildContext context) =>
    MediaQuery.sizeOf(context).width < CruBreakpoint.compact
    ? CruSpace.mainPaddingCompact
    : CruSpace.mainPadding;

/// An empty state on the desktop sits in a card like the list it stands
/// in for; on a phone it stays bare.
Widget desktopEmptyCard(BuildContext context, Widget empty) =>
    cruIsPhone(context)
    ? empty
    : CruCard(
        padding: const EdgeInsets.symmetric(
          vertical: CruSpace.s32 * 2,
          horizontal: CruSpace.s24,
        ),
        child: empty,
      );

/// The toolbar on top of each Charting tab: what the tab shows on the
/// left ("Exam 12 Oct · saved"), its buttons on the right, so every tab
/// keeps its actions in the same place. Phones put the buttons under the
/// status.
class DentalTabToolbar extends StatelessWidget {
  const DentalTabToolbar({
    super.key,
    required this.status,
    this.actions = const [],
    this.leading,
  });

  final String status;
  final List<Widget> actions;

  /// Shown before the status (summary pills on Teeth).
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final text = Text(
      status,
      style: CruType.subhead.tabular.tint(c.label2),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final info = leading == null
        ? text
        : Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [leading!, if (status.isNotEmpty) text],
          );
    final buttons = Wrap(
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      children: actions,
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 600) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              info,
              if (actions.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s10),
                buttons,
              ],
            ],
          );
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: CruSize.control),
          child: Row(
            children: [
              Expanded(child: info),
              if (actions.isNotEmpty) ...[
                const SizedBox(width: CruSpace.s12),
                buttons,
              ],
            ],
          ),
        );
      },
    );
  }
}

class DentalPageHeader extends StatelessWidget {
  const DentalPageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final pageHeading = PageTabsScope.titleOf(context);
    final pageTabs = PageTabsScope.tabsOf(context);
    // Under a page switch the header stays still while the pages slide:
    // the heading and switch are pinned, and this page's own summary and
    // buttons fade in place.
    Widget own(Widget child) =>
        pageTabs == null ? child : SwipePinned.fade(child: child);
    // Opened from another page: a back button before the title.
    final back = PageBackScope.of(context);

    if (cruIsPhone(context)) {
      // Phone: the page's one "add" is a round button beside its title; other
      // buttons keep their words, in a row under it that slides sideways.
      final adds = [
        for (final a in actions)
          if (a is CruButton &&
              a.kind == CruButtonKind.primary &&
              identical(a.icon, CruIcons.plus))
            a,
      ];
      final others = [
        for (final a in actions)
          if (!adds.contains(a)) a,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (back != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: CruLink(
                label: back.label,
                leading: CruIcon(
                  CruIcons.chevronLeft,
                  size: 16,
                  color: c.accent,
                ),
                onPressed: back.onBack,
              ),
            ),
            const SizedBox(height: CruSpace.s8),
          ],
          if (pageHeading != null) ...[
            // The heading is pinned; this page's buttons sit at the top
            // right and blur away in place as the next page's blur in.
            PhoneHeaderRow(
              text: [
                SwipePinned(
                  child: Semantics(
                    header: true,
                    child: Text(
                      pageHeading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CruType.largeTitle
                          .copyWith(fontSize: 28)
                          .tint(c.label),
                    ),
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s2),
                  own(
                    Text(
                      subtitle,
                      style: CruType.subhead.tabular.tint(c.label2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
              actions: [
                for (final a in others)
                  Padding(
                    padding: const EdgeInsets.only(left: CruSpace.s8),
                    child: own(a),
                  ),
                for (final b in adds)
                  Padding(
                    padding: const EdgeInsets.only(left: CruSpace.s12),
                    child: own(
                      FloatingRound(
                        icon: b.icon!,
                        label: b.label,
                        onTap: b.onPressed,
                        primary: true,
                        iconSize: 20,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: CruSpace.s12),
          ],
          if (pageTabs != null)
            SwipePinned(child: pageTabs)
          else if (pageHeading == null)
            PhonePageHeader(
              title: title,
              subtitle: subtitle,
              actions: [
                for (final b in adds)
                  (
                    icon: b.icon!,
                    label: b.label,
                    onTap: b.onPressed,
                    primary: true,
                  ),
              ],
            ),
          if (others.isNotEmpty && pageHeading == null) ...[
            const SizedBox(height: CruSpace.s14),
            own(
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  children: [
                    for (var i = 0; i < others.length; i++) ...[
                      if (i > 0) const SizedBox(width: CruSpace.s8),
                      others[i],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    }

    final headerRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // The back button sits vertically centered before the title.
        if (back != null && pageTabs == null) ...[
          CruSquareButton(
            icon: CruIcons.chevronLeft,
            iconSize: 18,
            secondary: true,
            semanticLabel: 'Back to ${back.label}',
            tooltip: 'Back to ${back.label}',
            onPressed: back.onBack,
          ),
          const SizedBox(width: CruSpace.s16),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pageTabs != null)
                SwipePinned(child: pageTabs)
              else
                Semantics(
                  header: true,
                  child: Text(title, style: CruType.largeTitle.tint(c.label)),
                ),
              // Under a page switch the switch says enough.
              if (pageTabs == null) ...[
                const SizedBox(height: CruSpace.s2),
                Text(
                  subtitle,
                  style: CruType.text.tabular.tint(c.label2),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        for (var i = 0; i < actions.length; i++) ...[
          SizedBox(width: i == 0 ? CruSpace.s24 : CruSpace.s10),
          own(actions[i]),
        ],
      ],
    );

    if (pageHeading != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SwipePinned(
            child: Semantics(
              header: true,
              child: Text(pageHeading, style: CruType.largeTitle.tint(c.label)),
            ),
          ),
          // The open page's summary under the heading ("3 files · 1
          // folder" on Files), since the switch takes the title's line.
          // Kept even when empty, so the switch sits at the same height
          // on every page.
          const SizedBox(height: CruSpace.s2),
          own(
            Text(
              subtitle,
              style: CruType.text.tabular.tint(c.label2),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // The page switch sits as far below the heading as the content
          // sits below the switch: one rhythm down the page.
          const SizedBox(height: CruSpace.cardGap),
          headerRow,
        ],
      );
    }

    return headerRow;
  }
}

/// The row right above a list, laid out as on Patients, Inventory and
/// Files: [filters] (segments, a type menu) on the left, [search] filling
/// the rest, and [trailing] (the list's own button) at the right end. On
/// a phone they stack: the filters and trailing slide sideways and the
/// search takes the full width.
class DentalFilterBar extends StatelessWidget {
  const DentalFilterBar({
    super.key,
    this.filters = const [],
    this.search,
    this.trailing = const [],
  });

  final List<Widget> filters;
  final Widget? search;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    if (cruIsPhone(context)) {
      final row = [...filters, ...trailing];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (row.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < row.length; i++) ...[
                    if (i > 0) const SizedBox(width: CruSpace.s8),
                    row[i],
                  ],
                ],
              ),
            ),
          if (row.isNotEmpty && search != null)
            const SizedBox(height: CruSpace.s10),
          ?search,
        ],
      );
    }
    return Row(
      children: [
        for (var i = 0; i < filters.length; i++) ...[
          if (i > 0) const SizedBox(width: CruSpace.s12),
          filters[i],
        ],
        if (search != null) ...[
          if (filters.isNotEmpty) const SizedBox(width: CruSpace.s12),
          Expanded(child: search!),
        ] else
          const Spacer(),
        for (final t in trailing) ...[const SizedBox(width: CruSpace.s12), t],
      ],
    );
  }
}

/// A search box that sits on the canvas beside the filters. On the
/// desktop it is the same box as Patients', Inventory's and Files' (44 px,
/// 18 px glass, input text, the Ctrl F keycap: Ctrl F focuses it from
/// anywhere, see [PageSearch]); on a phone it is the tall Google-style pill
/// ([CruSize.searchBarPhone]) with big icons.
/// In a dialog it is just a box (Ctrl F belongs to the page behind).
class DentalSearchField extends StatefulWidget {
  const DentalSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onSubmitted,
    this.trailing,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// Enter / the keyboard's search key.
  final ValueChanged<String>? onSubmitted;

  /// A tool at the end of the box (a filter toggle).
  final Widget? trailing;

  @override
  State<DentalSearchField> createState() => _DentalSearchFieldState();
}

class _DentalSearchFieldState extends State<DentalSearchField> {
  final _focus = FocusNode(debugLabel: 'Page search');

  /// In a dialog, not the page's search.
  bool _inDialog = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inDialog = ModalRoute.of(context) is PopupRoute;
    if (_inDialog) {
      PageSearch.remove(_focus);
    } else {
      PageSearch.add(_focus);
    }
  }

  @override
  void dispose() {
    PageSearch.remove(_focus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final hint = widget.hint;
    final onChanged = widget.onChanged;
    final c = context.cru;
    final phone = cruIsPhone(context);
    final text = phone ? CruType.body : CruType.input;
    return SearchLiftField(
      controller: controller,
      onClear: () {
        controller.clear();
        onChanged('');
      },
      child: Container(
        height: phone ? CruSize.searchBarPhone : CruSize.searchBar,
        padding: phone
            ? const EdgeInsets.fromLTRB(CruSpace.s16, 0, CruSpace.s4, 0)
            : const EdgeInsets.fromLTRB(CruSpace.s14, 0, CruSpace.s10, 0),
        decoration: ShapeDecoration(
          color: c.surface,
          shape: cruShape(
            CruRadius.control,
            side: BorderSide(color: c.hairline),
          ),
          shadows: const [],
        ),
        child: Row(
          children: [
            CruIcon(
              CruIcons.search,
              size: phone ? CruSize.searchIconPhone : 18,
              strokeWidth: 2,
              color: c.label3,
            ),
            SizedBox(width: phone ? CruSpace.s12 : CruSpace.s10),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: _focus,
                onChanged: onChanged,
                onSubmitted: widget.onSubmitted,
                style: text.tint(c.label),
                cursorColor: c.accent,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  hint: Text(
                    hint,
                    style: text.tint(c.label3),
                    maxLines: 1,
                    softWrap: false,
                    overflow: phone ? TextOverflow.ellipsis : TextOverflow.clip,
                  ),
                ),
              ),
            ),
            if (controller.text.isNotEmpty)
              CruIconButton(
                icon: CruIcons.close,
                size: phone ? CruSize.searchToolPhone : CruSize.capsule,
                iconSize: phone ? CruSize.searchClearIconPhone : 16,
                semanticLabel: 'Clear search',
                tooltip: 'Clear search',
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              )
            else if (!phone && !_inDialog) ...[
              const SizedBox(width: CruSpace.s10),
              CruKeycap(PageSearch.shortcut),
            ] else
              SizedBox(
                width: !phone
                    ? CruSpace.s8
                    : widget.trailing != null
                    ? 0
                    : CruSpace.s12,
              ),
            ?widget.trailing,
          ],
        ),
      ),
    );
  }
}

/// A quiet empty state inside a card: icon, what's missing, what to do.
class DentalEmptyState extends StatelessWidget {
  const DentalEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  final CruIconData icon;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s24,
        vertical: CruSpace.s32,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          EmptyTile(icon),
          const SizedBox(height: CruSpace.s16),
          Text(
            title,
            style: CruType.headline.tint(c.label),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: CruSpace.s6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              body,
              style: CruType.subhead.tint(c.label2),
              textAlign: TextAlign.center,
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s18),
            Wrap(
              spacing: CruSpace.s10,
              runSpacing: CruSpace.s10,
              alignment: WrapAlignment.center,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

/// A group label inside a list card ("Today", "Restorative").
class DentalGroupLabel extends StatelessWidget {
  const DentalGroupLabel(this.text, {super.key, this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s12,
        CruSpace.s16,
        CruSpace.s12,
        CruSpace.s6,
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: CruType.groupLabel.tint(c.label3))),
          if (trailing != null)
            Text(trailing!, style: CruType.caption.tabular.tint(c.label3)),
        ],
      ),
    );
  }
}

/// A tappable list row with hover, like the Transactions rows.
class DentalListRow extends StatelessWidget {
  const DentalListRow({
    super.key,
    required this.child,
    required this.onTap,
    required this.semanticLabel,
    this.minHeight = 56,
  });

  final Widget child;
  final VoidCallback? onTap;
  final String semanticLabel;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: semanticLabel,
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        constraints: BoxConstraints(minHeight: minHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s12,
          vertical: CruSpace.s8,
        ),
        alignment: Alignment.centerLeft,
        decoration: ShapeDecoration(
          color: hovered && onTap != null
              ? c.hoverFill
              : c.hoverFill.withValues(alpha: 0),
          shape: cruShape(CruRadius.control),
        ),
        child: child,
      ),
    );
  }
}

/// A dialog in the form dialogs' frame for things that save as you go
/// (a treatment plan): header with close, scrolling body, optional footer.
class DentalPanelDialog extends StatelessWidget {
  const DentalPanelDialog({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.leading,
    this.footer,
    this.width = CruSize.formDialog,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget body;
  final Widget? footer;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final maxHeight = MediaQuery.sizeOf(context).height - CruSpace.s32 * 2;
    return Dialog(
      backgroundColor: c.surface,
      surfaceTintColor: c.surface.withValues(alpha: 0),
      insetPadding: EdgeInsets.all(
        cruIsPhone(context) ? CruSpace.s12 : CruSpace.s32,
      ),
      shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s24,
                CruSpace.s20,
                CruSpace.s16,
                CruSpace.s20,
              ),
              child: Row(
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: CruSpace.s14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, style: CruType.title2.tint(c.label)),
                        if (subtitle != null) ...[
                          const SizedBox(height: CruSpace.s2),
                          Text(
                            subtitle!,
                            style: CruType.subhead.tint(c.label2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  CruIconButton(
                    icon: CruIcons.close,
                    size: CruSize.squareButton,
                    iconSize: 18,
                    semanticLabel: 'Close',
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const CruSeparator(),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s16,
                  CruSpace.s8,
                  CruSpace.s16,
                  CruSpace.s12,
                ),
                child: body,
              ),
            ),
            if (footer != null) ...[
              const CruSeparator(),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: CruSpace.s24,
                  vertical: CruSpace.s16,
                ),
                child: footer,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Delete this cycle?" with Cancel and a quiet destructive action.
Future<bool> confirmDental(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final c = ctx.cru;
      return DentalPanelDialog(
        title: title,
        width: CruSize.dialog + 60,
        body: Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s8,
            CruSpace.s8,
            CruSpace.s8,
            CruSpace.s4,
          ),
          child: Text(body, style: CruType.text.tint(c.label2)),
        ),
        footer: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CruButton(
              label: 'Cancel',
              kind: CruButtonKind.secondary,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            const SizedBox(width: CruSpace.s10),
            CruButton(
              label: action,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
    },
  );
  return ok == true;
}

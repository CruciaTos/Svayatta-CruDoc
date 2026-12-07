import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import 'package:doctor_management_app/features/appointments/presentation/widgets/shell/appt_drag.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/shell/appt_format.dart';

import 'package:doctor_management_app/features/appointments/presentation/widgets/week/week_focus.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/week/week_metrics.dart';

/// Column headers Mon–Sun above the Week grid, lined up with its columns,
/// with ‹ (over the hour column) and › (at the end of Sunday) to step a
/// week back or on.
class WeekHeaderRow extends StatelessWidget {
  const WeekHeaderRow({
    super.key,
    required this.days,
    required this.today,
    required this.onOpenDay,
    this.onStep,
    this.focus = WeekFocus.none,
  });

  final List<DateTime> days;
  final DateTime today;

  /// Opens column [index]'s day.
  final void Function(int index, DateTime day) onOpenDay;

  /// -1: the week before, 1: the week after.
  final ValueChanged<int>? onStep;

  /// A column opening into its Day.
  final WeekFocus focus;

  @override
  Widget build(BuildContext context) {
    final row = WeekColumnsRow(
      focus: focus,
      crossAxisAlignment: CrossAxisAlignment.end,
      columns: [
        for (var i = 0; i < days.length; i++)
          WeekDayHeader(
            date: days[i],
            today: today,
            onOpen: () => onOpenDay(i, days[i]),
          ),
      ],
    );
    final step = onStep;
    if (step == null) return row;
    Widget arrow(int delta) => CruIconButton(
      icon: delta < 0 ? CruIcons.chevronLeft : CruIcons.chevronRight,
      size: CruSize.capsule,
      iconSize: 18,
      semanticLabel: delta < 0 ? 'Previous week' : 'Next week',
      tooltip: delta < 0 ? 'Previous week' : 'Next week',
      onPressed: () => step(delta),
    );
    return Stack(
      children: [
        row,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: focus.gutter,
          child: Center(child: arrow(-1)),
        ),
        Positioned(right: 0, top: 0, bottom: 0, child: Center(child: arrow(1))),
      ],
    );
  }
}

/// Weekday, date (today in a filled accent circle) and the count line.
/// Clicking it opens that Day.
class WeekDayHeader extends ConsumerWidget {
  const WeekDayHeader({
    super.key,
    required this.date,
    required this.today,
    required this.onOpen,
  });

  final DateTime date;
  final DateTime today;
  final VoidCallback onOpen;

  /// Past: "11 seen · 1 missed". Today and future: "13 booked" (today
  /// counts every visit that day). Nothing when the day is empty.
  static String countLine(
    ApptDayCounts? counts,
    DateTime date,
    DateTime today,
  ) {
    if (counts == null || counts.appointments == 0) return '';
    if (date.isBefore(today)) {
      final missed = counts.missed > 0 ? ' · ${counts.missed} missed' : '';
      return '${counts.seen} seen$missed';
    }
    return '${counts.appointments} booked';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final counts = ref.watch(apptDayCountsProvider(date)).value;
    final isToday = date == today;
    final line = countLine(counts, date, today);
    final overlap = counts?.hasUnsortedOverlap ?? false;

    return CruPressable(
      onTap: onOpen,
      scaleOnPress: false,
      semanticLabel:
          '${DashFormat.dateLine(date)}${line.isEmpty ? '' : ', $line'}. Open day',
      builder: (context, hovered) => DecoratedBox(
        decoration: ShapeDecoration(
          color: hovered ? c.hoverFill : Colors.transparent,
          shape: cruShape(CruRadius.control),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                DateFormat('E').format(date),
                style: CruType.groupLabel.tint(
                  isToday ? c.accentText : c.label2,
                ),
              ),
              const SizedBox(height: CruSpace.s2),
              SizedBox(
                height: WeekMetrics.dateCircle,
                child: Center(
                  child: isToday
                      ? Container(
                          width: WeekMetrics.dateCircle,
                          height: WeekMetrics.dateCircle,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.accent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${date.day}',
                            style: CruType.title2.tabular.tint(c.onAccent),
                          ),
                        )
                      : Text(
                          '${date.day}',
                          style: CruType.title2.tabular.tint(c.label),
                        ),
                ),
              ),
              const SizedBox(height: CruSpace.s2),
              ValueListenableBuilder<DateTime?>(
                valueListenable: ApptDragHint.time,
                builder: (context, hint, _) {
                  final over =
                      hint != null &&
                      hint.year == date.year &&
                      hint.month == date.month &&
                      hint.day == date.day;
                  return SizedBox(
                    height: CruType.caption.fontSize! * CruType.caption.height!,
                    child: over
                        ? Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: c.accent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: CruSpace.s8,
                                ),
                                child: Text(
                                  ApptFormat.time(hint),
                                  maxLines: 1,
                                  style: CruType.caption.w600.tabular.tint(
                                    c.onAccent,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : _countRow(c, line, overlap),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _countRow(CruColors c, String line, bool overlap) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          line,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: CruType.caption.tabular.tint(c.label3),
        ),
      ),
      if (overlap) ...[
        const SizedBox(width: CruSpace.s4),
        const CruStatusDot(CruDotKind.waiting, size: CruSize.smallDot),
      ],
    ],
  );
}

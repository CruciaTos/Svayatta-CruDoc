part of 'mobile_schedule.dart';

/// The calendar area: week strip or month grid, directly on the blue
/// background. Everything inside reads white.
class _Glass extends StatelessWidget {
  const _Glass({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The first and last day circles sit exactly on the page's side margin,
    // the same line as the header's action and the day card's content, so
    // the page has one left and one right edge.
    return LayoutBuilder(
      builder: (context, box) {
        const circle = 36.0;
        const edge = MobileMetrics.gutter;
        // Seven equal columns of (W - 2p) / 7, each circle centred in its
        // column: p puts the first circle's left edge on [edge].
        final p = ((edge + circle / 2 - box.maxWidth / 14) * 7 / 6).clamp(
          0.0,
          edge,
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(p, CruSpace.s8, p, CruSpace.s4),
          child: child,
        );
      },
    );
  }
}

/// Weekday initials above the week strip and the month grid. They stay put
/// while the days move beneath them; today's column is tinted when today is
/// on screen.
class _WeekdayInitials extends StatelessWidget {
  const _WeekdayInitials({required this.today});

  final DateTime? today;

  static const _letters = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    // Always on the blue calendar card: muted white, today's column full.
    const accent = Colors.white;
    final ink = Colors.white.withValues(alpha: 0.6);
    return Padding(
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Text(
                _letters[i],
                textAlign: TextAlign.center,
                style: MobileType.micro
                    .copyWith(
                      fontSize: 14,
                      height: 18 / 14,
                      fontWeight: FontWeight.w700,
                    )
                    .tint(today?.weekday == i + 1 ? accent : ink),
              ),
            ),
        ],
      ),
    );
  }
}

/// One day in the week strip or the month grid: a number in a circle and,
/// under it, a pill for appointments and one for home visits (each only
/// when the day has any).
///
/// A booked day also wears one dot per booking, clockwise from twelve. Up
/// to [_ringSlots] the circle shrinks and the dots ring it, within the
/// plain circle's footprint; beyond that the circle grows and holds them.
class _DayCell extends ConsumerWidget {
  const _DayCell({
    required this.day,
    required this.selected,
    required this.today,
    required this.onSelect,
  });

  static const rowHeight = 56.0;
  static const _pillHeight = 12.0;
  static const _circle = 36.0;
  static const _shrunk = 24.0;
  static const _grown = 42.0;
  static const _dot = 4.0;
  static const _ringSlots = 10;
  static const _insideSlots = 20;

  final DateTime day;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // On the blue calendar card: white numbers, the selected day a white
    // circle with bold blue text.
    const ink = Colors.white;
    const selFill = Colors.white;
    final selText = kScheduleBlue;
    const accent = Colors.white;
    final isSel = ApptsBuilder.sameDay(day, selected);
    final isToday = ApptsBuilder.sameDay(day, today);
    // Days gone by sit back: fainter circle, number and pills.
    final isPast = day.isBefore(ApptsBuilder.dateOnly(today));
    final all =
        ref.watch(apptDayItemsProvider(day)).value ?? const <ApptItem>[];
    final home = all.where((i) => i.isHomeVisit).length;
    final appts = all.length - home;
    final inside = all.length > _ringSlots;
    final size = all.isEmpty ? _circle : (inside ? _grown : _shrunk);
    final dim = isPast ? 0.5 : 1.0;
    // Inside the selected day's white circle a white dot would vanish; an
    // outer ring is always on the blue card.
    final apptDot = isSel && inside ? kScheduleBlue : ink;
    final homeDot = context.cru.green;
    return CruPressable(
      onTap: () => onSelect(day),
      semanticLabel: DateFormat('EEEE d MMMM').format(day),
      scaleOnPress: false,
      builder: (context, _) => SizedBox(
        height: rowHeight,
        child: Column(
          children: [
            CustomPaint(
              foregroundPainter: _DayDotsPainter(
                appts: appts,
                home: home,
                apptColor: apptDot.withValues(alpha: dim),
                homeColor: homeDot.withValues(alpha: dim),
              ),
              child: SizedBox.square(
                dimension: _grown,
                child: Center(
                  child: AnimatedContainer(
                    duration: CruMotion.of(context, CruMotion.fast),
                    curve: CruMotion.curve,
                    width: size,
                    height: size,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSel
                          ? selFill
                          : accent.withValues(
                              alpha: isToday ? 0.28 : (isPast ? 0.04 : 0.1),
                            ),
                    ),
                    child: Text(
                      '${day.day}',
                      style: MobileType.date.tabular
                          .copyWith(
                            fontSize: size == _shrunk ? 13 : 16,
                            fontWeight: isSel
                                ? FontWeight.w700
                                : FontWeight.w400,
                          )
                          .tint(
                            isSel
                                ? selText
                                : (isPast ? ink.withValues(alpha: 0.42) : ink),
                          ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s2),
            SizedBox(
              height: _pillHeight,
              child: Opacity(
                opacity: isPast ? 0.5 : 1,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: CruSpace.s2,
                    children: [
                      if (appts > 0) _DayPill(CruIcons.calendar, appts),
                      if (home > 0) _DayPill(CruIcons.home, home),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The dots of a booked day: appointments first, then home visits, each in
/// its own fixed place clockwise from twelve.
class _DayDotsPainter extends CustomPainter {
  const _DayDotsPainter({
    required this.appts,
    required this.home,
    required this.apptColor,
    required this.homeColor,
  });

  final int appts;
  final int home;
  final Color apptColor;
  final Color homeColor;

  @override
  void paint(Canvas canvas, Size size) {
    final total = appts + home;
    final inside = total > _DayCell._ringSlots;
    final slots = inside ? _DayCell._insideSlots : _DayCell._ringSlots;
    // Ring: the dots' outer edge is the plain circle's edge. Inside: two
    // points in from the grown circle's edge.
    final radius =
        (inside ? _DayCell._grown / 2 - 2 : _DayCell._circle / 2) -
        _DayCell._dot / 2;
    final centre = size.center(Offset.zero);
    final paint = Paint();
    for (var i = 0; i < math.min(total, slots); i++) {
      paint.color = i < appts ? apptColor : homeColor;
      final angle = 2 * math.pi * i / slots - math.pi / 2;
      canvas.drawCircle(
        centre + Offset.fromDirection(angle, radius),
        _DayCell._dot / 2,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DayDotsPainter old) =>
      old.appts != appts ||
      old.home != home ||
      old.apptColor != apptColor ||
      old.homeColor != homeColor;
}

/// A tiny count pill under a day: the notification screen's icon and the
/// number, white on a faint white fill.
class _DayPill extends StatelessWidget {
  const _DayPill(this.icon, this.count);

  final CruIconData icon;
  final int count;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: CruSpace.s2,
          children: [
            CruIcon(icon, size: 10, strokeWidth: 2.2, color: Colors.white),
            Text(
              '$count',
              style: MobileType.micro.tabular
                  .copyWith(fontSize: 10, height: 1.2)
                  .tint(Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

/// Seven days; swipe it for other weeks. Pills mark booked days.
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.start,
    required this.selected,
    required this.today,
    required this.onSelect,
  });

  final DateTime start;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: _DayCell(
                day: start.add(Duration(days: i)),
                selected: selected,
                today: today,
                onSelect: onSelect,
              ),
            ),
        ],
      ),
    );
  }
}

/// The grip under the calendar: pull the list down to open the month,
/// or tap it. A small bar, so it reads as something to drag.
class _PullTab extends StatelessWidget {
  const _PullTab({
    required this.open,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final bool open;
  final VoidCallback onTap;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double> onDragEnd;

  @override
  Widget build(BuildContext context) {
    // The tab sits on the pale sheet, so its ink is the sheet's own.
    final ink = context.cru.label;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onVerticalDragStart: (_) => onDragStart(),
      onVerticalDragUpdate: (d) => onDragUpdate(d.delta.dy),
      onVerticalDragEnd: (d) => onDragEnd(d.primaryVelocity ?? 0),
      onVerticalDragCancel: () => onDragEnd(0),
      child: Semantics(
        button: true,
        label: open ? 'Fold the month' : 'Show the month',
        child: SizedBox(
          height: 20,
          child: Center(
            child: Container(
              width: 44,
              height: 5,
              decoration: ShapeDecoration(
                color: ink.withValues(alpha: 0.4),
                shape: const StadiumBorder(),
                shadows: [
                  BoxShadow(
                    color: ink.withValues(alpha: 0.35),
                    blurRadius: CruSpace.s6,
                    offset: const Offset(0, CruSpace.s2),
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

/// Month pages count from January 1900, so a page is always the same
/// month whatever today is.
const _monthEpoch = 1900;

int _monthPage(DateTime month) =>
    (month.year - _monthEpoch) * 12 + month.month - 1;

DateTime _pageMonth(int page) =>
    DateTime(_monthEpoch + page ~/ 12, page % 12 + 1);

/// Today, the previous and next month: under the open month, on the blue
/// card, so each button is a white disc or pill with blue ink.
class _MonthStepper extends StatelessWidget {
  const _MonthStepper({
    required this.month,
    required this.today,
    required this.selected,
    required this.onStep,
    required this.onToday,
  });

  final DateTime month;
  final DateTime today;
  final DateTime selected;
  final ValueChanged<int> onStep;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    final atToday =
        month.year == today.year &&
        month.month == today.month &&
        ApptsBuilder.sameDay(selected, today);
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (!atToday) ...[
            _OnBlueButton(
              label: 'Today',
              onTap: () {
                MobileHaptics.select();
                onToday();
              },
            ),
            const SizedBox(width: CruSpace.s6),
          ],
          _OnBlueButton(
            icon: CruIcons.chevronLeft,
            label: 'Previous month',
            onTap: () {
              MobileHaptics.select();
              onStep(-1);
            },
          ),
          const SizedBox(width: CruSpace.s4),
          _OnBlueButton(
            icon: CruIcons.chevronRight,
            label: 'Next month',
            onTap: () {
              MobileHaptics.select();
              onStep(1);
            },
          ),
        ],
      ),
    );
  }
}

/// A white disc (icon) or pill (text) with blue ink, for the blue calendar.
class _OnBlueButton extends StatelessWidget {
  const _OnBlueButton({this.icon, required this.label, required this.onTap});

  final CruIconData? icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, hovered) => Container(
        height: 30,
        width: icon == null ? null : 30,
        padding: icon == null
            ? const EdgeInsets.symmetric(horizontal: CruSpace.s12)
            : null,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: Colors.white.withValues(alpha: hovered ? 0.92 : 1),
          shape: const StadiumBorder(),
        ),
        child: icon != null
            ? CruIcon(icon!, size: 16, strokeWidth: 2.2, color: kScheduleBlue)
            : Text(label, style: MobileType.button.tint(kScheduleBlue)),
      ),
    );
  }
}

/// The month grid. [t] runs 0 → 1 as it opens: row [anchorRow] (the week
/// strip) slides from the top down into its slot while the other weeks
/// fade in around it and the grid grows to full height. At 1 it looks
/// exactly like a [_MonthPager] page, which takes over once open.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.anchorRow,
    required this.t,
    required this.selected,
    required this.today,
    required this.onSelect,
    required this.onMonthChange,
    required this.onToday,
  });

  final DateTime month;
  final int anchorRow;
  final double t;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onMonthChange;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    const rowH = _DayCell.rowHeight;
    final days = ApptsBuilder.monthGrid(month);
    final weeks = <List<DateTime>>[
      for (var i = 0; i < days.length; i += 7) days.sublist(i, i + 7),
    ];
    final height = rowH + (weeks.length - 1) * rowH * t;

    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRect(
            child: SizedBox(
              height: height,
              child: Stack(
                children: [
                  for (var i = 0; i < weeks.length; i++)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: (i - anchorRow * (1 - t)) * rowH,
                      height: rowH,
                      child: Opacity(
                        opacity: i == anchorRow ? 1 : t,
                        child: Row(
                          children: [
                            for (final d in weeks[i])
                              Expanded(
                                // Days of the neighbouring months fade out as
                                // the grid opens: the open pager shows none,
                                // so the hand-over has nothing to pop in.
                                child: Opacity(
                                  opacity: d.month == month.month ? 1 : 1 - t,
                                  child: _DayCell(
                                    day: d,
                                    selected: selected,
                                    today: today,
                                    onSelect: onSelect,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // Month stepper; the month's name is in the header above.
          ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: t,
              child: Opacity(
                opacity: t,
                child: _MonthStepper(
                  month: month,
                  today: today,
                  selected: selected,
                  onStep: (delta) =>
                      onMonthChange(DateTime(month.year, month.month + delta)),
                  onToday: onToday,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The open month, sliding with the finger like the week strip. Its
/// height follows the slide between months of four, five and six weeks.
class _MonthPager extends StatelessWidget {
  const _MonthPager({
    required this.controller,
    required this.month,
    required this.selected,
    required this.today,
    required this.onSelect,
    required this.onPageChanged,
    required this.onStep,
    required this.onToday,
  });

  final PageController controller;

  /// The month the pages settled on.
  final DateTime month;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onStep;
  final VoidCallback onToday;

  static double _heightOf(int page) =>
      ApptsBuilder.monthGrid(_pageMonth(page)).length / 7 * _DayCell.rowHeight;

  double get _height {
    final settled = _monthPage(month).toDouble();
    final page = controller.hasClients && controller.position.haveDimensions
        ? (controller.page ?? settled)
        : settled;
    final a = page.floor();
    final ha = _heightOf(a);
    return ha + (_heightOf(a + 1) - ha) * (page - a);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedBuilder(
          animation: controller,
          builder: (context, child) => SizedBox(height: _height, child: child),
          child: PageView.builder(
            controller: controller,
            onPageChanged: onPageChanged,
            itemBuilder: (context, page) => OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: 0,
              maxHeight: double.infinity,
              child: _MonthWeeks(
                month: _pageMonth(page),
                selected: selected,
                today: today,
                onSelect: onSelect,
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.zero,
          child: _MonthStepper(
            month: month,
            today: today,
            selected: selected,
            onStep: onStep,
            onToday: onToday,
          ),
        ),
      ],
    );
  }
}

/// One whole month on a page: every week, days outside the month dimmed.
class _MonthWeeks extends StatelessWidget {
  const _MonthWeeks({
    required this.month,
    required this.selected,
    required this.today,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final days = ApptsBuilder.monthGrid(month);
    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < days.length; i += 7)
            Row(
              children: [
                for (final d in days.sublist(i, i + 7))
                  Expanded(
                    child: d.month != month.month
                        ? const SizedBox.shrink()
                        : _DayCell(
                            day: d,
                            selected: selected,
                            today: today,
                            onSelect: onSelect,
                          ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

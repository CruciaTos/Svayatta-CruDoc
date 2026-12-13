import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:ui' as ui;
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/advisor/presentation/away_sheet.dart';
import 'package:doctor_management_app/features/queue/presentation/check_in_dialog.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_builder.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/appointment_actions.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';

/// The selected day on the phone's Schedule. Kept for the session.
final mobileScheduleDayProvider = NotifierProvider<_DayController, DateTime>(
  _DayController.new,
);

class _DayController extends Notifier<DateTime> {
  @override
  DateTime build() => ApptsBuilder.dateOnly(ref.read(apptsNowProvider));

  void select(DateTime day) => state = ApptsBuilder.dateOnly(day);
}

/// Schedule: a week strip and the chosen day's list. Today's rows move
/// people along with a right swipe (check in, call in, finish); a long
/// press has everything else.
class MobileScheduleScreen extends ConsumerStatefulWidget {
  const MobileScheduleScreen({super.key, this.enabledModules});

  /// The doctor's modules (Scribe's button needs `ai_assistant`).
  final List<String>? enabledModules;

  @override
  ConsumerState<MobileScheduleScreen> createState() =>
      _MobileScheduleScreenState();
}

class _MobileScheduleScreenState extends ConsumerState<MobileScheduleScreen>
    with SingleTickerProviderStateMixin {
  /// Week pages around the current week; page [_anchor] is this week.
  static const _anchor = 520;
  // keepPage off: the strip is rebuilt after the month folds and must open
  // on the folded week, not a remembered page.
  late PageController _weeks = PageController(
    initialPage: _anchor,
    keepPage: false,
  );

  /// A sideways drag on the blue card outside the strip, moving the weeks.
  Drag? _weekDrag;
  int _page = _anchor;
  bool _isMonthExpanded = false;
  late DateTime _monthDate;

  /// The month row that is the week strip: it slides down into its slot as
  /// the month opens, and back up as it closes.
  int _anchorRow = 0;
  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: CruMotion.standard,
  );
  // Linear on purpose: while a finger drives it, the calendar must track
  // the finger 1:1. The easing is applied only when it settles.

  /// Month pages, made each time the month finishes opening (on the month
  /// then on screen); null until the month first opens.
  PageController? _months;

  /// Where the chevrons are taking the months while they slide, so quick
  /// taps add up.
  int _monthTarget = 0;
  int _monthSlides = 0;

  @override
  void initState() {
    super.initState();
    _monthDate = DateTime.now();
    _expand.addStatusListener(_onExpandStatus);
  }

  @override
  void dispose() {
    _expand.dispose();
    _weeks.dispose();
    _months?.dispose();
    super.dispose();
  }

  /// Once the month is fully open, the animated grid hands over to pages
  /// that follow the finger, starting on the same month.
  void _onExpandStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_isMonthExpanded) return;
    _months?.dispose();
    _months = PageController(initialPage: _monthPage(_monthDate));
  }

  void _goToMonthPage(int page) {
    final months = _months;
    if (months == null || !months.hasClients) return;
    final duration = CruMotion.of(context);
    if (duration == Duration.zero) {
      months.jumpToPage(page);
      return;
    }
    _monthTarget = page;
    _monthSlides++;
    months
        .animateToPage(page, duration: duration, curve: CruMotion.curve)
        .whenComplete(() => _monthSlides--);
  }

  void _stepMonth(int delta) => _goToMonthPage(
    (_monthSlides > 0 ? _monthTarget : _monthPage(_monthDate)) + delta,
  );

  /// Both Today buttons (the day card's and the month's) do this: select
  /// today and, when the month is open, bring it to today's month too, so
  /// the calendar and the list move together.
  void _goToday() {
    final now = ref.read(apptsNowProvider);
    _select(now);
    if (!_isMonthExpanded) return;
    if (_expand.isCompleted) {
      _goToMonthPage(_monthPage(now));
    } else {
      setState(() => _monthDate = DateTime(now.year, now.month));
    }
  }

  void _pickFromMonth(DateTime day) {
    _select(day);
    _collapse();
  }

  DateTime _monday(DateTime d) =>
      ApptsBuilder.dateOnly(d).subtract(Duration(days: d.weekday - 1));

  DateTime _weekStart(int page) => _monday(
    ref.read(apptsNowProvider),
  ).add(Duration(days: 7 * (page - _anchor)));

  int _pageOf(DateTime day) =>
      _anchor +
      (_monday(day).difference(_monday(ref.read(apptsNowProvider))).inDays / 7)
          .round();

  void _select(DateTime day) {
    MobileHaptics.select();
    ref.read(mobileScheduleDayProvider.notifier).select(day);
    final page = _pageOf(day);
    if (_weeks.hasClients && _weeks.page?.round() != page) {
      _weeks.animateToPage(
        page,
        duration: CruMotion.standard,
        curve: CruMotion.curve,
      );
    }
  }

  int _rowOf(DateTime month, DateTime day) =>
      ApptsBuilder.monthGrid(
        month,
      ).indexWhere((d) => ApptsBuilder.sameDay(d, day)) ~/
      7;

  void _toggleCalendarView() {
    MobileHaptics.tap();
    if (_isMonthExpanded) {
      _collapse();
      return;
    }
    // Open on the month of the week in view, with that week as the row
    // that moves.
    _prepareOpen();
    _settle(open: true);
  }

  void _prepareOpen() {
    final week = _weekStart(_page);
    final day = ref.read(mobileScheduleDayProvider);
    final inWeek = !day.isBefore(week) && day.difference(week).inDays < 7;
    final pivot = inWeek ? day : week.add(const Duration(days: 3));
    setState(() {
      _isMonthExpanded = true;
      _monthDate = DateTime(pivot.year, pivot.month);
      _anchorRow = _rowOf(_monthDate, week);
    });
  }

  /// Runs the month to open or closed from wherever it is now, easing out
  /// and carrying the finger's speed (so a flick is quick, a slow let-go
  /// is calm).
  void _settle({required bool open, double velocity = 0}) {
    final base = CruMotion.of(context, CruMotion.standard);
    if (base == Duration.zero) {
      _expand.value = open ? 1 : 0;
      return;
    }
    final remaining = (open ? 1 - _expand.value : _expand.value).clamp(
      0.0,
      1.0,
    );
    var ms = base.inMilliseconds * (0.45 + 0.55 * remaining);
    // Speed in the direction of travel shortens it, within sane bounds.
    final along = open ? velocity : -velocity;
    if (along > 0) ms = (ms * (1 - (along / 4000).clamp(0.0, 0.4)));
    _expand.animateTo(
      open ? 1 : 0,
      duration: Duration(milliseconds: ms.round().clamp(120, 320)),
      curve: Curves.easeOutCubic,
    );
  }

  // ---- finger-driven open/close (grip and list pull) ----
  bool _driving = false;
  double _travel = 1;

  void _dragBegin() {
    _expand.stop();
    _driving = true;
    if (!_isMonthExpanded && _expand.value == 0) {
      _prepareOpen();
    } else if (_isMonthExpanded && _expand.isCompleted) {
      _prepareCollapse();
    }
    final rows = ApptsBuilder.monthGrid(_monthDate).length ~/ 7;
    _travel = (rows - 1) * _DayCell.rowHeight + 44;
  }

  void _dragUpdate(double dy) {
    if (!_driving) return;
    _expand.value = (_expand.value + dy / _travel).clamp(0.0, 1.0);
  }

  void _dragEnd(double velocity) {
    if (!_driving) return;
    _driving = false;
    final open = velocity > 400
        ? true
        : velocity < -400
        ? false
        : _expand.value > 0.5;
    if (open) {
      if (!_isMonthExpanded) {
        // Released back open after starting a fold.
        setState(() => _isMonthExpanded = true);
      }
      MobileHaptics.tap();
      _settle(open: true, velocity: velocity);
    } else {
      if (_isMonthExpanded) {
        _prepareCollapse();
      }
      _settle(open: false, velocity: velocity);
    }
  }

  /// Folds the month back to the selected day's week (or its first week
  /// when the selected day is not on this page).
  void _collapse() {
    _prepareCollapse();
    _settle(open: false);
  }

  void _prepareCollapse() {
    final day = ref.read(mobileScheduleDayProvider);
    final grid = ApptsBuilder.monthGrid(_monthDate);
    final row = grid.any((d) => ApptsBuilder.sameDay(d, day))
        ? _rowOf(_monthDate, day)
        : 0;
    final page = _pageOf(grid[row * 7]);
    _weeks.dispose();
    setState(() {
      _isMonthExpanded = false;
      _anchorRow = row;
      _page = page;
      _weeks = PageController(initialPage: page, keepPage: false);
    });
  }

  void _weekDragStart(DragStartDetails details) {
    if (!_weeks.hasClients) return;
    _weekDrag = _weeks.position.drag(details, () => _weekDrag = null);
  }

  Future<void> _urgent() async {
    if (!PlanModules.instance.require(context, 'queue', 'Walk-in Queue')) {
      return;
    }
    await CheckInDialog.show(mobileRoot(context), walkIn: true, urgent: true);
  }

  Future<void> _book(DateTime day) async {
    if (!PlanModules.instance.require(
      context,
      'appointments',
      'Appointments',
    )) {
      return;
    }
    final root = mobileRoot(context);
    final patient = await showPatientPickerDialog(
      root,
      title: 'Book a visit for',
    );
    if (patient == null || !root.mounted) return;
    await showScheduleVisitSheet(
      root,
      patient: patient,
      // The sheet opens on the day the doctor is looking at.
      initialDate: day,
      visitRepository: ref.read(visitRepositoryProvider),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final day = ref.watch(mobileScheduleDayProvider);
    final now = ref.watch(apptsNowProvider);
    final isToday = ApptsBuilder.sameDay(day, now);
    final modules = widget.enabledModules ?? DoctorFeatureGuard.defaultModules;
    // Schedule opens with either module; each shows only its own part:
    // booked visits need Appointments, walk-ins need the Queue.
    final apptsOn = DoctorFeatureGuard.isEnabled(modules, 'appointments');
    final queueOn = DoctorFeatureGuard.isEnabled(modules, 'queue');
    final booked = ref.watch(apptDayItemsProvider(day));
    final items = apptsOn ? booked : booked.whenData((_) => const <ApptItem>[]);
    final canAway = ref.watch(clinicCanProvider(ClinicPermission.settings));
    // Today's walk-ins: queue tokens with no booked visit behind them.
    final walkIns = isToday && queueOn
        ? [
            for (final s
                in ref.watch(dashboardDataProvider).schedule ??
                    const <ScheduleItem>[])
              if (s.visitId == null) s,
          ]
        : const <ScheduleItem>[];

    return Column(
      children: [
        // The header and the calendar stay put; only the day's list below
        // scrolls. The calendar and the top of that card pull the month.
        MobileHeader(
          // The month of the week on screen: the selected day when it's
          // in view, else that week's Thursday (where most of it falls).
          subtitle: DateFormat('MMMM y').format(
            _isMonthExpanded
                ? _monthDate
                : _pageOf(day) == _page
                ? day
                : _weekStart(_page).add(const Duration(days: 3)),
          ),
          title: 'Schedule',
          // Dictation lives on the home screen, so Schedule keeps the
          // one action of its own.
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: CruSpace.s8,
            children: [
              if (canAway)
                CruCapsuleButton(
                  label: 'Away',
                  kind: CruCapsuleKind.surface,
                  onPressed: () => showAwaySheet(context),
                ),
              if (queueOn && isToday)
                CruCapsuleButton(
                  label: 'Urgent',
                  kind: CruCapsuleKind.surface,
                  semanticLabel: 'Urgent walk-in, next in line',
                  onPressed: () => _urgent(),
                ),
              if (apptsOn)
                MobileCircleButton(
                  icon: CruIcons.plus,
                  semanticLabel: 'Book a visit',
                  onPressed: () => _book(day),
                ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        // The whole calendar, its empty parts and the gap under it pull the
        // month up and down, as the top of the day's card does.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => _dragBegin(),
          onVerticalDragUpdate: (d) => _dragUpdate(d.delta.dy),
          onVerticalDragEnd: (d) => _dragEnd(d.primaryVelocity ?? 0),
          onVerticalDragCancel: () => _dragEnd(0),
          child: Column(
            children: [
              LayoutBuilder(
                builder: (context, box) => Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: MobileMetrics.gutter,
                  ),
                  // In week mode a sideways drag anywhere on the card changes
                  // the week (the strip takes its own), never the tab.
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: _isMonthExpanded
                        ? null
                        : _weekDragStart,
                    onHorizontalDragUpdate: _isMonthExpanded
                        ? null
                        : (d) => _weekDrag?.update(d),
                    onHorizontalDragEnd: _isMonthExpanded
                        ? null
                        : (d) => _weekDrag?.end(d),
                    onHorizontalDragCancel: _isMonthExpanded
                        ? null
                        : () => _weekDrag?.cancel(),
                    child: _Glass(
                      child: Column(
                        children: [
                          _WeekdayInitials(
                            today: _isMonthExpanded
                                ? (now.year == _monthDate.year &&
                                          now.month == _monthDate.month
                                      ? now
                                      : null)
                                : (_pageOf(now) == _page ? now : null),
                          ),
                          const SizedBox(height: CruSpace.s4),
                          AnimatedBuilder(
                            animation: _expand,
                            builder: (context, _) {
                              // By value, not status: folding with animateTo(0)
                              // ends "completed", never "dismissed".
                              if (_expand.value == 0 && !_isMonthExpanded) {
                                return SizedBox(
                                  height: _DayCell.rowHeight,
                                  child: PageView.builder(
                                    controller: _weeks,
                                    onPageChanged: (p) =>
                                        setState(() => _page = p),
                                    itemBuilder: (context, page) => _WeekStrip(
                                      start: _weekStart(page),
                                      selected: day,
                                      today: now,
                                      onSelect: _select,
                                    ),
                                  ),
                                );
                              }
                              final months = _months;
                              if (_expand.isCompleted &&
                                  _isMonthExpanded &&
                                  months != null) {
                                return _MonthPager(
                                  controller: months,
                                  month: _monthDate,
                                  selected: day,
                                  today: now,
                                  onSelect: _pickFromMonth,
                                  onPageChanged: (p) => setState(
                                    () => _monthDate = _pageMonth(p),
                                  ),
                                  onStep: _stepMonth,
                                  onToday: _goToday,
                                );
                              }
                              // Opening or closing: one month, its week row
                              // sliding.
                              return _MonthGrid(
                                month: _monthDate,
                                anchorRow: _anchorRow,
                                t: _expand.value,
                                selected: day,
                                today: now,
                                onSelect: _pickFromMonth,
                                onToday: _goToday,
                                onMonthChange: (newMonth) {
                                  setState(() => _monthDate = newMonth);
                                },
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: CruSpace.s16),
            ],
          ),
        ),
        Expanded(
          // Edge to edge and down to the bottom of the screen, behind the
          // nav: only the top corners are rounded.
          child: Material(
            color: c.surface,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedSuperellipseBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(MobileCard.radius),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _dayHeader(
                  c,
                  day,
                  now,
                  isToday,
                  items.value ?? const <ApptItem>[],
                  walkIns,
                ),
                const CruSeparator(),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    // Clears the floating nav, which the card runs behind.
                    padding: EdgeInsets.only(
                      bottom: MobileMetrics.bottom(context),
                    ),
                    child: switch (items) {
                      AsyncData(:final value)
                          when value.isEmpty && walkIns.isEmpty =>
                        // Without the appointments module there is nothing
                        // to book.
                        MobileEmpty(
                          icon: CruIcons.calendar,
                          title: apptsOn ? 'Nothing booked' : 'No walk-ins yet',
                          body: apptsOn
                              ? 'Book a visit or check in a walk-in.'
                              : 'Walk-ins you check in today show up here.',
                          action: apptsOn ? 'Book a visit' : null,
                          onAction: apptsOn ? () => _book(day) : null,
                        ),
                      AsyncData(:final value) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _timeline(value, walkIns, isToday, now),
                      ),
                      AsyncError(:final error) => MobileEmpty(
                        icon: CruIcons.warning,
                        title: 'Could not load the schedule',
                        body: '$error',
                      ),
                      _ => const MobileLoading('Loading the day…', height: 160),
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The top of the day's card, as one line: which day (the date rides
  /// with "Today", in the same type), a way back to today, and the day's
  /// counts on the right.
  Widget _dayHeader(
    CruColors c,
    DateTime day,
    DateTime now,
    bool isToday,
    List<ApptItem> items,
    List<ScheduleItem> walkIns,
  ) => GestureDetector(
    // The whole top of the card is the handle, not just the little bar.
    behavior: HitTestBehavior.opaque,
    onVerticalDragStart: (_) => _dragBegin(),
    onVerticalDragUpdate: (d) => _dragUpdate(d.delta.dy),
    onVerticalDragEnd: (d) => _dragEnd(d.primaryVelocity ?? 0),
    onVerticalDragCancel: () => _dragEnd(0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PullTab(
          open: _isMonthExpanded,
          onTap: _toggleCalendarView,
          onDragStart: _dragBegin,
          onDragUpdate: _dragUpdate,
          onDragEnd: _dragEnd,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s16,
            CruSpace.s4,
            CruSpace.s12,
            CruSpace.s10,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 30),
            child: Row(
              children: [
                // The day takes what the counts leave, and gives way first.
                Expanded(
                  child: Text(
                    isToday
                        ? 'Today, ${DateFormat('d MMM').format(day)}'
                        : DateFormat('EEE, d MMM').format(day),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.headline.tint(c.label),
                  ),
                ),
                if (!isToday) ...[
                  const SizedBox(width: CruSpace.s8),
                  CruCapsuleButton(
                    label: 'Today',
                    height: 30,
                    onPressed: _goToday,
                  ),
                ],
                if (items.isNotEmpty || walkIns.isNotEmpty) ...[
                  const SizedBox(width: CruSpace.s8),
                  _Summary(items: items, walkIns: walkIns, isToday: isToday),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );

  /// The day as a timeline: visits and walk-ins in time order, the free
  /// time between them, and (today) where now falls.
  List<Widget> _timeline(
    List<ApptItem> items,
    List<ScheduleItem> walkIns,
    bool isToday,
    DateTime now,
  ) {
    // Walk-ins have no length; a short slot keeps the gaps honest.
    const walkInSlot = Duration(minutes: 15);
    final slots =
        <
            ({
              DateTime start,
              DateTime end,
              ApptItem? appt,
              ScheduleItem? walkIn,
            })
          >[
            for (final i in items)
              (start: i.start, end: i.end, appt: i, walkIn: null),
            for (final w in walkIns)
              (
                start: w.time,
                end: w.time.add(walkInSlot),
                appt: null,
                walkIn: w,
              ),
          ]
          ..sort((a, b) => a.start.compareTo(b.start));

    // Now goes before the first slot that has not started yet.
    final upcoming = slots.indexWhere((s) => s.start.isAfter(now));
    final nowAt = !isToday ? -1 : (upcoming < 0 ? slots.length : upcoming);

    final out = <Widget>[];
    DateTime? busyUntil;
    for (var i = 0; i < slots.length; i++) {
      final s = slots[i];
      if (i == nowAt) out.add(_NowMarker(now: now, first: i == 0));
      final gap = busyUntil == null ? null : s.start.difference(busyUntil);
      final free = gap != null && gap.inMinutes >= 30
          ? '${DashFormat.minutes(gap.inMinutes)} free'
          : null;
      final first = i == 0 && nowAt != 0;
      final last = i == slots.length - 1 && nowAt != slots.length;
      // A hairline only between two visits that sit right next to each
      // other; the free time and the now line already split the rest.
      final divider = i > 0 && free == null && i != nowAt;
      out.add(
        s.appt != null
            ? _ApptRow(
                item: s.appt!,
                today: isToday,
                first: first,
                last: last,
                divider: divider,
                gapLabel: free,
                next: i == nowAt,
              )
            : _WalkInRow(
                item: s.walkIn!,
                first: first,
                last: last,
                divider: divider,
                gapLabel: free,
              ),
      );
      if (busyUntil == null || s.end.isAfter(busyUntil)) busyUntil = s.end;
    }
    if (nowAt == slots.length && slots.isNotEmpty) {
      out.add(_NowMarker(now: now, first: false, last: true));
    }
    return out;
  }
}

/// The timeline's left edge for one stop: the track line through the
/// middle (the halves above and below drawn on their own, so the line
/// starts at the first stop and ends at the last) and, when [dot] is set,
/// the status dot from Today's schedule, ringed in the card's surface so
/// the line stops short of it.
class _Rail extends StatelessWidget {
  const _Rail({
    required this.top,
    required this.bottom,
    this.dot,
    this.next = false,
  });

  final bool top;
  final bool bottom;
  final CruDotKind? dot;

  /// The next visit in line: a bigger dot with a light sweeping across it.
  final bool next;

  static const double width = CruSpace.s24;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget half(bool on) => Expanded(
      child: on
          ? Center(
              child: SizedBox(
                width: 1.5,
                height: double.infinity,
                child: CustomPaint(painter: _DashPainter(c.separator)),
              ),
            )
          : const SizedBox.shrink(),
    );
    return SizedBox(
      width: width,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Column(children: [half(top), half(bottom)]),
          if (dot != null && next)
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.surface,
              ),
              child: const Padding(
                padding: EdgeInsets.all(CruSpace.s2),
                child: _NextDot(),
              ),
            )
          else if (dot != null)
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.surface,
              ),
              child: Padding(
                padding: const EdgeInsets.all(CruSpace.s4),
                child: CruStatusDot(dot!, size: CruSpace.s12),
              ),
            ),
        ],
      ),
    );
  }
}

/// The calendar card's blue: the nav bar's gradient, deep navy into royal
/// blue, so the white day card sits between two blue anchors.
const _calNavy = Color(0xFF1E2B6F);
const _calRoyal = Color(0xFF3454D1);

/// The calendar's hero card: a diagonal navy-to-royal gradient with a soft
/// blue glow behind its top-right corner. Everything inside reads white.
class _Glass extends StatelessWidget {
  const _Glass({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(CruRadius.card),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_calNavy, _calRoyal],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topRight,
              radius: 0.9,
              colors: [
                const Color(0xFF8FA8FF).withValues(alpha: 0.35),
                const Color(0xFF8FA8FF).withValues(alpha: 0),
              ],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s8,
              CruSpace.s8,
              CruSpace.s8,
              CruSpace.s4,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The dot of the next visit in line: bigger than the others, filled in the
/// accent, with a soft light sweeping across it left to right.
class _NextDot extends StatefulWidget {
  const _NextDot();

  @override
  State<_NextDot> createState() => _NextDotState();
}

class _NextDotState extends State<_NextDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    const size = 18.0;
    return SizedBox(
      width: size,
      height: size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final p = Curves.easeInOut.transform(_c.value);
          return DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [
                  c.accent,
                  Color.lerp(c.accent, Colors.white, 0.65)!,
                  c.accent,
                ],
                stops: const [0.0, 0.5, 1.0],
                transform: _SweepTransform(p),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Slides a gradient's light band from the left edge to the right edge.
class _SweepTransform extends GradientTransform {
  const _SweepTransform(this.p);

  final double p;

  @override
  Matrix4? transform(Rect bounds, {ui.TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (p * 2 - 1), 0, 0);
}

/// The timeline's track: short round-capped dashes instead of a solid line.
class _DashPainter extends CustomPainter {
  const _DashPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final x = size.width / 2;
    for (var y = 1.0; y < size.height; y += 7) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x, (y + 3).clamp(0, size.height)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// Left padding of every timeline row, before the rail.
const double _rowLead = CruSpace.s8;

/// The time column. Wider than the desktop's, because the phone sets the
/// time larger and the meridiem rides beside it.
const double _timeColumn = 72;

/// Space between the time and the name.
const double _timeGap = CruSpace.s8;

/// Where a row's text starts; the hairlines between visits start here.
const double _textInset = _rowLead + _Rail.width + _timeColumn + _timeGap;

/// One stop on the timeline, as a flat row like the rest of the phone's
/// cards: an optional "1 h free" line above, then the dot, the time, the
/// name and reason, the status on the right and the more button. The
/// visit with the doctor is washed in the accent, as on the dashboard.
class _TimelineTile extends StatefulWidget {
  const _TimelineTile({
    required this.time,
    required this.dot,
    required this.title,
    required this.detail,
    required this.first,
    required this.last,
    required this.divider,
    required this.onTap,
    required this.onMore,
    this.status,
    this.badge,
    this.next = false,
    this.struck = false,
    this.gapLabel,
    this.swipe,
    this.more,
  });

  /// Shown under the row when it is tapped open. Without it a tap runs
  /// [onTap] as before.
  final Widget? more;

  final DateTime time;
  final CruDotKind dot;
  final String title;
  final String? detail;

  /// A tag on the second line, ahead of [detail] ("New patient").
  final Widget? badge;

  /// The status mark on the right.
  final Widget? status;

  /// Next in line: its dot is bigger and lit.
  final bool next;
  final bool struck;
  final bool first;
  final bool last;

  /// A hairline above this row, from the text column to the edge.
  final bool divider;
  final VoidCallback onTap;
  final VoidCallback onMore;
  final String? gapLabel;
  final MobileSwipeAction? swipe;

  @override
  State<_TimelineTile> createState() => _TimelineTileState();
}

class _TimelineTileState extends State<_TimelineTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final time = w.time, dot = w.dot, title = w.title, detail = w.detail;
    final badge = w.badge, status = w.status, struck = w.struck;
    final first = w.first, last = w.last, divider = w.divider;
    final gapLabel = w.gapLabel, swipe = w.swipe, onMore = w.onMore;
    final c = context.cru;
    final (hm, meridiem) = DashFormat.timeParts(time);
    final now = dot == CruDotKind.now;
    final quiet = dot == CruDotKind.done || dot == CruDotKind.inactive;

    final row = Material(
      color: now ? c.accentWash : c.surface,
      child: InkWell(
        onTap: w.more == null
            ? w.onTap
            : () {
                MobileHaptics.select();
                setState(() => _open = !_open);
              },
        onLongPress: () {
          MobileHaptics.commit();
          onMore();
        },
        splashFactory: NoSplash.splashFactory,
        highlightColor: c.hoverFill,
        child: Stack(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(width: _rowLead),
                      _Rail(top: !first, bottom: !last, dot: dot, next: w.next),
                      SizedBox(
                        width: _timeColumn,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: hm,
                                    style: MobileType.rowTime.tabular.tint(
                                      now
                                          ? c.accentText
                                          : (quiet ? c.label2 : c.label),
                                    ),
                                  ),
                                  TextSpan(
                                    text: ' $meridiem',
                                    style: MobileType.micro.tint(c.label3),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: _timeGap),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: CruSpace.s12,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MobileType.row.copyWith(
                                  color: struck
                                      ? c.label3
                                      : (quiet ? c.label2 : c.label),
                                  decoration: struck
                                      ? TextDecoration.lineThrough
                                      : null,
                                  decorationColor: c.label3,
                                ),
                              ),
                              if (detail != null || badge != null) ...[
                                const SizedBox(height: CruSpace.s2),
                                Row(
                                  children: [
                                    if (badge != null) ...[
                                      badge,
                                      const SizedBox(width: CruSpace.s6),
                                    ],
                                    if (detail != null)
                                      Flexible(
                                        child: Text(
                                          detail,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: MobileType.caption.tabular
                                              .tint(c.label2),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (status != null) ...[
                        const SizedBox(width: CruSpace.s8),
                        Center(child: status),
                      ],
                      Center(
                        child: CruIconButton(
                          icon: CruIcons.chevronRight,
                          semanticLabel: 'More for $title',
                          size: CruSize.squareButton,
                          iconSize: 18,
                          onPressed: () {
                            MobileHaptics.tap();
                            onMore();
                          },
                        ),
                      ),
                      const SizedBox(width: CruSpace.s4),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: CruMotion.of(context, CruMotion.standard),
                  curve: CruMotion.curve,
                  alignment: Alignment.topCenter,
                  child: _open && w.more != null
                      ? Padding(
                          padding: const EdgeInsets.only(
                            left: _textInset,
                            right: CruSpace.s16,
                            bottom: CruSpace.s12,
                          ),
                          child: w.more,
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
            if (divider)
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: CruSeparator(indent: _textInset),
              ),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (gapLabel != null)
          SizedBox(
            height: CruSpace.s32,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: _rowLead),
                const _Rail(top: true, bottom: true),
                const SizedBox(width: _timeColumn + _timeGap),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      CruIcon(
                        CruIcons.clock,
                        size: 12,
                        strokeWidth: 2,
                        color: c.label3,
                      ),
                      const SizedBox(width: CruSpace.s4),
                      Text(
                        gapLabel,
                        style: MobileType.micro.tabular.tint(c.label3),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        MobileSwipeRow(action: swipe, child: row),
      ],
    );
  }
}

/// Where now falls between today's visits: the "now" dot and the time,
/// with a line across like the Day view's now line.
class _NowMarker extends StatelessWidget {
  const _NowMarker({required this.now, required this.first, this.last = false});

  final DateTime now;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      height: CruSpace.s32,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _rowLead),
          _Rail(top: !first, bottom: !last, dot: CruDotKind.now),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Now · ${DashFormat.time(now)}',
              style: MobileType.micro.w600.tabular.tint(c.accentText),
            ),
          ),
          const SizedBox(width: CruSpace.s8),
          Expanded(
            child: Center(
              child: SizedBox(
                height: 1,
                width: double.infinity,
                child: ColoredBox(color: c.accent),
              ),
            ),
          ),
          const SizedBox(width: CruSpace.s16),
        ],
      ),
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

/// One day in the week strip or the month grid: a number in a circle and a
/// dot when the day is booked.
class _DayCell extends ConsumerWidget {
  const _DayCell({
    required this.day,
    required this.selected,
    required this.today,
    required this.onSelect,
  });

  static const rowHeight = 44.0;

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
    const selText = _calRoyal;
    const accent = Colors.white;
    final isSel = ApptsBuilder.sameDay(day, selected);
    final isToday = ApptsBuilder.sameDay(day, today);
    final count = ref.watch(apptDayItemsProvider(day)).value?.length ?? 0;
    return CruPressable(
      onTap: () => onSelect(day),
      semanticLabel: DateFormat('EEEE d MMMM').format(day),
      scaleOnPress: false,
      builder: (context, _) => SizedBox(
        height: rowHeight,
        child: Column(
          children: [
            AnimatedContainer(
              duration: CruMotion.of(context, CruMotion.fast),
              curve: CruMotion.curve,
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSel
                    ? selFill
                    : accent.withValues(alpha: isToday ? 0.28 : 0.1),
              ),
              child: Text(
                '${day.day}',
                style: MobileType.date.tabular
                    .copyWith(
                      fontSize: 16,
                      fontWeight: isSel ? FontWeight.w700 : FontWeight.w400,
                    )
                    .tint(isSel ? selText : ink),
              ),
            ),
            const SizedBox(height: CruSpace.s4),
            SizedBox(
              height: 4,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < count.clamp(0, 3); i++)
                    Container(
                      width: 4,
                      height: 4,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.7),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Seven days; swipe it for other weeks. A dot marks booked days.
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

class _Summary extends StatelessWidget {
  const _Summary({
    required this.items,
    required this.walkIns,
    required this.isToday,
  });

  final List<ApptItem> items;
  final List<ScheduleItem> walkIns;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    int n(ApptStatus s) => items.where((i) => i.status == s).length;
    int w(ScheduleStatus s) => walkIns.where((i) => i.status == s).length;
    final waiting = n(ApptStatus.waiting) + w(ScheduleStatus.waiting);
    final done = n(ApptStatus.done) + w(ScheduleStatus.done);
    // Beside the count, the one number that still matters: who is
    // waiting while the day runs, and how many are done once nobody is.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MobilePill(
          DashFormat.plural(items.length + walkIns.length, 'visit'),
          tone: MobileTone.blue,
          large: true,
        ),
        if (isToday && waiting > 0) ...[
          const SizedBox(width: CruSpace.s6),
          MobilePill('$waiting waiting', tone: MobileTone.amber, large: true),
        ] else if (done > 0) ...[
          const SizedBox(width: CruSpace.s6),
          MobilePill('$done done', tone: MobileTone.green, large: true),
        ],
      ],
    );
  }
}

/// A walk-in on today's queue (a token with no booked visit). Swipe
/// right to call them in when they are next, or to finish with them.
class _WalkInRow extends ConsumerWidget {
  const _WalkInRow({
    required this.item,
    required this.first,
    required this.last,
    required this.divider,
    this.gapLabel,
  });

  final ScheduleItem item;
  final bool first;
  final bool last;
  final bool divider;
  final String? gapLabel;

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
    String done,
  ) async {
    try {
      await action();
      if (context.mounted) mobileSay(context, done);
    } catch (e, st) {
      debugPrint('schedule action failed: $e\n$st');
      if (context.mounted) {
        mobileSay(
          context,
          e is QueueException
              ? e.message
              : "Couldn't complete that. Try again.",
        );
      }
    }
  }

  MobileSwipeAction? _swipe(BuildContext context, WidgetRef ref) {
    final id = item.queueEntryId;
    if (id == null) return null;
    final first = item.firstName;
    switch (item.status) {
      case ScheduleStatus.waiting:
        final up = ref.read(dashboardDataProvider).upNext;
        if (up == null ||
            up.entryId != id ||
            !up.isNextInCallOrder ||
            up.servingName != null) {
          return null;
        }
        return MobileSwipeAction(
          label: 'Call in',
          icon: CruIcons.play,
          tone: MobileTone.blue,
          onCommit: () => _run(context, () async {
            await ref.read(queueRepositoryProvider).callAndStart(entryId: id);
          }, 'Started with $first.'),
        );
      case ScheduleStatus.inConsultation || ScheduleStatus.called:
        return MobileSwipeAction(
          label: 'Done',
          icon: CruIcons.check,
          tone: MobileTone.green,
          onCommit: () => _run(
            context,
            () => ref.read(queueRepositoryProvider).complete(id),
            '$first is done.',
          ),
        );
      default:
        return null;
    }
  }

  void _sheet(BuildContext context, WidgetRef ref) {
    final p = item.patient;
    final id = item.queueEntryId;
    showMobileActionSheet(
      context,
      title: item.name,
      subtitle: [
        'Walk-in',
        if (item.tokenNumber != null) 'Token ${item.tokenNumber}',
        ?item.reason,
      ].join(' · '),
      leading: MobileAvatar(name: item.name, size: 34, patientId: p?.id),
      actions: [
        if (p != null)
          MobileSheetAction(
            label: 'Open patient',
            icon: CruIcons.user,
            tone: MobileTone.sky,
            onTap: () => openMobilePatient(context, p),
          ),
        if (p != null && p.phone.trim().isNotEmpty) ...[
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            tone: MobileTone.green,
            onTap: () => PatientActions.call(context, p),
          ),
          MobileSheetAction(
            label: 'WhatsApp',
            icon: CruIcons.whatsapp,
            tone: MobileTone.teal,
            onTap: () => PatientActions.whatsApp(context, p),
          ),
        ],
        if (id != null && item.status.isOpen)
          MobileSheetAction(
            label: 'Cancel token',
            icon: CruIcons.close,
            destructive: true,
            onTap: () => _run(
              context,
              () => ref.read(queueRepositoryProvider).cancel(id),
              'Token cancelled for ${item.firstName}.',
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (dot, status) = switch (item.status) {
      ScheduleStatus.inConsultation => (CruDotKind.now, _Status.withYou),
      ScheduleStatus.called => (CruDotKind.now, _Status.called),
      ScheduleStatus.waiting => (CruDotKind.waiting, _Status.waiting),
      ScheduleStatus.booked => (CruDotKind.booked, _Status.booked),
      ScheduleStatus.done => (CruDotKind.done, _Status.done),
      ScheduleStatus.missed => (CruDotKind.inactive, _Status.missed),
      ScheduleStatus.skipped => (CruDotKind.inactive, _Status.notHere),
    };
    return _TimelineTile(
      time: item.time,
      dot: dot,
      title: item.name,
      status: _StatusMark(status, waitMinutes: item.waitMinutes),
      struck: item.status == ScheduleStatus.missed,
      detail: [
        'Walk-in',
        if (item.tokenNumber != null) 'Token ${item.tokenNumber}',
        ?item.reason,
      ].join(' · '),
      first: first,
      last: last,
      divider: divider,
      gapLabel: gapLabel,
      swipe: _swipe(context, ref),
      onTap: item.patient == null
          ? () => _sheet(context, ref)
          : () => openMobilePatient(context, item.patient!),
      onMore: () => _sheet(context, ref),
    );
  }
}

enum _Status {
  withYou,
  called,
  waiting,
  booked,
  homeVisit,
  done,
  missed,
  notHere,
}

/// A row's status on the right, as a round mark rather than a word: the
/// same glyphs and the same status colours the desktop uses, so a row
/// reads the same on both. Only waiting keeps its text, because the
/// minutes are the point. A screen reader still hears the word.
class _StatusMark extends StatelessWidget {
  const _StatusMark(this.status, {this.waitMinutes});

  final _Status status;
  final int? waitMinutes;

  static const double _size = 28;

  @override
  Widget build(BuildContext context) {
    if (status == _Status.waiting) {
      return MobilePill(
        waitMinutes == null ? 'Waiting' : DashFormat.minutes(waitMinutes!),
        tone: MobileTone.amber,
        icon: CruIcons.clock,
      );
    }
    final (label, icon, tone) = switch (status) {
      _Status.withYou => ('With you', CruIcons.userCheck, MobileTone.blue),
      _Status.called => ('Called', CruIcons.play, MobileTone.blue),
      _Status.done => ('Done', CruIcons.check, MobileTone.green),
      _Status.missed => ('Missed', CruIcons.warning, MobileTone.slate),
      _Status.notHere => ('Not here', CruIcons.close, MobileTone.slate),
      _Status.homeVisit => ('Home visit', CruIcons.home, MobileTone.green),
      _ => ('Booked', CruIcons.calendar, MobileTone.blue),
    };
    final (bg, fg) = mobileTone(context.cru, tone);
    return Semantics(
      label: label,
      child: Container(
        width: _size,
        height: _size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        child: CruIcon(icon, size: 15, strokeWidth: 2.2, color: fg),
      ),
    );
  }
}

/// One visit. Today's rows can be swiped right to take the next step.
class _ApptRow extends ConsumerWidget {
  const _ApptRow({
    required this.item,
    required this.today,
    required this.first,
    required this.last,
    required this.divider,
    this.gapLabel,
    this.next = false,
  });

  final bool next;
  final ApptItem item;
  final bool today;
  final bool first;
  final bool last;
  final bool divider;
  final String? gapLabel;

  QueueEntry? _entry(WidgetRef ref) {
    for (final e in ref.read(todaysQueueProvider).value ?? const []) {
      if (e.linkedVisitId == item.id) return e;
    }
    return null;
  }

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
    String done,
  ) async {
    try {
      await action();
      if (context.mounted) mobileSay(context, done);
    } catch (e, st) {
      debugPrint('schedule action failed: $e\n$st');
      if (context.mounted) {
        mobileSay(
          context,
          e is QueueException
              ? e.message
              : "Couldn't complete that. Try again.",
        );
      }
    }
  }

  /// The next step for this row, if a swipe can take it.
  MobileSwipeAction? _swipe(BuildContext context, WidgetRef ref) {
    if (!today) return null;
    final first = item.firstName;
    switch (item.status) {
      case ApptStatus.booked when item.tokenNumber == null:
        return MobileSwipeAction(
          label: 'Check in',
          icon: CruIcons.userCheck,
          tone: MobileTone.amber,
          onCommit: () => _run(
            context,
            () => ref.read(queueRepositoryProvider).checkInVisit(item.visit),
            '$first is checked in.',
          ),
        );
      case ApptStatus.waiting:
        final up = ref.read(dashboardDataProvider).upNext;
        final entry = _entry(ref);
        if (up == null ||
            entry == null ||
            up.entryId != entry.id ||
            !up.isNextInCallOrder ||
            up.servingName != null) {
          return null;
        }
        return MobileSwipeAction(
          label: 'Call in',
          icon: CruIcons.play,
          tone: MobileTone.blue,
          onCommit: () => _run(context, () async {
            await ref
                .read(queueRepositoryProvider)
                .callAndStart(entryId: entry.id);
          }, 'Started with $first.'),
        );
      case ApptStatus.inConsultation:
        final entry = _entry(ref);
        if (entry == null) return null;
        return MobileSwipeAction(
          label: 'Done',
          icon: CruIcons.check,
          tone: MobileTone.green,
          onCommit: () => _run(
            context,
            () => ref.read(queueRepositoryProvider).complete(entry.id),
            '$first is done.',
          ),
        );
      default:
        return null;
    }
  }

  void _sheet(BuildContext context, WidgetRef ref) {
    final p = item.patient;
    showMobileActionSheet(
      context,
      title: item.name,
      subtitle:
          '${DashFormat.time(item.start)} · ${DashFormat.minutes(item.durationMinutes)}'
          '${item.detailLine == null ? '' : ' · ${item.detailLine}'}',
      leading: MobileAvatar(name: item.name, size: 34, patientId: p?.id),
      actions: [
        MobileSheetAction(
          label: 'Visit details',
          icon: CruIcons.fileText,
          tone: MobileTone.blue,
          onTap: () => ApptActions.openVisit(context, item),
        ),
        if (p != null)
          MobileSheetAction(
            label: 'Open patient',
            icon: CruIcons.user,
            tone: MobileTone.sky,
            onTap: () => openMobilePatient(context, p),
          ),
        if (p != null && p.phone.trim().isNotEmpty) ...[
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            tone: MobileTone.green,
            onTap: () => PatientActions.call(context, p),
          ),
          MobileSheetAction(
            label: 'WhatsApp',
            icon: CruIcons.whatsapp,
            tone: MobileTone.teal,
            onTap: () => PatientActions.whatsApp(context, p),
          ),
        ],
        if (ApptActions.canReschedule(item))
          MobileSheetAction(
            label: 'Reschedule',
            icon: CruIcons.clock,
            tone: MobileTone.amber,
            onTap: () => ApptActions.reschedule(context, ref, item),
          ),
        if (ApptActions.canCancel(item))
          MobileSheetAction(
            label: 'Cancel appointment',
            icon: CruIcons.close,
            destructive: true,
            onTap: () => ApptActions.cancel(context, ref, item),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (dot, status) = switch (item.status) {
      ApptStatus.inConsultation => (CruDotKind.now, _Status.withYou),
      ApptStatus.waiting => (CruDotKind.waiting, _Status.waiting),
      ApptStatus.done => (CruDotKind.done, _Status.done),
      ApptStatus.missed => (CruDotKind.inactive, _Status.missed),
      ApptStatus.booked => (CruDotKind.booked, _Status.booked),
    };
    return _TimelineTile(
      time: item.start,
      dot: dot,
      next: next && item.status == ApptStatus.booked,
      title: item.name,
      status: item.isHomeVisit
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.status != ApptStatus.booked) ...[
                  const _StatusMark(_Status.homeVisit),
                  const SizedBox(width: CruSpace.s6),
                ],
                _StatusMark(
                  item.status == ApptStatus.booked ? _Status.homeVisit : status,
                  waitMinutes: item.waitMinutes,
                ),
              ],
            )
          : _StatusMark(status, waitMinutes: item.waitMinutes),
      struck: item.status == ApptStatus.missed,
      more: _ApptMore(
        item: item,
        onOpen: () => ApptActions.openVisit(context, item),
      ),
      // Only a first visit is tagged; everyone else carries nothing.
      badge: item.isNewPatient ? const _NewPatientTag() : null,
      detail: [
        if (item.tokenNumber != null) 'Token ${item.tokenNumber}',
        if (item.durationMinutes > 0) DashFormat.minutes(item.durationMinutes),
        if (item.isHomeVisit) 'Home visit',
        ?item.detailLine,
      ].join(' · ').nullIfEmpty,
      first: first,
      last: last,
      divider: divider,
      gapLabel: gapLabel,
      swipe: _swipe(context, ref),
      onTap: () => ApptActions.openVisit(context, item),
      onMore: () => _sheet(context, ref),
    );
  }
}

/// What opens under a visit row when tapped: the time, the reason, the
/// phone, each on one line behind a small icon, and the way into the visit
/// (with a call button beside it when there is a number).
class _ApptMore extends StatelessWidget {
  const _ApptMore({required this.item, required this.onOpen});

  final ApptItem item;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final p = item.patient;
    final phone = p?.phone.trim() ?? '';
    final reason = item.reason ?? item.detailLine;
    final lines = <(CruIconData, String)>[
      (
        CruIcons.clock,
        '${DashFormat.time(item.start)} – ${DashFormat.time(item.end)}',
      ),
      if (reason != null && reason.isNotEmpty) (CruIcons.fileText, reason),
      if (phone.isNotEmpty) (CruIcons.phone, phone),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: CruIcon(
                      l.$1,
                      size: 14,
                      strokeWidth: 2,
                      color: c.label3,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Expanded(
                    child: Text(
                      l.$2,
                      style: MobileType.caption.tabular.tint(c.label),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: CruSpace.s4),
          Row(
            children: [
              Expanded(
                child: CruCapsuleButton(
                  label: 'Open visit',
                  height: 34,
                  kind: CruCapsuleKind.tinted,
                  onPressed: onOpen,
                ),
              ),
              if (p != null && phone.isNotEmpty) ...[
                const SizedBox(width: CruSpace.s8),
                CruCapsuleButton(
                  label: 'Call',
                  icon: CruIcons.phone,
                  height: 34,
                  onPressed: () => PatientActions.call(context, p),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// The tag on a patient's first visit with this doctor.
class _NewPatientTag extends StatelessWidget {
  const _NewPatientTag();

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = mobileTone(context.cru, MobileTone.sky);
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s6),
      alignment: Alignment.center,
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Text('New patient', style: MobileType.tag.tint(fg)),
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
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
    final ink = mobileInk(context);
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
              width: 36,
              height: 4,
              decoration: ShapeDecoration(
                color: ink.withValues(alpha: 0.25),
                shape: const StadiumBorder(),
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
            ? CruIcon(icon!, size: 16, strokeWidth: 2.2, color: _calRoyal)
            : Text(label, style: MobileType.button.tint(_calRoyal)),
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

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:ui' as ui;
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/advisor/presentation/away_sheet.dart';
import 'package:doctor_management_app/features/advisor/presentation/urgent_admit.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_builder.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/appointment_actions.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_map_backdrop.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/visit_stage_control.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_screen.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/mobile/grow_card.dart';
import 'package:doctor_management_app/features/mobile/home_quick_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule_day.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';

part 'mobile_schedule_calendar.dart';
part 'mobile_schedule_motion.dart';
part 'mobile_schedule_rows.dart';
part 'mobile_schedule_timeline.dart';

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
    with TickerProviderStateMixin, _ScheduleMotion {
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

  /// What just happened to the calendar, for the dates to answer.
  final _cue = ValueNotifier<ScheduleCueEvent?>(null);

  void _fire(ScheduleCue cue, {DateTime? day}) =>
      _cue.value = ScheduleCueEvent(cue, day: day);

  /// Whether [cue] fired a moment ago, so a later one should not cover it.
  bool _justFired(ScheduleCue cue) {
    final last = _cue.value;
    return last != null &&
        last.cue == cue &&
        DateTime.now().difference(last.at) < const Duration(milliseconds: 500);
  }

  @override
  void initState() {
    super.initState();
    _monthDate = DateTime.now();
    _expand.addStatusListener(_onExpandStatus);
    _fire(ScheduleCue.enter);
  }

  @override
  void dispose() {
    _disposeMotion();
    _expand.dispose();
    _cue.dispose();
    _weeks.dispose();
    _months?.dispose();
    super.dispose();
  }

  /// Once the month is fully open, the animated grid hands over to pages
  /// that follow the finger, starting on the same month.
  void _onExpandStatus(AnimationStatus status) {
    // Folding with animateTo(0) also ends "completed", so go by the value.
    if (!_isMonthExpanded &&
        !status.isAnimating &&
        _expand.value == 0 &&
        !_justFired(ScheduleCue.monthFold)) {
      _fire(ScheduleCue.monthFold);
    }
    if (status != AnimationStatus.completed || !_isMonthExpanded) return;
    _fire(ScheduleCue.monthOpen);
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
    _fire(ScheduleCue.today, day: now);
    _select(now);
    if (!_isMonthExpanded) return;
    if (_expand.isCompleted) {
      _goToMonthPage(_monthPage(now));
    } else {
      setState(() => _monthDate = DateTime(now.year, now.month));
    }
  }

  DateTime? _lastTapDay;
  DateTime _lastTapAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// A tap on a day selects it; a second tap on the same day within a
  /// moment, today or later, opens "Book a visit" for it. Past days only
  /// select.
  void _tapDay(DateTime day, {bool fromMonth = false}) {
    final at = DateTime.now();
    final twice =
        _lastTapDay != null &&
        ApptsBuilder.sameDay(_lastTapDay!, day) &&
        at.difference(_lastTapAt) < const Duration(milliseconds: 400);
    _lastTapDay = twice ? null : day;
    _lastTapAt = at;
    final past = day.isBefore(
      ApptsBuilder.dateOnly(ref.read(apptsNowProvider)),
    );
    if (twice && !past) {
      MobileHaptics.commit();
      _fire(ScheduleCue.book, day: day);
      _book(day);
      return;
    }
    fromMonth ? _pickFromMonth(day) : _select(day);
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
    _travel = rows * _DayCell.rowHeight;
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

  Future<void> _book(DateTime day) async {
    if (!PlanModules.instance.require(
      context,
      'appointments',
      'Appointments',
    )) {
      return;
    }
    // The form opens on the day the doctor is looking at.
    await openBookVisit(context, ref, day: day);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // The tab is kept alive, so coming back to it is heard here.
    ref.listen(mobileCurrentTabProvider, (_, tab) {
      if (tab == MobileTab.schedule && !_justFired(ScheduleCue.enter)) {
        _fire(ScheduleCue.enter);
      }
    });
    // In view: this tab, with no sheet or page over it.
    _onScreen =
        ref.watch(mobileCurrentTabProvider) == MobileTab.schedule &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    final day = ref.watch(mobileScheduleDayProvider);
    final now = ref.watch(apptsNowProvider);
    // Kept loaded for "Change stage", which reads them when tapped.
    ref.watch(isQueueFeatureEnabledProvider);
    ref.watch(isPhysiotherapyProvider);
    final isToday = ApptsBuilder.sameDay(day, now);
    final modules =
        widget.enabledModules ?? DoctorFeatureGuard.offlineFallback;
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

    return Stack(
      fit: StackFit.expand,
      children: [
        // Everything here sits on blue: light header ink.
        MobileOnDarkScope(
          child: Column(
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
                      // As tall as the + beside it.
                      CruCapsuleButton(
                        label: 'Change of plans',
                        kind: CruCapsuleKind.surface,
                        height: 44,
                        semanticLabel:
                            'Change of plans: a doctor will not be in',
                        onPressed: () => showAwaySheet(context),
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
                        padding: EdgeInsets.zero,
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
                          child: ScheduleCueScope(
                            notifier: _cue,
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
                                  const SizedBox(height: CruSpace.s12),
                                  AnimatedBuilder(
                                    animation: _expand,
                                    builder: (context, _) {
                                      // By value, not status: folding with animateTo(0)
                                      // ends "completed", never "dismissed".
                                      if (_expand.value == 0 &&
                                          !_isMonthExpanded) {
                                        return SizedBox(
                                          height: _DayCell.rowHeight,
                                          child: PageView.builder(
                                            controller: _weeks,
                                            onPageChanged: (p) {
                                              if (!_justFired(
                                                ScheduleCue.today,
                                              )) {
                                                _fire(
                                                  p > _page
                                                      ? ScheduleCue.weekNext
                                                      : ScheduleCue.weekBack,
                                                );
                                              }
                                              setState(() => _page = p);
                                            },
                                            itemBuilder: (context, page) =>
                                                _WeekStrip(
                                                  start: _weekStart(page),
                                                  selected: day,
                                                  today: now,
                                                  onSelect: _tapDay,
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
                                          onSelect: (d) =>
                                              _tapDay(d, fromMonth: true),
                                          onPageChanged: (p) {
                                            if (!_justFired(
                                              ScheduleCue.today,
                                            )) {
                                              _fire(
                                                p > _monthPage(_monthDate)
                                                    ? ScheduleCue.monthNext
                                                    : ScheduleCue.monthBack,
                                              );
                                            }
                                            setState(
                                              () => _monthDate = _pageMonth(p),
                                            );
                                          },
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
                                        onSelect: (d) =>
                                            _tapDay(d, fromMonth: true),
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
                      Expanded(
                        child: SingleChildScrollView(
                          physics: const ClampingScrollPhysics(),
                          // Clears the floating nav, which the card runs behind.
                          padding: EdgeInsets.only(
                            bottom: MobileMetrics.bottom(context),
                          ),
                          child: switch (items) {
                            AsyncData(:final value) =>
                              _timeline(value, walkIns, day, isToday, now) ??
                              // Without the appointments module there is nothing
                              // to book.
                              MobileEmpty(
                                icon: CruIcons.calendar,
                                title: apptsOn
                                    ? 'Nothing booked'
                                    : 'No walk-ins yet',
                                body: apptsOn
                                    ? 'Book a visit or check in a walk-in.'
                                    : 'Walk-ins you check in today show up here.',
                                action: apptsOn ? 'Book a visit' : null,
                                onAction: apptsOn ? () => _book(day) : null,
                              ),
                            AsyncError(:final error) => MobileEmpty(
                              icon: CruIcons.warning,
                              title: 'Could not load the schedule',
                              body: '$error',
                            ),
                            _ => const MobileLoading(
                              'Loading the day…',
                              height: 160,
                            ),
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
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
            CruSpace.s16,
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

  /// The day's lines: visits and walk-ins in time order, the free time
  /// between them, and (today) where now falls.
  List<_Line> _lines(List<_Slot> slots, bool isToday, DateTime now) {
    final sorted = [...slots]..sort((a, b) => a.start.compareTo(b.start));
    // Now goes before the first slot that has not started yet.
    final upcoming = sorted.indexWhere((s) => s.start.isAfter(now));
    final nowAt = !isToday ? -1 : (upcoming < 0 ? sorted.length : upcoming);
    const nowLine = (key: _nowKey, slot: null, free: null);

    final out = <_Line>[];
    DateTime? busyUntil;
    for (final (i, s) in sorted.indexed) {
      if (i == nowAt) out.add(nowLine);
      final gap = busyUntil == null ? null : s.start.difference(busyUntil);
      if (gap != null && gap.inMinutes >= 30) {
        out.add((
          key: 'free:${s.id}',
          slot: null,
          free: '${DashFormat.minutes(gap.inMinutes)} free',
        ));
      }
      out.add((key: s.id, slot: s, free: null));
      if (busyUntil == null || s.end.isAfter(busyUntil)) busyUntil = s.end;
    }
    if (nowAt == sorted.length && sorted.isNotEmpty) out.add(nowLine);
    return out;
  }

  /// The day as a timeline. Changes since it was last seen play out on it.
  /// Null when there is nothing on it.
  Widget? _timeline(
    List<ApptItem> items,
    List<ScheduleItem> walkIns,
    DateTime day,
    bool isToday,
    DateTime now,
  ) {
    final slots = _slots(items, walkIns);
    final changed = _changed(slots, day, now);
    final gone = _gone(slots, day);
    final lines = _lines(_shown(slots, changed, gone), isToday, now);
    _arm(changed, gone, slots, lines, day);

    final change = _change;
    final playing = change != null && _play.value < 1;
    if (lines.isEmpty && !playing) return null;
    final before = {
      if (change != null)
        for (final (i, l) in change.before.indexed) l.key: i,
    };
    final keys = {for (final l in lines) l.key};
    final nowAt = lines.indexWhere((l) => l.key == _nowKey);

    _RowLeave? leave(_Line line) => switch (change?.left[line.key]) {
      final why? when !keys.contains(line.key) => _RowLeave(
        why: why,
        say: _say,
        out: _out,
      ),
      _ => null,
    };

    Widget place(_Line line, int? after, Widget child) {
      final was = before[line.key];
      final leaving = leave(line);
      final moving = change != null;
      return _LinePlace(
        key: ValueKey(line.key),
        before: was,
        after: after,
        moved: _moves.containsKey(line.key),
        child: _LineMotion(
          key: line.slot == null ? null : _rowKey(line.key),
          fade: !moving || (was != null && after != null)
              ? kAlwaysCompleteAnimation
              : leaving != null
              ? ReverseAnimation(_out)
              : after == null
              ? ReverseAnimation(_room)
              : line.slot == null
              ? _room
              : _enter,
          enter: moving && was == null && line.slot != null ? _enter : null,
          lift: _lifted.contains(line.key) ? _room : null,
          leave: leaving?.out,
          move: _moves[line.key],
          child: child,
        ),
      );
    }

    Widget content(List<_Line> lines, int i) {
      final line = lines[i];
      final first = i == 0;
      final last = i == lines.length - 1;
      final s = line.slot;
      if (s == null) {
        return line.free == null
            ? _NowMarker(now: now, first: first, last: last)
            : _FreeLine(line.free!);
      }
      return s.appt != null
          ? _ApptRow(
              item: s.appt!,
              time: s.start,
              move: _moves[s.id],
              leave: leave(line),
              today: isToday,
              first: first,
              last: last,
              next:
                  nowAt >= 0 &&
                  i > nowAt &&
                  !lines
                      .sublist(nowAt + 1, i)
                      .any((l) => l.slot != null),
            )
          : _WalkInRow(
              item: s.walkIn!,
              leave: leave(line),
              first: first,
              last: last,
            );
    }

    return _Timeline(
      t: _room,
      children: [
        for (final (i, line) in lines.indexed) place(line, i, content(lines, i)),
        // Bookings that left, free time that closed: on their way out.
        if (playing)
          for (final (i, l) in change.before.indexed)
            if (!keys.contains(l.key) &&
                (l.slot == null || leave(l) != null))
              place(l, null, content(change.before, i)),
      ],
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
    final done = n(ApptStatus.done) + w(ScheduleStatus.done);
    final total = items.length + walkIns.length;
    final c = context.cru;
    // One chip: how far the day is, as a ring and as "5/7 done".
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
      decoration: ShapeDecoration(
        color: c.accentTint,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: CruSpace.s6,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              value: total == 0 ? 0 : done / total,
              strokeWidth: 2.5,
              backgroundColor: c.track,
              color: c.accent,
              strokeCap: StrokeCap.round,
            ),
          ),
          Text(
            '$done/$total done',
            maxLines: 1,
            style: MobileType.subhead.w600.tabular.tint(c.accentText),
          ),
        ],
      ),
    );
  }
}

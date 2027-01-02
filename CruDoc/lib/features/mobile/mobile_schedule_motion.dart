part of 'mobile_schedule.dart';

/// The times the doctor last saw on Schedule, so a change made elsewhere (an
/// urgent patient, a walk-in, a reschedule) can be shown moving when they
/// next look at the day. Started by the phone shell; for this session only.
final scheduleSeenProvider = Provider<ScheduleSeen>((ref) {
  final seen = ScheduleSeen();
  ref.listen(allVisitsProvider, (_, next) {
    final visits = next.value;
    if (visits != null) seen._visits(visits, ref.read(apptsNowProvider));
  }, fireImmediately: true);
  ref.listen(dashboardDataProvider, (_, next) {
    final schedule = next.schedule;
    if (schedule != null) seen._walkIns(schedule);
  }, fireImmediately: true);
  return seen;
});

class ScheduleSeen {
  final Map<String, DateTime> _at = {};

  /// Each day's slots as last shown, to show the ones that leave it.
  final Map<DateTime, List<_Slot>> _days = {};

  /// Left a day on screen; back on one (Undo), they arrive like a new one.
  final Set<String> _left = {};
  bool _visitsIn = false;
  bool _walkInsIn = false;

  /// Something this old is not news: it came with a sync.
  static const _fresh = Duration(minutes: 10);

  static bool _isNew(DateTime made, DateTime now) =>
      now.difference(made) < _fresh;

  void _visits(List<Visit> visits, DateTime now) {
    for (final v in visits) {
      if (!_visitsIn || !_isNew(v.createdAt, now)) {
        _at.putIfAbsent(v.id, () => v.scheduledStart);
      }
    }
    _visitsIn = true;
  }

  void _walkIns(List<ScheduleItem> items) {
    if (_walkInsIn) return;
    _walkInsIn = true;
    for (final s in items) {
      if (s.visitId == null) _at.putIfAbsent(s.id, () => s.time);
    }
  }
}

/// One booking or walk-in, and the time it is shown at.
typedef _Slot = ({
  String id,
  DateTime start,
  DateTime end,
  ApptItem? appt,
  ScheduleItem? walkIn,
});

/// One line of the timeline: a slot, the free time before one, or now.
typedef _Line = ({String key, _Slot? slot, String? free});

const _nowKey = 'now';

/// What changed on the day since it was last seen.
class _DayChange {
  const _DayChange({
    required this.day,
    required this.before,
    required this.left,
  });

  final DateTime day;

  /// The lines as they were, top to bottom.
  final List<_Line> before;

  /// By slot: why it is no longer on this day.
  final Map<String, String> left;
}

/// How a row whose time changed is moving.
class _RowMove {
  const _RowMove({
    required this.from,
    required this.later,
    required this.t,
    required this.tag,
  });

  final DateTime from;

  /// Old time to new.
  final Animation<double> t;

  /// Whether "+15 min" still shows.
  final Animation<double> tag;

  /// Moved back, not brought forward.
  final bool later;
}

/// How a row that is leaving the day goes: first it says why, then it slides
/// out.
class _RowLeave {
  const _RowLeave({required this.why, required this.say, required this.out});

  /// "Cancelled", "To 6 Jan".
  final String why;
  final Animation<double> say;
  final Animation<double> out;

  /// Off altogether, not just on another day.
  bool get off => !why.startsWith(_toDay);
}

const _toDay = 'To ';

/// Plays changes on Schedule: the list makes room and the new booking settles
/// into it (or one that was moved is lifted over to its new place), then each affected one, top to bottom, is nudged on while its time
/// turns over and says by how much it moved. One that was cancelled or went
/// to another day is struck through, says so and slides out first.
mixin _ScheduleMotion on ConsumerState<MobileScheduleScreen>, TickerProvider {
  static const _stepMs = 80;
  static const _rippleMs = 560;

  /// Longer than [CruMotion.standard]: cards cross half the screen here, and
  /// at 250 ms the urgent one looked like a jump.
  static const _roomMs = 440;
  static const _enterFromMs = 180;
  static const _enterMs = 380;

  /// A leaving card: time to read why, then out, and the list closes up.
  static const _readMs = 720;
  static const _outMs = 320;
  static const _tagTime = Duration(seconds: 5);

  late final _play = AnimationController(vsync: this, value: 1);
  late final _tag = AnimationController(vsync: this, value: 1);
  final _rowKeys = <String, GlobalKey>{};

  _DayChange? _change;

  /// When each part of [_change] runs, as parts of [_play].
  Animation<double> _room = kAlwaysCompleteAnimation;
  Animation<double> _enter = kAlwaysCompleteAnimation;
  Animation<double> _say = kAlwaysCompleteAnimation;
  Animation<double> _out = kAlwaysCompleteAnimation;
  Map<String, _RowMove> _moves = const {};

  /// Those carried over the others to their new place.
  Set<String> _lifted = const {};

  Timer? _soon;
  Timer? _tagsOff;
  String _waitingFor = '';
  bool _onScreen = false;

  void _disposeMotion() {
    _soon?.cancel();
    _tagsOff?.cancel();
    _play.dispose();
    _tag.dispose();
  }

  GlobalKey _rowKey(String id) => _rowKeys.putIfAbsent(id, GlobalKey.new);

  /// The day's slots at their real times, in order.
  List<_Slot> _slots(List<ApptItem> items, List<ScheduleItem> walkIns) {
    // Walk-ins have no length; a short slot keeps the gaps honest.
    const walkInSlot = Duration(minutes: 15);
    return [
      for (final i in items)
        (id: i.id, start: i.start, end: i.end, appt: i, walkIn: null),
      for (final w in walkIns)
        (
          id: w.id,
          start: w.time,
          end: w.time.add(walkInSlot),
          appt: null,
          walkIn: w,
        ),
    ];
  }

  /// Which of [slots] changed since they were last seen: the time each had,
  /// or null for one that is new to [day].
  Map<String, DateTime?> _changed(
    List<_Slot> slots,
    DateTime day,
    DateTime now,
  ) {
    final seen = _seen._at;
    // A walk-in whose visit has since been made is the same person.
    final tokens = <String, String>{
      for (final s
          in ref.read(dashboardDataProvider).schedule ?? const <ScheduleItem>[])
        if (s.visitId != null) s.visitId!: s.id,
    };
    final out = <String, DateTime?>{};
    for (final s in slots) {
      final was = seen[s.id];
      if (seen.containsKey(s.id) && _seen._left.contains(s.id)) {
        out[s.id] = null;
      } else if (was == null) {
        final made = s.appt?.visit.createdAt ?? s.start;
        if (ScheduleSeen._isNew(made, now) &&
            !seen.containsKey(tokens[s.id])) {
          out[s.id] = null;
        }
      } else if (!was.isAtSameMomentAs(s.start)) {
        out[s.id] = ApptsBuilder.sameDay(was, day) ? was : null;
      }
    }
    return out;
  }

  ScheduleSeen get _seen => ref.read(scheduleSeenProvider);

  /// Those last shown on [day] and no longer on it, each with why.
  List<(_Slot, String)> _gone(List<_Slot> slots, DateTime day) {
    final last = _seen._days[ApptsBuilder.dateOnly(day)];
    if (last == null) return const [];
    final here = {for (final s in slots) s.id};
    final away = [
      for (final s in last)
        if (!here.contains(s.id)) s,
    ];
    if (away.isEmpty) return const [];
    final visits = {
      for (final v in ref.read(allVisitsProvider).value ?? const <Visit>[])
        v.id: v,
    };
    final schedule = ref.read(dashboardDataProvider).schedule;
    String? why(_Slot s) {
      if (s.appt == null) {
        // Still in line under a visit made for them since, or not loaded.
        return schedule == null || schedule.any((i) => i.id == s.id)
            ? null
            : 'Removed';
      }
      final v = visits[s.id];
      if (v == null || v.isDeleted) return visits.isEmpty ? null : 'Removed';
      if (v.status == VisitStatus.cancelled) return 'Cancelled';
      return ApptsBuilder.sameDay(v.scheduledStart, day)
          ? null
          : '$_toDay${DateFormat('d MMM').format(v.scheduledStart)}';
    }

    final out = [
      for (final s in away)
        if (why(s) case final reason?) (s, reason),
    ];
    // Everything at once is another account or a reload, not news.
    final removed = out.where((g) => g.$2 == 'Removed').length;
    return removed > 1 && removed == last.length ? const [] : out;
  }

  /// The day as last seen, until its changes play; then as it is.
  List<_Slot> _shown(
    List<_Slot> slots,
    Map<String, DateTime?> changed,
    List<(_Slot, String)> gone,
  ) {
    if (changed.isEmpty && gone.isEmpty) return slots;
    return [
      for (final (s, _) in gone) s,
      for (final s in slots)
        if (!changed.containsKey(s.id))
          s
        else if (changed[s.id] case final was?)
          (
            id: s.id,
            start: was,
            end: was.add(s.end.difference(s.start)),
            appt: s.appt,
            walkIn: s.walkIn,
          ),
    ];
  }

  /// Plays [changed] once the day is on screen and has stopped changing:
  /// one urgent patient moves several visits, one write at a time.
  void _arm(
    Map<String, DateTime?> changed,
    List<(_Slot, String)> gone,
    List<_Slot> slots,
    List<_Line> before,
    DateTime day,
  ) {
    if (_change case final c? when !ApptsBuilder.sameDay(c.day, day)) {
      _endMotion();
    }
    if (changed.isEmpty && gone.isEmpty) {
      _seen._days[ApptsBuilder.dateOnly(day)] = slots;
    }
    if ((changed.isEmpty && gone.isEmpty) || !_onScreen) {
      _soon?.cancel();
      _waitingFor = '';
      return;
    }
    final what = [
      day,
      for (final s in slots)
        if (changed.containsKey(s.id)) '${s.id}@${s.start}',
      for (final (s, why) in gone) '${s.id} $why',
    ].join('|');
    _start = () => _begin(changed, gone, slots, before, day);
    if (what == _waitingFor) return;
    _waitingFor = what;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 350), _startSoon);
  }

  VoidCallback? _start;

  void _startSoon() {
    if (!mounted || !_onScreen) return;
    if (_play.isAnimating) {
      // The change on screen finishes first.
      _soon = Timer(const Duration(milliseconds: 100), _startSoon);
      return;
    }
    _start?.call();
  }

  void _begin(
    Map<String, DateTime?> changed,
    List<(_Slot, String)> gone,
    List<_Slot> slots,
    List<_Line> before,
    DateTime day,
  ) {
    final seen = _seen._at;
    for (final s in slots) {
      if (changed.containsKey(s.id)) seen[s.id] = s.start;
      _seen._left.remove(s.id);
    }
    _seen._left.addAll([for (final (s, _) in gone) s.id]);
    _seen._days[ApptsBuilder.dateOnly(day)] = slots;
    _waitingFor = '';
    _tagsOff?.cancel();

    final moved = [
      for (final s in [...slots]..sort((a, b) => a.start.compareTo(b.start)))
        if (changed[s.id] != null) s.id,
    ];
    final step = moved.isEmpty
        ? 0
        : math.min(_stepMs, _rippleMs ~/ moved.length);
    // Places among those there before and after: who passed whom.
    final here = {for (final s in slots) s.id};
    final was = [
      for (final l in before)
        if (l.slot != null && here.contains(l.key)) l.key,
    ];
    final order = [
      for (final s in [...slots]..sort((a, b) => a.start.compareTo(b.start)))
        if (was.contains(s.id)) s.id,
    ];
    int passed(String id) => order.indexOf(id) - was.indexOf(id);
    final up = {
      for (final id in moved)
        if (passed(id) < 0) id,
    };
    final lifted = up.isNotEmpty
        ? up
        : {
            for (final id in moved)
              if (passed(id) > 0) id,
          };
    final arrives = changed.containsValue(null);

    final leg = CruMotion.standard.inMilliseconds;
    // The times turn over as the cards land; with none on the way, at once.
    final wait = gone.isEmpty ? 0 : _readMs;
    // The list closes while the card is still on its way out.
    final room = gone.isEmpty ? 0 : wait + _outMs ~/ 2;
    final ripple = arrives
        ? room + _enterFromMs + _enterMs - 80
        : lifted.isNotEmpty
        ? room + _roomMs - 40
        : room;
    final total = [
      room + _roomMs,
      if (arrives) room + _enterFromMs + _enterMs,
      if (moved.isNotEmpty) ripple + step * (moved.length - 1) + leg,
    ].reduce(math.max);
    Animation<double> part(int from, int length, [Curve? curve]) =>
        CurvedAnimation(
          parent: _play,
          curve: Interval(
            from / total,
            math.min(1, (from + length) / total),
            curve: curve ?? CruMotion.curve,
          ),
        );
    setState(() {
      _room = part(room, _roomMs, Curves.easeInOutCubic);
      _enter = part(room + _enterFromMs, _enterMs);
      _say = part(0, leg);
      _out = part(wait, _outMs, Curves.easeInCubic);
      _lifted = lifted;
      _moves = {
        for (final (i, id) in moved.indexed)
          id: _RowMove(
            from: changed[id]!,
            later: seen[id]!.isAfter(changed[id]!),
            t: part(ripple + step * i, leg),
            tag: _tag,
          ),
      };
      _change = _DayChange(
        day: day,
        before: before,
        left: {for (final (s, why) in gone) s.id: why},
      );
      _tag.value = 1;
      _play.value = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final first = [
        for (final s in slots)
          if (changed.containsKey(s.id)) s,
        for (final (s, _) in gone) s,
      ]..sort((a, b) => a.start.compareTo(b.start));
      await _reveal(first.first.id);
      if (!mounted || _change == null) return;
      final time = CruMotion.of(context, Duration(milliseconds: total));
      if (time == Duration.zero) {
        _play.value = 1;
      } else {
        _play.duration = time;
        try {
          await _play.forward().orCancel;
        } on TickerCanceled {
          return;
        }
      }
      if (!mounted) return;
      // Drops what has left.
      setState(() {});
      _tagsOff = Timer(_tagTime, () {
        if (!mounted) return;
        _tag
            .animateTo(
              0,
              duration: CruMotion.of(context),
              curve: CruMotion.curve,
            )
            .whenComplete(() {
              if (mounted && _tag.value == 0) setState(_endMotion);
            });
      });
    });
  }

  /// Scrolls the first change into view when it is off the screen.
  Future<void> _reveal(String id) async {
    final row = _rowKeys[id]?.currentContext;
    final box = row?.findRenderObject();
    if (row == null || box is! RenderBox || !box.attached) return;
    final position = Scrollable.maybeOf(row)?.position;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (position == null || viewport == null) return;
    final at = viewport.getOffsetToReveal(box, 0).offset;
    final room =
        position.viewportDimension - MobileMetrics.bottom(context);
    final top = at - position.pixels;
    if (top >= 0 && top + box.size.height <= room) return;
    final to = (at - room * 0.25).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final time = CruMotion.of(context);
    if (time == Duration.zero) {
      position.jumpTo(to);
    } else {
      await position.animateTo(to, duration: time, curve: CruMotion.curve);
    }
  }

  void _endMotion() {
    _tagsOff?.cancel();
    _change = null;
    _moves = const {};
    _room = kAlwaysCompleteAnimation;
    _enter = kAlwaysCompleteAnimation;
    _say = kAlwaysCompleteAnimation;
    _out = kAlwaysCompleteAnimation;
    _lifted = const {};
    _play.value = 1;
    _tag.value = 1;
  }
}

/// A timeline line in motion: [fade] in or out, [enter] (a new booking
/// settling down into its place), [lift] (carried over others to a new one),
/// and a nudge on while its own time changes.
class _LineMotion extends StatelessWidget {
  const _LineMotion({
    super.key,
    required this.fade,
    required this.move,
    this.enter,
    this.lift,
    this.leave,
    required this.child,
  });

  final Animation<double> fade;
  final _RowMove? move;
  final Animation<double>? enter;
  final Animation<double>? lift;

  /// Sliding out of the day.
  final Animation<double>? leave;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: fade,
    child: AnimatedBuilder(
      animation: Listenable.merge([move?.t, enter, lift, leave]),
      builder: (context, child) {
        final e = enter?.value ?? 1;
        final l = lift?.value ?? 1;
        final up = l <= 0 || l >= 1 ? 0.0 : math.sin(l * math.pi);
        final t = move?.t.value ?? 1;
        // Out and back within the gap between two cards.
        final y = t <= 0 || t >= 1
            ? 0.0
            : math.sin(t * math.pi) *
                  (move!.later ? CruSpace.s6 : -CruSpace.s6);
        final scale = (0.94 + 0.06 * e) * (1 + 0.03 * up);
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.translationValues(
            CruSpace.s32 * 2 * (leave?.value ?? 0),
            y - CruSpace.s24 * (1 - e),
            0,
          )
            ..scaleByDouble(scale, scale, 1, 1),
          // Its time must not mix with those it passes over.
          child: ColoredBox(
            color: context.cru.surface.withValues(
              alpha: math.min(1, up * 4),
            ),
            child: child,
          ),
        );
      },
      child: child,
    ),
  );
}

/// A row's time. While [move] runs the old one rolls away and the new one
/// rolls in, with how far it moved under it.
class _RowTime extends StatelessWidget {
  const _RowTime({
    required this.time,
    required this.style,
    this.move,
    this.leave,
  });

  final DateTime time;
  final TextStyle style;
  final _RowMove? move;
  final _RowLeave? leave;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget text(DateTime at) {
      final (hm, meridiem) = DashFormat.timeParts(at);
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: hm, style: style),
            TextSpan(
              text: ' $meridiem',
              style: MobileType.micro.tint(c.label3),
            ),
          ],
        ),
        maxLines: 1,
      );
    }

    // A line opening under the time.
    Widget note(double t, String label, Color color, {String? spoken}) =>
        ClipRect(
          child: Align(
            alignment: Alignment.topLeft,
            heightFactor: t,
            child: Opacity(
              opacity: t,
              child: Text(
                label,
                semanticsLabel: spoken,
                maxLines: 1,
                style: MobileType.micro.w600.tabular.tint(color),
              ),
            ),
          ),
        );

    if (leave case final l?) {
      return AnimatedBuilder(
        animation: l.say,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [text(time), note(l.say.value, l.why, c.label2)],
        ),
      );
    }
    final m = move;
    if (m == null) return text(time);
    final later = m.later;
    final amount = DashFormat.minutes(
      time.difference(m.from).inMinutes.abs(),
    );
    return AnimatedBuilder(
      animation: Listenable.merge([m.t, m.tag]),
      builder: (context, _) {
        final t = m.t.value;
        final tag = t * m.tag.value;
        final way = later ? 1.0 : -1.0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                if (t < 1)
                  ExcludeSemantics(
                    child: Opacity(
                      opacity: (1 - t * 2).clamp(0, 1),
                      child: Transform.translate(
                        offset: Offset(0, CruSpace.s16 * t * way),
                        child: text(m.from),
                      ),
                    ),
                  ),
                Opacity(
                  opacity: (t * 2 - 1).clamp(0, 1),
                  child: Transform.translate(
                    offset: Offset(0, -CruSpace.s16 * (1 - t) * way),
                    child: text(time),
                  ),
                ),
              ],
            ),
            note(
              tag,
              '${later ? '+' : '\u2212'}$amount',
              later ? c.amberText : c.label2,
              spoken: 'Moved $amount ${later ? 'later' : 'earlier'}',
            ),
          ],
        );
      },
    );
  }
}

/// Where a line was and is, as places in the two orders (null: not there).
class _LinePlace extends ParentDataWidget<_LineData> {
  const _LinePlace({
    super.key,
    required this.before,
    required this.after,
    required this.moved,
    required super.child,
  });

  final int? before;
  final int? after;

  /// Its own time changed, so it passes over those that only make room.
  final bool moved;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _LineData;
    if (data.before == before &&
        data.after == after &&
        data.moved == moved) {
      return;
    }
    data
      ..before = before
      ..after = after
      ..moved = moved;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _Timeline;
}

class _LineData extends ContainerBoxParentData<RenderBox> {
  int? before;
  int? after;
  bool moved = false;
}

/// The day's lines under each other, every line gliding from its old place
/// to its new one as [t] runs. At 1 it is a plain column.
class _Timeline extends MultiChildRenderObjectWidget {
  const _Timeline({required this.t, required super.children});

  final Animation<double> t;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTimeline(t);

  @override
  void updateRenderObject(BuildContext context, _RenderTimeline render) =>
      render.t = t;
}

class _RenderTimeline extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LineData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LineData> {
  _RenderTimeline(this._t);

  Animation<double> _t;
  set t(Animation<double> value) {
    if (identical(value, _t)) return;
    if (attached) _t.removeListener(markNeedsLayout);
    _t = value;
    if (attached) _t.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _t.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _t.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LineData) child.parentData = _LineData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final lines = getChildrenAsList();
    for (final child in lines) {
      child.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
    }
    _LineData of(RenderBox b) => b.parentData! as _LineData;
    // Tops of every line in one of the two orders, and the whole height.
    (Map<RenderBox, double>, double) stack(int? Function(_LineData) place) {
      final there = [
        for (final b in lines)
          if (place(of(b)) != null) b,
      ]..sort((a, b) => place(of(a))!.compareTo(place(of(b))!));
      final tops = <RenderBox, double>{};
      var y = 0.0;
      for (final b in there) {
        tops[b] = y;
        y += b.size.height;
      }
      return (tops, y);
    }

    final t = _t.value;
    final (after, height) = stack((d) => d.after);
    final (before, oldHeight) = t < 1
        ? stack((d) => d.before)
        : (const <RenderBox, double>{}, height);
    for (final b in lines) {
      final to = after[b] ?? before[b] ?? 0;
      of(b).offset = Offset(0, ui.lerpDouble(before[b] ?? to, to, t)!);
    }
    size = constraints.constrain(
      Size(width, ui.lerpDouble(oldHeight, height, t)!),
    );
  }

  @override
  double computeMinIntrinsicHeight(double width) => _heightFor(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _heightFor(width);

  double _heightFor(double width) => getChildrenAsList()
      .where((b) => (b.parentData! as _LineData).after != null)
      .fold(0, (sum, b) => sum + b.getMaxIntrinsicHeight(width));

  @override
  void paint(PaintingContext context, Offset offset) {
    // In passing, one that was moved is above those making room for it, and
    // one going up the list (the urgent patient) is above them all.
    int layer(RenderBox b) {
      final d = b.parentData! as _LineData;
      final (was, to) = (d.before, d.after);
      if (_t.value >= 1 || !d.moved || was == null || to == null) return 0;
      return to < was ? 2 : 1;
    }

    for (final pass in const [0, 1, 2]) {
      for (final b in getChildrenAsList()) {
        if (layer(b) != pass) continue;
        context.paintChild(b, offset + (b.parentData! as _LineData).offset);
      }
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

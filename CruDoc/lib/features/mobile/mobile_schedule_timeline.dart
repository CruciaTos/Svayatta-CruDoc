part of 'mobile_schedule.dart';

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
                color: c.canvas,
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
                color: c.canvas,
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
const double _rowLead = CruSpace.s10;

/// The time column. Wider than the desktop's, because the phone sets the
/// time larger and the meridiem rides beside it.
const double _timeColumn = 72;

/// Space between the time and the name.
const double _timeGap = CruSpace.s8;

/// One stop on the timeline: the dot and the time on the left and, to the
/// right, its own rounded card: an optional "1 h free" line above, then the dot, the time, the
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
    required this.onTap,
    required this.onMore,
    this.status,
    this.badge,
    this.next = false,
    this.struck = false,
    this.gapLabel,
    this.swipe,
    this.more,
    this.map,
    this.growId,
  });

  /// The card as a [GrowCard], for a screen that opens out of it.
  final String? growId;

  /// Where a home visit is: the opened card shows the map behind its text.
  final VisitPlace? map;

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

  final VoidCallback onTap;
  final VoidCallback onMore;
  final String? gapLabel;
  final MobileSwipeAction? swipe;

  @override
  State<_TimelineTile> createState() => _TimelineTileState();
}

class _TimelineTileState extends State<_TimelineTile> {
  bool _open = false;

  /// The opened card's buttons and margins, which the map stays clear of.
  static const _mapFoot = 54.0;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final time = w.time, dot = w.dot, title = w.title, detail = w.detail;
    final badge = w.badge, status = w.status, struck = w.struck;
    final first = w.first, last = w.last;
    final gapLabel = w.gapLabel, swipe = w.swipe, onMore = w.onMore;
    final c = context.cru;
    final (hm, meridiem) = DashFormat.timeParts(time);
    final now = dot == CruDotKind.now;
    final quiet = dot == CruDotKind.done || dot == CruDotKind.inactive;

    // The card: its own rounded white box with a soft shadow, holding the
    // name, tags, status, chevron and the opened details.
    Widget face({bool map = true}) => Material(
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
            // Behind the text, down to the buttons.
            if (map && _open && w.map != null)
              Positioned.fill(
                bottom: _mapFoot,
                child: _TileMap(place: w.map!, fill: now ? c.accentWash : c.surface),
              ),
            Column(
          key: const ValueKey('body'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      CruSpace.s16,
                      CruSpace.s12,
                      0,
                      CruSpace.s12,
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
                                    style: MobileType.caption.tabular.tint(
                                      c.label2,
                                    ),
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
                  status,
                ],
                CruIconButton(
                  icon: CruIcons.chevronRight,
                  semanticLabel: 'More for $title',
                  size: CruSize.squareButton,
                  iconSize: 18,
                  onPressed: () {
                    MobileHaptics.tap();
                    onMore();
                  },
                ),
                const SizedBox(width: CruSpace.s4),
              ],
            ),
            AnimatedSize(
              duration: CruMotion.of(context, CruMotion.standard),
              curve: CruMotion.curve,
              alignment: Alignment.topCenter,
              child: _open && w.more != null
                  ? Padding(
                      padding: const EdgeInsets.only(
                        left: CruSpace.s16,
                        right: CruSpace.s16,
                        bottom: CruSpace.s12,
                      ),
                      child: w.more,
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
          ],
        ),
      ),
    );

    final card = switch (w.growId) {
      final id? => GrowCard(
        id: id,
        face: (_) => face(),
        // One live map at a time.
        copy: (_) => face(map: false),
      ),
      null => face(),
    };

    final cardRadius = BorderRadius.circular(MobileCard.radius);
    final row = IntrinsicHeight(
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
                          now ? c.accentText : (quiet ? c.label2 : c.label),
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
              padding: const EdgeInsets.fromLTRB(
                0,
                CruSpace.s4,
                CruSpace.s16,
                CruSpace.s4,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: cardRadius,
                  boxShadow: c.isEvening
                      ? null
                      : [
                          ...c.cardShadow,
                          BoxShadow(
                            color: c.label.withValues(alpha: 0.1),
                            blurRadius: CruSpace.s12,
                            offset: const Offset(0, CruSpace.s4),
                          ),
                        ],
                ),
                // The swipe's action sits behind the card's rounded
                // corners, so it is clipped to them.
                child: DecoratedBox(
                  // Evening has no shadow: a hairline edge instead.
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: cardRadius,
                    border: c.isEvening
                        ? Border.all(color: c.cardBorder)
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: cardRadius,
                    child: MobileSwipeRow(action: swipe, child: card),
                  ),
                ),
              ),
            ),
          ),
        ],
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
        row,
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

/// The map behind an opened home visit. Nothing while its place is unknown.
class _TileMap extends ConsumerWidget {
  const _TileMap({required this.place, required this.fill});

  final VisitPlace place;
  final Color fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final point = ref.watch(visitPointProvider(place)).value;
    if (point == null || !canDrawVisitMap) return const SizedBox.shrink();
    // accentWash is see-through: the scrim needs a solid colour.
    final solid = Color.alphaBlend(fill, context.cru.surface);
    return Stack(
      fit: StackFit.expand,
      children: [
        VisitMapBackdrop(point: point),
        MapScrim(start: solid, end: solid),
      ],
    );
  }
}

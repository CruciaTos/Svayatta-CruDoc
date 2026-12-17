part of 'scan_review_page.dart';

/// How this device's reading of a photo stands.
class _ReadStatus extends StatelessWidget {
  const _ReadStatus(this.status);

  final ScanReadStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final (label, said) = switch (status) {
      ScanReadStatus.reading => ('Reading', 'Reading the text on this photo'),
      ScanReadStatus.read => ('Read', 'The text on this photo has been read'),
      ScanReadStatus.noText => ('No text', 'No text found on this photo'),
      ScanReadStatus.failed => (
        'Not read',
        "This photo's text could not be read",
      ),
    };
    final Widget? mark = switch (status) {
      ScanReadStatus.reading => SizedBox.square(
        dimension: CruSpace.s12,
        child: CircularProgressIndicator(strokeWidth: 1.5, color: c.label2),
      ),
      ScanReadStatus.read => CruIcon(CruIcons.check, size: 16, color: c.green),
      ScanReadStatus.noText || ScanReadStatus.failed => null,
    };
    return Semantics(
      container: true,
      label: said,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mark != null) ...[mark, const SizedBox(width: CruSpace.s6)],
          Text(label, style: MobileType.subhead.tint(c.label2)),
        ],
      ),
    );
  }
}

/// One photo filling the page: its remove button, whose it is on the lower
/// left, and its note.
///
/// The note is "the same box" (design/motion-transitions.md): the "Add note"
/// button on the picture grows into the card under it while the picture
/// makes room, and shrinks back into the button. [presence] is how far that
/// has gone.
class _PhotoPage extends ImplicitlyAnimatedWidget {
  const _PhotoPage({
    super.key,
    required this.shot,
    required this.number,
    required this.others,
    required this.enabled,
    required this.presence,
    required this.noteHeight,
    required this.writingHeight,
    required this.buttonWidth,
    required this.compact,
    required this.assist,
    required this.hint,
    required this.onHint,
    required this.onAccept,
    required this.onSarvam,
    required this.onSuggestion,
    required this.turns,
    required this.flip,
    required this.onOpen,
    required this.onRemove,
    required this.onPatient,
    required this.onUseForAll,
    required this.onNote,
    required this.onNoteDone,
    required super.duration,
    super.curve,
  });

  final _Shot shot;
  final int number;
  final bool others;
  final bool enabled;
  final double presence;
  final double noteHeight;

  /// The note's usual room, which it never has to give up to the photo.
  final double writingHeight;

  /// The note button's width on the picture.
  final double buttonWidth;
  final bool compact;
  final _NoteAssist assist;
  final ScanPatientHint? hint;
  final VoidCallback onHint;
  final VoidCallback onAccept;
  final VoidCallback onSarvam;
  final VoidCallback onSuggestion;
  final double turns;
  final double flip;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  final VoidCallback onPatient;
  final VoidCallback onUseForAll;
  final VoidCallback onNote;
  final VoidCallback onNoteDone;

  @override
  ImplicitlyAnimatedWidgetState<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends AnimatedWidgetBaseState<_PhotoPage> {
  Tween<double>? _presence;
  Tween<double>? _height;
  Tween<double>? _button;
  Tween<double>? _turns;
  Tween<double>? _flip;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    Tween<double> make(dynamic v) => Tween<double>(begin: v as double);
    _presence = visitor(_presence, widget.presence, make) as Tween<double>?;
    _height = visitor(_height, widget.noteHeight, make) as Tween<double>?;
    _button = visitor(_button, widget.buttonWidth, make) as Tween<double>?;
    _turns = visitor(_turns, widget.turns, make) as Tween<double>?;
    _flip = visitor(_flip, widget.flip, make) as Tween<double>?;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final shot = widget.shot;
    final patient = shot.patient;
    final p = _presence!.evaluate(animation).clamp(0.0, 1.0);
    final wanted = _height!.evaluate(animation);
    final buttonWidth = _button!.evaluate(animation);
    final turn = _turns!.evaluate(animation);
    final flip = _flip!.evaluate(animation);
    final width = shot.page.width.toDouble();
    final height = shot.page.height.toDouble();

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _pagePad,
        vertical: CruSpace.s8,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final all = box.biggest;
          // A long note grows into the photo's room only so far, and gives
          // it back when the keyboard needs it.
          final noteHeight = math.min(
            wanted,
            math.min(
              all.height,
              math.max(widget.writingHeight, all.height * 0.55),
            ),
          );
          // The picture gives the note its room as the note takes shape.
          final area = Size(
            all.width,
            math.max(40, all.height - (noteHeight + CruSpace.s8) * p),
          );
          final angle = turn * math.pi / 2;
          final onSide = math.pow(math.sin(angle), 2).toDouble();
          // Fitted upright, fitted on its side, and between while turning.
          final size = lerpDouble(
            math.min(area.width / width, area.height / height),
            math.min(area.width / height, area.height / width),
            onSide,
          )!;
          final rect = Rect.fromCenter(
            center: area.center(Offset.zero),
            width: lerpDouble(width, height, onSide)! * size,
            height: lerpDouble(height, width, onSide)! * size,
          );
          // On a narrow photo the note button moves out into the margin
          // rather than squeeze or cover the patient's chip.
          final chipLeft = rect.left + CruSpace.s8;
          double chipWidth(String name) {
            final painter = TextPainter(
              text: TextSpan(text: name, style: _drawn(context)),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final width = painter.width;
            painter.dispose();
            // The icon, its gap, the sides and the outline.
            return width +
                16 +
                _pillGap(widget.compact) +
                _pillInset(widget.compact) * 2 +
                2;
          }

          // Enough for "Assign patient", or a shorter name.
          const unassigned = 'Assign patient';
          final keep = math.min(
            chipWidth(unassigned),
            chipWidth(patient?.fullName ?? unassigned),
          );
          final buttonRight = math.min(
            all.width,
            math.max(
              rect.right - CruSpace.s8,
              chipLeft + keep + CruSpace.s8 + buttonWidth,
            ),
          );
          // Beside the button the chip moves out the other way if that is
          // still not enough; with the note open it is alone, and may reach
          // past a small photo.
          final besideLeft = math.max(
            0.0,
            math.min(chipLeft, buttonRight - buttonWidth - CruSpace.s8 - keep),
          );
          final beside = math.max(
            96.0,
            buttonRight - buttonWidth - CruSpace.s8 - besideLeft,
          );
          final alone = math.max(
            96.0,
            math.min(
              all.width - chipLeft,
              math.max(rect.width - CruSpace.s16, 240),
            ),
          );
          final button = Rect.fromLTWH(
            buttonRight - buttonWidth,
            rect.bottom - CruSpace.s8 - 44,
            buttonWidth,
            44,
          );
          final card = Rect.fromLTWH(
            0,
            all.height - noteHeight,
            all.width,
            noteHeight,
          );
          // The suggested patient sits above the patient's chip, clear of
          // the remove button, and only where the photo's room allows.
          final hint = widget.hint;
          final hintBottom = rect.bottom - CruSpace.s8 * 2 - 44;
          final hintTop = hintBottom - _hintHeight;
          final removeLeft = math.max(0.0, rect.left - 4);
          final removeTop = math.max(0.0, rect.top - 4);
          final besideRemove = hintTop < removeTop + 36 + CruSpace.s4;
          final hintLeft = besideRemove
              ? math.max(rect.left + CruSpace.s8, removeLeft + 36 + CruSpace.s8)
              : rect.left + CruSpace.s8;
          final hinted =
              hint != null && hintTop >= 0 && all.width - hintLeft >= 120;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: area.width,
                height: area.height,
                child: Semantics(
                  label: 'Photo ${widget.number}. Tap to see it full screen.',
                  image: true,
                  child: GestureDetector(
                    onTap: widget.onOpen,
                    child: Transform.scale(
                      scaleX: flip,
                      scaleY: 1,
                      child: Transform.rotate(
                        angle: angle,
                        child: OverflowBox(
                          minWidth: width * size,
                          maxWidth: width * size,
                          minHeight: height * size,
                          maxHeight: height * size,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              CruRadius.control,
                            ),
                            child: Image.memory(
                              shot.page.jpeg,
                              fit: BoxFit.fill,
                              cacheWidth: 1200,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: math.max(0, rect.left - 4),
                top: math.max(0, rect.top - 4),
                child: CruPressable(
                  onTap: widget.onRemove,
                  semanticLabel: 'Remove photo ${widget.number}',
                  builder: (context, _) => Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.65),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const CruIcon(
                      CruIcons.close,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: lerpDouble(besideLeft, chipLeft, p),
                bottom: all.height - rect.bottom + CruSpace.s8,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: lerpDouble(beside, alone, p)!,
                  ),
                  child: _PatientChip(
                    compact: widget.compact,
                    patient: patient,
                    number: widget.number,
                    holdable: patient != null && widget.others,
                    fill: patient == null
                        ? c.accent
                        : Colors.black.withValues(alpha: 0.7),
                    onTap: widget.onPatient,
                    onHeld: widget.onUseForAll,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: all.height - hintBottom,
                height: _hintHeight,
                child: CustomSingleChildLayout(
                  delegate: _HintPlace(
                    left: hintLeft,
                    least: besideRemove ? removeLeft + 36 + CruSpace.s8 : 0,
                  ),
                  child: AnimatedSwitcher(
                    duration: CruMotion.of(context, CruMotion.fast),
                    switchInCurve: CruMotion.curve,
                    switchOutCurve: CruMotion.curve.flipped,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.bottomLeft,
                      children: [...previous, ?current],
                    ),
                    child: hinted
                        ? _HintChip(
                            key: ValueKey(
                              '${hint.kind.name} ${hint.label} ${hint.suffix}',
                            ),
                            hint: hint,
                            onTap: widget.onHint,
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
              Positioned.fromRect(
                rect: Rect.lerp(button, card, p)!,
                child: _NoteBox(
                  shot: shot,
                  number: widget.number,
                  enabled: widget.enabled,
                  presence: p,
                  cardSize: card.size,
                  compact: widget.compact,
                  assist: widget.assist,
                  onTap: widget.onNote,
                  onDone: widget.onNoteDone,
                  onAccept: widget.onAccept,
                  onSarvam: widget.onSarvam,
                  onSuggestion: widget.onSuggestion,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Starts the suggestion at [left], sliding back (never past [least], the
/// remove button) when its words need the width.
class _HintPlace extends SingleChildLayoutDelegate {
  const _HintPlace({required this.left, required this.least});

  final double left;
  final double least;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - least),
        maxHeight: constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    math.max(least, math.min(left, size.width - childSize.width)),
    size.height - childSize.height,
  );

  @override
  bool shouldRelayout(_HintPlace old) => old.left != left || old.least != least;
}

/// Whose photo it is. A tap chooses; held for three and a half seconds,
/// this patient becomes every photo's.
class _PatientChip extends StatefulWidget {
  const _PatientChip({
    required this.compact,
    required this.patient,
    required this.number,
    required this.holdable,
    required this.fill,
    required this.onTap,
    required this.onHeld,
  });

  final bool compact;
  final Patient? patient;
  final int number;
  final bool holdable;
  final Color fill;
  final VoidCallback onTap;
  final VoidCallback onHeld;

  @override
  State<_PatientChip> createState() => _PatientChipState();
}

class _PatientChipState extends State<_PatientChip>
    with SingleTickerProviderStateMixin {
  static const _hold = Duration(milliseconds: 3500);

  /// Let go sooner than this and it was a tap.
  static const _tap = 0.15;

  late final AnimationController _held =
      AnimationController(vsync: this, duration: _hold)
        ..addStatusListener((status) {
          if (status != AnimationStatus.completed) return;
          _done = true;
          widget.onHeld();
        });
  bool _done = false;

  @override
  void dispose() {
    _held.dispose();
    super.dispose();
  }

  void _down(TapDownDetails _) {
    _done = false;
    if (widget.holdable) _held.forward(from: 0);
  }

  void _up(TapUpDetails _) {
    final far = _held.value;
    _held.reset();
    // Held to the end it has done its work; given up halfway, nothing.
    if (!_done && (!widget.holdable || far < _tap)) widget.onTap();
  }

  void _cancel() {
    if (!_done) _held.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final patient = widget.patient;
    return Semantics(
      button: true,
      label: patient == null
          ? 'Assign a patient to photo ${widget.number}'
          : 'Patient: ${patient.fullName}. Change.',
      onTap: widget.onTap,
      onLongPressHint: widget.holdable ? 'use for all photos' : null,
      onLongPress: widget.holdable ? widget.onHeld : null,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: _down,
        onTapUp: _up,
        onTapCancel: _cancel,
        child: AnimatedBuilder(
          animation: _held,
          builder: (context, _) {
            final holding = _held.value >= _tap;
            return Container(
              height: 44,
              clipBehavior: Clip.antiAlias,
              decoration: ShapeDecoration(
                color: widget.fill,
                shape: StadiumBorder(
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                ),
              ),
              child: Stack(
                children: [
                  // Fills while held: how far there is to go.
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: _held.value,
                      child: ColoredBox(
                        color: Colors.white.withValues(alpha: 0.28),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _pillInset(widget.compact),
                    ),
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CruIcon(
                            CruIcons.user,
                            size: 16,
                            color: Colors.white,
                          ),
                          SizedBox(width: _pillGap(widget.compact)),
                          Flexible(
                            child: Text(
                              holding
                                  ? 'Hold for all photos'
                                  : patient?.fullName ?? 'Assign patient',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MobileType.subhead.tint(Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The suggested patient: violet as read by machine, amber when the page
/// names someone else than the one chosen.
class _HintChip extends StatelessWidget {
  const _HintChip({super.key, required this.hint, required this.onTap});

  final ScanPatientHint hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const c = CruColors.day;
    final differs = hint.kind == ScanHintKind.differs;
    final ink = differs ? c.amberText : c.ai;
    final style = MobileType.subhead
        .tint(ink)
        .copyWith(fontWeight: FontWeight.w600, fontFeatures: CruType.tabular);
    final suffix = hint.suffix;
    return CruPressable(
      onTap: onTap,
      semanticLabel: switch (hint.kind) {
        ScanHintKind.confident || ScanHintKind.fromPhoto =>
          'Suggested patient: ${hint.label}${suffix ?? ''} Tap to assign.',
        _ => hint.label,
      },
      builder: (context, _) => Container(
        height: _hintHeight,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: differs ? c.amberTint : c.surface,
          shape: StadiumBorder(
            side: BorderSide(color: ink.withValues(alpha: 0.35)),
          ),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(
              switch (hint.kind) {
                ScanHintKind.confident ||
                ScanHintKind.fromPhoto => CruIcons.check,
                ScanHintKind.choices => CruIcons.userCheck,
                ScanHintKind.add => CruIcons.userPlus,
                ScanHintKind.differs => CruIcons.warning,
              },
              size: 16,
              color: ink,
            ),
            const SizedBox(width: CruSpace.s8),
            Flexible(
              child: Text(
                hint.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (suffix != null)
              Text(
                suffix,
                maxLines: 1,
                style: style.copyWith(fontWeight: FontWeight.w400),
              ),
          ],
        ),
      ),
    );
  }
}

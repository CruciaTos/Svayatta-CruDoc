part of 'scan_review_page.dart';

/// The note's box at any point between the button on the picture
/// ([presence] 0) and the card under it (1).
class _NoteBox extends StatelessWidget {
  const _NoteBox({
    required this.shot,
    required this.number,
    required this.enabled,
    required this.presence,
    required this.cardSize,
    required this.compact,
    required this.assist,
    required this.onTap,
    required this.onDone,
    required this.onAccept,
    required this.onSarvam,
    required this.onSuggestion,
  });

  final _Shot shot;
  final int number;
  final bool enabled;
  final double presence;
  final Size cardSize;
  final bool compact;
  final _NoteAssist assist;
  final VoidCallback onTap;
  final VoidCallback onDone;
  final VoidCallback onAccept;
  final VoidCallback onSarvam;
  final VoidCallback onSuggestion;

  @override
  Widget build(BuildContext context) {
    final p = presence;
    final text = shot.note.text.trim();
    final preview = assist.preview;
    final buttons = shot.writing || assist.pending || assist.sarvamBusy;
    final box = Container(
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        color: Color.lerp(Colors.black.withValues(alpha: 0.7), Colors.white, p),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            lerpDouble(22, CruRadius.control, p)!,
          ),
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.35 * (1 - p)),
          ),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The button's own face leaves as the box opens...
          if (p < 1)
            Opacity(
              opacity: (1 - p / 0.4).clamp(0.0, 1.0),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedSwitcher(
                  duration: CruMotion.of(context, CruMotion.fast),
                  switchInCurve: CruMotion.curve,
                  child: Row(
                    key: ValueKey(assist.pending),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CruIcon(
                        assist.pending ? CruIcons.sparkle : CruIcons.pen,
                        size: 16,
                        color: assist.pending ? context.cru.ai : Colors.white,
                      ),
                      SizedBox(width: _pillGap(compact)),
                      Text(
                        assist.pending ? 'Suggested note' : 'Add note',
                        style: MobileType.subhead.tint(Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // ...and the card, laid out full size and scaled with the box,
          // arrives once it is mostly open.
          if (p > 0 || shot.writing)
            Opacity(
              opacity: ((p - 0.35) / 0.5).clamp(0.0, 1.0),
              child: FittedBox(
                child: SizedBox(
                  width: cardSize.width,
                  height: cardSize.height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedSwitcher(
                        duration: CruMotion.of(context, CruMotion.fast),
                        switchInCurve: CruMotion.curve,
                        child: shot.writing
                            ? _NoteEditor(
                                key: const ValueKey('writing'),
                                shot: shot,
                                enabled: enabled,
                                suggestion: preview,
                                onSuggestion: onSuggestion,
                                onDone: onDone,
                              )
                            : _NoteText(
                                key: const ValueKey('written'),
                                text: text,
                                buttons: buttons,
                                suggestion: preview,
                                onSuggestion: onSuggestion,
                              ),
                      ),
                      // The same corner whether writing or done.
                      Positioned(
                        top: CruSpace.s6,
                        right: CruSpace.s6,
                        child: AnimatedSwitcher(
                          duration: CruMotion.of(context, CruMotion.fast),
                          switchInCurve: CruMotion.curve,
                          switchOutCurve: CruMotion.curve.flipped,
                          child: buttons
                              ? _NoteActions(
                                  assist: assist,
                                  enabled: enabled,
                                  onAccept: onAccept,
                                  onSarvam: onSarvam,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (shot.writing) return box;
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: text.isNotEmpty
          ? 'Note on photo $number: $text. Change it.'
          : assist.pending
          ? 'Suggested note for photo $number. Read it.'
          : 'Add a note to photo $number',
      builder: (context, _) => box,
    );
  }
}

/// A written note, read at a glance.
class _NoteText extends StatelessWidget {
  const _NoteText({
    super.key,
    required this.text,
    required this.buttons,
    required this.suggestion,
    required this.onSuggestion,
  });

  final String text;

  /// The note's buttons have its top right corner.
  final bool buttons;
  final String? suggestion;
  final VoidCallback onSuggestion;

  @override
  Widget build(BuildContext context) {
    final offered = suggestion;
    final padding = EdgeInsets.fromLTRB(
      CruSpace.s16,
      CruSpace.s12,
      buttons ? _noteActionsRoom : CruSpace.s12,
      CruSpace.s12,
    );
    if (offered != null) {
      return Padding(
        padding: padding,
        child: _Suggested(text: offered, onTap: onSuggestion),
      );
    }
    // While the box is still the editor's height, keep to the top.
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: MobileType.subhead.tint(Colors.black),
              ),
            ),
            if (!buttons) ...[
              const SizedBox(width: CruSpace.s8),
              const CruIcon(CruIcons.pen, size: 16, color: Colors.black54),
            ],
          ],
        ),
      ),
    );
  }
}

/// A suggested note: shown where the note goes, marked as not yet part of it.
class _Suggested extends StatelessWidget {
  const _Suggested({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const c = CruColors.day;
    return TextFieldTapRegion(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.expand(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CruIcon(CruIcons.sparkle, size: 14, color: c.ai),
                    const SizedBox(width: CruSpace.s4),
                    Text('Suggested', style: MobileType.micro.tint(c.ai)),
                  ],
                ),
                const SizedBox(height: CruSpace.s4),
                Text(
                  text,
                  style: MobileType.subhead
                      .tint(c.label2)
                      .copyWith(fontFeatures: CruType.tabular),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Accept the suggested note, or have Sarvam read the page.
class _NoteActions extends StatelessWidget {
  const _NoteActions({
    required this.assist,
    required this.enabled,
    required this.onAccept,
    required this.onSarvam,
  });

  final _NoteAssist assist;
  final bool enabled;
  final VoidCallback onAccept;
  final VoidCallback onSarvam;

  @override
  Widget build(BuildContext context) {
    const c = CruColors.day;
    final accept = enabled && assist.pending;
    final sarvam = enabled && !assist.sarvamBusy && !assist.sarvamRead;
    final spent = c.label3.withValues(alpha: 0.5);
    // Pressing them leaves the keyboard where it is.
    return TextFieldTapRegion(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _NoteAction(
            icon: CruIcons.check,
            label: 'Accept suggestion',
            fill: accept ? c.label : c.inset,
            ink: accept ? c.surface : spent,
            busy: assist.reading,
            onTap: accept ? onAccept : null,
          ),
          const SizedBox(width: CruSpace.s4),
          _NoteAction(
            logo: 'assets/images/sarvam/sarvam_black.png',
            label: assist.sarvamRead
                ? 'Already read with Sarvam'
                : 'Read with Sarvam',
            fill: Colors.white,
            ink: Colors.black,
            busy: assist.sarvamBusy,
            onTap: sarvam ? onSarvam : null,
          ),
        ],
      ),
    );
  }
}

/// One round button in a note's corner.
class _NoteAction extends StatelessWidget {
  const _NoteAction({
    this.icon,
    this.logo,
    required this.label,
    required this.fill,
    required this.ink,
    required this.busy,
    required this.onTap,
  });

  final CruIconData? icon;

  /// An image asset shown in place of [icon] (the Sarvam logo).
  final String? logo;
  final String label;
  final Color fill;
  final Color ink;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final button = CruPressable(
      onTap: onTap,
      semanticLabel: busy ? '$label, reading' : label,
      tooltip: label,
      builder: (context, _) => SizedBox.square(
        dimension: _noteActionSize,
        child: Center(
          child: AnimatedContainer(
            duration: CruMotion.of(context, CruMotion.fast),
            curve: CruMotion.curve,
            width: CruSize.profileCapsule,
            height: CruSize.profileCapsule,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: fill,
              shape: const CircleBorder(),
            ),
            child: busy
                ? SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: CruColors.day.ai,
                    ),
                  )
                : logo != null
                ? Opacity(
                    opacity: onTap == null ? 0.4 : 1,
                    child: Image.asset(
                      logo!,
                      width: 20,
                      height: 20,
                      fit: BoxFit.contain,
                      semanticLabel: 'Sarvam AI',
                    ),
                  )
                : CruIcon(icon!, size: 18, color: ink),
          ),
        ),
      ),
    );
    if (onTap != null) return button;
    // A button that is off takes its tap rather than passing it to the note.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: button,
    );
  }
}

/// Writing the note: the keyboard's key starts a new line, lines can be
/// bulleted, and it holds [kFileNoteLimit] letters ([kSarvamNoteLimit] once
/// it has what Sarvam wrote).
class _NoteEditor extends StatelessWidget {
  const _NoteEditor({
    super.key,
    required this.shot,
    required this.enabled,
    required this.suggestion,
    required this.onSuggestion,
    required this.onDone,
  });

  final _Shot shot;
  final bool enabled;

  /// Shown over the writing until accepted or typed past.
  final String? suggestion;
  final VoidCallback onSuggestion;
  final VoidCallback onDone;

  int get _limit => scanNoteLimit(shot.note.text, sarvam: shot.longNote);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s12,
              _noteActionsRoom,
              0,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Out of sight, but still there to type into, while a
                // suggestion has its place.
                Opacity(
                  opacity: suggestion == null ? 1 : 0,
                  child: ListenableBuilder(
                    listenable: shot.note,
                    builder: (context, _) => TextField(
                      controller: shot.note,
                      focusNode: shot.noteFocus,
                      enabled: enabled,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      maxLength: _limit,
                      inputFormatters: const [NoteListFormatter()],
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      textAlignVertical: TextAlignVertical.top,
                      cursorColor: Colors.black,
                      style: MobileType.subhead.tint(Colors.black),
                      decoration: InputDecoration.collapsed(
                        hintText: 'e.g. Mouth cleanup done',
                        hintStyle: MobileType.subhead.tint(Colors.black45),
                      ).copyWith(counterText: ''),
                    ),
                  ),
                ),
                if (suggestion != null)
                  _Suggested(text: suggestion!, onTap: onSuggestion),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: Row(
            children: [
              const SizedBox(width: CruSpace.s8),
              CruPressable(
                onTap: () => shot.note.value = NoteListFormatter.toggle(
                  shot.note.value,
                  limit: _limit,
                ),
                semanticLabel: 'Bulleted list',
                builder: (context, _) => const SizedBox.square(
                  dimension: 40,
                  child: Icon(
                    PhosphorIconsRegular.listBullets,
                    size: 20,
                    color: Colors.black87,
                  ),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              ListenableBuilder(
                listenable: shot.note,
                builder: (context, _) => Text(
                  '${shot.note.text.characters.length} / $_limit',
                  style: MobileType.caption
                      .tint(Colors.black54)
                      .copyWith(fontFeatures: CruType.tabular),
                ),
              ),
              // What Sarvam wrote carries its credit.
              if (shot.longNote) ...[
                const SizedBox(width: CruSpace.s12),
                const Flexible(
                  child: PoweredBySarvam(
                    label: 'Read by Sarvam AI',
                    color: Colors.black54,
                  ),
                ),
              ],
              const Spacer(),
              CruPressable(
                onTap: onDone,
                semanticLabel: 'Finish the note',
                builder: (context, _) => Container(
                  height: 40,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
                  child: Text(
                    'Done',
                    style: MobileType.subhead
                        .tint(MobileBlue.neon)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

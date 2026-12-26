import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

typedef PhysioTone = TileTone;
typedef PhysioTile = ToneTile;

/// The top of a card on the plan: its tile, name, a word on where it stands,
/// and what can be done. Two actions go under the words on a narrow card.
class PhysioCardHead extends StatelessWidget {
  const PhysioCardHead({
    super.key,
    required this.icon,
    required this.title,
    required this.line,
    this.lineColor,
    required this.actions,
  });

  final CruIconData icon;
  final String title;
  final String line;
  final Color? lineColor;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return LayoutBuilder(
      builder: (context, box) {
        final under = actions.length > 1 && box.maxWidth < 480;
        final row = Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: actions,
        );
        return Row(
          crossAxisAlignment: under
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            PhysioTile(icon: icon),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: CruType.body.w600.tint(c.label)),
                  Text(
                    line,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.text.tabular.tint(lineColor ?? c.label2),
                  ),
                  if (under) ...[const SizedBox(height: CruSpace.s12), row],
                ],
              ),
            ),
            if (!under) ...[const SizedBox(width: CruSpace.s12), row],
          ],
        );
      },
    );
  }
}

/// Opens a physio form: a tall sheet on a phone, a window on a computer.
Future<T?> showPhysioForm<T>(
  BuildContext context,
  Widget child, {
  PhysioTone tone = PhysioTone.people,
  bool dim = true,
}) {
  final c = context.cru;
  final desktop = usesDesktopLayout(context);
  final body = _ToneScope(
    tone: tone,
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.42],
          colors: [tone.wash(c), c.surface],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: CruSpace.s24,
            child: desktop
                ? null
                : Center(
                    child: Container(
                      width: 36,
                      height: 5,
                      decoration: ShapeDecoration(
                        color: c.label3.withValues(alpha: 0.5),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
          ),
          Flexible(child: child),
        ],
      ),
    ),
  );
  if (desktop) {
    return showDialog<T>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: c.surface,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: cruShape(CruRadius.card),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
          child: body,
        ),
      ),
    );
  }
  return showCruSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: c.surface,
    barrierColor: dim ? null : Colors.transparent,
    shape: cruShape(CruRadius.card),
    clipBehavior: Clip.antiAlias,
    builder: (_) => body,
  );
}

class _ToneScope extends InheritedWidget {
  const _ToneScope({required this.tone, required super.child});

  final PhysioTone tone;

  static Color of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ToneScope>()?.tone.deep ??
      context.cru.accent;

  @override
  bool updateShouldNotify(_ToneScope old) => old.tone != tone;
}

/// A whole page of a physio form, in the same dress as the sheets: a round
/// way back, a large title, the content, and one button at the bottom.
class PhysioPageFrame extends StatelessWidget {
  const PhysioPageFrame({
    super.key,
    required this.tone,
    required this.title,
    this.line,
    this.pinned,
    required this.children,
    this.action,
    this.onAction,
  });

  final PhysioTone tone;
  final String title;
  final String? line;

  /// Stays under the title while the rest scrolls.
  final Widget? pinned;
  final List<Widget> children;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget narrow(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: child,
      ),
    );
    return Scaffold(
      backgroundColor: c.canvas,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0, 0.4],
            colors: [
              Color.alphaBlend(tone.light.withValues(alpha: 0.24), c.canvas),
              c.canvas,
            ],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: narrow(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CruSpace.s16,
                    CruSpace.s8,
                    CruSpace.s16,
                    CruSpace.s16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PhysioRoundButton(
                        icon: CruIcons.chevronLeft,
                        label: 'Back',
                        size: CruSize.actionButton,
                        floating: true,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(height: CruSpace.s16),
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: CruType.largeTitle.tint(c.label),
                        ),
                      ),
                      if (line != null)
                        Text(line!, style: CruType.body.tabular.tint(c.label2)),
                    ],
                  ),
                ),
                if (pinned != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: CruSpace.s16),
                    child: pinned,
                  ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                      CruSpace.s16,
                      0,
                      CruSpace.s16,
                      CruSpace.s24 +
                          (action == null
                              ? MediaQuery.paddingOf(context).bottom
                              : 0),
                    ),
                    children: children,
                  ),
                ),
                if (action != null)
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        CruSpace.s16,
                        CruSpace.s8,
                        CruSpace.s16,
                        CruSpace.s16,
                      ),
                      child: _Main(label: action!, onPressed: onAction),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A heading inside a page.
class PhysioHeading extends StatelessWidget {
  const PhysioHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      CruSpace.s4,
      CruSpace.s24,
      CruSpace.s4,
      CruSpace.s10,
    ),
    child: Semantics(
      header: true,
      child: Text(text, style: CruType.title2.tint(context.cru.label)),
    ),
  );
}

/// The large title of a form, with a round close button beside it.
class _Head extends StatelessWidget {
  const _Head({required this.title, this.line});

  final String title;
  final String? line;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: CruType.title.tint(c.label)),
              ),
              if (line != null) ...[
                const SizedBox(height: CruSpace.s4),
                Text(line!, style: CruType.text.tabular.tint(c.label2)),
              ],
            ],
          ),
        ),
        if (PhysioTalkScope.maybeOf(context) == null) ...[
          const SizedBox(width: CruSpace.s12),
          PhysioRoundButton(
            icon: CruIcons.close,
            label: 'Close',
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      ],
    );
  }
}

/// A quiet round button with a full touch target.
class PhysioRoundButton extends StatelessWidget {
  const PhysioRoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.size = CruSize.squareButton,
    this.floating = false,
  });

  final CruIconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  /// Over the 3D body, where the quiet fill would not show.
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fill = floating ? c.surface : c.inset;
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      tooltip: label,
      builder: (context, hovered) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: hovered ? cruHoverShade(fill, c) : fill,
        ),
        child: CruIcon(
          icon,
          size: 18,
          strokeWidth: 2,
          color: floating ? c.label : c.label2,
        ),
      ),
    );
  }
}

/// Content that scrolls, fading out above the buttons instead of being cut.
class PhysioFaded extends StatelessWidget {
  const PhysioFaded({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final solid = context.cru.label;
    // The list itself fades, so it works on a plain sheet and on a wash.
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [solid, solid, solid.withValues(alpha: 0)],
        stops: [0, (1 - CruSpace.s24 / r.height).clamp(0, 1), 1],
      ).createShader(r),
      child: child,
    );
  }
}

/// The one button of a form, faint until it can be used.
class _Main extends StatelessWidget {
  const _Main({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: onPressed == null ? 0.4 : 1,
    duration: CruMotion.of(context),
    curve: CruMotion.curve,
    child: CruButton(
      label: label,
      large: true,
      expand: true,
      onPressed: onPressed,
    ),
  );
}

/// A form or a list on one page: a title, the content, at most one button.
class PhysioFormSheet extends StatelessWidget {
  const PhysioFormSheet({
    super.key,
    required this.title,
    this.line,
    this.action,
    this.onAction,
    this.pinned,
    required this.children,
  });

  final String title;
  final String? line;

  /// The button's words; without them there is no button.
  final String? action;
  final VoidCallback? onAction;

  /// Stays under the title while the rest scrolls.
  final Widget? pinned;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        CruSpace.s20,
        0,
        CruSpace.s20,
        CruSpace.s16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Head(title: title, line: line),
          const SizedBox(height: CruSpace.s16),
          if (pinned != null) ...[
            pinned!,
            const SizedBox(height: CruSpace.s16),
          ],
          Flexible(
            child: PhysioFaded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: CruSpace.s24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ),
          if (action != null) _Main(label: action!, onPressed: onAction),
        ],
      ),
    ),
  );
}

/// Asks a form as part of a longer talk that fills the screen, instead of in
/// a sheet of its own: no title bar or close button, and saving goes on to
/// what is asked next.
class PhysioTalk {
  PhysioTalk({
    required this.onDone,
    required this.onBack,
    required this.onPage,
    required this.button,
  });

  /// The form is through, and what was answered is saved.
  final VoidCallback onDone;

  /// Back from its first page; null when nothing comes before it.
  final VoidCallback? onBack;

  /// How far through the form is, 0 to 1.
  final ValueChanged<double> onPage;

  /// Draws the main button.
  final Widget Function(String label, VoidCallback? onPressed) button;

  /// Set by the form on screen: saves what is answered so far.
  Future<void> Function()? keep;
}

class PhysioTalkScope extends InheritedWidget {
  const PhysioTalkScope({super.key, required this.talk, required super.child});

  final PhysioTalk talk;

  static PhysioTalk? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PhysioTalkScope>()?.talk;

  @override
  bool updateShouldNotify(PhysioTalkScope old) => talk != old.talk;
}

/// Leaves a saved form: on to the next question in a talk, else closed.
void physioFormDone(BuildContext context, [Object? result]) {
  final talk = PhysioTalkScope.maybeOf(context);
  talk == null ? Navigator.of(context).pop(result) : talk.onDone();
}

/// One page of a form asked step by step.
class PhysioStep {
  const PhysioStep({
    required this.title,
    this.line,
    required this.children,
    this.next = 'Next',
    this.onNext,
    this.onSkip,
    this.skip = 'Skip for now',
    this.save = 'Save',
  });

  final String title;
  final String? line;
  final List<Widget> children;

  /// What the button says, and what it does before moving on.
  final String next;
  final VoidCallback? onNext;

  /// Offers to move on without an answer.
  final VoidCallback? onSkip;
  final String skip;

  /// What the button says on the last page of a sheet.
  final String save;
}

/// A long form, one page at a time. The sheet keeps its height and the
/// buttons their place, so going through it is a tap in the same spot.
class PhysioSteps extends StatefulWidget {
  const PhysioSteps({
    super.key,
    required this.steps,
    required this.onSave,
    required this.saving,
    this.onLater,
    this.canSave = true,
    this.saveEarly = false,
  });

  final List<PhysioStep> steps;
  final VoidCallback onSave;

  /// "Ask the rest later" in a talk, when that is not the same as saving.
  final VoidCallback? onLater;
  final bool saving;
  final bool canSave;

  /// Save from any page, for changing one answer of an earlier form.
  final bool saveEarly;

  @override
  State<PhysioSteps> createState() => _PhysioStepsState();
}

class _PhysioStepsState extends State<PhysioSteps> {
  int _at = 0;
  bool _forward = true;

  void _go(int to) {
    if (to < 0 || to >= widget.steps.length || to == _at) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _forward = to > _at;
      _at = to;
    });
    PhysioTalkScope.maybeOf(context)?.onPage(to / widget.steps.length);
  }

  /// The pages, one sliding over to the next.
  Widget _pages(PhysioStep step) => AnimatedSwitcher(
    duration: CruMotion.of(context),
    switchInCurve: CruMotion.curve,
    switchOutCurve: CruMotion.curve,
    layoutBuilder: (now, before) =>
        Stack(fit: StackFit.expand, children: [...before, ?now]),
    transitionBuilder: (child, t) {
      final coming = child.key == ValueKey(_at);
      final side = coming == _forward ? 0.12 : -0.12;
      return FadeTransition(
        opacity: t,
        child: SlideTransition(
          position: Tween(begin: Offset(side, 0), end: Offset.zero).animate(t),
          child: child,
        ),
      );
    },
    child: Column(
      key: ValueKey(_at),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Head(title: step.title, line: step.line),
        const SizedBox(height: CruSpace.s20),
        Expanded(
          child: PhysioFaded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: CruSpace.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: step.children,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _talk(PhysioTalk talk, PhysioStep step, bool last) {
    void next() {
      step.onNext?.call();
      last ? widget.onSave() : _go(_at + 1);
    }

    final back = _at > 0 ? () => _go(_at - 1) : talk.onBack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _pages(step)),
        const SizedBox(height: CruSpace.s8),
        Row(
          children: [
            if (back != null) ...[
              PhysioRoundButton(
                icon: CruIcons.chevronLeft,
                label: 'Back',
                size: 52,
                onTap: back,
              ),
              const SizedBox(width: CruSpace.s12),
            ],
            Expanded(
              child: talk.button(
                widget.saving ? 'Saving…' : step.next,
                widget.saving ? null : next,
              ),
            ),
          ],
        ),
        if (MediaQuery.viewInsetsOf(context).bottom == 0)
          SizedBox(
            height: CruSize.actionButton,
            child: Center(
              child: step.onSkip != null
                  ? CruLink(
                      label: step.skip,
                      onPressed: () {
                        step.onSkip!();
                        last ? widget.onSave() : _go(_at + 1);
                      },
                    )
                  : last
                  ? null
                  : CruLink(
                      label: 'Ask the rest later',
                      onPressed: widget.onLater ?? widget.onSave,
                    ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final step = widget.steps[_at];
    final last = _at == widget.steps.length - 1;
    if (PhysioTalkScope.maybeOf(context) case final talk?) {
      return _talk(talk, step, last);
    }
    final media = MediaQuery.of(context);
    final canSave = widget.canSave && !widget.saving;
    final keys = media.viewInsets.bottom;

    void next() {
      step.onNext?.call();
      last ? widget.onSave() : _go(_at + 1);
    }

    return SafeArea(
      top: false,
      child: SizedBox(
        height: (media.size.height - media.padding.vertical - keys) * 0.84,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            CruSpace.s20,
            0,
            CruSpace.s20,
            CruSpace.s16 + keys,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Where you are; tap to go back to any page.
              if (widget.steps.length > 1)
                Semantics(
                  label: 'Step ${_at + 1} of ${widget.steps.length}',
                  child: Row(
                    children: [
                      for (var i = 0; i < widget.steps.length; i++)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _go(i),
                            child: Padding(
                              padding: EdgeInsets.only(
                                left: i == 0 ? 0 : CruSpace.s4,
                                bottom: CruSpace.s20,
                              ),
                              child: AnimatedContainer(
                                duration: CruMotion.of(context),
                                curve: CruMotion.curve,
                                height: CruSpace.s4,
                                decoration: ShapeDecoration(
                                  color: i <= _at
                                      ? _ToneScope.of(context)
                                      : c.track,
                                  shape: const StadiumBorder(),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(child: _pages(step)),
              const SizedBox(height: CruSpace.s8),
              Row(
                children: [
                  AnimatedSize(
                    duration: CruMotion.of(context),
                    curve: CruMotion.curve,
                    child: _at == 0
                        ? const SizedBox(height: CruSize.actionButton)
                        : Padding(
                            padding: const EdgeInsets.only(right: CruSpace.s12),
                            child: PhysioRoundButton(
                              icon: CruIcons.chevronLeft,
                              label: 'Back',
                              size: CruSize.actionButton,
                              onTap: () => _go(_at - 1),
                            ),
                          ),
                  ),
                  Expanded(
                    child: _Main(
                      label: last
                          ? (widget.saving ? 'Saving…' : step.save)
                          : step.next,
                      onPressed: last && !canSave ? null : next,
                    ),
                  ),
                ],
              ),
              // One quiet way on: past this page, or out with what is there.
              SizedBox(
                height: CruSize.actionButton,
                child: Center(
                  child: step.onSkip != null && !last
                      ? CruLink(
                          label: step.skip,
                          onPressed: () {
                            step.onSkip!();
                            _go(_at + 1);
                          },
                        )
                      : widget.saveEarly && !last && canSave
                      ? CruLink(label: 'Save now', onPressed: widget.onSave)
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A choice big enough for a thumb.
class PhysioChip extends StatelessWidget {
  const PhysioChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.floating = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Over the 3D body, where the quiet fill would not show.
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fill = floating ? c.surface : c.inset;
    return Semantics(
      selected: selected,
      button: true,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s12,
          ),
          decoration: ShapeDecoration(
            color: selected
                ? c.chosenFill
                : hovered
                ? cruHoverShade(fill, c)
                : fill,
            shape: const StadiumBorder(),
          ),
          // As tall as its words, so large text is never cut.
          child: Text(
            label,
            style: CruType.row.w500.tint(selected ? c.chosenText : c.label),
          ),
        ),
      ),
    );
  }
}

/// One line of a list: tap anywhere on it to say yes.
class PhysioCheckRow extends StatelessWidget {
  const PhysioCheckRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.line,
  });

  final String label;
  final String? line;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      checked: selected,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, _) => Container(
          constraints: const BoxConstraints(minHeight: CruSize.largeTile),
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: CruType.row.tint(c.label)),
                    if (line != null)
                      Text(line!, style: CruType.caption.tint(c.label2)),
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.s12),
              AnimatedContainer(
                duration: CruMotion.of(context, CruMotion.fast),
                curve: CruMotion.curve,
                width: CruSpace.s24,
                height: CruSpace.s24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? c.chosenFill
                      : c.chosenFill.withValues(alpha: 0),
                  border: Border.all(
                    color: selected ? c.chosenFill : c.label3,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? CruIcon(
                        CruIcons.check,
                        size: 14,
                        strokeWidth: 2.6,
                        color: c.chosenText,
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A question answered No or Yes; neither means it was not asked.
class PhysioYesNoRow extends StatelessWidget {
  const PhysioYesNoRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.line = '',
    this.yes,
  });

  final String label;
  final String line;
  final bool? value;
  final ValueChanged<bool?> onChanged;

  /// Colour of a chosen Yes.
  final Color? yes;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget pick(bool v) {
      final on = value == v;
      return Semantics(
        selected: on,
        child: CruPressable(
          // Tapping the answer again takes it back.
          onTap: () => onChanged(on ? null : v),
          semanticLabel: '$label: ${v ? 'Yes' : 'No'}',
          builder: (context, _) => AnimatedContainer(
            duration: CruMotion.of(context, CruMotion.fast),
            curve: CruMotion.curve,
            width: 52,
            height: CruSize.control,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: !on
                  ? c.inset
                  : v
                  ? yes ?? c.chosenFill
                  : c.chosenFill,
              shape: const StadiumBorder(),
            ),
            child: Text(
              v ? 'Yes' : 'No',
              style: CruType.text.w600.tint(on ? c.chosenText : c.label2),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: CruType.row.tint(c.label)),
                if (line.isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s2),
                  Text(line, style: CruType.caption.tint(c.label2)),
                ],
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          pick(false),
          const SizedBox(width: CruSpace.s6),
          pick(true),
        ],
      ),
    );
  }
}

/// A tappable line in a sheet: what it is, a word about it, and on it goes.
class PhysioLinkRow extends StatelessWidget {
  const PhysioLinkRow({
    super.key,
    required this.label,
    required this.onTap,
    this.line,
    this.value,
    this.lineColor,
    this.valueColor,
    this.action,
  });

  final String label;
  final String? line;
  final String? value;
  final Color? lineColor;
  final Color? valueColor;
  final VoidCallback onTap;

  /// The quick answer, in place of the arrow.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: [label, ?line, ?value].join(', '),
      builder: (context, _) => Container(
        constraints: const BoxConstraints(minHeight: CruSize.largeTile),
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: CruType.row.tint(c.label)),
                  if (line != null)
                    Text(
                      line!,
                      style: CruType.caption.tabular.tint(
                        lineColor ?? c.label2,
                      ),
                    ),
                ],
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: CruSpace.s12),
              Text(
                value!,
                style: CruType.caption.tabular.tint(valueColor ?? c.label2),
              ),
            ],
            const SizedBox(width: CruSpace.s8),
            action ?? CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
          ],
        ),
      ),
    );
  }
}

/// How bad the pain is, dragged like a volume bar. All the way back is none.
class PhysioPainBar extends StatelessWidget {
  const PhysioPainBar({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    void set(int v) {
      if (v == value) return;
      HapticFeedback.selectionClick();
      onChanged(v);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text('Pain', style: CruType.headline.tint(c.label)),
            ),
            if (value > 0) ...[
              Text('$value', style: CruType.title.tabular.tint(c.label)),
              Text(' of 10', style: CruType.text.tabular.tint(c.label2)),
            ],
          ],
        ),
        const SizedBox(height: CruSpace.s8),
        Semantics(
          label: 'Pain',
          value: value == 0 ? 'Not set' : '$value of 10',
          increasedValue: '${(value + 1).clamp(0, 10)} of 10',
          decreasedValue: '${(value - 1).clamp(0, 10)} of 10',
          onIncrease: () => set((value + 1).clamp(0, 10)),
          onDecrease: () => set((value - 1).clamp(0, 10)),
          child: LayoutBuilder(
            builder: (context, box) {
              int at(double x) => (x / box.maxWidth * 10).ceil().clamp(0, 10);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => set(at(d.localPosition.dx)),
                onHorizontalDragUpdate: (d) => set(at(d.localPosition.dx)),
                child: SizedBox(
                  height: CruSize.control,
                  child: ClipPath(
                    clipper: const ShapeBorderClipper(shape: StadiumBorder()),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: c.inset),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedContainer(
                            duration: CruMotion.of(context, CruMotion.fast),
                            curve: CruMotion.curve,
                            width: box.maxWidth * value / 10,
                            // The colour belongs to the place on the bar, so
                            // it deepens as the pain grows.
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  c.amberTint,
                                  Color.lerp(c.amberTint, c.amber, value / 10)!,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// [rows] with a hairline between each.
List<Widget> physioRows(List<Widget> rows) => [
  for (var i = 0; i < rows.length; i++) ...[
    if (i > 0) const CruSeparator(),
    rows[i],
  ],
];

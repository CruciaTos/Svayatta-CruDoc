import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_chat_panel.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_hint_typer.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The Curo conversation, on a phone: a box that grows from the chat bar
/// ([bar], the bar's key) to a sheet standing on the keyboard, the bar
/// becoming the composer at the sheet's foot. Without a bar (the floating
/// button) it grows from a small bar-sized rectangle at the bottom. [hint]
/// is the placeholder the bar was showing. Completes once the sheet has
/// closed again.
Future<void> showCuroSheet(
  BuildContext context, {
  GlobalKey? bar,
  String? hint,
}) {
  final size = MediaQuery.sizeOf(context);
  final fallback = Rect.fromLTWH(
    CruSpace.s16,
    size.height - CuroPill.height - CruSpace.s16,
    size.width - CruSpace.s32,
    CuroPill.height,
  );
  Rect from() {
    final box = bar?.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : fallback;
  }

  return Navigator.of(context, rootNavigator: true).push<void>(
    _CuroSheetRoute(
      from: from,
      hint: hint,
      scrim: context.cru.scrim.withValues(alpha: 0.5),
    ),
  );
}

/// A transparent route: the page stays visible under a fading scrim and the
/// sheet is one box whose rectangle runs from the bar to the open chat.
class _CuroSheetRoute extends PageRoute<void> {
  _CuroSheetRoute({
    required this.from,
    required this.hint,
    required this.scrim,
  });

  final Rect Function() from;
  final String? hint;
  final Color scrim;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => scrim;

  @override
  String? get barrierLabel => 'Dismiss Curo';

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => CruMotion.pane;

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _CuroMorph(animation: animation, from: from, hint: hint);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

class _CuroMorph extends StatefulWidget {
  const _CuroMorph({
    required this.animation,
    required this.from,
    required this.hint,
  });

  final Animation<double> animation;
  final Rect Function() from;
  final String? hint;

  @override
  State<_CuroMorph> createState() => _CuroMorphState();
}

class _CuroMorphState extends State<_CuroMorph> {
  // The same curve both ways, so closing is the opening played backwards.
  late final CurvedAnimation _t = CurvedAnimation(
    parent: widget.animation,
    curve: CruMotion.curve,
  );

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final size = MediaQuery.sizeOf(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final topPad = MediaQuery.paddingOf(context).top;
    // The sheet: full width, 90% of what is left under the status bar and
    // above the keyboard, standing on the keyboard.
    final bottom = size.height - bottomInset;
    final height = (bottom - topPad) * 0.9;
    final sheet = Rect.fromLTRB(0, bottom - height, size.width, bottom);

    final panel = CuroChatPanel(
      hint: widget.hint ?? 'Ask Curo…',
      morph: _t,
      onClose: () => Navigator.of(context).maybePop(),
    );

    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) {
        final bar = widget.from();
        final rect = Rect.lerp(bar, sheet, _t.value)!;
        final radius = BorderRadius.circular(
          Tween(begin: bar.height / 2, end: CruRadius.card).transform(_t.value),
        );
        return Stack(
          children: [
            Positioned.fromRect(
              rect: rect,
              child: Material(
                color: c.surface,
                shape: RoundedRectangleBorder(borderRadius: radius),
                clipBehavior: Clip.antiAlias,
                // The chat keeps its full size, its foot on the box's foot:
                // the composer is what the bar was, the rest is uncovered.
                child: OverflowBox(
                  alignment: Alignment.bottomCenter,
                  minHeight: height,
                  maxHeight: height,
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
      child: panel,
    );
  }
}

/// Curo on the phone's Home: a chat bar in the page. Tapping it turns the
/// bar into the conversation, keyboard up. Same gate as [CuroLauncher].
class CuroChatBar extends ConsumerStatefulWidget {
  const CuroChatBar({super.key});

  static const height = CuroPill.height;

  @override
  ConsumerState<CuroChatBar> createState() => _CuroChatBarState();
}

class _CuroChatBarState extends ConsumerState<CuroChatBar> {
  final _key = GlobalKey();
  late final CuroHintTyper _typer;
  bool _open = false;
  bool _onScreen = true;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _typer = CuroHintTyper(
      questions: curoHintQuestions,
      canRun: () => mounted && _onScreen && !_open,
      instant: () => _reduceMotion || CruMotion.forceReduced,
    )..start();
  }

  @override
  void dispose() {
    _typer.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    // Settle the hint so the bar and the composer say the same thing.
    _typer.finish();
    setState(() => _open = true);
    await showCuroSheet(context, bar: _key, hint: _typer.text.value);
    if (mounted) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(clinicAccessProvider).value;
    if (access == null || !access.allowsModule('ai_assistant')) {
      return const SizedBox.shrink();
    }
    final c = context.cru;
    // Pause the rotation while another tab or screen is in front.
    _onScreen =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Opacity(
      key: _key,
      // The bar is the open chat's composer meanwhile: show only one.
      opacity: _open ? 0 : 1,
      child: CruPressable(
        onTap: _open ? null : _show,
        semanticLabel: 'Ask Curo AI',
        scaleOnPress: false,
        builder: (context, hovered) => CuroPill(
          fixedHeight: true,
          child: Row(
            children: [
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: _typer.text,
                  builder: (context, hint, _) => Text(
                    hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.body.tint(c.label3),
                  ),
                ),
              ),
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.ai, shape: BoxShape.circle),
                child: CruIcon(
                  CruIcons.send,
                  size: 18,
                  color: c.primaryButtonText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The floating "Curo AI" button, for the computer's dashboard.
///
/// Put it in a Stack over the page (`Positioned.fill(child: CuroLauncher())`).
/// On a computer it opens the chat as a panel anchored above the button,
/// growing out of the button's corner; on a phone-sized screen it opens the
/// chat as a sheet. Shown only to people whose role and plan include AI
/// (the `ai_assistant` module), the same gate as the AI scribe.
class CuroLauncher extends ConsumerStatefulWidget {
  const CuroLauncher({super.key, this.bottom = CruSpace.s24});

  /// Distance from the bottom edge.
  final double bottom;

  static const buttonHeight = 48.0;
  static const panelWidth = 400.0;
  static const panelMaxHeight = 680.0;

  @override
  ConsumerState<CuroLauncher> createState() => _CuroLauncherState();
}

class _CuroLauncherState extends ConsumerState<CuroLauncher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _panel = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _panel,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic.flipped,
  );

  @override
  void dispose() {
    _panel.dispose();
    super.dispose();
  }

  bool get _open =>
      _panel.status == AnimationStatus.forward ||
      _panel.status == AnimationStatus.completed;

  void _toggle(bool phone) {
    if (phone) {
      showCuroSheet(context);
      return;
    }
    setState(() {
      if (_open) {
        _panel.reverse();
      } else {
        _panel.forward();
      }
    });
  }

  void _close() => setState(() {
    _panel.reverse();
  });

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(clinicAccessProvider).value;
    if (access == null || !access.allowsModule('ai_assistant')) {
      return const SizedBox.shrink();
    }
    final size = MediaQuery.sizeOf(context);
    final phone = size.width < CruBreakpoint.phone;
    final gutter = phone ? CruSpace.s16 : CruSpace.s24;
    final c = context.cru;

    return Stack(
      children: [
        if (!phone)
          Positioned(
            right: gutter,
            bottom: widget.bottom + CuroLauncher.buttonHeight + CruSpace.s12,
            child: AnimatedBuilder(
              animation: _curve,
              builder: (context, child) => _curve.value == 0
                  ? const SizedBox.shrink()
                  : FadeTransition(
                      opacity: _curve,
                      child: ScaleTransition(
                        scale: Tween(begin: 0.92, end: 1.0).animate(_curve),
                        alignment: Alignment.bottomRight,
                        child: child,
                      ),
                    ),
              child: SizedBox(
                width: CuroLauncher.panelWidth,
                height: (size.height - widget.bottom - 120).clamp(
                  360.0,
                  CuroLauncher.panelMaxHeight,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(CruRadius.card),
                    border: Border.all(color: c.separator),
                    boxShadow: c.paneShadow,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(CruRadius.card),
                    child: Material(
                      type: MaterialType.transparency,
                      child: CuroChatPanel(onClose: _close),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          right: gutter,
          bottom: widget.bottom,
          child: _CuroButton(
            open: !phone && _open,
            onPressed: () => _toggle(phone),
          ),
        ),
      ],
    );
  }
}

class _CuroButton extends StatelessWidget {
  const _CuroButton({required this.open, required this.onPressed});

  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onPressed,
      semanticLabel: open ? 'Close Curo AI' : 'Open Curo AI assistant',
      tooltip: open ? 'Close Curo' : 'Ask Curo AI',
      builder: (context, hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        height: CuroLauncher.buttonHeight,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
        decoration: BoxDecoration(
          color: c.ai,
          borderRadius: BorderRadius.circular(CruRadius.full),
          boxShadow: c.paneShadow,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(
              open ? CruIcons.close : CruIcons.sparkle,
              size: 20,
              color: c.primaryButtonText,
            ),
            const SizedBox(width: CruSpace.s8),
            Text(
              'Curo AI',
              style: CruType.callout.w600.tint(c.primaryButtonText),
            ),
          ],
        ),
      ),
    );
  }
}

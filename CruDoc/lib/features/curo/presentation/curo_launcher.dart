import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_chat_panel.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The floating "Curo AI" button, for the home page and dashboard only.
///
/// Put it in a Stack over the page (`Positioned.fill(child: CuroLauncher())`).
/// On a computer it opens the chat as a panel anchored above the button,
/// growing out of the button's corner; on a phone-sized screen it opens the
/// chat as a sheet. Shown only to people whose role and plan include AI
/// (the `ai_assistant` module), the same gate as the AI scribe.
class CuroLauncher extends ConsumerStatefulWidget {
  const CuroLauncher({super.key, this.bottom = CruSpace.s24});

  /// Distance from the bottom edge (a phone passes its floating nav's room).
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

  bool get _open => _panel.status == AnimationStatus.forward ||
      _panel.status == AnimationStatus.completed;

  void _toggle(bool phone) {
    if (phone) {
      _openSheet();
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

  Future<void> _openSheet() {
    final c = context.cru;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
      ),
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: FractionallySizedBox(
          heightFactor: 0.9,
          child: CuroChatPanel(onClose: () => Navigator.of(sheet).pop()),
        ),
      ),
    );
  }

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

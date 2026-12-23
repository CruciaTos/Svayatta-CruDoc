import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/ui/cru_glass.dart';
import 'package:doctor_management_app/core/ui/ios_style.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/live_cursor/live_cursor.dart';

class MobileNavItem {
  const MobileNavItem(this.label, this.icon, {this.tutorialTarget});
  final String label;
  final CruIconData icon;

  /// Marks the tab for the first-run tour.
  final TutorialTarget? tutorialTarget;
}

/// The phone's floating tab bar: the Up next card's ink-blue gradient
/// with an embossed rim (light along the top, grey along the bottom, like
/// iPhone hardware), five tabs, and a see-through shade with a white
/// border on the current one.
///
/// The lens follows the pages as they are swiped, and the bar itself can
/// be dragged: the lens (and the pages behind it) follow the thumb, snap
/// onto a tab when close to it (with a tick), stay put when held between
/// two, and settle on the nearest tab on release.
class MobileNavBar extends StatefulWidget {
  const MobileNavBar({
    super.key,
    required PageController this.controller,
    required this.items,
    this.badges = const {},
  }) : selected = null,
       onSelect = null,
       showLabels = false;

  /// The same bar for pages that are not a [PageView] (Charting's
  /// workspaces): the lens slides to [selected]; a tap or a drag picks a
  /// tab through [onSelect].
  const MobileNavBar.selection({
    super.key,
    required int this.selected,
    required ValueChanged<int> this.onSelect,
    required this.items,
    this.badges = const {},
    this.showLabels = false,
  }) : controller = null;

  final PageController? controller;
  final int? selected;
  final ValueChanged<int>? onSelect;
  final List<MobileNavItem> items;

  /// Small amber counts on tabs (people waiting on Schedule).
  final Map<int, int> badges;

  /// Each tab's name under its icon (Charting, where the icons are new).
  final bool showLabels;

  @override
  State<MobileNavBar> createState() => _MobileNavBarState();
}

/// The bar's look, for anything that floats in the nav bar's place: the
/// Up next card's ink-blue gradient with an embossed rim (light along the
/// top, grey along the bottom), pressed-in edges and the lift shadow.
/// [child] sits inside the blue. Holding the bar starts voice.
class MobileNavPill extends StatelessWidget {
  const MobileNavPill({
    super.key,
    required this.child,
    this.height = MobileMetrics.navHeight,
  });

  final Widget child;

  /// Outer height, rim included.
  final double height;

  /// Width of the embossed rim around the bar.
  static const double rim = 1.5;

  static const _gradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    // Penn Blue into Neon Blue, the reference palette's two blues.
    colors: [Color(0xFF16246A), Color(0xFF3355E8)],
  );

  @override
  Widget build(BuildContext context) {
    // The rim: a white-to-grey ring around the blue bar, or frosted glass
    // on iPhone when Low-end mode is off.
    return ValueListenableBuilder<bool>(
      valueListenable: LowEndMode.enabled,
      builder: (context, lowEnd, _) {
        if (iosGlass) {
          final c = context.cru;
          return Container(
            height: height,
            padding: const EdgeInsets.all(rim),
            // The hairline is painted on top: as a decoration border it would
            // pad the pill by 0.5 px a side and squeeze the last tab.
            foregroundDecoration: ShapeDecoration(
              shape: StadiumBorder(
                side: BorderSide(color: c.cardBorder, width: 0.5),
              ),
            ),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              shadows: [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.12),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: CruGlass(
              radius: BorderRadius.circular(height / 2),
              child: VoiceHoldBar(child: child),
            ),
          );
        }
        return Container(
          height: height,
          padding: const EdgeInsets.all(rim),
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFFFFFFF), Color(0xFFE2E7EF), Color(0xFFA9B3C2)],
              stops: [0, 0.5, 1],
            ),
            // Low-end mode drops the lift shadow (a blurred layer).
            shadows: lowEnd
                ? const []
                : [
                    BoxShadow(
                      color: const Color(0xFF1E3A8A).withValues(alpha: 0.22),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: const Color(0xFF0F172A).withValues(alpha: 0.10),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ],
          ),
          child: DecoratedBox(
            decoration: const ShapeDecoration(
              shape: StadiumBorder(),
              gradient: _gradient,
            ),
            // Pressed-in edges: a highlight inside the top, a shade inside the
            // bottom.
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, 0.22, 0.7, 1],
                  colors: [
                    Colors.white.withValues(alpha: 0.26),
                    Colors.white.withValues(alpha: 0),
                    Colors.black.withValues(alpha: 0),
                    Colors.black.withValues(alpha: 0.16),
                  ],
                ),
              ),
              child: VoiceHoldBar(child: child),
            ),
          ),
        );
      },
    );
  }
}

class _MobileNavBarState extends State<MobileNavBar> {
  bool _dragging = false;
  int _lastTick = -1;

  static const double _rim = MobileNavPill.rim;

  int get _count => widget.items.length;

  /// The newest page view on the controller. While the tab pager is
  /// rebuilt, two can be attached for a frame; reading `position` then
  /// would assert.
  ScrollPosition? get _position {
    final c = widget.controller;
    return c != null && c.hasClients ? c.positions.last : null;
  }

  double get _page {
    final sel = widget.selected;
    if (sel != null) return sel.toDouble();
    final initial = widget.controller!.initialPage.toDouble();
    final p = _position;
    if (p == null || !p.hasContentDimensions || p is! PageMetrics) {
      return initial;
    }
    return (p as PageMetrics).page ?? initial;
  }

  void _goTo(int index) {
    MobileHaptics.select();
    final pick = widget.onSelect;
    if (pick != null) {
      if (index != widget.selected) pick(index);
      return;
    }
    widget.controller!.animateToPage(
      index,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  /// Moves the pages with the thumb: position is in tabs. Nothing settles
  /// until the thumb lets go.
  void _dragTo(double localX, double slot) {
    if (widget.onSelect != null) {
      // Selection mode: the lens jumps tab to tab under the thumb.
      final near = ((localX - slot / 2) / slot).round().clamp(0, _count - 1);
      if (near != _lastTick) {
        _lastTick = near;
        _goTo(near);
      }
      return;
    }
    final pos = _position;
    if (pos == null) return;
    // The lens follows the thumb continuously (no magnet); a tick fires
    // each time it crosses onto a new tab.
    final raw = (localX - slot / 2) / slot;
    final p = raw.clamp(0.0, _count - 1.0);
    final near = p.round();
    if (near != _lastTick) {
      _lastTick = near;
      MobileHaptics.select();
    }
    // Past either end the pages follow with rubber-band resistance, so
    // they can be pulled a little off screen (the lens stays on the bar).
    final over = raw - p;
    final stretch = over == 0
        ? 0.0
        : over.sign * 0.5 * (1 - 1 / (1 + over.abs()));
    pos.jumpTo((p + stretch) * pos.viewportDimension);
  }

  /// The live cursor can tap the app's main tabs (the pager-driven bar,
  /// not Charting's selection bar, which has its own tabs).
  Widget _cursorTarget(int index, Widget child) => widget.controller == null
      ? child
      : LiveCursorTarget(id: LiveCursorIds.mobileTab(index), child: child);

  void _settle() {
    setState(() => _dragging = false);
    _lastTick = -1;
    if (widget.controller == null) return;
    widget.controller!.animateToPage(
      _page.round().clamp(0, _count - 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Pages that float this bar outside a Scaffold have no Material above it,
    // and its labels would get the yellow underline of unstyled text.
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slot = (constraints.maxWidth - _rim * 2) / _count;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) =>
                _goTo((d.localPosition.dx / slot).floor().clamp(0, _count - 1)),
            onHorizontalDragStart: (d) {
              setState(() => _dragging = true);
              _lastTick = _page.round();
              _dragTo(d.localPosition.dx, slot);
            },
            onHorizontalDragUpdate: (d) => _dragTo(d.localPosition.dx, slot),
            onHorizontalDragEnd: (_) => _settle(),
            onHorizontalDragCancel: _settle,
            child: ValueListenableBuilder<bool>(
              valueListenable: LowEndMode.enabled,
              builder: (context, _, _) {
                final glass = iosGlass;
                return MobileNavPill(
                  child: _PageSource(
                    controller: widget.controller,
                    page: () => _page,
                    builder: (context, page) {
                      final inner = MobileMetrics.navHeight - _rim * 2;
                      return Stack(
                        children: [
                          Positioned(
                            left: page.clamp(0.0, _count - 1.0) * slot + 4,
                            top: 4,
                            width: slot - 8,
                            height: inner - 8,
                            child: AnimatedScale(
                              scale: _dragging ? 1.12 : 1,
                              duration: CruMotion.fast,
                              curve: CruMotion.curve,
                              child: _Lens(lifted: _dragging, glass: glass),
                            ),
                          ),
                          Row(
                            children: [
                              for (var i = 0; i < _count; i++)
                                SizedBox(
                                  width: slot,
                                  child: _cursorTarget(
                                    i,
                                    TutorialAnchor.maybe(
                                      target: widget.items[i].tutorialTarget,
                                      shape: TutorialShape.circle,
                                      child: _Item(
                                        item: widget.items[i],
                                        // 1 on the tab, 0 one tab away or more.
                                        focus:
                                            (1 -
                                                    (page.clamp(
                                                              0.0,
                                                              _count - 1.0,
                                                            ) -
                                                            i)
                                                        .abs())
                                                .clamp(0.0, 1.0),
                                        badge: widget.badges[i] ?? 0,
                                        showLabel: widget.showLabels,
                                        glass: glass,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Feeds the bar the current page: live from the [PageView] controller, or
/// sliding to the selected tab in selection mode.
class _PageSource extends StatelessWidget {
  const _PageSource({
    required this.controller,
    required this.page,
    required this.builder,
  });

  final PageController? controller;
  final double Function() page;
  final Widget Function(BuildContext context, double page) builder;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c != null) {
      return AnimatedBuilder(
        animation: c,
        builder: (context, _) => builder(context, page()),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: page()),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
      builder: (context, p, _) => builder(context, p),
    );
  }
}

/// The current tab's shade: see-through white with a crisp white border.
class _Lens extends StatelessWidget {
  const _Lens({required this.lifted, required this.glass});

  final bool lifted;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return AnimatedContainer(
      duration: CruMotion.fast,
      curve: CruMotion.curve,
      decoration: ShapeDecoration(
        color: glass
            ? c.accent.withValues(alpha: lifted ? 0.20 : 0.14)
            : Colors.white.withValues(alpha: lifted ? 0.94 : 1),
        shape: const StadiumBorder(),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.item,
    required this.focus,
    required this.badge,
    this.showLabel = false,
    required this.glass,
  });

  final MobileNavItem item;
  final double focus;
  final int badge;
  final bool showLabel;
  final bool glass;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final color = glass
        ? Color.lerp(c.label2, c.accentText, Curves.easeOut.transform(focus))!
        : Color.lerp(
            Colors.white.withValues(alpha: 0.78),
            const Color(0xFF2B4BDB),
            Curves.easeOut.transform(focus),
          )!;
    return Semantics(
      button: true,
      selected: focus > 0.5,
      label: item.label,
      child: Center(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            if (showLabel)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CruIcon(
                    item.icon,
                    size: 20,
                    strokeWidth: 1.6 + 0.4 * focus,
                    color: color,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    style: MobileType.micro.copyWith(
                      fontSize: 10.5,
                      height: 1.1,
                      fontWeight: focus > 0.5
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: color,
                    ),
                  ),
                ],
              )
            else
              CruIcon(
                item.icon,
                size: 24,
                strokeWidth: 1.6 + 0.4 * focus,
                color: color,
              ),
            if (badge > 0)
              Positioned(
                right: -9,
                top: -6,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 17),
                  height: 17,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: const Color(0xFFFF9F0A),
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: glass ? c.surface : const Color(0xFF2B4BDB),
                        width: 1.5,
                      ),
                    ),
                  ),
                  child: Text(
                    badge > 99 ? '99+' : '$badge',
                    style: MobileType.micro.w700.tabular.copyWith(
                      fontSize: 10.5,
                      height: 1,
                      color: const Color(0xFF3B2300),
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

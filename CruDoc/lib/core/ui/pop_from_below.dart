import 'dart:math' as math;

import 'package:flutter/material.dart' hide Dialog;
import 'package:flutter/material.dart' as material show Dialog;

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// How wide a pop-up is on computers and tablets unless it asks for more.
const double kPopUpWidth = 640;

/// The width a pop-up opened with [maxWidth] really gets: the whole screen on
/// phones, else [maxWidth] or what the window leaves. A pop-up that picks its
/// layout by width must ask this, not the window.
double popUpWidth(BuildContext context, [double maxWidth = kPopUpWidth]) {
  final window = MediaQuery.sizeOf(context).width;
  return window >= 700 ? math.min(maxWidth, window - CruSpace.s24 * 2) : window;
}

/// Drop-in replacement for Material's `showDialog`: every pop-up and form
/// rises from the bottom edge of the screen instead of fading in.
///
/// [maxWidth] is for the few laid out for more than [kPopUpWidth].
Future<T?> showDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = kPopUpWidth,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
}) {
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context, rootNavigator: useRootNavigator).context,
  );
  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    _FromBelowRoute<T>(
      pageBuilder: (ctx, _, _) {
        final wide = MediaQuery.sizeOf(ctx).width >= 700;
        final width = popUpWidth(ctx, maxWidth);
        final base = Theme.of(ctx);
        // Dialogs sit on the bottom edge as a sheet: full width on phones,
        // a centred sheet on PC/tablet, rounded on top only.
        Widget child = Theme(
          data: base.copyWith(
            dialogTheme: base.dialogTheme.copyWith(
              alignment: Alignment.bottomCenter,
              insetPadding: wide
                  ? const EdgeInsets.only(top: 40)
                  : EdgeInsets.zero,
              constraints: BoxConstraints(minWidth: width, maxWidth: width),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
            ),
          ),
          child: Builder(builder: builder),
        );
        if (useSafeArea) {
          child = SafeArea(bottom: false, child: child);
        }
        return Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: themes.wrap(child),
        );
      },
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor ?? Colors.black54,
      barrierLabel:
          barrierLabel ??
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: const Duration(milliseconds: 280),
      // Only moves: fading a whole form as well is what a slow phone drops
      // frames on.
      transitionBuilder: (_, anim, _, child) =>
          SlideTransition(position: anim.drive(_rise), child: child),
      settings: routeSettings,
      anchorPoint: anchorPoint,
    ),
  );
}

final _rise = Tween<Offset>(
  begin: const Offset(0, 1),
  end: Offset.zero,
).chain(CurveTween(curve: Curves.easeOutCubic));

class _FromBelowRoute<T> extends RawDialogRoute<T> with PacedRoute<T> {
  _FromBelowRoute({
    required super.pageBuilder,
    super.barrierDismissible,
    super.barrierColor,
    super.barrierLabel,
    super.transitionDuration,
    super.transitionBuilder,
    super.settings,
    super.anchorPoint,
  });
}

/// Drop-in for Material's `Dialog` that always sits on the bottom edge as a
/// borderless sheet, whatever shape, border or inset the caller passes.
class Dialog extends StatelessWidget {
  const Dialog({
    super.key,
    this.backgroundColor,
    this.surfaceTintColor,
    this.shadowColor,
    this.elevation,
    this.insetPadding,
    this.clipBehavior,
    this.shape,
    this.alignment,
    this.child,
  });

  final Color? backgroundColor;
  final Color? surfaceTintColor;
  final Color? shadowColor;
  final double? elevation;
  final EdgeInsets? insetPadding;
  final Clip? clipBehavior;
  final ShapeBorder? shape;
  final AlignmentGeometry? alignment;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 700;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    return material.Dialog(
      backgroundColor: backgroundColor,
      surfaceTintColor: surfaceTintColor,
      shadowColor: shadowColor,
      elevation: 0,
      insetPadding: wide ? const EdgeInsets.only(top: 40) : EdgeInsets.zero,
      clipBehavior: clipBehavior ?? Clip.antiAlias,
      alignment: Alignment.bottomCenter,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomSafe),
        child: child,
      ),
    );
  }
}

import 'package:flutter/material.dart';

/// Drop-in replacement for Material's `showDialog`: every pop-up and form
/// rises from the bottom edge of the screen instead of fading in.
Future<T?> showDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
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
    RawDialogRoute<T>(
      pageBuilder: (ctx, _, __) {
        final size = MediaQuery.sizeOf(ctx);
        final wide = size.width >= 700;
        final base = Theme.of(ctx);
        // Dialogs sit on the bottom edge as a sheet: full width on phones,
        // a centred 640px-wide sheet on PC/tablet, rounded on top only.
        Widget child = Theme(
          data: base.copyWith(
            dialogTheme: base.dialogTheme.copyWith(
              alignment: Alignment.bottomCenter,
              insetPadding: wide
                  ? const EdgeInsets.only(top: 40)
                  : EdgeInsets.zero,
              constraints: BoxConstraints(
                minWidth: wide ? 640 : size.width,
                maxWidth: wide ? 640 : size.width,
              ),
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
      barrierLabel: barrierLabel ??
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: const Duration(milliseconds: 320),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        );
      },
      settings: routeSettings,
      anchorPoint: anchorPoint,
    ),
  );
}

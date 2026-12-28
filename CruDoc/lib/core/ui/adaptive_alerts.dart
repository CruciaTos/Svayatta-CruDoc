import 'package:doctor_management_app/core/ui/ios_style.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart' as pop;
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// One entry in [showCruActions].
class CruAction {
  const CruAction({
    required this.label,
    this.icon,
    this.destructive = false,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool destructive;
  final VoidCallback onTap;
}

/// Shows a two-choice confirmation dialog: [CupertinoAlertDialog] on iPhone/iPad
/// and the app's slide-up [AlertDialog] elsewhere.
Future<bool> showCruConfirm(
  BuildContext context, {
  required String title,
  String? message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
  bool barrierDismissible = true,
}) async {
  if (iosStyle) {
    final result = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (dialogContext) {
        final c = dialogContext.cru;
        return CupertinoTheme(
          data: CupertinoThemeData(
            brightness: c.isEvening ? Brightness.dark : Brightness.light,
            primaryColor: c.accent,
          ),
          child: CupertinoAlertDialog(
            title: Text(title),
            content: message == null ? null : Text(message),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(cancelLabel),
              ),
              CupertinoDialogAction(
                isDestructiveAction: destructive,
                isDefaultAction: !destructive,
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        );
      },
    );
    return result ?? false;
  }

  final result = await pop.showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (dialogContext) {
      final c = dialogContext.cru;
      return AlertDialog(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface.withValues(alpha: 0),
        shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
        title: Text(title, style: CruType.title2.tint(c.label)),
        content: message == null
            ? null
            : Text(message, style: CruType.text.tint(c.label2)),
        actions: [
          CruButton(
            label: cancelLabel,
            kind: CruButtonKind.secondary,
            onPressed: () => Navigator.pop(dialogContext, false),
          ),
          CruButton(
            label: confirmLabel,
            onPressed: () => Navigator.pop(dialogContext, true),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// Shows a list of tappable actions: [CupertinoActionSheet] on iPhone/iPad
/// and the app's bottom action sheet elsewhere.
Future<void> showCruActions(
  BuildContext context, {
  String? title,
  required List<CruAction> actions,
}) {
  if (iosStyle) {
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) {
        final c = sheetContext.cru;
        return CupertinoTheme(
          data: CupertinoThemeData(
            brightness: c.isEvening ? Brightness.dark : Brightness.light,
            primaryColor: c.accent,
          ),
          child: CupertinoActionSheet(
            title: title == null ? null : Text(title),
            actions: [
              for (final action in actions)
                CupertinoActionSheetAction(
                  isDestructiveAction: action.destructive,
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    action.onTap();
                  },
                  child: Text(action.label),
                ),
            ],
            cancelButton: CupertinoActionSheetAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(sheetContext),
              child: const Text('Cancel'),
            ),
          ),
        );
      },
    );
  }

  return showCruSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) {
      final c = sheetContext.cru;
      return SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.all(CruSpace.s8),
          clipBehavior: Clip.antiAlias,
          decoration: ShapeDecoration(
            color: c.surface,
            shape: cruShape(CruRadius.card),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: CruSpace.s8),
              Center(
                child: Container(
                  width: 36,
                  height: 5,
                  decoration: ShapeDecoration(
                    color: c.track,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
              if (title != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CruSpace.s20,
                    CruSpace.s16,
                    CruSpace.s20,
                    CruSpace.s12,
                  ),
                  child: Text(title, style: CruType.headline.tint(c.label)),
                ),
                const CruSeparator(),
              ] else
                const SizedBox(height: CruSpace.s8),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(
                    top: CruSpace.s6,
                    bottom: CruSpace.s10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final action in actions) ...[
                        if (action.destructive)
                          const CruSeparator(indent: CruSpace.s20),
                        InkWell(
                          splashFactory: NoSplash.splashFactory,
                          highlightColor: c.hoverFill,
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            action.onTap();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: CruSpace.s20,
                              vertical: CruSpace.s12,
                            ),
                            child: Row(
                              children: [
                                if (action.icon != null) ...[
                                  Icon(
                                    action.icon,
                                    size: 20,
                                    color: action.destructive
                                        ? c.redText
                                        : c.label2,
                                  ),
                                  const SizedBox(width: CruSpace.s14),
                                ],
                                Expanded(
                                  child: Text(
                                    action.label,
                                    style: CruType.row.tint(
                                      action.destructive ? c.redText : c.label,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

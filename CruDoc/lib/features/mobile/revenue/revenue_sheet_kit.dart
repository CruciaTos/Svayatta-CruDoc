import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/keyboard_inset.dart';

/// A secondary list action: a quiet capsule with an inset fill.
class RevenueCapsule extends StatelessWidget {
  const RevenueCapsule({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final CruIconData? icon;

  @override
  Widget build(BuildContext context) {
    final (fill, glyph) = mobileTone(context.cru, MobileTone.blue);
    return CruPressable(
      onTap: () {
        MobileHaptics.tap();
        onTap();
      },
      semanticLabel: label,
      builder: (context, _) => Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
        decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              CruIcon(icon!, size: 14, strokeWidth: 2, color: glyph),
              const SizedBox(width: CruSpace.s6),
            ],
            Text(label, style: MobileType.chip.tint(glyph)),
          ],
        ),
      ),
    );
  }
}

/// A bottom sheet in the same frame as the action sheets: a grabber, a
/// title, then [builder]'s content, lifted clear of the keyboard.
Future<void> showRevenueSheet(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) {
  return showCruSheet<void>(
    context: mobileRoot(context),
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) {
      final c = sheetContext.cru;
      return KeyboardInset(
        child: SafeArea(
          top: false,
          child: Container(
            margin: const EdgeInsets.all(CruSpace.s8),
            clipBehavior: Clip.antiAlias,
            decoration: ShapeDecoration(color: c.surface, shape: cruShape(28)),
            child: SingleChildScrollView(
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                    child: Text(
                      title,
                      style: MobileType.headline.tint(c.label),
                    ),
                  ),
                  const CruSeparator(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                    child: builder(sheetContext),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

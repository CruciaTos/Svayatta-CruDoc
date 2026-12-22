import 'package:flutter/material.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The Up next card's blue, which the Schedule screen takes for its whole
/// background.
const LinearGradient kScheduleGradient = CruInkCard.gradient;

/// The blue at the gradient's lower end, for text that sits on white
/// controls over it (the selected day, the Today pill).
Color get kScheduleBlue => kScheduleGradient.colors.last;

/// Appointment dots on the blue calendar: a light cyan that stands off both
/// the card and the white of the figures.
const Color kScheduleCyan = Color(0xFF64D2FF);

/// The date circles on the blue calendar, and today's a shade deeper.
const Color kScheduleNavy = Color(0xFF17306F);
const Color kScheduleNavyToday = Color(0xFF0E2157);

/// The circle of a day gone by: a faint white, so it sits back.
const Color kSchedulePast = Color(0x17FFFFFF);

/// The Schedule tab's blue, drawn by the shell outside the status-bar fade
/// so it reaches the top edge. It is fully there on the Schedule page
/// (index 1) and fades with the swipe to either side.
class MobileScheduleBackdrop extends StatelessWidget {
  const MobileScheduleBackdrop({
    super.key,
    required this.pages,
    required this.index,
  });

  final PageController pages;

  /// The page shown when the controller has no pixels yet.
  final int index;

  static const int page = 1;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: ListenableBuilder(
          listenable: pages,
          builder: (context, child) {
            var t = index == page ? 1.0 : 0.0;
            if (pages.hasClients && pages.position.hasPixels) {
              t = (1 - ((pages.page ?? page.toDouble()) - page).abs()).clamp(
                0.0,
                1.0,
              );
            }
            return t == 0
                ? const SizedBox.shrink()
                : Opacity(opacity: t, child: child);
          },
          child: const DecoratedBox(
            decoration: BoxDecoration(gradient: kScheduleGradient),
            child: SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

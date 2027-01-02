import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The full screen a physio turns towards the patient: the moving body, its
/// play bar, and one panel of words. Beside the body on a PC, under it on a
/// phone.
class BodyStagePage extends StatelessWidget {
  const BodyStagePage({
    super.key,
    required this.title,
    required this.controller,
    required this.panel,
    this.onView,
    this.footer,
  });

  final String title;
  final BodyController controller;

  /// Scrolls when it is taller than its space.
  final Widget panel;

  /// A small control on the body's top right corner.
  final Widget? onView;

  /// Stays put under the panel.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final desktop = usesDesktopLayout(context);
    final stage = Column(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(CruRadius.card),
            child: Stack(
              fit: StackFit.expand,
              children: [
                BodyView(controller: controller),
                Positioned(
                  bottom: CruSpace.s12,
                  right: CruSpace.s12,
                  child: BodyFigureSwitch(controller: controller),
                ),
                if (onView != null)
                  Positioned(
                    top: CruSpace.s12,
                    right: CruSpace.s12,
                    child: onView!,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s8),
        BodyPlayBar(controller: controller),
      ],
    );
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: SingleChildScrollView(child: panel)),
        if (footer != null) ...[const SizedBox(height: CruSpace.s12), footer!],
      ],
    );
    return MobileBackdropPage(
      child: Scaffold(
        backgroundColor: desktop ? c.canvas : Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          title: Text(title),
        ),
        body: SafeArea(
          top: false,
          child: Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(
                    CruSpace.s32,
                    CruSpace.s8,
                    CruSpace.s32,
                    CruSpace.s24,
                  )
                : const EdgeInsets.fromLTRB(
                    CruSpace.s16,
                    0,
                    CruSpace.s16,
                    CruSpace.s8,
                  ),
            child: desktop
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: stage),
                      const SizedBox(width: CruSpace.cardGap),
                      SizedBox(
                        width: CruSize.rightColumn,
                        child: CruCard(child: words),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(flex: 11, child: stage),
                      const SizedBox(height: CruSpace.s8),
                      Expanded(flex: 9, child: CruCard(child: words)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Numbered steps with the one happening now picked out. A phone has room for
/// that one only, so it shows just that, always the same height.
class BodySteps extends StatelessWidget {
  const BodySteps({
    super.key,
    required this.controller,
    required this.steps,
    this.titles,
  });

  final BodyController controller;
  final List<String> steps;
  final List<String>? titles;

  @override
  Widget build(BuildContext context) {
    final desktop = usesDesktopLayout(context);
    return ValueListenableBuilder(
      valueListenable: controller.play,
      builder: (context, play, _) {
        final now = play.step.clamp(0, steps.length - 1);
        final rows = [
          for (var i = 0; i < steps.length; i++)
            _step(context, i, current: !desktop || i == now),
        ];
        return desktop
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              )
            : IndexedStack(index: now, children: rows);
      },
    );
  }

  Widget _step(BuildContext context, int i, {required bool current}) {
    final c = context.cru;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: BoxDecoration(
        color: current ? c.inset : c.inset.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Text(
              '${i + 1}',
              style: CruType.body.tabular.w600.tint(
                current ? c.label : c.label3,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (titles != null)
                  Text(
                    titles![i],
                    style: CruType.body.w600.tint(current ? c.label : c.label2),
                  ),
                Text(
                  steps[i],
                  style: CruType.body.tint(current ? c.label : c.label2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

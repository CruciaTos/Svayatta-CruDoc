import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/domain/quick_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_top_bar.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/poster_hero.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Phone Patient details' pinned top: the way back, the patient's mini
/// identity (monogram, name; red ring when allergic) and the ••• menu.
/// The identity fades in as the poster's name scrolls under the bar
/// ([identity], 0 to 1), or stays shown while [identityShown] (the
/// Clinical page, an open sub-screen). Nothing else lives here.
class PatientPinnedBar extends StatelessWidget {
  const PatientPinnedBar({
    super.key,
    required this.summary,
    required this.allergic,
    required this.onBack,
    required this.menu,
    required this.identity,
    this.backLabel,
    this.identityShown = false,
  });

  final PatientSummary summary;
  final bool allergic;
  final VoidCallback onBack;

  /// The back link's label while a sub-screen is open ("Overview").
  final String? backLabel;

  /// The ••• menu.
  final Widget menu;

  /// How much of the mini identity shows, 0 to 1, from the page's scroll.
  final ValueListenable<double> identity;

  /// Forces the mini identity on (200 ms fade) whatever [identity] says.
  final bool identityShown;

  /// Height of the bar.
  static const double height = CruSize.control + CruSpace.s8;

  /// How far the glow fades out below the bar.
  static const double glowFade = CruSpace.s32 * 4;

  /// The glow behind the status bar and this bar, like a video's ambient
  /// light: the photo's own colours, blurred right out and fading away
  /// downwards, with no edge.
  static Widget glow(BuildContext context, ImageProvider? photo) {
    final c = context.cru;
    return IgnorePointer(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          // Only the alpha counts: an S curve, so the glow has no point
          // where it visibly starts or stops fading.
          colors: [
            for (var i = 0; i <= 12; i++)
              Colors.black.withValues(
                alpha: 0.75 * (1 - Curves.easeInOutSine.transform(i / 12)),
              ),
          ],
          stops: [for (var i = 0; i <= 12; i++) 0.1 + 0.9 * i / 12],
        ).createShader(bounds),
        child: ClipRect(
          child: photo == null
              ? ColoredBox(color: c.inset, child: const SizedBox.expand())
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 28,
                          sigmaY: 28,
                          tileMode: TileMode.clamp,
                        ),
                        child: Image(
                          image: photo,
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                    // Keeps the status bar's dark icons readable.
                    ColoredBox(color: c.surface.withValues(alpha: 0.2)),
                  ],
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final p = summary.patient;
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
        child: Row(
          children: [
            Flexible(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  // A white box as tall as the ••• button beside it.
                  child: Container(
                    height: CruSize.control,
                    padding: const EdgeInsets.only(
                      left: CruSpace.s8,
                      right: CruSpace.s12,
                    ),
                    decoration: ShapeDecoration(
                      color: c.surface,
                      shape: cruShape(
                        CruRadius.control,
                        side: BorderSide(color: c.hairline),
                      ),
                    ),
                    child: DetailsBackLink(onBack: onBack, label: backLabel),
                  ),
                ),
              ),
            ),
            Expanded(
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: identityShown ? 1 : 0),
                duration: CruMotion.of(context, CruMotion.fast),
                curve: CruMotion.curve,
                builder: (context, forced, _) => ValueListenableBuilder<double>(
                  valueListenable: identity,
                  builder: (context, scrolled, _) {
                    final opacity = math.max(forced, scrolled).clamp(0.0, 1.0);
                    return IgnorePointer(
                      child: ExcludeSemantics(
                        excluding: opacity == 0,
                        child: Opacity(
                          opacity: opacity,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: CruSpace.s8,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                PatientAvatar(
                                  name: p.fullName,
                                  size: 28,
                                  allergic: allergic,
                                  detailsPending: patientDetailsPending(p),
                                  patientId: p.id,
                                ),
                                const SizedBox(width: CruSpace.s8),
                                Flexible(
                                  child: Text(
                                    p.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MobileType.title2.tint(c.label),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            menu,
          ],
        ),
      ),
    );
  }
}

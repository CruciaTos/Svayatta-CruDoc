import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/patients/presentation/widgets/missing_details_dot.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/domain/quick_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/identity_header.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/patient_pinned_bar.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The patient's grey monogram. With [allergic] it wears a red ring (2 px,
/// 3 px gap): red is for patient safety, so the ring is the one coloured
/// thing about the avatar and stays visible when the page is scrolled.
class PatientAvatar extends StatelessWidget {
  const PatientAvatar({
    super.key,
    required this.name,
    required this.size,
    this.allergic = false,
    this.detailsPending = false,
  });

  final String name;
  final double size;
  final bool allergic;

  /// The record is still missing details: an amber ring, the same "waiting"
  /// colour as the capsule under the name.
  final bool detailsPending;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final monogram = CruMonogram(
      name: name,
      size: size,
      background: c.track,
      foreground: c.label2,
      showRing: false,
    );
    // Allergy comes first: red is for safety, and a half-filled record must
    // never hide it.
    final ring = allergic
        ? c.redText
        : detailsPending
        ? c.amberRing
        : null;
    if (ring == null) return monogram;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ring, width: 2),
      ),
      child: monogram,
    );
  }
}

class _PosterCameraButton extends StatelessWidget {
  const _PosterCameraButton({required this.onTap});

  final VoidCallback onTap;

  static const _cameraIcon = CruIconData(
    'M4 8.5a2 2 0 0 1 2-2h2l1.5-2h5l1.5 2h2a2 2 0 0 1 2 2V17'
    'a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2z',
    circles: [(12, 12.5, 3.5)],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: 'Patient photo',
      tooltip: 'Photo',
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        width: CruSize.squareButton,
        height: CruSize.squareButton,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: hovered ? cruHoverShade(c.surface, c) : c.surface,
          shape: CircleBorder(side: BorderSide(color: c.cardBorder)),
        ),
        child: CruIcon(
          _cameraIcon,
          size: 18,
          strokeWidth: 1.8,
          color: c.label2,
        ),
      ),
    );
  }
}

/// The poster's picture (blank without one). A tap blurs it and shows
/// [glance]; another tap clears it. The name sits above this layer.
class _PosterPhoto extends StatefulWidget {
  const _PosterPhoto({required this.photo, required this.glance});

  final ImageProvider? photo;
  final Widget? glance;

  @override
  State<_PosterPhoto> createState() => _PosterPhotoState();
}

class _PosterPhotoState extends State<_PosterPhoto> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final photo = widget.photo;
    final glance = widget.glance;
    final picture = photo == null
        ? const SizedBox.expand()
        : Image(
            image: photo,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.35),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    if (glance == null) return picture;
    return Semantics(
      label: _shown
          ? 'Hide visit and due summary'
          : 'Show visit and due summary',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _shown = !_shown),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: _shown ? 1 : 0),
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          builder: (context, t, _) => Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                enabled: t > 0,
                imageFilter: ImageFilter.blur(
                  sigmaX: 18 * t,
                  sigmaY: 18 * t,
                  tileMode: TileMode.clamp,
                ),
                child: picture,
              ),
              if (t > 0)
                Positioned(
                  left: CruSpace.s16,
                  right: CruSpace.s16,
                  // Below the photo button, above the name.
                  top: CruSpace.s16 + CruSize.squareButton + CruSpace.s12,
                  child: Opacity(
                    opacity: t,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s12,
                        vertical: CruSpace.s4,
                      ),
                      decoration: ShapeDecoration(
                        color: c.surface.withValues(alpha: 0.9),
                        shape: cruShape(CruRadius.control),
                      ),
                      child: glance,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Phone Patient details: large portrait poster card (nearly full width,
/// ~4:5 capped so the next section peeks on screen, radius 32). With a
/// [photo] the image fills the card with a soft bottom dark gradient and
/// white text; without a photo the photo area is blank neutral fill with
/// dark ink and no gradient.
class PatientPosterHero extends StatelessWidget {
  const PatientPosterHero({
    super.key,
    required this.summary,
    required this.allergies,
    required this.onEditPending,
    this.photo,
    this.onPickPhoto,
    this.glance,
    this.onEditName,
    this.onEditAge,
    this.onEditSex,
    this.onEditPhone,
  });

  final PatientSummary summary;

  /// Null when nothing is recorded (no pill).
  final KnownAllergies? allergies;

  /// Opens the edit sheet from the "Details pending" capsule.
  final VoidCallback onEditPending;

  /// Optional patient portrait image.
  final ImageProvider? photo;

  /// Opens the photo sheet (camera / gallery / remove). Null when editing is disallowed.
  final VoidCallback? onPickPhoto;

  /// Last, next and due: tapping the photo blurs it and shows these.
  final Widget? glance;

  /// Direct-edit callbacks when tapping individual fields on the poster.
  final VoidCallback? onEditName;
  final VoidCallback? onEditAge;
  final VoidCallback? onEditSex;
  final VoidCallback? onEditPhone;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final p = summary.patient;
    final a = allergies;
    final hasPhoto = photo != null;
    final sexLetter = PatientFormat.sexLetter(p.gender);
    final hasPhone = p.phone.trim().isNotEmpty;
    final pending = patientDetailsPending(p);

    final nameColor = hasPhoto ? Colors.white : c.label;
    final metaColor = hasPhoto
        ? Colors.white.withValues(alpha: 0.86)
        : c.label2;
    final metaStyle = MobileType.subhead.tabular.tint(metaColor);

    Widget metaItem(String text, VoidCallback? onTap, String label) {
      final t = Text(text, style: metaStyle);
      if (onTap == null) return t;
      return CruPressable(
        onTap: onTap,
        scaleOnPress: false,
        semanticLabel: 'Edit $label',
        builder: (context, hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            text,
            style: hovered ? metaStyle.tint(c.accentText) : metaStyle,
          ),
        ),
      );
    }

    final metaParts = <Widget>[
      metaItem('${p.age}', onEditAge, 'age'),
      if (sexLetter != null) ...[
        Text(' · ', style: metaStyle),
        metaItem(sexLetter, onEditSex, 'sex'),
      ],
      if (hasPhone) ...[
        Text(' · ', style: metaStyle),
        metaItem(PatientFormat.phone(p.phone), onEditPhone, 'phone'),
      ],
    ];

    // The photo takes the top half; medical history has the rest.
    final maxPosterH =
        (MediaQuery.sizeOf(context).height * 0.5 -
                MediaQuery.paddingOf(context).top -
                PatientPinnedBar.height -
                CruSpace.s24)
            .clamp(240.0, 480.0);

    return Padding(
      // The page's card gap follows; no extra space of its own.
      padding: const EdgeInsets.only(top: CruSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final posterH = math.min(box.maxWidth * 1.25, maxPosterH);
              return SizedBox(
                height: posterH,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: hasPhoto ? c.ink : c.inset,
                    shape: cruShape(
                      32,
                      side: hasPhoto
                          ? BorderSide.none
                          : BorderSide(color: c.cardBorder),
                    ),
                  ),
                  child: ClipRSuperellipse(
                    borderRadius: BorderRadius.circular(32),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          child: _PosterPhoto(photo: photo, glance: glance),
                        ),
                        if (hasPhoto)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: posterH * 0.48,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.35),
                                      Colors.black.withValues(alpha: 0.72),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (onPickPhoto != null)
                          Positioned(
                            top: CruSpace.s16,
                            right: CruSpace.s16,
                            child: _PosterCameraButton(onTap: onPickPhoto!),
                          ),
                        Positioned(
                          left: CruSpace.s20,
                          right: CruSpace.s20,
                          bottom: CruSpace.s20,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CruPressable(
                                onTap: onEditName,
                                scaleOnPress: false,
                                semanticLabel: onEditName != null
                                    ? 'Edit name: ${p.fullName}'
                                    : p.fullName,
                                builder: (context, hovered) => Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Semantics(
                                        header: true,
                                        child: Text(
                                          p.fullName,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: MobileType.largeTitle
                                              .copyWith(
                                                fontSize: 28,
                                                height: 34 / 28,
                                              )
                                              .tint(
                                                hovered && !hasPhoto
                                                    ? c.accentText
                                                    : nameColor,
                                              ),
                                        ),
                                      ),
                                    ),
                                    MissingDetailsDot(patient: p),
                                  ],
                                ),
                              ),
                              const SizedBox(height: CruSpace.s4),
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: metaParts,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          if (pending || a != null) ...[
            const SizedBox(height: CruSpace.s12),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                if (pending) DetailsPendingPill(onTap: onEditPending),
                if (a != null)
                  a.none
                      ? const CruInfoPill(
                          text: 'No known allergies',
                          icon: CruIcons.check,
                          tone: CruInfoPillTone.outlined,
                        )
                      : CruInfoPill(
                          text: 'Allergic to ${a.text}',
                          icon: CruIcons.warning,
                          tone: CruInfoPillTone.allergy,
                        ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

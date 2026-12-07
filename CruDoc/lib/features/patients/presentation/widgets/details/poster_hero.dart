import 'dart:math' as math;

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

    final screenH = MediaQuery.sizeOf(context).height;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomClear = MobileMetrics.bottom(context);
    final available = screenH - topPad - PatientPinnedBar.height - bottomClear;
    final maxPosterH = (available - 120).clamp(240.0, 480.0);

    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s4, bottom: CruSpace.s12),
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
                        if (hasPhoto) ...[
                          Image(image: photo!, fit: BoxFit.cover),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: posterH * 0.48,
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
                        ],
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

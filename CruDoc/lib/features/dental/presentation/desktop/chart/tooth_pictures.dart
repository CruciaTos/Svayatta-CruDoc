import 'package:flutter/widgets.dart';

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_anatomy.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_data.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_picture_outlines.dart';

/// Which side of the tooth a picture shows.
enum ToothSide { buccal, lingual, occlusal }

/// The realistic tooth pictures in `assets/images/tooth_cards/`.
///
/// There is one set for the patient's left side (21-28, 31-38); the right
/// side is the same picture mirrored. Milk teeth borrow the permanent tooth
/// they look most like (milk molars: the first permanent molar).
///
/// Made by `Dental_Vault/scripts/cards.py`, outside this repository.
abstract final class ToothPictures {
  static const _dir = 'assets/images/tooth_cards';

  /// The tooth the picture was made from, and whether to mirror it.
  static (String, bool) source(ToothSpec s) {
    final p = s.primary && s.position >= 4 ? 6 : s.position;
    return ('${s.upper ? 2 : 3}$p', s.patientRight);
  }

  /// The card for a finding or a treatment: this tooth in gum and bone, its
  /// crown pointing up.
  static String card(
    ToothSpec s, {
    ToothCondition? condition,
    ToothTreatment? treatment,
  }) {
    final name = switch (treatment) {
      ToothTreatment.filling => 'restored',
      ToothTreatment.rct => 'rootCanal',
      final t? => t.name,
      null => condition?.name ?? 'healthy',
    };
    return '$_dir/${source(s).$1}_$name.webp';
  }

  /// The bare tooth from one side, as the tooth page lays it out.
  static String view(ToothSpec s, ToothSide side, ToothVisual v) {
    final front = s.position <= 3;
    final finding = v.implant
        ? 'implant'
        : v.capped
        ? 'crown'
        : v.rootCanal
        ? 'rootCanal'
        : v.filled
        ? 'restored'
        : v.decay
        ? 'caries'
        : v.fractured
        ? 'fractured'
        : v.treatment != null
        ? 'healthy'
        : switch (v.condition) {
            ToothCondition.periapicalLesion => 'periapicalLesion',
            ToothCondition.boneLoss => 'boneLoss',
            _ => 'healthy',
          };
    final name = switch (side) {
      ToothSide.buccal => finding,
      ToothSide.lingual =>
        const {'fractured', 'crown', 'implant'}.contains(finding)
            ? finding
            : 'healthy',
      ToothSide.occlusal => switch (finding) {
        'crown' || 'implant' => 'crown',
        'fractured' => 'fractured',
        'caries' || 'restored' when !front => finding,
        _ => 'healthy',
      },
    };
    final prefix = switch (side) {
      ToothSide.buccal => 'b',
      ToothSide.lingual => 'l',
      ToothSide.occlusal => 'o',
    };
    return '$_dir/${source(s).$1}_${prefix}_$name.webp';
  }

  /// The biting surface's true outline.
  static ToothOutline outline(ToothSpec s) => toothOutlines[source(s).$1]!;

  /// How much of the height a side view leaves free above and below the
  /// tooth, as a share of the tooth's own length.
  static const double sideMargin = 0.03;

  /// The biting view is a square this much larger than the crown.
  static const double occlusalFrame = 1.08;
}

/// One tooth picture, mirrored for the patient's right side.
class ToothPicture extends StatelessWidget {
  const ToothPicture(
    this.asset, {
    super.key,
    required this.mirrored,
    this.fit = BoxFit.contain,
  });

  final String asset;
  final bool mirrored;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => Transform.flip(
    flipX: mirrored,
    child: Image.asset(
      asset,
      fit: fit,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    ),
  );
}

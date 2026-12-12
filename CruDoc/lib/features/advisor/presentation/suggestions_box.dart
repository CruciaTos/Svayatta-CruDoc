import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The top suggestions, under the Up next card. Hidden when there are none.
class SuggestionsBox extends ConsumerWidget {
  const SuggestionsBox({super.key});

  static const _shown = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(adviceProvider);
    if (all.isEmpty) return const SizedBox.shrink();
    final top = all.take(_shown);
    final more = all.length > _shown;

    if (!usesDesktopLayout(context)) {
      return MobileRowGroup(
        title: 'Suggestions',
        action: more ? 'See all' : null,
        onAction: more ? () => showAllAdvice(context) : null,
        indent: CruSpace.s16,
        children: [
          for (final a in top)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
              child: AdviceLine(a),
            ),
        ],
      );
    }
    final c = context.cru;
    return CruCard(
      semanticLabel: 'Suggestions',
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s24,
        CruSpace.s20,
        CruSpace.s24,
        CruSpace.s12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Suggestions',
                    style: CruType.headline.tint(c.label),
                  ),
                ),
              ),
              if (more)
                CruCapsuleButton(
                  label: 'See all',
                  semanticLabel: 'See all suggestions',
                  onPressed: () => showAllAdvice(context),
                ),
            ],
          ),
          for (final (i, a) in top.indexed) ...[
            if (i > 0) const CruSeparator(),
            AdviceLine(a),
          ],
        ],
      ),
    );
  }
}

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

/// The Suggestions box, by voice.
List<AiTool> advisorTools() => [
  AiTool(
    name: 'list_advice',
    description:
        "Today's suggestions from the clinic advisor (late running, idle "
        'gaps, unpaid bills, low stock...), most urgent first.',
    group: AiToolGroup.core,
    risk: AiToolRisk.read,
    run: (ctx, args) async {
      final list = ctx.read(likelyAdviceProvider);
      return AiToolResult.ok({
        'count': list.length,
        'advice': [
          for (final a in list.take(10))
            {
              'adviceId': a.id,
              'kind': a.kind.name,
              'urgency': a.urgency.name,
              'title': a.title,
              'reason': a.reason,
              'confidence': a.confidenceLevel.label,
              'actions': [for (final r in a.rows.take(4)) r.title],
            },
        ],
      });
    },
  ),
  AiTool(
    name: 'dismiss_advice',
    description:
        'Hide one suggestion on this device. It can return if the facts '
        'change. Use the adviceId from list_advice.',
    group: AiToolGroup.core,
    risk: AiToolRisk.write,
    params: const {'adviceId': AiParam.string('Suggestion id.')},
    run: (ctx, args) async {
      final id = args['adviceId'];
      if (id is! String || id.trim().isEmpty) {
        return AiToolResult.error('adviceId is needed.');
      }
      final known = ctx.read(adviceProvider).any((a) => a.id == id.trim());
      if (!known) return AiToolResult.error('No suggestion with that id.');
      await ctx.read(dismissedAdviceProvider.notifier).dismiss(id.trim());
      return AiToolResult.ok({'adviceId': id.trim()}, summary: 'Dismissed');
    },
  ),
];

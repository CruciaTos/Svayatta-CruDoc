import 'package:firebase_auth/firebase_auth.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

/// Campaign clean-up. Sending stays on the Campaigns screen.
List<AiTool> campaignTools() => [
  AiTool(
    name: 'delete_campaign',
    description:
        'Delete a campaign and its delivery log. Cannot be undone. Use the '
        'id from list_campaigns.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.messaging,
    params: const {
      'campaignId': AiParam.string('Campaign id.'),
      'title': AiParam.string('Title, for the confirm card.', required: false),
    },
    confirmText: (a) =>
        'Delete campaign ${a['title'] ?? 'this campaign'}? This cannot be '
        'undone.',
    run: (ctx, args) async {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final id = args['campaignId'];
      if (uid == null) return AiToolResult.error('Sign in first.');
      if (id is! String || id.trim().isEmpty) {
        return AiToolResult.error('campaignId is required.');
      }
      final repo = ctx.read(campaignRepositoryProvider);
      final c = await repo.getCampaign(uid, id.trim());
      if (c == null) return AiToolResult.error('No campaign with that id.');
      await repo.deleteCampaign(uid, c.id);
      return AiToolResult.ok({
        'campaignId': c.id,
      }, summary: 'Deleted "${c.title}"');
    },
  ),
];

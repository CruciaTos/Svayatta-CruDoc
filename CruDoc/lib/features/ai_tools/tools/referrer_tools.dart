import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_chat.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

const _maxItems = 15;

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

String _myUid(AiToolContext ctx) =>
    ctx.read(authStateProvider).value?.uid ?? '';

/// Doctors the clinic is linked to as referrers, plus open requests.
List<AiTool> referrerTools() => [
  AiTool(
    name: 'list_referrers',
    description:
        'Doctors linked as referrers (accepted) and requests still waiting, '
        'in either direction. Gives each doctor uid for the chat tools.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    run: (ctx, args) async {
      await ctx.read(referrerRequestsProvider.future);
      final me = _myUid(ctx);
      final links = ctx.read(referrerLinksProvider);
      final rows = [
        for (final e in links.entries)
          {
            'uid': e.key,
            'name': e.value.other(me).name,
            'status': e.value.status.name,
            'direction': e.value.fromUid == me ? 'sent by us' : 'sent to us',
          },
      ];
      return AiToolResult.ok({
        'count': rows.length,
        'referrers': rows.take(_maxItems).toList(),
        if (rows.length > _maxItems) 'truncated': true,
      });
    },
  ),
  AiTool(
    name: 'request_referrer',
    description:
        'Ask another CruDoc doctor to be a referrer. Needs their uid from '
        'find_person_by_crudoc_id. They get a request.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'uid': AiParam.string('The doctor uid.'),
      'name': AiParam.string(
        'Their name, for the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) => 'Ask ${a['name'] ?? 'this doctor'} to be a referrer?',
    run: (ctx, args) async {
      final uid = _str(args, 'uid');
      if (uid == null) return AiToolResult.error('A doctor uid is needed.');
      try {
        final status = await ReferralNetworkApi.instance.requestReferrer(uid);
        return AiToolResult.ok(
          {'uid': uid, 'status': status},
          summary: status == 'accepted'
              ? 'Already linked as referrers'
              : 'Referrer request sent',
        );
      } on ReferralNetworkException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'answer_referrer_request',
    description:
        'Accept or decline a referrer request another doctor sent us. Get '
        'fromUid from list_referrers.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'fromUid': AiParam.string('Uid of the doctor who asked.'),
      'accept': AiParam.boolean('True to accept, false to decline.'),
      'name': AiParam.string(
        'Their name, for the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        '${a['accept'] == false ? 'Decline' : 'Accept'} the referrer request '
        'from ${a['name'] ?? 'this doctor'}?',
    run: (ctx, args) async {
      final from = _str(args, 'fromUid');
      final accept = args['accept'];
      if (from == null || accept is! bool) {
        return AiToolResult.error('fromUid and accept are needed.');
      }
      try {
        await ReferralNetworkApi.instance.answerReferrer(from, accept: accept);
        return AiToolResult.ok({
          'fromUid': from,
          'accepted': accept,
        }, summary: accept ? 'Accepted the request' : 'Declined the request');
      } on ReferralNetworkException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'list_referrer_chats',
    description:
        'Chats with referrer doctors, newest first: last message and whether '
        'it is unread.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    run: (ctx, args) async {
      final me = _myUid(ctx);
      final chats = await ctx.read(referrerChatsProvider.future);
      final list = chats.values.toList()
        ..sort(
          (a, b) => (b.lastAt ?? DateTime(2000)).compareTo(
            a.lastAt ?? DateTime(2000),
          ),
        );
      return AiToolResult.ok({
        'count': list.length,
        'chats': [
          for (final c in list.take(_maxItems))
            {
              'otherUid': c.uids.firstWhere((u) => u != me, orElse: () => ''),
              'lastText': c.lastText,
              'lastFromMe': c.lastFromUid == me,
              if (c.lastAt != null) 'lastAt': c.lastAt!.toIso8601String(),
              'unread':
                  c.lastFromUid != me &&
                  c.lastAt != null &&
                  (c.readAt[me] ?? 0) < c.lastAt!.millisecondsSinceEpoch,
            },
        ],
      });
    },
  ),
  AiTool(
    name: 'read_referrer_chat',
    description: 'The latest messages with one referrer doctor, oldest first.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    params: const {'otherUid': AiParam.string('The referrer uid.')},
    run: (ctx, args) async {
      final other = _str(args, 'otherUid');
      final me = _myUid(ctx);
      if (other == null || me.isEmpty) {
        return AiToolResult.error('otherUid is needed.');
      }
      final msgs = await ctx.read(
        referrerMessagesProvider(referrerChatId(me, other)).future,
      );
      final recent = msgs.take(20).toList().reversed;
      return AiToolResult.ok({
        'count': msgs.length,
        'messages': [
          for (final m in recent)
            {
              'fromMe': m.fromUid == me,
              'text': m.text,
              'at': m.createdAt.toIso8601String(),
            },
        ],
      });
    },
  ),
  AiTool(
    name: 'send_referrer_message',
    description:
        'Send a short chat message (150 characters at most) to a referrer '
        'doctor. It leaves the clinic.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'toUid': AiParam.string('The referrer uid.'),
      'text': AiParam.string('The message, 150 characters at most.'),
      'name': AiParam.string(
        'Their name, for the confirm card.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Send to ${a['name'] ?? 'this doctor'}: "${a['text'] ?? ''}"?',
    run: (ctx, args) async {
      final to = _str(args, 'toUid');
      final text = _str(args, 'text');
      if (to == null || text == null) {
        return AiToolResult.error('toUid and text are needed.');
      }
      if (text.runes.length > kReferrerMessageMax) {
        return AiToolResult.error(
          'Keep it to $kReferrerMessageMax characters.',
        );
      }
      try {
        await ReferralNetworkApi.instance.sendMessage(
          toUid: to,
          text: text,
          messageId: newReferrerMessageId(),
        );
        return AiToolResult.ok({'toUid': to}, summary: 'Message sent');
      } on ReferralNetworkException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
  AiTool(
    name: 'respond_to_referral',
    description:
        'Move a received referral forward: accept, mark seen, complete, '
        'decline, or send a reply. Use the referralId from list_referrals.',
    group: AiToolGroup.dental,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.clinicalEdit,
    params: {
      'referralId': const AiParam.string('Referral id.'),
      'step': AiParam.enumOf([
        'accept',
        'seen',
        'complete',
        'decline',
        'reply',
      ], 'What to do with it.'),
      'note': const AiParam.string('Short note.', required: false),
      'reply': const AiParam.string(
        'Reply text, when step is reply.',
        required: false,
      ),
    },
    confirmText: (a) =>
        'Mark this referral as ${a['step'] ?? 'updated'} and tell the '
        'referring doctor?',
    run: (ctx, args) async {
      final id = _str(args, 'referralId');
      final stepName = _str(args, 'step');
      final step = ShareStep.values
          .where((s) => s.name == stepName && s != ShareStep.withdraw)
          .firstOrNull;
      if (id == null || step == null) {
        return AiToolResult.error('referralId and a valid step are needed.');
      }
      final reply = _str(args, 'reply') ?? '';
      if (step == ShareStep.reply && reply.isEmpty) {
        return AiToolResult.error('Give the reply text.');
      }
      try {
        final status = await ReferralNetworkApi.instance.update(
          id,
          step,
          note: _str(args, 'note') ?? '',
          reply: reply,
        );
        return AiToolResult.ok({
          'referralId': id,
          'status': status.label,
        }, summary: 'Referral is now ${status.label}');
      } on ReferralNetworkException catch (e) {
        return AiToolResult.error(e.message);
      }
    },
  ),
];

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_share_flows.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_chat.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// UIDs the signed-in doctor has blocked (`referrer_blocks`).
final blockedReferrerUidsProvider = StreamProvider<Set<String>>((ref) {
  final uid = ref.watch(authStateProvider).value?.uid;
  if (uid == null || DemoSessionService.isDemoMode) {
    return Stream.value(const {});
  }
  return FirebaseFirestore.instance
      .collection('referrer_blocks')
      .where('blockerUid', isEqualTo: uid)
      .snapshots()
      .map(
        (snap) => {
          for (final d in snap.docs)
            if ((d.data()['blockedUid'] as String? ?? '').isNotEmpty)
              d.data()['blockedUid'] as String,
        },
      );
});

extension ReferrerSafetyApi on ReferralNetworkApi {
  /// Blocks or unblocks a connected doctor [uid].
  Future<void> setBlock({required String uid, required bool blocked}) async {
    await callAction('setBlock', {'uid': uid, 'blocked': blocked});
  }

  /// Packages chat & referral evidence and sends a report to Super Admin.
  Future<void> reportReferrer({
    required String uid,
    required String reason,
    required String note,
    required String reportId,
    required bool block,
  }) async {
    await callAction(
      'report',
      {
        'uid': uid,
        'reason': reason,
        'note': note,
        'reportId': reportId,
        'block': block,
      },
      const Duration(seconds: 120),
    );
  }
}

/// Blocks (after confirmation) or unblocks [uid] immediately.
Future<void> toggleReferrerBlock(
  BuildContext context, {
  required String uid,
  required String name,
  required bool currentlyBlocked,
}) async {
  if (!currentlyBlocked) {
    final ok = await confirmDental(
      context,
      title: 'Block ${drName(name)}?',
      body: "They can't message you or send you new referrals.",
      action: 'Block',
    );
    if (!ok || !context.mounted) return;
  }
  try {
    await ReferralNetworkApi.instance.setBlock(
      uid: uid,
      blocked: !currentlyBlocked,
    );
  } on ReferralNetworkException catch (e) {
    if (context.mounted) recToast(context, e.message);
  }
}

/// Opens the Report dialog for [uid].
Future<void> showReportReferrerDialog(
  BuildContext context, {
  required String uid,
  required String name,
  required bool alreadyBlocked,
}) => showDialog<void>(
  context: context,
  builder: (_) => ReportReferrerDialog(
    uid: uid,
    name: name,
    alreadyBlocked: alreadyBlocked,
  ),
);

/// "More" menu button for CruDoc doctors (Report + Block/Unblock).
class ReferrerMoreMenu extends StatelessWidget {
  const ReferrerMoreMenu({
    super.key,
    required this.uid,
    required this.name,
    required this.isBlocked,
  });

  final String uid;
  final String name;
  final bool isBlocked;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return PopupMenuButton<String>(
      tooltip: 'More',
      icon: CruIcon(CruIcons.more, size: 18, color: c.label2),
      onSelected: (value) {
        if (value == 'report') {
          showReportReferrerDialog(
            context,
            uid: uid,
            name: name,
            alreadyBlocked: isBlocked,
          );
        } else if (value == 'block') {
          toggleReferrerBlock(
            context,
            uid: uid,
            name: name,
            currentlyBlocked: isBlocked,
          );
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'report', child: Text('Report')),
        PopupMenuItem(
          value: 'block',
          child: Text(isBlocked ? 'Unblock' : 'Block'),
        ),
      ],
    );
  }
}

const _reportReasons = <(String key, String label)>[
  ('spam', 'Spam'),
  ('abuse', 'Abusive or harassing'),
  ('patient_info', 'Shares wrong patient information'),
  ('impersonation', 'Pretending to be someone else'),
  ('other', 'Other'),
];

/// Dialog to report a CruDoc referrer to Super Admin.
class ReportReferrerDialog extends StatefulWidget {
  const ReportReferrerDialog({
    super.key,
    required this.uid,
    required this.name,
    required this.alreadyBlocked,
    this.initialReason,
    this.initialNote = '',
    this.initialConsent = false,
    this.initialBusy = false,
    this.initialError,
  });

  final String uid;
  final String name;
  final bool alreadyBlocked;
  final String? initialReason;
  final String initialNote;
  final bool initialConsent;
  final bool initialBusy;
  final String? initialError;

  @override
  State<ReportReferrerDialog> createState() => _ReportReferrerDialogState();
}

class _ReportReferrerDialogState extends State<ReportReferrerDialog> {
  late String? _reason = widget.initialReason;
  late final TextEditingController _note = TextEditingController(
    text: widget.initialNote,
  );
  late bool _alsoBlock = !widget.alreadyBlocked;
  late bool _consent = widget.initialConsent;
  late bool _busy = widget.initialBusy;
  late String? _error = widget.initialError;
  String? _reportId;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_reason == null) {
      setState(() => _error = 'Choose a reason.');
      return;
    }
    if (!_consent) {
      setState(() => _error = 'Tick the box to continue.');
      return;
    }
    final reportId = _reportId ??= newReferrerMessageId();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ReferralNetworkApi.instance.reportReferrer(
        uid: widget.uid,
        reason: _reason!,
        note: _note.text.trim(),
        reportId: reportId,
        block: widget.alreadyBlocked ? false : _alsoBlock,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      recToast(context, "Report sent. We'll look at it.");
    } on ReferralNetworkException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final doctorLabel = drName(widget.name);
    return CruFormDialog(
      title: 'Report $doctorLabel',
      submitLabel: 'Send report',
      busy: _busy,
      notice: _error,
      onSubmit: _submit,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              for (final (key, label) in _reportReasons)
                ChoiceChip(
                  label: Text(label),
                  selected: _reason == key,
                  onSelected: _busy
                      ? null
                      : (v) => setState(() => _reason = v ? key : null),
                ),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          TextField(
            controller: _note,
            enabled: !_busy,
            maxLength: 500,
            minLines: 2,
            maxLines: 4,
            style: CruType.subhead.tint(c.label),
            decoration: const InputDecoration(
              labelText: 'Add a note',
              border: OutlineInputBorder(),
            ),
          ),
          if (!widget.alreadyBlocked) ...[
            const SizedBox(height: CruSpace.s8),
            CheckboxListTile(
              value: _alsoBlock,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _alsoBlock = v ?? false),
              title: Text(
                'Also block them',
                style: CruType.subhead.tint(c.label),
              ),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
          ],
          const SizedBox(height: CruSpace.s4),
          CheckboxListTile(
            value: _consent,
            onChanged: _busy
                ? null
                : (v) => setState(() => _consent = v ?? false),
            title: Text(
              "CruDoc's team will receive all messages, referrals and files "
              'between you and $doctorLabel, including patient details.',
              style: CruType.caption.tint(c.label2),
            ),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
          ),
        ],
      ),
    );
  }
}

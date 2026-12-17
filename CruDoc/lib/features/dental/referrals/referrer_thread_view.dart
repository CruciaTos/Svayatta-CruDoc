import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_dialogs.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_share_flows.dart';
import 'package:doctor_management_app/features/dental/referrals/referrals_screen.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_chat.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_safety.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_thread.dart';
import 'package:doctor_management_app/features/dental/referrals/referrers_screen.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/open_study.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Chat-style timeline of referrals, updates, replies, radiology scans and
/// short messages exchanged with one referrer.
class ReferrerThreadView extends ConsumerStatefulWidget {
  const ReferrerThreadView({
    super.key,
    required this.entryKey,
    required this.onInfo,
    this.onClose,
  });

  final String entryKey;
  final VoidCallback onInfo;
  final VoidCallback? onClose;

  @override
  ConsumerState<ReferrerThreadView> createState() => _ReferrerThreadViewState();
}

class _ReferrerThreadViewState extends ConsumerState<ReferrerThreadView>
    with WidgetsBindingObserver {
  final _composer = TextEditingController();
  final _composerFocus = FocusNode();
  bool _sending = false;
  String? _pendingMessageId;
  String _pendingText = '';
  bool _closedSent = false;
  bool _foreground = true;
  int _lastMarkedReadMs = 0;
  String _lastMarkedChatId = '';
  final Set<String> _acceptingIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant ReferrerThreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entryKey != widget.entryKey) {
      _closedSent = false;
      _lastMarkedReadMs = 0;
      _lastMarkedChatId = '';
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _composer.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _maybeMarkRead();
  }

  void _maybeMarkRead() {
    if (!mounted || !_foreground) return;
    // Not read while another page or a dialog covers the chat.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final myUid = ref.read(authStateProvider).value?.uid ?? '';
    if (myUid.isEmpty) return;
    final entries = ref.read(referrerEntriesProvider);
    final entry = entries.where((e) => e.key == widget.entryKey).firstOrNull;
    final otherUid = entry?.contact?.crudocUid ?? '';
    if (otherUid.isEmpty) return;

    final chatId = referrerChatId(myUid, otherUid);
    final chat = (ref.read(referrerChatsProvider).value ?? const {})[chatId];
    final messages =
        ref.read(referrerMessagesProvider(chatId)).value ?? const [];

    int newestTheirMs = 0;
    for (final m in messages) {
      if (m.fromUid == otherUid) {
        final ms = m.createdAt.millisecondsSinceEpoch;
        if (ms > newestTheirMs) newestTheirMs = ms;
      }
    }
    if (newestTheirMs == 0) return;

    final myReadAt = chat?.readAt[myUid] ?? 0;
    if (newestTheirMs <= myReadAt) return;
    if (_lastMarkedChatId == chatId && newestTheirMs <= _lastMarkedReadMs) {
      return;
    }

    _lastMarkedChatId = chatId;
    _lastMarkedReadMs = newestTheirMs;
    unawaited(
      ReferralNetworkApi.instance
          .markRead(otherUid: otherUid, upTo: newestTheirMs)
          .catchError((Object _) {
            if (mounted && _lastMarkedChatId == chatId) {
              _lastMarkedReadMs = myReadAt;
            }
          }),
    );
  }

  Future<void> _send(String toUid) async {
    final text = _composer.text.trim();
    if (text.isEmpty || _sending) return;
    // The same id only for a retry of the same words: the server ignores a
    // repeated id, so an edited message needs its own.
    if (_pendingMessageId == null || _pendingText != text) {
      _pendingMessageId = newReferrerMessageId();
      _pendingText = text;
    }
    final msgId = _pendingMessageId!;
    setState(() => _sending = true);
    try {
      await ReferralNetworkApi.instance.sendMessage(
        toUid: toUid,
        text: text,
        messageId: msgId,
      );
      if (!mounted) return;
      _pendingMessageId = null;
      _composer.clear();
    } on ReferralNetworkException catch (e) {
      if (mounted) recToast(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _acceptReferral(DentalReferral r) async {
    if (_acceptingIds.contains(r.id)) return;
    setState(() => _acceptingIds.add(r.id));
    await runShareStep(context, r, ShareStep.accept);
    if (mounted) setState(() => _acceptingIds.remove(r.id));
  }

  Future<void> _askConnect(ReferralContact contact) async {
    try {
      final status = await ReferralNetworkApi.instance.requestReferrer(
        contact.crudocUid,
      );
      if (!mounted) return;
      recToast(
        context,
        status == 'accepted'
            ? '${drName(contact.name)} is in your referrers'
            : 'Asked ${drName(contact.name)}. They’ll show in amber until '
                  'they accept',
      );
    } on ReferralNetworkException catch (e) {
      if (mounted) recToast(context, e.message);
    }
  }

  Future<void> _launchPhone(String phone) async {
    final uri = Uri.parse('tel:$phone');
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      recToast(context, "Couldn't open that.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final entries = ref.watch(referrerEntriesProvider);
    final entry = entries.where((e) => e.key == widget.entryKey).firstOrNull;
    if (entry == null) {
      if (!_closedSent) {
        _closedSent = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onClose?.call();
        });
      }
      return const SizedBox.shrink();
    }

    final myUid = ref.watch(authStateProvider).value?.uid ?? '';
    final contact = entry.contact;
    final links = ref.watch(referrerLinksProvider);
    final request = contact != null && contact.onCruDoc
        ? links[contact.crudocUid]
        : null;
    final link = contact == null
        ? ReferrerLink.saved
        : referrerLinkOf(contact, links);

    final otherUid = contact?.crudocUid ?? '';
    final blockedUids =
        ref.watch(blockedReferrerUidsProvider).value ?? const <String>{};
    final isBlocked = otherUid.isNotEmpty && blockedUids.contains(otherUid);
    final chatId = myUid.isNotEmpty && otherUid.isNotEmpty
        ? referrerChatId(myUid, otherUid)
        : '';
    final chats = ref.watch(referrerChatsProvider).value ?? const {};
    final chat = chatId.isNotEmpty ? chats[chatId] : null;
    final messages = chatId.isNotEmpty
        ? (ref.watch(referrerMessagesProvider(chatId)).value ??
              const <ReferrerMessage>[])
        : const <ReferrerMessage>[];
    final otherReadAt = otherUid.isNotEmpty ? (chat?.readAt[otherUid] ?? 0) : 0;

    // Also rebuilds when a covering page or dialog closes.
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    if (onTop && chatId.isNotEmpty && messages.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeMarkRead());
    }

    final patients =
        ref.watch(patientsStreamProvider).value ?? const <Patient>[];
    final items = referrerThread(entry, messages: messages, myUid: myUid);

    // Keeps the message bar clear of a phone's gesture bar.
    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ThreadHeader(
            entry: entry,
            // Blocked says it all in the bottom bar.
            link: isBlocked ? ReferrerLink.saved : link,
            request: request,
            isBlocked: isBlocked,
            onInfo: widget.onInfo,
            onClose: widget.onClose,
            onCall: _launchPhone,
          ),
          Divider(height: 1, thickness: 1, color: c.separator),
          Expanded(
            child: items.isEmpty
                ? const Center(
                    child: DentalEmptyState(
                      icon: RadIcons.referrer,
                      title: 'Nothing yet',
                      body: '',
                    ),
                  )
                : _ThreadList(
                    items: items,
                    patients: patients,
                    otherReadAt: otherReadAt,
                    acceptingIds: _acceptingIds,
                    onAccept: _acceptReferral,
                    onSendDraft: (r, p) =>
                        sendDraftReferral(context, ref, r, p),
                  ),
          ),
          _ThreadComposerBar(
            contact: contact,
            request: request,
            link: link,
            isBlocked: isBlocked,
            controller: _composer,
            focusNode: _composerFocus,
            sending: _sending,
            onNewReferral: () => showDialog<void>(
              context: context,
              builder: (_) => ReferralEditDialog(initialContact: contact),
            ),
            onAskConnect: () {
              if (contact == null || contact.crudocUid.isEmpty) return;
              _askConnect(contact);
            },
            onUnblock: () => toggleReferrerBlock(
              context,
              uid: otherUid,
              name: entry.name,
              currentlyBlocked: true,
            ),
            onSend: () => _send(otherUid),
          ),
        ],
      ),
    );
  }
}

class _ThreadHeader extends StatelessWidget {
  const _ThreadHeader({
    required this.entry,
    required this.link,
    required this.request,
    required this.isBlocked,
    required this.onInfo,
    required this.onClose,
    required this.onCall,
  });

  final ReferrerEntry entry;
  final ReferrerLink link;
  final ReferrerRequest? request;
  final bool isBlocked;
  final VoidCallback onInfo;
  final VoidCallback? onClose;
  final Future<void> Function(String phone) onCall;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final cnt = entry.contact;
    final sub = [
      if (cnt != null && cnt.specialty.isNotEmpty) cnt.specialty,
      if (entry.clinic.isNotEmpty) entry.clinic,
      if (entry.city.isNotEmpty) entry.city,
    ].join(' · ');
    final phone = (cnt?.phone ?? '').replaceAll(RegExp(r'[^0-9+]'), '');

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s12,
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onInfo,
              borderRadius: BorderRadius.circular(CruRadius.control),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
                child: Row(
                  children: [
                    CruMonogram(name: entry.name, size: CruSize.monogramRow),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: CruSpace.s8,
                            runSpacing: CruSpace.s4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: CruType.callout.w600.tint(c.label),
                              ),
                              if (link == ReferrerLink.pending)
                                CruPill(
                                  text: 'Waiting to accept',
                                  background: c.amberTint,
                                  foreground: c.amberText,
                                )
                              else if (link == ReferrerLink.declined)
                                CruPill(
                                  text: declinedRequestText(request),
                                  background: c.redTint,
                                  foreground: c.redText,
                                ),
                            ],
                          ),
                          if (sub.isNotEmpty)
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CruType.caption.tint(c.label2),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (phone.isNotEmpty)
            CruIconButton(
              icon: CruIcons.phone,
              semanticLabel: 'Call',
              tooltip: 'Call',
              onPressed: () => onCall(phone),
            ),
          CruIconButton(
            icon: CruIcons.info,
            semanticLabel: 'Info',
            tooltip: 'Info',
            onPressed: onInfo,
          ),
          if (cnt != null && cnt.onCruDoc)
            ReferrerMoreMenu(
              uid: cnt.crudocUid,
              name: entry.name,
              isBlocked: isBlocked,
            ),
          if (onClose != null && !cruIsPhone(context))
            CruIconButton(
              icon: CruIcons.close,
              semanticLabel: 'Close',
              tooltip: 'Close',
              onPressed: onClose,
            ),
        ],
      ),
    );
  }
}

class _ThreadList extends ConsumerWidget {
  const _ThreadList({
    required this.items,
    required this.patients,
    required this.otherReadAt,
    required this.acceptingIds,
    required this.onAccept,
    required this.onSendDraft,
  });

  final List<ThreadItem> items;
  final List<Patient> patients;
  final int otherReadAt;
  final Set<String> acceptingIds;
  final Future<void> Function(DentalReferral) onAccept;
  final Future<void> Function(DentalReferral, Patient) onSendDraft;

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static String _dayLabel(DateTime d, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return 'Today';
    if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return d.year == now.year
        ? DateFormat('d MMMM').format(d)
        : DateFormat('d MMMM yyyy').format(d);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final now = DateTime.now();
    // items is oldest-first. Build newest-first entries for ListView(reverse: true)
    // so index 0 sits at the bottom. A date chip placed right after an item in
    // this reversed list renders directly above that item on screen.
    final rows = <Widget>[];
    final rev = items.reversed.toList();
    for (var i = 0; i < rev.length; i++) {
      final item = rev[i];
      rows.add(_buildItem(context, ref, item));
      final isOldestOfDay =
          i == rev.length - 1 || !_sameDay(item.at, rev[i + 1].at);
      if (isOldestOfDay) {
        rows.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: CruSpace.s12,
                  vertical: CruSpace.s4,
                ),
                decoration: ShapeDecoration(
                  color: c.track,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  _dayLabel(item.at, now),
                  style: CruType.caption.tint(c.label2),
                ),
              ),
            ),
          ),
        );
      }
    }

    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s12,
      ),
      itemCount: rows.length,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.only(bottom: CruSpace.s8),
        child: rows[i],
      ),
    );
  }

  Patient? _patientFor(DentalReferral r) =>
      patients.where((p) => p.id == r.patientId).firstOrNull;

  void _openReferral(BuildContext context, DentalReferral r, Patient? patient) {
    showDialog<void>(
      context: context,
      builder: (_) => r.isShared
          ? SharedReferralDialog(referral: r)
          : ReferralEditDialog(initialReferral: r, initialPatient: patient),
    );
  }

  Widget _buildItem(BuildContext context, WidgetRef ref, ThreadItem item) {
    final c = context.cru;
    final maxW = cruIsPhone(context)
        ? MediaQuery.sizeOf(context).width * 0.8
        : 440.0;
    final time = DashFormat.time(item.at);
    // My boxes are darker, so their small print needs the stronger grey.
    final meta = item.mine ? c.label2 : c.label3;

    switch (item) {
      case ThreadUpdateItem():
        final r = item.referral;
        final patientName = referralPatientLabel(r, _patientFor(r));
        final note = item.note.isNotEmpty ? ' · ${item.note}' : '';
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
          child: Center(
            child: Text(
              '$patientName: ${item.word}$note · $time',
              textAlign: TextAlign.center,
              style: CruType.caption.tabular.tint(c.label3),
            ),
          ),
        );

      case ThreadReferralItem():
        final r = item.referral;
        final patient = _patientFor(r);
        final patientName = referralPatientLabel(r, patient);
        final fileCount = r.attachments.isNotEmpty
            ? r.attachments.length
            : (r.share?.attachments.length ?? 0);
        final showAccept =
            r.direction == ReferralDirection.inbound &&
            r.isShared &&
            r.status == ReferralStatus.sent;
        final showSend =
            r.direction == ReferralDirection.out &&
            r.status == ReferralStatus.draft &&
            patient != null;

        return _BubbleAlign(
          mine: item.mine,
          maxWidth: maxW,
          onTap: () => _openReferral(context, r, patient),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(patientName, style: CruType.callout.w600.tint(c.label)),
              if (r.reason.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s4),
                Text(
                  r.reason,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.subhead.tint(c.label2),
                ),
              ],
              if (r.teeth.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s4),
                Text(
                  'Teeth ${r.teeth.join(', ')}',
                  style: CruType.caption.tabular.tint(c.label2),
                ),
              ],
              if (fileCount > 0) ...[
                const SizedBox(height: CruSpace.s4),
                Text(
                  '$fileCount ${fileCount == 1 ? 'file' : 'files'}',
                  style: CruType.caption.tabular.tint(c.label2),
                ),
              ],
              const SizedBox(height: CruSpace.s8),
              Wrap(
                spacing: CruSpace.s8,
                runSpacing: CruSpace.s4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (r.urgency != ReferralUrgency.routine)
                    CruPill(
                      text: r.urgency.label,
                      background: r.urgency == ReferralUrgency.urgent
                          ? c.amberTint
                          : c.inset,
                      foreground: r.urgency == ReferralUrgency.urgent
                          ? c.amberText
                          : c.label2,
                    ),
                  _referralStatusPill(c, r),
                  Text(time, style: CruType.caption.tabular.tint(meta)),
                ],
              ),
              if (showAccept || showSend) ...[
                const SizedBox(height: CruSpace.s8),
                if (showAccept)
                  CruCapsuleButton(
                    label: 'Accept',
                    icon: CruIcons.check,
                    onPressed: acceptingIds.contains(r.id)
                        ? null
                        : () => onAccept(r),
                  )
                else if (showSend)
                  CruCapsuleButton(
                    label: 'Send',
                    icon: CruIcons.send,
                    onPressed: () => onSendDraft(r, patient),
                  ),
              ],
            ],
          ),
        );

      case ThreadReplyItem():
        final r = item.referral;
        final patient = _patientFor(r);
        final patientName = referralPatientLabel(r, patient);
        return _BubbleAlign(
          mine: item.mine,
          maxWidth: maxW,
          onTap: () => _openReferral(context, r, patient),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reply · $patientName',
                style: CruType.caption.w600.tint(c.label2),
              ),
              const SizedBox(height: CruSpace.s4),
              Text(
                item.text,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: CruType.subhead.tint(c.label),
              ),
              const SizedBox(height: CruSpace.s4),
              Align(
                alignment: Alignment.centerRight,
                child: Text(time, style: CruType.caption.tabular.tint(meta)),
              ),
            ],
          ),
        );

      case ThreadScanItem():
        final s = item.study;
        final mod = s.description.isNotEmpty
            ? '${s.modality.label} · ${s.description}'
            : s.modality.label;
        return _BubbleAlign(
          mine: false,
          maxWidth: maxW,
          onTap: () => openRadStudy(context, ref, s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.patientName, style: CruType.callout.w600.tint(c.label)),
              const SizedBox(height: CruSpace.s4),
              Text(
                mod,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: CruType.subhead.tint(c.label2),
              ),
              const SizedBox(height: CruSpace.s8),
              Wrap(
                spacing: CruSpace.s8,
                runSpacing: CruSpace.s4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  s.status == RadStudyStatus.delivered
                      ? CruPill(
                          text: 'Report sent',
                          background: c.greenTint,
                          foreground: c.greenText,
                        )
                      : radStatusPill(c, s.status),
                  if (s.fee != null && s.fee! > 0)
                    Text(
                      RadFormat.rupees(s.fee!),
                      style: CruType.caption.w600.tabular.tint(c.label),
                    ),
                  Text(time, style: CruType.caption.tabular.tint(c.label3)),
                ],
              ),
            ],
          ),
        );

      case ThreadMessageItem():
        final msg = item.message;
        final isRead =
            item.mine &&
            otherReadAt > 0 &&
            msg.createdAt.millisecondsSinceEpoch <= otherReadAt;
        return _BubbleAlign(
          mine: item.mine,
          maxWidth: maxW,
          child: Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s4,
            children: [
              Text(msg.text, style: CruType.subhead.tint(c.label)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(time, style: CruType.caption.tabular.tint(meta)),
                  if (item.mine) ...[
                    const SizedBox(width: CruSpace.s4),
                    Semantics(
                      label: isRead ? 'Read' : 'Sent',
                      child: CruIcon(
                        isRead ? CruIcons.checkDouble : CruIcons.check,
                        size: 14,
                        color: isRead ? c.greenText : c.label2,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
    }
  }

  static Widget _referralStatusPill(CruColors c, DentalReferral r) {
    if (r.direction == ReferralDirection.inbound &&
        r.status == ReferralStatus.sent) {
      return CruPill(
        text: 'Waiting for you',
        background: c.amberTint,
        foreground: c.amberText,
      );
    }
    final (bg, fg) = switch (r.status) {
      ReferralStatus.completed => (c.greenTint, c.greenText),
      ReferralStatus.declined => (c.redTint, c.redText),
      ReferralStatus.draft || ReferralStatus.withdrawn => (c.inset, c.label2),
      ReferralStatus.sent ||
      ReferralStatus.acknowledged ||
      ReferralStatus.seen => (c.amberTint, c.amberText),
    };
    return CruPill(text: r.status.label, background: bg, foreground: fg);
  }
}

class _BubbleAlign extends StatelessWidget {
  const _BubbleAlign({
    required this.mine,
    required this.maxWidth,
    required this.child,
    this.onTap,
  });

  final bool mine;
  final double maxWidth;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final box = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        color: mine ? c.track : c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CruRadius.control),
          side: BorderSide(color: mine ? c.track : c.cardBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: CruSpace.s12,
              vertical: CruSpace.s8,
            ),
            child: child,
          ),
        ),
      ),
    );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: box,
    );
  }
}

class _ThreadComposerBar extends StatelessWidget {
  const _ThreadComposerBar({
    required this.contact,
    required this.request,
    required this.link,
    required this.isBlocked,
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onNewReferral,
    required this.onAskConnect,
    required this.onUnblock,
    required this.onSend,
  });

  final ReferralContact? contact;
  final ReferrerRequest? request;
  final ReferrerLink link;
  final bool isBlocked;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final VoidCallback onNewReferral;
  final VoidCallback onAskConnect;
  final VoidCallback onUnblock;
  final VoidCallback onSend;

  bool get _isDesktop {
    if (kIsWeb) return true;
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final cnt = contact;
    if (cnt == null) {
      return const SizedBox.shrink();
    }
    if (isBlocked) {
      return Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.separator)),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s16,
          vertical: CruSpace.s8,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'You blocked ${drName(cnt.name)}',
                style: CruType.subhead.tint(c.label2),
              ),
            ),
            const SizedBox(width: CruSpace.s8),
            CruCapsuleButton(
              label: 'Unblock',
              kind: CruCapsuleKind.tinted,
              onPressed: onUnblock,
            ),
          ],
        ),
      );
    }
    if (link == ReferrerLink.declined) {
      return const SizedBox.shrink();
    }

    final newReferralBtn = CruIconButton(
      icon: CruIcons.plus,
      semanticLabel: 'New referral',
      tooltip: 'New referral',
      onPressed: onNewReferral,
    );

    Widget trailing;
    if (!cnt.onCruDoc) {
      trailing = const Spacer();
    } else if (request == null) {
      trailing = Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: CruCapsuleButton(
            label: 'Ask to connect',
            kind: CruCapsuleKind.tinted,
            onPressed: onAskConnect,
          ),
        ),
      );
    } else if (request!.status == ReferrerRequestStatus.pending) {
      trailing = Expanded(
        child: Text(
          'You can message once the request is accepted',
          style: CruType.caption.tint(c.label2),
        ),
      );
    } else {
      trailing = Expanded(
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final count = value.text.runes.length;
            final canSend = !sending && value.text.trim().isNotEmpty;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Focus(
                    onKeyEvent: (node, event) {
                      if (_isDesktop &&
                          event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.enter &&
                          !HardwareKeyboard.instance.isShiftPressed) {
                        if (canSend) onSend();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(CruRadius.control),
                        border: Border.all(color: c.cardBorder),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s12,
                        vertical: CruSpace.s8,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: controller,
                              focusNode: focusNode,
                              readOnly: sending,
                              minLines: 1,
                              maxLines: 4,
                              style: CruType.subhead.tint(c.label),
                              inputFormatters: [_CodePointLimitFormatter()],
                              decoration: InputDecoration(
                                isDense: true,
                                // The box around it is the field; the theme's
                                // own fill and borders would draw inside it.
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                                hintText: 'Message…',
                                hintStyle: CruType.subhead.tint(c.label3),
                              ),
                            ),
                          ),
                          const SizedBox(width: CruSpace.s8),
                          Text(
                            '$count/$kReferrerMessageMax',
                            style: CruType.caption.tabular.tint(c.label3),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                _SendButton(enabled: canSend, onPressed: onSend),
              ],
            );
          },
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.separator)),
      ),
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s8,
        CruSpace.s8,
        CruSpace.s12,
        CruSpace.s8,
      ),
      child: Row(
        crossAxisAlignment:
            cnt.onCruDoc && request?.status == ReferrerRequestStatus.accepted
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.center,
        children: [
          newReferralBtn,
          const SizedBox(width: CruSpace.s4),
          trailing,
        ],
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Send',
      child: Material(
        color: enabled ? c.accent : c.track,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Center(
              child: CruIcon(
                CruIcons.send,
                size: 16,
                color: enabled ? c.onAccent : c.label3,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CodePointLimitFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= kReferrerMessageMax) {
      return newValue;
    }
    if (oldValue.text.runes.length >= kReferrerMessageMax) return oldValue;
    // A long paste is cut to fit, not silently ignored.
    final cut = String.fromCharCodes(
      newValue.text.runes.take(kReferrerMessageMax),
    );
    return TextEditingValue(
      text: cut,
      selection: TextSelection.collapsed(offset: cut.length),
    );
  }
}

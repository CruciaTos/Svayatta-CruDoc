import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/people/person_picker.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/hero_stat_card.dart';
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
import 'package:doctor_management_app/features/dental/referrals/referrer_thread_view.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/referrers_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Where a referrer stands, for the accent beside their name.
enum ReferrerLink {
  /// Saved by hand for the records; not on CruDoc.
  saved,

  /// On CruDoc and linked.
  linked,

  /// Asked on CruDoc, no answer yet (amber).
  pending,

  /// Said no (red); leaves the list [referrerDeclineGrace] after.
  declined,
}

ReferrerLink referrerLinkOf(
  ReferralContact c,
  Map<String, ReferrerRequest> links,
) {
  if (!c.onCruDoc) return ReferrerLink.saved;
  return switch (links[c.crudocUid]?.status) {
    ReferrerRequestStatus.pending => ReferrerLink.pending,
    ReferrerRequestStatus.declined => ReferrerLink.declined,
    // Accepted, or linked before requests existed.
    _ => ReferrerLink.linked,
  };
}

/// Asks [person] (found by CruDoc ID) to be a referrer and keeps them in
/// the list meanwhile.
Future<void> addCruDocReferrer(
  BuildContext context,
  WidgetRef ref,
  CrudocPerson person,
) async {
  try {
    await saveCrudocContact(ref, person);
    final status = await ReferralNetworkApi.instance.requestReferrer(
      person.uid,
    );
    if (context.mounted) {
      recToast(
        context,
        status == 'accepted'
            ? '${drName(person.name)} is in your referrers'
            : 'Asked ${drName(person.name)}. They’ll show in amber until '
                  'they accept',
      );
    }
  } catch (e) {
    if (context.mounted) {
      debugPrint('add referrer failed: $e');
      recToast(context, "Couldn't add ${drName(person.name)}. Try again.");
    }
  }
}

/// Accepts or declines [req]. Accepting also puts the asking doctor in
/// this clinic's referrers.
Future<void> answerReferrerRequest(
  BuildContext context,
  WidgetRef ref,
  ReferrerRequest req, {
  required bool accept,
}) async {
  try {
    await ReferralNetworkApi.instance.answerReferrer(
      req.fromUid,
      accept: accept,
    );
    if (accept) await saveCrudocContact(ref, req.from);
    if (context.mounted) {
      recToast(
        context,
        accept
            ? '${drName(req.from.name)} is in your referrers'
            : 'Declined ${drName(req.from.name)}',
      );
    }
  } catch (e) {
    debugPrint('answer failed: $e');
    if (context.mounted) recToast(context, "Couldn't answer. Try again.");
  }
}

/// "Declined · removed in 6 h".
String declinedRequestText(ReferrerRequest? r) {
  final at = r?.answeredAt;
  if (at == null) return 'Declined';
  final left = referrerDeclineGrace - DateTime.now().difference(at);
  final hours = left.inMinutes <= 60 ? 1 : (left.inMinutes / 60).ceil();
  return 'Declined · removed in $hours h';
}

/// The doctors and clinics this clinic sends referrals to or gets them
/// from: found by CruDoc ID (linked once they accept) or saved by hand for
/// the records, with what went each way. Requests from other doctors wait
/// at the top.
class ReferrersScreen extends ConsumerStatefulWidget {
  const ReferrersScreen({super.key});

  @override
  ConsumerState<ReferrersScreen> createState() => _ReferrersScreenState();
}

class _ReferrersScreenState extends ConsumerState<ReferrersScreen> {
  final _search = TextEditingController();
  final Set<String> _pruning = {};
  String? _selectedKey;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Looks the search text up on CruDoc (a CruDoc ID or a doctor's name).
  Future<void> _findOnCruDoc(String query) async {
    final person = await showDoctorPicker(context, initialQuery: query.trim());
    if (person == null || !mounted) return;
    await addCruDocReferrer(context, ref, person);
  }

  void _openInfo(BuildContext context, ReferrerEntry e) {
    final cnt = e.contact;
    if (cnt == null) {
      showRadReferrerDetail(context, e.scanSender!);
    } else {
      showDialog<void>(
        context: context,
        builder: (_) => _ReferrerDetail(contactId: cnt.id),
      );
    }
  }

  void _openThread(BuildContext context, ReferrerEntry e) {
    if (cruIsPhone(context)) {
      pushMobile(
        context,
        MobileHostPage(
          backLabel: 'Referrers',
          child: ReferrerThreadView(
            entryKey: e.key,
            onInfo: () => _openInfo(context, e),
            onClose: () => Navigator.of(context).pop(),
          ),
        ),
      );
    } else {
      setState(() => _selectedKey = e.key);
    }
  }

  /// Referrers who declined more than [referrerDeclineGrace] ago go.
  void _prune(
    List<ReferralContact> contacts,
    Map<String, ReferrerRequest> l,
    Set<String> blocked,
  ) {
    final gone = [
      for (final c in contacts)
        if (!c.id.startsWith('chat:') &&
            !blocked.contains(c.crudocUid) &&
            c.onCruDoc &&
            (l[c.crudocUid]?.expired ?? false) &&
            _pruning.add(c.id))
          c,
    ];
    if (gone.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final repo = ref.read(dentalRecordsRepoProvider);
      for (final c in gone) {
        try {
          await repo.delete(c.id);
        } catch (e) {
          debugPrint('[Referrers] remove ${c.id}: $e');
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final contacts = ref.watch(referralContactsProvider);
    final links = ref.watch(referrerLinksProvider);
    final incoming = ref.watch(incomingReferrerRequestsProvider);
    final requestsError = ref.watch(referrerRequestsProvider).error;
    final scanSenders =
        ref.watch(radReferrersProvider).value ?? const <RadReferrer>[];
    final entries = ref.watch(referrerEntriesProvider);
    final chats = ref.watch(referrerChatsProvider).value ?? const {};
    final blockedUids =
        ref.watch(blockedReferrerUidsProvider).value ?? const <String>{};
    final myUid = ref.watch(authStateProvider).value?.uid ?? '';
    final patients =
        ref.watch(patientsStreamProvider).value ?? const <Patient>[];
    _prune(contacts, links, blockedUids);
    final now = DateTime.now();

    // Someone with a chat, or blocked, stays reachable: hiding them would
    // leave no way to read, report or unblock.
    bool gone(ReferralContact? x) =>
        x != null &&
        x.onCruDoc &&
        !x.id.startsWith('chat:') &&
        !blockedUids.contains(x.crudocUid) &&
        (links[x.crudocUid]?.expired ?? false);
    final all = entries.where((e) => !gone(e.contact)).toList();

    DateTime? latestAt(ReferrerEntry e) {
      final items = referrerThread(e);
      final itemAt = items.isEmpty ? null : items.last.at;
      final otherUid = e.contact?.crudocUid ?? '';
      final chat = myUid.isNotEmpty && otherUid.isNotEmpty
          ? chats[referrerChatId(myUid, otherUid)]
          : null;
      final chatAt = chat?.lastAt;
      if (itemAt == null) return chatAt;
      if (chatAt == null) return itemAt;
      return chatAt.isAfter(itemAt) ? chatAt : itemAt;
    }

    final q = _search.text.trim().toLowerCase();
    final shown =
        all
            .where(
              (e) =>
                  q.isEmpty ||
                  [
                    e.name,
                    e.clinic,
                    e.city,
                    e.contact?.specialty ?? '',
                    e.contact?.crudocId ?? '',
                  ].any((s) => s.toLowerCase().contains(q)),
            )
            .toList()
          ..sort((a, b) {
            final aAt = latestAt(a);
            final bAt = latestAt(b);
            if (aAt != null && bAt != null) {
              final d = bAt.compareTo(aAt);
              if (d != 0) return d;
            } else if (aAt != null) {
              return -1;
            } else if (bAt != null) {
              return 1;
            }
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });

    final onCruDoc = contacts.where((x) => x.onCruDoc).length;
    final month = all.fold<int>(0, (t, e) => t + e.inMonth(now));
    final waiting = all.fold<int>(0, (t, e) => t + e.waiting);
    final withFees = scanSenders.isNotEmpty;
    final fees = all.fold<double>(0, (t, e) => t + e.fees(now));
    final phone = cruIsPhone(context);
    final selected = !phone && _selectedKey != null
        ? all.where((e) => e.key == _selectedKey).firstOrNull
        : null;

    Widget buildSearchAndList({required bool compact}) {
      _ReferrerRow rowFor(ReferrerEntry e) => _ReferrerRow(
        entry: e,
        link: e.contact == null
            ? ReferrerLink.saved
            : referrerLinkOf(e.contact!, links),
        request: links[e.contact?.crudocUid],
        chat: myUid.isNotEmpty && (e.contact?.crudocUid.isNotEmpty ?? false)
            ? chats[referrerChatId(myUid, e.contact!.crudocUid)]
            : null,
        myUid: myUid,
        patients: patients,
        now: now,
        isBlocked:
            (e.contact?.crudocUid.isNotEmpty ?? false) &&
            blockedUids.contains(e.contact!.crudocUid),
        selected: selected?.key == e.key,
        onTap: () => _openThread(context, e),
      );

      return ListView(
        padding: phone
            ? const EdgeInsets.fromLTRB(16, 16, 16, 24)
            : EdgeInsets.only(
                top: compact ? 0 : CruSpace.cardGap,
                bottom: desktopPagePadding(context).bottom,
              ),
        children: [
          if (!compact) ...[
            if (requestsError != null) ...[
              Text(
                "Couldn't load referrer requests: $requestsError",
                style: CruType.caption.tint(c.label2),
              ),
              const SizedBox(height: CruSpace.s12),
            ],
            if (incoming.isNotEmpty) ...[
              Text('Requests', style: CruType.headline.tint(c.label)),
              const SizedBox(height: CruSpace.s8),
              for (final r in incoming) _RequestRow(request: r),
              const SizedBox(height: CruSpace.s20),
            ],
            if (all.isNotEmpty) ...[
              HeroStatCard(
                semanticLabel: 'Referrers at a glance',
                label: 'Referrers',
                value: '${all.length}',
                caption: '$onCruDoc on CruDoc',
                stats: [
                  HeroStat(DateFormat('MMMM').format(now), '$month'),
                  HeroStat(
                    'Still open',
                    '$waiting',
                    color: waiting > 0 ? c.amberText : null,
                  ),
                  if (withFees) HeroStat('Fees', RadFormat.rupees(fees)),
                ],
              ),
              const SizedBox(height: CruSpace.cardGap),
            ],
          ],
          // Searching also finds anyone on CruDoc: type a CruDoc ID
          // or name and press search, or tap the row below.
          DentalFilterBar(
            filters: const [],
            search: DentalSearchField(
              hint: 'Search or find by CruDoc ID…',
              controller: _search,
              onChanged: (_) => setState(() {}),
              onSubmitted: (v) {
                if (v.trim().length >= 2) _findOnCruDoc(v);
              },
            ),
          ),
          const SizedBox(height: CruSpace.s12),
          if (q.length >= 2) ...[
            CruButton(
              label: 'Find “${_search.text.trim()}” on CruDoc',
              icon: CruIcons.search,
              kind: CruButtonKind.secondary,
              onPressed: () => _findOnCruDoc(_search.text),
            ),
            const SizedBox(height: CruSpace.s12),
          ],
          if (shown.isEmpty)
            DentalEmptyState(
              icon: RadIcons.referrer,
              title: q.isEmpty ? 'No referrers yet' : 'No matches',
              body: q.isEmpty
                  ? 'Search a CruDoc ID to find a doctor, or save any '
                        'doctor or clinic by hand for your records. '
                        'Each one shows the referrals that went each '
                        'way.'
                  : 'Try another name, clinic or CruDoc ID.',
            )
          // A phone stands them in one card, a tile each, the way the
          // patient list reads. A desktop keeps the plain rows, which
          // sit in a narrow column beside the open thread.
          else if (phone)
            MobileCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, e) in shown.indexed) ...[
                    if (i > 0) const CruSeparator(indent: 64),
                    rowFor(e),
                  ],
                ],
              ),
            )
          else
            for (final e in shown) rowFor(e),
        ],
      );
    }

    return Padding(
      padding: phone
          ? EdgeInsets.zero
          : desktopPagePadding(context).copyWith(bottom: 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: phone
                ? const EdgeInsets.fromLTRB(16, 8, 16, 0)
                : EdgeInsets.zero,
            child: DentalPageHeader(
              title: 'Referrers',
              subtitle: all.isEmpty
                  ? 'CruDocs you refer or get referrals from'
                  : '${DashFormat.plural(all.length, 'referrer')} · '
                        '$onCruDoc on CruDoc',
              actions: [
                CruButton(
                  label: 'Add manually',
                  icon: CruIcons.plus,
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const EditContactDialog(),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: selected == null
                ? buildSearchAndList(compact: false)
                : Padding(
                    padding: EdgeInsets.only(
                      top: CruSpace.cardGap,
                      bottom: desktopPagePadding(context).bottom,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 320,
                          child: buildSearchAndList(compact: true),
                        ),
                        const SizedBox(width: CruSpace.s16),
                        Expanded(
                          child: CruCard(
                            padding: EdgeInsets.zero,
                            child: ReferrerThreadView(
                              entryKey: selected.key,
                              onInfo: () => _openInfo(context, selected),
                              onClose: () =>
                                  setState(() => _selectedKey = null),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ReferrerRow extends StatelessWidget {
  const _ReferrerRow({
    required this.entry,
    required this.link,
    required this.request,
    required this.chat,
    required this.myUid,
    required this.patients,
    required this.now,
    required this.isBlocked,
    required this.selected,
    required this.onTap,
  });

  final ReferrerEntry entry;
  final ReferrerLink link;
  final ReferrerRequest? request;
  final ReferrerChat? chat;
  final String myUid;
  final List<Patient> patients;
  final DateTime now;
  final bool isBlocked;
  final bool selected;
  final VoidCallback onTap;

  ({String text, DateTime? at, bool isMyMessage, bool isRead}) _preview() {
    final items = referrerThread(entry);
    final lastItem = items.isEmpty ? null : items.last;
    final chatAt = chat?.lastAt;
    if (chat != null &&
        chatAt != null &&
        (lastItem == null || !lastItem.at.isAfter(chatAt))) {
      final isMine = myUid.isNotEmpty && chat!.lastFromUid == myUid;
      final otherUid = entry.contact?.crudocUid ?? '';
      final otherReadAt = otherUid.isNotEmpty
          ? (chat!.readAt[otherUid] ?? 0)
          : 0;
      final isRead =
          isMine &&
          otherReadAt > 0 &&
          chatAt.millisecondsSinceEpoch <= otherReadAt;
      return (
        text: isMine ? 'You: ${chat!.lastText}' : chat!.lastText,
        at: chatAt,
        isMyMessage: isMine,
        isRead: isRead,
      );
    }
    if (lastItem == null) {
      return (
        text: 'No referrals yet',
        at: null,
        isMyMessage: false,
        isRead: false,
      );
    }
    String patientName(DentalReferral r) => referralPatientLabel(
      r,
      patients.where((p) => p.id == r.patientId).firstOrNull,
    );
    final text = switch (lastItem) {
      ThreadReferralItem(:final referral, :final mine) =>
        mine
            ? 'You referred ${patientName(referral)}'
            : 'Referred ${patientName(referral)} to you',
      ThreadReplyItem(:final referral) =>
        'Reply about ${patientName(referral)}',
      ThreadUpdateItem(:final referral, :final word) =>
        '${patientName(referral)}: $word',
      ThreadScanItem(:final study) =>
        'Scan: ${study.patientName} · ${study.modality.short}',
      ThreadMessageItem(:final message, :final mine) =>
        mine ? 'You: ${message.text}' : message.text,
    };
    return (text: text, at: lastItem.at, isMyMessage: false, isRead: false);
  }

  /// Where this referrer stands, as a pill: nothing while all is well.
  ({String text, Color background, Color foreground})? _status(CruColors c) {
    if (isBlocked) {
      return (text: 'Blocked', background: c.track, foreground: c.label2);
    }
    return switch (link) {
      ReferrerLink.pending => (
        text: 'Waiting to accept',
        background: c.amberTint,
        foreground: c.amberText,
      ),
      ReferrerLink.declined => (
        text: declinedRequestText(request),
        background: c.redTint,
        foreground: c.redText,
      ),
      _ => null,
    };
  }

  /// A phone reads this as a tile in the list's card, in the shape the
  /// patient list uses: ringed monogram, name, what last passed between
  /// you, and when. The standing pill goes under the line it qualifies.
  Widget _phoneTile(
    BuildContext context,
    CruColors c, {
    required ({String text, DateTime? at, bool isMyMessage, bool isRead})
    preview,
    required bool hasUnread,
    required int waitingCount,
  }) {
    final status = _status(c);
    final badges = waitingCount > 0 || hasUnread;
    return Material(
      color: c.surface,
      child: InkWell(
        onTap: onTap,
        splashFactory: NoSplash.splashFactory,
        highlightColor: c.hoverFill,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s14,
          ),
          child: Row(
            // With a pill under the lines the row grows tall, so the
            // monogram and the time hang off the name rather than
            // floating in the middle of it.
            crossAxisAlignment: status == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              MobileAvatar(name: entry.name, size: 34),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MobileType.row.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Row(
                      children: [
                        if (preview.isMyMessage) ...[
                          CruIcon(
                            preview.isRead
                                ? CruIcons.checkDouble
                                : CruIcons.check,
                            size: 13,
                            color: preview.isRead ? c.greenText : c.label3,
                          ),
                          const SizedBox(width: CruSpace.s4),
                        ],
                        Expanded(
                          child: Text(
                            preview.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: hasUnread
                                ? MobileType.caption.w600.tint(c.label)
                                : MobileType.caption.tint(c.label2),
                          ),
                        ),
                      ],
                    ),
                    if (status != null) ...[
                      const SizedBox(height: CruSpace.s6),
                      CruPill(
                        text: status.text,
                        background: status.background,
                        foreground: status.foreground,
                      ),
                    ],
                  ],
                ),
              ),
              if (preview.at != null || badges) ...[
                const SizedBox(width: CruSpace.s10),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (preview.at != null)
                      Text(
                        RadFormat.ago(preview.at!, now),
                        style: MobileType.caption.tabular.tint(
                          hasUnread ? c.amberText : c.label3,
                        ),
                      ),
                    if (badges) ...[
                      const SizedBox(height: CruSpace.s4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (waitingCount > 0)
                            CruPill(
                              text: '$waitingCount',
                              background: c.amberTint,
                              foreground: c.amberText,
                            ),
                          if (waitingCount > 0 && hasUnread)
                            const SizedBox(width: CruSpace.s4),
                          if (hasUnread)
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: c.amber,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final e = entry;
    final accent = switch (link) {
      ReferrerLink.pending => c.amber,
      ReferrerLink.declined => c.redText,
      _ => null,
    };
    final waitingCount = isBlocked
        ? 0
        : e.referrals
              .where(
                (r) =>
                    r.direction == ReferralDirection.inbound &&
                    r.isShared &&
                    r.status == ReferralStatus.sent,
              )
              .length;
    final otherUid = e.contact?.crudocUid ?? '';
    final myReadAt = myUid.isNotEmpty ? (chat?.readAt[myUid] ?? 0) : 0;
    final hasUnread =
        !isBlocked &&
        chat != null &&
        otherUid.isNotEmpty &&
        chat!.lastFromUid == otherUid &&
        chat!.lastAt != null &&
        chat!.lastAt!.millisecondsSinceEpoch > myReadAt;
    final preview = _preview();

    if (cruIsPhone(context)) {
      return _phoneTile(
        context,
        c,
        preview: preview,
        hasUnread: hasUnread,
        waitingCount: waitingCount,
      );
    }

    final row = DentalListRow(
      semanticLabel: e.name,
      minHeight: 60,
      onTap: onTap,
      child: Row(
        children: [
          // The amber or red accent of a request not yet accepted.
          AnimatedContainer(
            duration: CruMotion.of(context, CruMotion.fast),
            curve: CruMotion.curve,
            width: 3,
            height: CruSize.iconTile,
            margin: const EdgeInsets.only(right: CruSpace.s8),
            decoration: ShapeDecoration(
              color: accent ?? c.inset.withValues(alpha: 0),
              shape: const StadiumBorder(),
            ),
          ),
          CruMonogram(name: e.name, size: CruSize.monogramRow),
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
                    Text(e.name, style: CruType.callout.w600.tint(c.label)),
                    if (isBlocked)
                      CruPill(
                        text: 'Blocked',
                        background: c.track,
                        foreground: c.label2,
                      )
                    else if (link == ReferrerLink.pending)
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
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (preview.isMyMessage) ...[
                      CruIcon(
                        preview.isRead ? CruIcons.checkDouble : CruIcons.check,
                        size: 13,
                        color: preview.isRead ? c.greenText : c.label3,
                      ),
                      const SizedBox(width: CruSpace.s4),
                    ],
                    Expanded(
                      child: Text(
                        preview.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: hasUnread
                            ? CruType.caption.w600.tint(c.label)
                            : CruType.caption.tint(c.label2),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (preview.at != null)
                Text(
                  RadFormat.ago(preview.at!, now),
                  style: CruType.caption.tabular.tint(
                    hasUnread ? c.amberText : c.label2,
                  ),
                ),
              if (waitingCount > 0 || hasUnread) ...[
                const SizedBox(height: CruSpace.s4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (waitingCount > 0)
                      CruPill(
                        text: '$waitingCount',
                        background: c.amberTint,
                        foreground: c.amberText,
                      ),
                    if (waitingCount > 0 && hasUnread)
                      const SizedBox(width: CruSpace.s4),
                    if (hasUnread)
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: c.amber,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );

    if (!selected) return row;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.track,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: row,
    );
  }
}

// ============================================================ detail

/// One referrer: contact, the referrals that went each way month by month,
/// and a printable statement. Scan senders also open their studies.
class _ReferrerDetail extends ConsumerStatefulWidget {
  const _ReferrerDetail({required this.contactId});

  final String contactId;

  @override
  ConsumerState<_ReferrerDetail> createState() => _ReferrerDetailState();
}

class _ReferrerDetailState extends ConsumerState<_ReferrerDetail> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  Future<void> _launch(Uri uri) async {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      recToast(context, "Couldn't open that.");
    }
  }

  String _patient(DentalReferral r, List<Patient> patients) =>
      patients.where((p) => p.id == r.patientId).firstOrNull?.fullName ??
      r.share?.patientName ??
      'Patient';

  Future<void> _printStatement(
    ReferralContact who,
    List<DentalReferral> list,
    List<Patient> patients,
  ) async {
    final identity = ref.read(doctorIdentityProvider);
    final month = DateFormat('MMMM yyyy').format(_month);
    final doc = pw.Document();
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (_) => [
          pw.Text(
            identity.clinicName ?? identity.fullName ?? 'Referral statement',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          if (identity.fullName != null) pw.Text(identity.fullName!),
          pw.SizedBox(height: 16),
          pw.Text(
            'Referrals with ${who.name}'
            '${who.clinic.isEmpty ? '' : ', ${who.clinic}'}',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(month),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: ['Date', 'Patient', 'Direction', 'Reason', 'Status'],
            data: [
              for (final r in list)
                [
                  RadFormat.date(r.recordedAt),
                  _patient(r, patients),
                  r.direction.label,
                  r.reason,
                  r.status.label,
                ],
            ],
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              DashFormat.plural(list.length, 'referral'),
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12),
            ),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(
      name: 'Referrals ${who.name} $month',
      onLayout: (_) => doc.save(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final who =
        ref
            .watch(referralContactsProvider)
            .where((x) => x.id == widget.contactId)
            .firstOrNull ??
        ref
            .watch(referrerEntriesProvider)
            .map((e) => e.contact)
            .whereType<ReferralContact>()
            .where((x) => x.id == widget.contactId)
            .firstOrNull;
    if (who == null) return const SizedBox.shrink();
    final patients =
        ref.watch(patientsStreamProvider).value ?? const <Patient>[];
    String key(String s) => s.trim().toLowerCase();
    final all =
        ref
            .watch(allReferralsProvider)
            .where(
              (r) =>
                  r.contactId == who.id ||
                  (r.contactId.isEmpty && key(r.contactName) == key(who.name)),
            )
            .toList()
          ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    final scanSender =
        (ref.watch(radReferrersProvider).value ?? const <RadReferrer>[])
            .where((r) => key(r.name) == key(who.name))
            .firstOrNull;
    final inMonth = all.where((r) => sameMonth(r.recordedAt, _month)).toList();
    final phone = who.phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final isThisMonth = sameMonth(_month, DateTime.now());

    return DentalPanelDialog(
      title: who.name,
      subtitle: [
        who.specialty,
        who.clinic,
        who.city,
        who.crudocId,
      ].where((s) => s.isNotEmpty).join(' · '),
      leading: CruMonogram(name: who.name, size: CruSize.monogramList),
      width: CruSize.formDialog,
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: CruSpace.s8),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                if (phone.isNotEmpty) ...[
                  CruButton(
                    label: 'Call',
                    icon: CruIcons.phone,
                    kind: CruButtonKind.inset,
                    onPressed: () => _launch(Uri.parse('tel:$phone')),
                  ),
                  CruButton(
                    label: 'WhatsApp',
                    icon: CruIcons.whatsapp,
                    kind: CruButtonKind.inset,
                    onPressed: () => _launch(
                      Uri.parse('https://wa.me/${phone.replaceAll('+', '')}'),
                    ),
                  ),
                ],
                if (who.email.isNotEmpty)
                  CruButton(
                    label: 'Email',
                    icon: RadIcons.mail,
                    kind: CruButtonKind.inset,
                    onPressed: () =>
                        _launch(Uri(scheme: 'mailto', path: who.email)),
                  ),
                CruButton(
                  label: 'Edit',
                  icon: CruIcons.pen,
                  kind: CruButtonKind.inset,
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => EditContactDialog(contact: who),
                  ),
                ),
                if (scanSender != null)
                  CruButton(
                    label: 'Scans and fees',
                    icon: RadIcons.referrer,
                    kind: CruButtonKind.inset,
                    onPressed: () => showRadReferrerDetail(context, scanSender),
                  ),
              ],
            ),
            if (who.notes.isNotEmpty) ...[
              const SizedBox(height: CruSpace.s12),
              Text(who.notes, style: CruType.subhead.tint(c.label2)),
            ],
            const SizedBox(height: CruSpace.s16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Referrals',
                    style: CruType.headline.tint(c.label),
                  ),
                ),
                CruIconButton(
                  icon: CruIcons.chevronLeft,
                  semanticLabel: 'Previous month',
                  tooltip: 'Previous month',
                  onPressed: () => setState(
                    () => _month = DateTime(_month.year, _month.month - 1),
                  ),
                ),
                SizedBox(
                  width: 120,
                  child: Text(
                    DateFormat('MMMM yyyy').format(_month),
                    textAlign: TextAlign.center,
                    style: CruType.subhead.w600.tint(c.label),
                  ),
                ),
                CruIconButton(
                  icon: CruIcons.chevronRight,
                  semanticLabel: 'Next month',
                  tooltip: 'Next month',
                  onPressed: isThisMonth
                      ? null
                      : () => setState(
                          () =>
                              _month = DateTime(_month.year, _month.month + 1),
                        ),
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s4),
            if (inMonth.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s16),
                child: Text(
                  'No referrals this month.',
                  style: CruType.subhead.tint(c.label2),
                ),
              )
            else
              for (final r in inMonth)
                DentalListRow(
                  semanticLabel: _patient(r, patients),
                  minHeight: 48,
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (_) => r.isShared
                        ? SharedReferralDialog(referral: r)
                        : ReferralEditDialog(
                            initialReferral: r,
                            initialPatient: patients
                                .where((p) => p.id == r.patientId)
                                .firstOrNull,
                          ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 64,
                        child: Text(
                          RadFormat.shortDate(r.recordedAt),
                          style: CruType.subhead.tabular.tint(c.label2),
                        ),
                      ),
                      CruPill(
                        text: r.direction.label,
                        background: c.inset,
                        foreground: c.label2,
                      ),
                      const SizedBox(width: CruSpace.s12),
                      Expanded(
                        child: Text(
                          [
                            _patient(r, patients),
                            if (r.reason.isNotEmpty) r.reason,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CruType.subhead.tint(c.label),
                        ),
                      ),
                      const SizedBox(width: CruSpace.s8),
                      _statusPill(c, r.status),
                    ],
                  ),
                ),
          ],
        ),
      ),
      footer: Row(
        children: [
          Text(
            '${DashFormat.plural(all.length, 'referral')} in all',
            style: CruType.subhead.tint(c.label2),
          ),
          const Spacer(),
          CruButton(
            label: 'Print statement',
            icon: RadIcons.print,
            onPressed: inMonth.isEmpty
                ? null
                : () => _printStatement(who, inMonth, patients),
          ),
        ],
      ),
    );
  }

  /// Open is amber (waiting), completed green (done), the rest grey.
  static Widget _statusPill(CruColors c, ReferralStatus s) {
    final (bg, fg) = s == ReferralStatus.completed
        ? (c.greenTint, c.greenText)
        : s.isOpen
        ? (c.amberTint, c.amberText)
        : (c.inset, c.label2);
    return CruPill(text: s.label, background: bg, foreground: fg);
  }
}

/// A doctor asking to be a referrer: who, and Accept / Decline.
class _RequestRow extends ConsumerStatefulWidget {
  const _RequestRow({required this.request});

  final ReferrerRequest request;

  @override
  ConsumerState<_RequestRow> createState() => _RequestRowState();
}

class _RequestRowState extends ConsumerState<_RequestRow> {
  bool _busy = false;

  Future<void> _answer(bool accept) async {
    setState(() => _busy = true);
    await answerReferrerRequest(context, ref, widget.request, accept: accept);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final from = widget.request.from;
    final d = from.doctor;
    // On a phone the buttons sit under the words, not beside them.
    final phone = cruIsPhone(context);
    final actions = <Widget>[
      if (_busy)
        const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      else ...[
        CruCapsuleButton(label: 'Decline', onPressed: () => _answer(false)),
        const SizedBox(width: CruSpace.s8),
        CruCapsuleButton(
          label: 'Accept',
          icon: CruIcons.check,
          onPressed: () => _answer(true),
        ),
        ReferrerMoreMenu(
          uid: widget.request.fromUid,
          name: d.name,
          isBlocked:
              (ref.watch(blockedReferrerUidsProvider).value ?? const <String>{})
                  .contains(widget.request.fromUid),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s8),
      child: CruCard(
        padding: const EdgeInsets.all(CruSpace.s16),
        semanticLabel: 'Referrer request from ${d.name}',
        child: Row(
          children: [
            CruMonogram(name: d.name, size: CruSize.iconTile),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${drName(d.name)} wants to add you as a referrer',
                    style: CruType.callout.w600.tint(c.label),
                  ),
                  Text(
                    [
                      if (d.specialty.isNotEmpty) d.specialty,
                      if (d.clinicName.isNotEmpty) d.clinicName,
                      if (d.city.isNotEmpty) d.city,
                      if (from.crudocId.isNotEmpty) from.crudocId,
                    ].join(' · '),
                    style: CruType.caption.tint(c.label2),
                  ),
                  if (phone) ...[
                    const SizedBox(height: CruSpace.s8),
                    Row(children: actions),
                  ],
                ],
              ),
            ),
            if (!phone) ...[const SizedBox(width: CruSpace.s12), ...actions],
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/shell/components/sync_status_line.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_icon.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';
import 'package:doctor_management_app/features/appointments/data/followup_clinic_requests.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/session_details_sheet.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/files/presentation/incoming_card.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_seen.dart';
import 'package:doctor_management_app/features/mobile/activity/visit_badge.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/support/data/resolved_tickets.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A bell, for Notifications. CruIcons has none yet; same stroke style
/// (24-unit viewBox, round caps).
const mobileBellIcon = CruIconData.glyph(PhosphorIconsRegular.bell);

/// Opens Notifications over Home, the way Instagram's heart opens
/// Activity.
void openMobileNotifications(BuildContext context) => pushMobile(
  context,
  const MobileHostPage(backLabel: 'Home', child: MobileNotificationsScreen()),
);

/// The small blue "new" dot (rows and the home bell).
class MobileUnreadDot extends StatelessWidget {
  const MobileUnreadDot({super.key, this.size = 8});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(
      color: MobileBlue.neon,
      shape: BoxShape.circle,
    ),
  );
}

/// What happened lately, Instagram-style: the last patient, what needs
/// attention, birthdays, then activity by day.
class MobileNotificationsScreen extends ConsumerStatefulWidget {
  const MobileNotificationsScreen({super.key});

  @override
  ConsumerState<MobileNotificationsScreen> createState() =>
      _MobileNotificationsScreenState();
}

class _MobileNotificationsScreenState
    extends ConsumerState<MobileNotificationsScreen> {
  /// When the page was last opened before now: rows newer than it get
  /// the dot.
  DateTime? _seenBefore;

  @override
  void initState() {
    super.initState();
    _seenBefore = ref.read(activitySeenProvider);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ref.read(activitySeenProvider.notifier).markSeen(),
    );
  }

  /// What a notification line is: a sentence, not a name. It sits a
  /// weight lighter and a shade quieter than a row title, so the name
  /// inside it is what the eye lands on.
  TextStyle get _sentence => MobileType.text.tint(context.cru.label2);

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(activityFeedProvider);
    final now = ref.watch(dashboardNowProvider);
    final storage = ref.watch(storageNearlyFullProvider).value;
    final tickets = ref.watch(resolvedTicketsProvider).value ?? const [];
    final incoming = ref.watch(incomingOffersProvider).value ?? const [];
    final advice = ref.watch(likelyAdviceProvider);
    final last = feed.lastPatient;
    final groups = activityGroups(feed.items, now);
    final empty =
        feed.items.isEmpty &&
        feed.attention.isEmpty &&
        feed.followUps.isEmpty &&
        feed.birthdays.isEmpty &&
        storage == null &&
        tickets.isEmpty &&
        incoming.isEmpty &&
        advice.isEmpty &&
        last == null;

    // One card per section, laid out with a gap between them.
    final cards = <Widget>[
      if (incoming.isNotEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: CruSpace.s16),
          child: IncomingOffersCard(),
        ),
      if (empty)
        const MobileEmpty(
          icon: mobileBellIcon,
          title: 'Nothing new',
          body:
              'New patients, files, payments, bookings and replies '
              'show up here.',
        ),
      if (advice.isNotEmpty)
        MobileRowGroup(
          title: 'Suggestions',
          children: [
            for (final a in advice)
              MobileRow(
                leading: MobileIconTile(
                  icon: adviceIcon(a.kind),
                  tone: a.urgency == AdviceUrgency.now
                      ? MobileTone.amber
                      : null,
                ),
                title: a.title,
                titleStyle: _sentence,
                titleMaxLines: null,
                subtitle: a.reason,
                subtitleMaxLines: null,
                chevron: true,
                onTap: () => showAdviceSheet(context, a),
              ),
          ],
        ),
      if (last != null)
        MobileRowGroup(
          title: 'Pick up where you left off',
          children: [
            MobileRow(
              leading: MobileAvatar(
                name: last.fullName,
                size: 38,
                patientId: last.id,
              ),
              title: last.fullName,
              subtitle: feed.lastPatientAt == null
                  ? null
                  : 'Last seen ${activityAgo(feed.lastPatientAt!, now)}',
              chevron: true,
              onTap: () => openMobilePatient(context, last),
            ),
          ],
        ),
      if (tickets.isNotEmpty)
        MobileRowGroup(
          title: 'Your reports',
          children: [
            for (final t in tickets)
              MobileRow(
                leading: const MobileIconTile(
                  icon: CruIcons.check,
                  tone: MobileTone.green,
                ),
                title: t.title,
                titleStyle: _sentence,
                titleMaxLines: null,
                subtitleMaxLines: null,
                subtitle: t.detail.isEmpty ? null : t.detail,
                trailing: _when(
                  t.resolvedAt,
                  now,
                  unread:
                      _seenBefore != null && t.resolvedAt.isAfter(_seenBefore!),
                ),
              ),
          ],
        ),
      if (feed.attention.isNotEmpty ||
          feed.followUps.isNotEmpty ||
          storage != null)
        MobileRowGroup(
          title: 'Needs attention',
          children: [
            for (final f in feed.followUps) _followUpRow(f),
            for (final a in feed.attention)
              MobileRow(
                leading: MobileIconTile(
                  icon: _attentionIcon(a.kind),
                  tone: MobileTone.amber,
                ),
                title: a.title,
                titleStyle: _sentence,
                titleMaxLines: null,
                subtitleMaxLines: null,
                subtitle: a.detail,
                chevron: a.kind != AttentionKind.invites,
                onTap: a.kind == AttentionKind.invites
                    ? null
                    : () => _openAttention(a),
              ),
            if (storage != null)
              MobileRow(
                leading: const MobileIconTile(
                  icon: CruIcons.download,
                  tone: MobileTone.amber,
                ),
                title: 'Phone storage almost full',
                titleStyle: _sentence,
                titleMaxLines: null,
                subtitleMaxLines: null,
                subtitle:
                    'CruDoc is using ${storageSize(storage.totalBytes)} of its '
                    '${storageSize(storage.limitBytes)} limit',
                chevron: true,
                onTap: () => openMobileSettings(
                  context,
                  ref,
                  SettingsSection.storage,
                  backLabel: 'Notifications',
                ),
              ),
          ],
        ),
      if (feed.birthdays.isNotEmpty)
        MobileRowGroup(
          title: 'Birthdays today',
          children: [
            for (final p in feed.birthdays)
              MobileRow(
                leading: MobileAvatar(
                  name: p.fullName,
                  size: 38,
                  patientId: p.id,
                ),
                title: p.fullName,
                subtitle: 'Turns ${now.year - p.dateOfBirth.year} today',
                trailing: MobileChip(
                  label: 'Send wishes',
                  selected: true,
                  onTap: () => _wish(p),
                ),
                onTap: () => openMobilePatient(context, p),
              ),
          ],
        ),
      for (final g in groups)
        MobileRowGroup(
          title: g.$1,
          children: [for (final i in g.$2) _row(feed, i, now)],
        ),
    ];
    return ListView(
      padding: EdgeInsets.only(bottom: MobileMetrics.bottom(context)),
      children: [
        const MobileHeader(pushed: true, title: 'Notifications'),
        const SizedBox(height: CruSpace.s16),
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) const SizedBox(height: CruSpace.s16),
          cards[i],
        ],
      ],
    );
  }

  /// The dot (when new) and how long ago, in fixed-width columns so every
  /// row lines up.
  Widget _when(DateTime at, DateTime now, {required bool unread}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        width: 10,
        child: unread ? const Center(child: MobileUnreadDot()) : null,
      ),
      const SizedBox(width: CruSpace.s8),
      SizedBox(
        width: 64,
        child: Text(
          activityAgo(at, now),
          textAlign: TextAlign.right,
          maxLines: 1,
          style: MobileType.caption.tabular.tint(context.cru.label3),
        ),
      ),
    ],
  );

  Widget _row(ActivityFeed feed, ActivityItem i, DateTime now) {
    final (icon, tone) = _look(i.kind);
    final actor = feed.actorName(i);
    final unread = _seenBefore != null && i.at.isAfter(_seenBefore!);
    final p = i.patient;
    final tab = i.desktopTab;
    return MobileRow(
      leading: i.showsPatient
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => openMobilePatient(context, p),
              child: VisitBadged(
                avatar: MobileAvatar(
                  name: p!.fullName,
                  size: 38,
                  patientId: p.id,
                ),
                avatarSize: 38,
                homeVisit: i.homeVisit,
              ),
            )
          : MobileIconTile(icon: icon, tone: tone),
      title: i.title,
      titleStyle: _sentence,
      // The patient the line is about keeps the full weight.
      titleEmphasis: p?.fullName,
      // Notifications are read, not scanned: no line is cut short.
      titleMaxLines: null,
      subtitleMaxLines: null,
      subtitle: [?i.detail, ?actor].isEmpty
          ? null
          : [?i.detail, ?actor].join(' · '),
      trailing: _when(i.at, now, unread: unread),
      onTap: i.visit != null && p != null
          ? () => showSessionDetailsSheet(
              context,
              VisitWithPatient(visit: i.visit!, patient: p),
            )
          : p != null
          ? () => openMobilePatient(context, p)
          : tab != null
          ? () =>
                openMobileDestination(context, tab, backLabel: 'Notifications')
          : null,
    );
  }

  static const double _followAvatar = 38;

  /// A follow-up the clinic has to chase: the patient, why, and one-tap
  /// Call, WhatsApp and Done under it.
  Widget _followUpRow(FollowUpAttention f) {
    final p = f.patient;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileRow(
          leading: MobileAvatar(
            name: p.fullName,
            size: _followAvatar,
            patientId: p.id,
          ),
          title: p.fullName,
          titleStyle: _sentence,
          subtitle: f.request.line,
          subtitleMaxLines: null,
          chevron: true,
          onTap: () => openMobilePatient(context, p),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s16 + _followAvatar + CruSpace.s12,
            0,
            CruSpace.s16,
            CruSpace.s12,
          ),
          child: Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              CruCapsuleButton(
                label: 'Call',
                icon: CruIcons.phone,
                semanticLabel: 'Call ${p.fullName}',
                onPressed: () => PatientActions.call(context, p),
              ),
              CruCapsuleButton(
                label: 'WhatsApp',
                icon: CruIcons.whatsapp,
                semanticLabel: 'WhatsApp ${p.fullName}',
                onPressed: () => PatientActions.whatsApp(context, p),
              ),
              CruCapsuleButton(
                label: 'Done',
                icon: CruIcons.check,
                semanticLabel: 'Mark ${p.fullName} follow-up as handled',
                onPressed: () => markFollowUpHandled(f.request.id),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _wish(Patient p) {
    final first = p.firstName.trim().isEmpty ? p.fullName : p.firstName.trim();
    PatientActions.whatsApp(
      context,
      p,
      message:
          'Happy birthday, $first! Wishing you good health and a '
          'wonderful year ahead.',
    );
  }

  void _openAttention(AttentionItem a) {
    switch (a.kind) {
      case AttentionKind.failedUploads:
        showSyncIssuesDialog(context);
      case AttentionKind.lowStock:
      case AttentionKind.expiring:
        openMobileDestination(
          context,
          DesktopTab.inventory,
          backLabel: 'Notifications',
        );
      case AttentionKind.overdueStudies:
        openMobileDestination(
          context,
          DesktopTab.worklist,
          backLabel: 'Notifications',
        );
      case AttentionKind.unpaid:
        Navigator.of(context).pop();
        openMobileRevenue(ref);
      case AttentionKind.invites:
        break;
    }
  }

  static CruIconData _attentionIcon(AttentionKind k) => switch (k) {
    AttentionKind.failedUploads => CruIcons.warning,
    AttentionKind.lowStock => CruIcons.box,
    AttentionKind.expiring => CruIcons.warning,
    AttentionKind.unpaid => CruIcons.rupee,
    AttentionKind.invites => CruIcons.userPlus,
    AttentionKind.overdueStudies => CruIcons.clock,
  };

  static (CruIconData, MobileTone?) _look(ActivityKind k) => switch (k) {
    ActivityKind.patientAdded => (CruIcons.userPlus, null),
    ActivityKind.fileAdded => (CruIcons.fileText, null),
    ActivityKind.consultDone => (CruIcons.check, MobileTone.green),
    ActivityKind.booked => (CruIcons.calendar, null),
    ActivityKind.cancelled => (CruIcons.close, null),
    ActivityKind.missed => (CruIcons.warning, MobileTone.amber),
    ActivityKind.homeVisitDone => (CruIcons.home, MobileTone.green),
    ActivityKind.paid => (CruIcons.rupee, null),
    ActivityKind.expense => (CruIcons.wallet, MobileTone.slate),
    ActivityKind.unpaid => (CruIcons.rupee, MobileTone.amber),
    ActivityKind.restocked => (CruIcons.box, null),
    ActivityKind.noteSaved => (CruIcons.mic, null),
    ActivityKind.memberJoined => (CruIcons.user, null),
    ActivityKind.radStudy => (CruIcons.scan, null),
    ActivityKind.radSigned => (CruIcons.pen, MobileTone.green),
    ActivityKind.reminderFailed => (CruIcons.warning, MobileTone.amber),
    ActivityKind.replied => (CruIcons.whatsapp, null),
    ActivityKind.optedOut => (CruIcons.whatsapp, null),
    ActivityKind.optedIn => (CruIcons.whatsapp, null),
  };
}

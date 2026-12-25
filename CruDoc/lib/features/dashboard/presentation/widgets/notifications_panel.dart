import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/shell/components/sync_status_line.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';
import 'package:doctor_management_app/features/appointments/data/followup_clinic_requests.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_share_flows.dart'
    show drName;
import 'package:doctor_management_app/features/dental/referrals/referrers_screen.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/files/presentation/incoming_card.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_seen.dart';
import 'package:doctor_management_app/features/mobile/activity/visit_badge.dart';
import 'package:doctor_management_app/features/mobile/mobile_notifications.dart'
    show mobileBellIcon;
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/support/data/resolved_tickets.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The dashboard's bell: opens Notifications, with a dot when someone
/// else (a team member or a patient) did something since it was last
/// opened.
class NotificationsBellButton extends ConsumerWidget {
  const NotificationsBellButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread =
        ref.watch(activityUnreadProvider) ||
        ref.watch(
          adviceProvider.select(
            (a) => a.any(
              (x) =>
                  x.urgency == AdviceUrgency.now &&
                  x.confidenceLevel == ConfidenceLevel.sure,
            ),
          ),
        );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CruSquareButton(
          icon: mobileBellIcon,
          secondary: true,
          semanticLabel: unread
              ? 'Notifications, something new'
              : 'Notifications',
          tooltip: 'Notifications',
          onPressed: () => showNotificationsPanel(context),
        ),
        if (unread)
          const Positioned(
            top: CruSpace.s8,
            right: CruSpace.s8,
            child: IgnorePointer(child: _NewDot()),
          ),
      ],
    );
  }
}

/// Wide enough that each row reads on one line.
const double _panelWidth = 520;

/// Notifications on the desktop: the phone's feed (where you left off,
/// what needs attention, birthdays, then activity by day) in a panel that
/// slides in from the right over the page. It keeps the page's Day or
/// Evening look.
Future<void> showNotificationsPanel(BuildContext context) {
  final theme = Theme.of(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close notifications',
    barrierColor: theme.extension<CruColors>()?.scrim ?? Colors.transparent,
    transitionDuration: CruMotion.of(context),
    pageBuilder: (context, _, _) =>
        Theme(data: theme, child: const _NotificationsPanel()),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: CruMotion.curve);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0.06, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _NotificationsPanel extends ConsumerStatefulWidget {
  const _NotificationsPanel();

  @override
  ConsumerState<_NotificationsPanel> createState() =>
      _NotificationsPanelState();
}

class _NotificationsPanelState extends ConsumerState<_NotificationsPanel> {
  /// When the panel was last opened before now: rows newer than it get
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

  /// Closes the panel and opens [tab] in the shell.
  void _go(int tab) {
    final navigate = ref.read(shellNavigatorProvider);
    Navigator.of(context).pop();
    navigate?.call(tab);
  }

  void _openPatient(Patient p) => DashboardActions.openPatient(context, p);

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final feed = ref.watch(activityFeedProvider);
    final now = ref.watch(dashboardNowProvider);
    final storage = ref.watch(storageNearlyFullProvider).value;
    final requests = ref.watch(incomingReferrerRequestsProvider);
    final tickets = ref.watch(resolvedTicketsProvider).value ?? const [];
    final incoming = ref.watch(incomingOffersProvider).value ?? const [];
    final advice = ref.watch(likelyAdviceProvider);
    final last = feed.lastPatient;
    final groups = activityGroups(feed.items, now);
    final empty =
        feed.items.isEmpty &&
        feed.attention.isEmpty &&
        feed.birthdays.isEmpty &&
        storage == null &&
        requests.isEmpty &&
        tickets.isEmpty &&
        incoming.isEmpty &&
        advice.isEmpty &&
        last == null;

    final sections = <Widget>[
      if (incoming.isNotEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(
            CruSpace.s12,
            CruSpace.s12,
            CruSpace.s12,
            0,
          ),
          child: IncomingOffersCard(),
        ),
      if (last != null)
        _Section(
          title: 'Pick up where you left off',
          rows: [
            _Row(
              leading: CruMonogram(name: last.fullName, size: CruSize.iconTile),
              title: last.fullName,
              meta: feed.lastPatientAt == null
                  ? null
                  : activityAgo(feed.lastPatientAt!, now),
              onTap: () => _openPatient(last),
            ),
          ],
        ),
      if (advice.isNotEmpty)
        _Section(
          title: 'Suggestions',
          rows: [
            for (final a in advice)
              _Row(
                leading: CruIconTile(
                  icon: CruIcons.clock,
                  tone: a.urgency == AdviceUrgency.now
                      ? CruTileTone.amber
                      : null,
                ),
                title: a.title,
                subtitle: a.reason,
                onTap: () => showAdviceSheet(context, a),
              ),
          ],
        ),
      if (requests.isNotEmpty)
        _Section(
          title: 'Referrer requests',
          rows: [
            for (final r in requests)
              _Row(
                leading: CruMonogram(name: r.from.name, size: CruSize.iconTile),
                title: '${drName(r.from.name)} wants to add you as a referrer',
                subtitle: [
                  if (r.from.doctor.specialty.isNotEmpty)
                    r.from.doctor.specialty,
                  if (r.from.doctor.clinicName.isNotEmpty)
                    r.from.doctor.clinicName,
                ].join(' · '),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CruCapsuleButton(
                      label: 'Decline',
                      onPressed: () =>
                          answerReferrerRequest(context, ref, r, accept: false),
                    ),
                    const SizedBox(width: CruSpace.s8),
                    CruCapsuleButton(
                      label: 'Accept',
                      icon: CruIcons.check,
                      onPressed: () =>
                          answerReferrerRequest(context, ref, r, accept: true),
                    ),
                  ],
                ),
                onTap: () => _go(DesktopTab.referrers),
              ),
          ],
        ),
      if (tickets.isNotEmpty)
        _Section(
          title: 'Your reports',
          rows: [
            for (final t in tickets)
              _Row(
                leading: const CruIconTile(
                  icon: CruIcons.check,
                  tone: CruTileTone.green,
                ),
                title: t.title,
                subtitle: t.detail.isEmpty ? null : t.detail,
                meta: activityAgo(t.resolvedAt, now),
                unread:
                    _seenBefore != null && t.resolvedAt.isAfter(_seenBefore!),
              ),
          ],
        ),
      if (feed.attention.isNotEmpty ||
          feed.followUps.isNotEmpty ||
          storage != null)
        _Section(
          title: 'Needs attention',
          rows: [
            for (final f in feed.followUps) _followUpRow(f),
            for (final a in feed.attention)
              _Row(
                leading: CruIconTile(
                  icon: _attentionIcon(a.kind),
                  tone: CruTileTone.amber,
                ),
                title: a.title,
                subtitle: a.detail,
                onTap: switch (a.kind) {
                  AttentionKind.failedUploads => () => showSyncIssuesDialog(
                    context,
                  ),
                  AttentionKind.lowStock ||
                  AttentionKind.expiring => () => _go(DesktopTab.inventory),
                  AttentionKind.overdueStudies => () => _go(
                    DesktopTab.worklist,
                  ),
                  AttentionKind.unpaid => () => _go(DesktopTab.revenue),
                  AttentionKind.invites => null,
                },
              ),
            if (storage != null)
              _Row(
                leading: const CruIconTile(
                  icon: CruIcons.download,
                  tone: CruTileTone.amber,
                ),
                title: 'Storage almost full',
                subtitle:
                    'CruDoc is using ${storageSize(storage.totalBytes)} of its '
                    '${storageSize(storage.limitBytes)} limit on this computer',
                onTap: () {
                  ref.read(settingsSectionProvider.notifier).state =
                      SettingsSection.storage;
                  _go(DesktopTab.settings);
                },
              ),
          ],
        ),
      if (feed.birthdays.isNotEmpty)
        _Section(
          title: 'Birthdays today',
          rows: [
            for (final p in feed.birthdays)
              _Row(
                leading: CruMonogram(name: p.fullName, size: CruSize.iconTile),
                title: p.fullName,
                subtitle: 'Turns ${now.year - p.dateOfBirth.year} today',
                trailing: CruCapsuleButton(
                  label: 'Send wishes',
                  semanticLabel: 'Send birthday wishes to ${p.fullName}',
                  onPressed: () => _wish(p),
                ),
                onTap: () => _openPatient(p),
              ),
          ],
        ),
      for (final g in groups)
        _Section(
          title: g.$1,
          rows: [for (final i in g.$2) _activityRow(feed, i, now)],
        ),
    ];

    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: SizedBox(
          width: math.min(
            _panelWidth,
            MediaQuery.sizeOf(context).width - CruSpace.s32,
          ),
          height: double.infinity,
          child: Material(
            type: MaterialType.transparency,
            child: CruCard(
              padding: EdgeInsets.zero,
              semanticLabel: 'Notifications',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      CruSpace.s24,
                      CruSpace.s20,
                      CruSpace.s16,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              'Notifications',
                              style: CruType.title2.tint(c.label),
                            ),
                          ),
                        ),
                        CruIconButton(
                          icon: CruIcons.close,
                          semanticLabel: 'Close notifications',
                          size: CruSize.squareButton,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: empty
                        ? const _Empty()
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(
                              CruSpace.s12,
                              0,
                              CruSpace.s12,
                              CruSpace.s24,
                            ),
                            children: sections,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _activityRow(ActivityFeed feed, ActivityItem i, DateTime now) {
    final (icon, tone) = _look(i.kind);
    final actor = feed.actorName(i);
    final unread = _seenBefore != null && i.at.isAfter(_seenBefore!);
    final p = i.patient;
    final tab = i.desktopTab;
    return _Row(
      leading: i.showsPatient
          ? VisitBadged(
              avatar: CruMonogram(name: p!.fullName, size: CruSize.iconTile),
              avatarSize: CruSize.iconTile,
              homeVisit: i.homeVisit,
            )
          : CruIconTile(icon: icon, tone: tone),
      title: i.title,
      subtitle: [?i.detail, ?actor].isEmpty
          ? null
          : [?i.detail, ?actor].join(' · '),
      meta: activityAgo(i.at, now),
      unread: unread,
      onTap: p != null
          ? () => _openPatient(p)
          : tab != null
          ? () => _go(tab)
          : null,
    );
  }

  /// A follow-up the clinic has to chase: the patient, why, and one-tap
  /// Call, WhatsApp and Done under it.
  Widget _followUpRow(FollowUpAttention f) {
    final p = f.patient;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Row(
          leading: CruMonogram(name: p.fullName, size: CruSize.iconTile),
          title: p.fullName,
          subtitle: f.request.line,
          onTap: () => _openPatient(p),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s12 + CruSize.iconTile + CruSpace.s16,
            0,
            CruSpace.s12,
            CruSpace.s8,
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

  static CruIconData _attentionIcon(AttentionKind k) => switch (k) {
    AttentionKind.failedUploads => CruIcons.warning,
    AttentionKind.lowStock => CruIcons.box,
    AttentionKind.expiring => CruIcons.warning,
    AttentionKind.unpaid => CruIcons.rupee,
    AttentionKind.invites => CruIcons.userPlus,
    AttentionKind.overdueStudies => CruIcons.clock,
  };

  /// Icon and tile tint per kind: green is done, amber is waiting or
  /// needs a look, teal is stock and files; the rest stay neutral.
  static (CruIconData, CruTileTone?) _look(ActivityKind k) => switch (k) {
    ActivityKind.patientAdded => (CruIcons.userPlus, null),
    ActivityKind.fileAdded => (CruIcons.fileText, null),
    ActivityKind.consultDone => (CruIcons.check, CruTileTone.green),
    ActivityKind.booked => (CruIcons.calendar, null),
    ActivityKind.cancelled => (CruIcons.close, null),
    ActivityKind.missed => (CruIcons.warning, CruTileTone.amber),
    ActivityKind.homeVisitDone => (CruIcons.home, CruTileTone.green),
    ActivityKind.paid => (CruIcons.rupee, null),
    ActivityKind.expense => (CruIcons.wallet, CruTileTone.neutral),
    ActivityKind.unpaid => (CruIcons.rupee, CruTileTone.amber),
    ActivityKind.restocked => (CruIcons.box, null),
    ActivityKind.noteSaved => (CruIcons.mic, null),
    ActivityKind.memberJoined => (CruIcons.user, null),
    ActivityKind.radStudy => (CruIcons.scan, null),
    ActivityKind.radSigned => (CruIcons.pen, CruTileTone.green),
    ActivityKind.reminderFailed => (CruIcons.warning, CruTileTone.amber),
    ActivityKind.replied => (CruIcons.whatsapp, null),
    ActivityKind.optedOut => (CruIcons.whatsapp, null),
    ActivityKind.optedIn => (CruIcons.whatsapp, null),
  };
}

/// A titled group of rows, spaced out rather than ruled.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s12,
              0,
              CruSpace.s12,
              CruSpace.s4,
            ),
            child: Text(title, style: CruType.groupLabel.tint(c.label3)),
          ),
          ...rows,
        ],
      ),
    );
  }
}

/// One notification: tile or monogram, what happened and who on one line
/// each, and when on the right (with a dot if it's new), or an action.
/// The whole row opens what it's about.
class _Row extends StatelessWidget {
  const _Row({
    required this.leading,
    required this.title,
    this.subtitle,
    this.meta,
    this.unread = false,
    this.trailing,
    this.onTap,
  });

  final Widget leading;
  final String title;
  final String? subtitle;

  /// "5m ago", on the right.
  final String? meta;
  final bool unread;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: [title, ?subtitle, ?meta, if (unread) 'new'].join(', '),
      builder: (context, hovered) => DecoratedBox(
        decoration: ShapeDecoration(
          color: hovered && onTap != null ? c.hoverFill : Colors.transparent,
          shape: cruShape(CruRadius.control),
        ),
        child: Padding(
          padding: const EdgeInsets.all(CruSpace.s12),
          child: Row(
            children: [
              leading,
              const SizedBox(width: CruSpace.s16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: CruType.callout.tabular.tint(c.label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: CruSpace.s2),
                      Text(
                        subtitle!,
                        style: CruType.subhead.tabular.tint(c.label2),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (meta != null) ...[
                const SizedBox(width: CruSpace.s16),
                Text(meta!, style: CruType.caption.tabular.tint(c.label3)),
              ],
              if (unread) ...[
                const SizedBox(width: CruSpace.s8),
                const _NewDot(),
              ],
              if (trailing != null) ...[
                const SizedBox(width: CruSpace.s16),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Nothing new".
class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(CruSpace.s32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(mobileBellIcon, size: 28, color: c.label3),
            const SizedBox(height: CruSpace.s12),
            Text('Nothing new', style: CruType.headline.tint(c.label)),
            const SizedBox(height: CruSpace.s4),
            Text(
              'New patients, files, payments, bookings and replies show '
              'up here.',
              textAlign: TextAlign.center,
              style: CruType.subhead.tint(c.label2),
            ),
          ],
        ),
      ),
    );
  }
}

/// The small "new" dot: something happened since Notifications was last
/// opened.
class _NewDot extends StatelessWidget {
  const _NewDot();

  @override
  Widget build(BuildContext context) => Container(
    width: CruSpace.s8,
    height: CruSpace.s8,
    decoration: BoxDecoration(
      color: context.cru.accent,
      shape: BoxShape.circle,
    ),
  );
}

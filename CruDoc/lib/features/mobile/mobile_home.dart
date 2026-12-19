import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/presentation/suggestions_box.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/hero_stat_card.dart';
import 'package:doctor_management_app/core/services/ai_consent_prompt.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/inventory/presentation/desktop_add_edit_medicine_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/session_collect_screen.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart'
    show activityUnreadProvider;
import 'package:doctor_management_app/features/mobile/home_desk_scene.dart';
import 'package:doctor_management_app/features/mobile/mobile_entrance.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_notifications.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_launcher.dart';

/// Home: who's next, how the day is going, and every common task one tap
/// away. Not a report: anything deeper is a tab or a tap further.
class MobileHomeScreen extends ConsumerStatefulWidget {
  const MobileHomeScreen({super.key, required this.enabledModules});

  final List<String> enabledModules;

  @override
  ConsumerState<MobileHomeScreen> createState() => _MobileHomeScreenState();
}

class _MobileHomeScreenState extends ConsumerState<MobileHomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) askAiConsentOnce(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabledModules = widget.enabledModules;
    final data = ref.watch(dashboardDataProvider);
    final identity = ref.watch(doctorIdentityProvider);
    final name = identity.greetingName;
    final greeting = DashFormat.greeting(data.now);

    final list = ListView(
      padding: EdgeInsets.only(bottom: MobileMetrics.bottom(context)),
      children: [
        MobileEntranceItem(
          order: 0,
          child: _HomeHeader(
            greeting: greeting,
            name: name ?? identity.fullName ?? 'Doctor',
            clinic: identity.clinicName,
          ),
        ),
        const SizedBox(height: CruSpace.s20),
        MobileEntranceItem(order: 1, child: _GlanceRow(data: data)),
        const SizedBox(height: CruSpace.s16),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
          child: TutorialAnchor(
            target: TutorialTarget.curoBar,
            shape: TutorialShape.stadium,
            child: MobileEntranceItem(order: 2, child: CuroChatBar()),
          ),
        ),
        // The Quick actions heading brings its own 14 px above it.
        TutorialAnchor(
          target: TutorialTarget.quickActions,
          radius: CruRadius.card,
          child: MobileEntranceItem(
            order: 3,
            child: _QuickActions(modules: enabledModules),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
          child: TutorialAnchor(
            target: TutorialTarget.mobileUpNext,
            radius: CruRadius.card,
            // Inside the anchor, so the tour measures the resting place.
            child: MobileEntranceItem(order: 4, child: _NowCard(data: data)),
          ),
        ),
        if (ref.watch(adviceProvider.select((a) => a.isNotEmpty))) ...[
          const SizedBox(height: CruSpace.s16),
          const MobileEntranceItem(order: 5, child: SuggestionsBox()),
        ],
        if (data.attention?.isNotEmpty ?? false) ...[
          const SizedBox(height: CruSpace.s16),
          MobileEntranceItem(
            order: 6,
            child: _Attention(items: data.attention!),
          ),
        ],
      ],
    );
    return list;
  }
}

void _toTab(WidgetRef ref, int tab) =>
    ref.read(mobileTabSwitcherProvider)?.call(tab);

/// Maps the desktop's tab jumps (used by shared actions) onto the phone.
void _navigateDesktopTab(WidgetRef ref, int desktopTab) =>
    desktopTab == DesktopTab.revenue
    ? openMobileRevenue(ref)
    : _toTab(ref, switch (desktopTab) {
        DesktopTab.queue || DesktopTab.appointments => MobileTab.schedule,
        DesktopTab.patients => MobileTab.patients,
        _ => MobileTab.home,
      });

/// Who is being served: the dashboard's own pick (the consultation in
/// progress, else the first one called), not a second rule of this screen.
ScheduleItem? _serving(DashboardData data) => data.serving;

/// The next booked arrival when no one is waiting: the dashboard's
/// `nextBooking` (the earliest visit today not yet here and not in the
/// past), with its row. A checked-in visit is in the queue instead, so no
/// one shows twice.
ScheduleItem? _nextBooked(DashboardData data) {
  final at = data.nextBooking;
  if (at == null) return null;
  return (data.schedule ?? const <ScheduleItem>[])
      .where(
        (s) =>
            s.status == ScheduleStatus.booked &&
            s.visitId != null &&
            s.time == at,
      )
      .firstOrNull;
}

/// The home-visit card colours.
abstract final class _VisitInk {
  // WhatsApp's deep teal-greens, dark to light like the blue card.
  static const gradient = [Color(0xFF075E54), Color(0xFF128C7E)];
  static const border = Color(0xFF5CC9A7);
  static const accent = Color(0xFFCFF3E6);
}

/// The hero: the next patient on the ink card with one big Start, or a
/// quiet card when no one is waiting.
class _NowCard extends ConsumerWidget {
  const _NowCard({required this.data});

  final DashboardData data;

  Future<void> _finishAndStart(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem serving,
    UpNextData? next,
  ) async {
    final repo = ref.read(queueRepositoryProvider);
    try {
      if (serving.queueEntryId != null) {
        await repo.complete(serving.queueEntryId!);
      }
      if (next == null) {
        if (context.mounted) mobileSay(context, '${serving.firstName} done.');
        return;
      }
      await repo.callAndStart(entryId: next.entryId);
      if (context.mounted) {
        mobileSay(
          context,
          '${serving.firstName} done. Started with ${next.name}.',
        );
      }
    } catch (e, st) {
      debugPrint('queue update failed: $e\n$st');
      if (context.mounted) {
        mobileSay(context, "Couldn't update the queue. Try again.");
      }
    }
  }

  void _more(BuildContext context, WidgetRef ref, UpNextData u) {
    final p = u.patient;
    showMobileActionSheet(
      context,
      title: u.name,
      subtitle: u.details,
      leading: MobileAvatar(name: u.name, size: 34, patientId: p?.id),
      actions: [
        if (p != null)
          MobileSheetAction(
            label: 'Open patient',
            icon: CruIcons.user,
            tone: MobileTone.blue,
            onTap: () => openMobilePatient(context, p),
          ),
        if (p != null && p.phone.trim().isNotEmpty)
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            tone: MobileTone.green,
            onTap: () => PatientActions.call(context, p),
          ),
        MobileSheetAction(
          label: 'Not here yet',
          detail: 'Moves them out of the line; requeue from Schedule',
          icon: CruIcons.clock,
          tone: MobileTone.amber,
          onTap: () => DashboardActions.skip(context, ref, u),
        ),
        MobileSheetAction(
          label: 'Cancel token',
          icon: CruIcons.close,
          destructive: true,
          onTap: () => DashboardActions.cancel(context, ref, u),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    if (!data.scheduleReady) {
      // Loading: the Up next card's own shape, so nothing jumps when the
      // queue arrives.
      final onInk = c.onInk();
      return _Glow(
        child: CruInkCard(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Up next', style: MobileType.subhead.tint(onInk.label2)),
              const SizedBox(height: CruSpace.s14),
              const _Bone(width: 190, height: 22),
              const SizedBox(height: CruSpace.s10),
              const _Bone(width: 240, height: 14),
              const SizedBox(height: CruSpace.s20),
              Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: onInk.label2,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s10),
                  Text(
                    "Loading today's queue…",
                    style: MobileType.subhead.tint(onInk.label2),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final up = data.upNext;
    final serving = _serving(data);

    final booked = up == null ? _nextBooked(data) : null;
    if (up == null && booked != null && serving == null) {
      return _BookedCard(item: booked, now: data.now);
    }
    if (up == null) {
      final line = serving != null
          ? booked != null
                ? 'Next: ${booked.name} at ${DashFormat.time(booked.time)}'
                : 'With ${serving.name} now'
          : 'Nothing else booked today';
      return MobileCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _CardLabel('Up next'),
            const SizedBox(height: CruSpace.s8),
            MobileField(
              child: Row(
                children: [
                  MobileIconTile(
                    icon: serving != null ? CruIcons.user : CruIcons.clock,
                    tone: MobileTone.blue,
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          serving != null ? 'No one waiting' : 'All done',
                          style: MobileType.row.tint(c.label),
                        ),
                        Text(
                          line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MobileType.subhead.tint(c.label2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (serving != null) ...[
              const SizedBox(height: CruSpace.s14),
              MobilePrimaryButton(
                label: 'Finish ${serving.firstName}',
                icon: CruIcons.check,
                onPressed: () => _finishAndStart(context, ref, serving, null),
              ),
            ],
          ],
        ),
      );
    }

    // The ink card with white text.
    final onInk = c.onInk();
    // A home visit: the green card with the address.
    final home = up.isHomeVisit;
    final soft = home ? _VisitInk.accent : onInk.label2;
    return _Glow(
      child: CruInkCard(
        colors: home ? _VisitInk.gradient : null,
        borderColor: home ? _VisitInk.border : null,
        padding: const EdgeInsets.fromLTRB(20, 14, 10, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (home) ...[
                  CruIcon(CruIcons.home, size: 15, color: soft),
                  const SizedBox(width: CruSpace.s6),
                ],
                Text(
                  home
                      ? 'Home visit'
                      : serving != null
                      ? 'Next, after ${serving.firstName}'
                      : up.bookedFor != null
                      ? 'Up next · Appointment'
                      : 'Up next · Walk-in',
                  style: MobileType.subhead.tint(soft),
                ),
                const Spacer(),
                if (up.tokenNumber != null)
                  _InkPill('Token ${up.tokenNumber}', color: onInk.label),
                CruIconButton(
                  icon: CruIcons.more,
                  size: 38,
                  iconSize: 18,
                  semanticLabel: 'More for ${up.name}',
                  onPressed: () => _more(context, ref, up),
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s6),
            Padding(
              padding: const EdgeInsets.only(right: CruSpace.s10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    up.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.title.tint(onInk.label),
                  ),
                  const SizedBox(height: CruSpace.s4),
                  Text(
                    up.details,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.subhead.tint(soft),
                  ),
                  if (home && up.homeAddress != null) ...[
                    const SizedBox(height: CruSpace.s8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: CruIcon(CruIcons.home, size: 14, color: soft),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        Expanded(
                          child: Text(
                            up.homeAddress!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MobileType.subhead.tint(onInk.label),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: CruSpace.s12),
                  _InkPill(
                    'Waiting ${DashFormat.minutes(up.waitMinutes)}',
                    color: onInk.amberText,
                    icon: CruIcons.clock,
                  ),
                  const SizedBox(height: CruSpace.s16),
                  _InkButton(
                    label: serving != null
                        ? 'Finish & start ${_first(up.name)}'
                        : home
                        ? 'Start session'
                        : 'Start consultation',
                    icon: CruIcons.play,
                    onPressed: () {
                      if (serving != null) {
                        _finishAndStart(context, ref, serving, up);
                      } else {
                        DashboardActions.startConsultation(
                          context,
                          ref,
                          up,
                          navigate: (t) => _navigateDesktopTab(ref, t),
                        );
                      }
                    },
                  ),
                  // Someone was called but never started, so Start can't
                  // work: the way out is right here.
                  if (serving == null &&
                      up.servingName != null &&
                      !ref.watch(isPhysiotherapyProvider)) ...[
                    const SizedBox(height: CruSpace.s8),
                    Text(
                      'With ${up.servingName} now',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MobileType.caption.tint(soft),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    Row(
                      children: [
                        Expanded(
                          child: _InkMini(
                            label: 'Open',
                            onTap: () =>
                                _navigateDesktopTab(ref, DesktopTab.queue),
                          ),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        Expanded(
                          child: _InkMini(
                            label: 'Finish',
                            onTap: () => DashboardActions.finishServing(
                              context,
                              ref,
                              up,
                            ),
                          ),
                        ),
                        if (up.servingCalledOnly) ...[
                          const SizedBox(width: CruSpace.s8),
                          Expanded(
                            child: _InkMini(
                              label: 'Not started',
                              onTap: () => DashboardActions.releaseServing(
                                context,
                                ref,
                                up,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _first(String name) => name.trim().split(RegExp(r'\s+')).first;
}

/// The next booked arrival on the ink card (green for a home visit), with
/// Check in, once no one is waiting.
class _BookedCard extends ConsumerWidget {
  const _BookedCard({required this.item, required this.now});

  final ScheduleItem item;
  final DateTime now;

  Future<void> _checkIn(BuildContext context, WidgetRef ref) async {
    final day = DateTime(now.year, now.month, now.day);
    final appts =
        ref.read(apptDayItemsProvider(day)).value ?? const <ApptItem>[];
    ApptItem? appt;
    for (final a in appts) {
      final members = a.members.isEmpty ? [a] : a.members;
      if (members.any((m) => m.visit.id == item.visitId)) appt = a;
    }
    if (appt == null) {
      mobileSay(context, 'Open Schedule to check ${item.firstName} in.');
      return;
    }
    try {
      final repo = ref.read(queueRepositoryProvider);
      for (final m in appt.members.isEmpty ? [appt] : appt.members) {
        await repo.checkInVisit(m.visit);
      }
      if (context.mounted) mobileSay(context, '${item.firstName} checked in.');
    } catch (e, st) {
      debugPrint('check-in failed: $e\n$st');
      if (context.mounted) {
        mobileSay(context, "Couldn't check in. Try again.");
      }
    }
  }

  /// Start visit: open Google Maps at the home address, then check in.
  Future<void> _startVisit(BuildContext context, WidgetRef ref) async {
    final url = item.mapsUrl;
    if (url == null) {
      mobileSay(context, 'No address saved for ${item.firstName}.');
    } else {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && context.mounted) {
        mobileSay(context, 'Could not open maps.');
      }
    }
    if (context.mounted) await _checkIn(context, ref);
  }

  void _more(BuildContext context, Patient p) => showMobileActionSheet(
    context,
    title: item.name,
    subtitle: [?item.ageSex, ?item.reason].join(' · '),
    leading: MobileAvatar(name: item.name, size: 34, patientId: p.id),
    actions: [
      MobileSheetAction(
        label: 'Open patient',
        icon: CruIcons.user,
        tone: MobileTone.blue,
        onTap: () => openMobilePatient(context, p),
      ),
      if (p.phone.trim().isNotEmpty)
        MobileSheetAction(
          label: 'Call',
          icon: CruIcons.phone,
          tone: MobileTone.green,
          onTap: () => PatientActions.call(context, p),
        ),
    ],
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onInk = context.cru.onInk();
    final home = item.kindLabel == 'Home visit';
    final soft = home ? _VisitInk.accent : onInk.label2;
    final late = item.time.isBefore(now);
    final checkedIn = item.queueEntryId != null;
    final p = item.patient;
    final details = [?item.ageSex, ?item.reason].join(' · ');
    return _Glow(
      child: CruInkCard(
        colors: home ? _VisitInk.gradient : null,
        borderColor: home ? _VisitInk.border : null,
        padding: const EdgeInsets.fromLTRB(20, 14, 10, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (home) ...[
                  CruIcon(CruIcons.home, size: 15, color: soft),
                  const SizedBox(width: CruSpace.s6),
                ],
                Expanded(
                  child: Text(
                    home ? 'Up next · Home visit' : 'Up next · Appointment',
                    style: MobileType.subhead.tint(soft),
                  ),
                ),
                if (p != null)
                  CruIconButton(
                    icon: CruIcons.more,
                    size: 38,
                    iconSize: 18,
                    semanticLabel: 'More for ${item.name}',
                    onPressed: () => _more(context, p),
                  ),
              ],
            ),
            const SizedBox(height: CruSpace.s6),
            Padding(
              padding: const EdgeInsets.only(right: CruSpace.s10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.title.tint(onInk.label),
                  ),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: CruSpace.s4),
                    Text(
                      details,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MobileType.subhead.tint(soft),
                    ),
                  ],
                  const SizedBox(height: CruSpace.s12),
                  _InkPill(
                    checkedIn
                        ? 'Checked in · due ${DashFormat.time(item.time)}'
                        : late
                        ? 'Running late · was due ${DashFormat.time(item.time)}'
                        : 'At ${DashFormat.time(item.time)}',
                    color: checkedIn
                        ? onInk.label
                        : late
                        ? onInk.amberText
                        : onInk.label,
                    icon: checkedIn ? CruIcons.check : CruIcons.clock,
                  ),
                  // Already checked in early (a token exists, but the booked
                  // time hasn't come): nothing left to tap here.
                  if (!checkedIn) ...[
                    const SizedBox(height: CruSpace.s16),
                    _InkButton(
                      label: home
                          ? 'Start visit'
                          : 'Check in ${item.firstName}',
                      icon: home ? CruIcons.play : CruIcons.userCheck,
                      onPressed: () => home
                          ? _startVisit(context, ref)
                          : _checkIn(context, ref),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A faint light halo around the Up next card.
class _Glow extends StatelessWidget {
  const _Glow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      shape: cruShape(CruRadius.card),
      shadows: context.cru.isEvening
          ? const []
          : [
              BoxShadow(
                color: Colors.white.withValues(alpha: 0.15),
                blurRadius: 10,
              ),
            ],
    ),
    child: child,
  );
}

/// A soft bar standing in for text while it loads.
class _Bone extends StatelessWidget {
  const _Bone({required this.width, required this.height});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(height / 2),
    ),
  );
}

/// A small see-through pill on the ink card.
class _InkPill extends StatelessWidget {
  const _InkPill(this.text, {required this.color, this.icon});

  final String text;
  final Color color;
  final CruIconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s10),
      decoration: ShapeDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            CruIcon(icon!, size: 14, strokeWidth: 2.2, color: color),
            const SizedBox(width: CruSpace.s6),
          ],
          Text(text, style: MobileType.caption.w600.tabular.tint(color)),
        ],
      ),
    );
  }
}

/// A small see-through action under the ink card's button.
class _InkMini extends StatelessWidget {
  const _InkMini({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: () {
        MobileHaptics.commit();
        onTap();
      },
      semanticLabel: label,
      builder: (context, _) => Container(
        height: 40,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: Colors.white.withValues(alpha: 0.13),
          shape: const StadiumBorder(),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MobileType.caption.w600.tint(Colors.white),
        ),
      ),
    );
  }
}

/// The ink card's action: see-through with a white border, not a white
/// block.
class _InkButton extends StatelessWidget {
  const _InkButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final CruIconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: () {
        MobileHaptics.commit();
        onPressed();
      },
      semanticLabel: label,
      builder: (context, _) => Container(
        height: 52,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s20),
        decoration: ShapeDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          shape: StadiumBorder(
            side: BorderSide(
              color: Colors.white.withValues(alpha: 0.85),
              width: 1.4,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(icon, size: 16, strokeWidth: 2.4, color: Colors.white),
            const SizedBox(width: CruSpace.s8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileType.callout.copyWith(
                  fontSize: 16,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Home's top: "Good afternoon, Dr. Rao" with the clinic underneath, and
/// the bell, which opens Notifications.
class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.greeting,
    required this.name,
    required this.clinic,
  });

  final String greeting;
  final String name;
  final String? clinic;

  @override
  Widget build(BuildContext context) {
    final ink = mobileInk(context);
    final place = clinic?.trim();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        MobileMetrics.gutter + CruSpace.s2,
        MobileMetrics.top(context) + CruSpace.s4,
        MobileMetrics.gutter,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$greeting, ',
                        style: MobileType.title2.copyWith(
                          fontWeight: FontWeight.w400,
                          color: ink.withValues(alpha: 0.7),
                        ),
                      ),
                      TextSpan(text: name, style: MobileType.title2.tint(ink)),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (place != null && place.isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s2),
                  Text(
                    place,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.subhead.tint(ink.withValues(alpha: 0.65)),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          Consumer(
            builder: (context, ref, _) => Stack(
              clipBehavior: Clip.none,
              children: [
                MobileCircleButton(
                  icon: mobileBellIcon,
                  semanticLabel: 'Notifications',
                  onPressed: () => openMobileNotifications(context),
                ),
                if (ref.watch(activityUnreadProvider) ||
                    ref.watch(
                      adviceProvider.select(
                        (a) => a.any(
                          (x) =>
                              x.urgency == AdviceUrgency.now &&
                              x.confidenceLevel == ConfidenceLevel.sure,
                        ),
                      ),
                    ))
                  const Positioned(
                    top: 9,
                    right: 9,
                    child: IgnorePointer(child: MobileUnreadDot(size: 9)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The small grey label at the top of a card ("Up next").
class _CardLabel extends StatelessWidget {
  const _CardLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: MobileType.subhead.tint(context.cru.label2));
}

/// The day at a glance: seen big, waiting and collected beside it. Each
/// number opens the tab behind it.
class _GlanceRow extends ConsumerWidget {
  const _GlanceRow({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The card follows the hour, not the app's theme, so its text does too.
    final light = DeskLight.at(data.now);
    return Theme(
      data: light.dark ? CruTheme.evening() : CruTheme.day(),
      child: Builder(builder: (context) => _card(context, ref, light)),
    );
  }

  Widget _card(BuildContext context, WidgetRef ref, DeskLight light) {
    final c = context.cru;
    final g = data.glance;
    final collected = data.collected;
    final waiting = g?.waiting ?? 0;
    final plant = ref.watch(moneyPlantProvider).value;
    // The clock moving on may have cost a neglected plant its goldfish.
    if (plant != null && !identical(plant.checkedAt(data.now), plant)) {
      final keeper = ref.read(moneyPlantProvider.notifier);
      Future.microtask(() => keeper.check(data.now));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      // The fish reacts whenever a patient is seen (it spins, proud) or money
      // comes in (it leaps in a spray of gold).
      child: CheerOnRise(
        counts: [g?.seen ?? 0, collected?.today ?? 0],
        reactions: const [FishReaction.proud, FishReaction.rich],
        child: HeroStatCard(
          semanticLabel: 'Today at a glance',
          // Taller than Consults' card, same type sizes.
          minHeight: 126,
          label: 'Seen today',
          value: g == null ? '–' : '${g.seen}',
          suffix: g == null ? null : ' /${g.total}',
          caption: g == null
              ? null
              : g.total == 0
              ? 'No appointments yet'
              : g.stillToSee == 0
              ? 'Everyone seen'
              : null,
          onTap: () => _toTab(ref, MobileTab.schedule),
          stats: [
            HeroStat(
              'Waiting',
              g == null ? '–' : '$waiting',
              color: waiting > 0 ? mobileTone(c, MobileTone.amber).$2 : null,
              detail: g?.averageWaitMinutes == null || waiting == 0
                  ? null
                  : '~${DashFormat.minutes(g!.averageWaitMinutes!)}',
              onTap: () => _toTab(ref, MobileTab.schedule),
            ),
            // Booked, not here yet: the rest of "still to see".
            HeroStat(
              'Booked',
              data.schedule == null
                  ? '–'
                  : '${data.schedule!.where((s) => s.status == ScheduleStatus.booked).length}',
              onTap: () => _toTab(ref, MobileTab.schedule),
            ),
            if (ref.watch(clinicCanProvider(ClinicPermission.revenue)))
              HeroStat(
                'Collected',
                collected == null
                    ? '–'
                    : DashFormat.rupeesCompact(collected.today),
                color: (collected?.today ?? 0) > 0
                    ? mobileTone(c, MobileTone.green).$2
                    : null,
                onTap: () => openMobileRevenue(ref),
              ),
          ],
          // One block per patient: seen, then waiting, then still to come.
          // Nobody seen or waiting yet: every block would be grey "still to
          // come", which reads as an empty box, so there is no bar.
          bar: g == null || g.total == 0 || (g.seen == 0 && waiting == 0)
              ? null
              : [HeroBarPart(g.seen, c.green), HeroBarPart(waiting, c.amber)],
          barTotal: g?.total,
          blocks: true,
          scene: homeDeskScene(
            light,
            now: data.now,
            plant: plant,
            onTrim: () => ref.read(moneyPlantProvider.notifier).trim(data.now),
          ),
        ),
      ),
    );
  }
}

class _Action {
  const _Action(this.label, this.icon, this.tone, this.run);
  final String label;
  final CruIconData icon;
  final MobileTone tone;
  final Future<void> Function(BuildContext context, WidgetRef ref) run;
}

/// The everyday "make something" tasks: two rows of four big tiles within
/// thumb reach. Each one opens its form straight away.
class _QuickActions extends ConsumerWidget {
  const _QuickActions({required this.modules});

  final List<String> modules;

  static Future<void> _bookVisit(BuildContext context, WidgetRef ref) async {
    final root = mobileRoot(context);
    final patient = await showPatientPickerDialog(
      root,
      title: 'Book a visit for',
    );
    if (patient == null || !root.mounted) return;
    await showScheduleVisitSheet(
      root,
      patient: patient,
      visitRepository: ref.read(visitRepositoryProvider),
    );
  }

  /// Scribe writes up the consultation in progress; with none, its list.
  static Future<void> _dictate(BuildContext context, WidgetRef ref) async {
    final today = DateTime.now();
    final items =
        ref
            .read(
              apptDayItemsProvider(
                DateTime(today.year, today.month, today.day),
              ),
            )
            .value ??
        const <ApptItem>[];
    for (final i in items) {
      if (i.status == ApptStatus.inConsultation) {
        await showScribeFlow(
          mobileRoot(context),
          visit: i.visit,
          patient: i.patient,
        );
        return;
      }
    }
    if (context.mounted) openMobileDestination(context, DesktopTab.scribe);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    bool on(String m) => DoctorFeatureGuard.isEnabled(modules, m);
    final actions = [
      // Check-in adds a walk-in to the queue; booking needs Appointments.
      if (on('queue'))
        _Action(
          'Check in',
          CruIcons.userCheck,
          MobileTone.amber,
          (ctx, _) => DashboardActions.newVisit(ctx),
        ),
      // Paper in: handwritten notes, reports, supplier bills.
      if (documentScanSupported)
        _Action(
          'Scan',
          CruIcons.scan,
          MobileTone.sky,
          (ctx, r) => startScanFlow(
            ctx,
            clinical: r.read(clinicCanProvider(ClinicPermission.clinicalEdit)),
            inventory:
                on('inventory') &&
                r.read(clinicCanProvider(ClinicPermission.inventory)),
            revenue:
                on('revenue') &&
                r.read(clinicCanProvider(ClinicPermission.revenue)),
          ),
        ),
      if (on('appointments'))
        _Action('Book visit', CruIcons.calendar, MobileTone.blue, _bookVisit),
      _Action(
        'New patient',
        CruIcons.userPlus,
        MobileTone.sky,
        (ctx, _) => DashboardActions.addPatient(ctx),
      ),
      if (on('revenue')) ...[
        if (ref.watch(clinicCanProvider(ClinicPermission.billing)))
          _Action(
            'Payment',
            CruIcons.rupee,
            MobileTone.green,
            (ctx, _) => openSessionCollect(ctx),
          ),
        _Action(
          'Invoice',
          CruIcons.fileText,
          MobileTone.indigo,
          (ctx, _) => showDesktopCreateInvoiceDialog(mobileRoot(ctx)),
        ),
      ],
      if (on('ai_assistant'))
        _Action('Dictate', CruIcons.mic, MobileTone.violet, _dictate),
      if (on('inventory'))
        _Action(
          'Medicine',
          CruIcons.box,
          MobileTone.teal,
          (ctx, _) => showDesktopAddEditMedicineDialog(mobileRoot(ctx)),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      // No fill, shadow or border: the tiles sit straight on the background.
      child: Padding(
        padding: const EdgeInsets.only(bottom: CruSpace.s18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MobileGroupTitle('Quick actions', onBackground: true),
            const SizedBox(height: CruSpace.s10),
            LayoutBuilder(
              builder: (context, box) {
                const gap = CruSpace.s10;
                final width = (box.maxWidth - gap * 3) / 4;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (var i = 0; i < actions.length; i++)
                      SizedBox(
                        width: width,
                        child: _ActionTile(action: actions[i], index: i),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// One quick action: a rounded square in the unified payment button
/// gradient (royal blue) with a white glyph, its label underneath straight on
/// the background.
class _ActionTile extends ConsumerWidget {
  const _ActionTile({required this.action, required this.index});

  final _Action action;

  /// Position in the grid.
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CruPressable(
      onTap: () {
        MobileHaptics.tap();
        action.run(context, ref);
      },
      semanticLabel: action.label,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final side = box.maxWidth * 0.84;
          final (top, bottom) = mobileQuickActionGradient(index);
          return Column(
            children: [
              Container(
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [top, bottom],
                  ),
                  shape: cruShape(side * 0.3),
                ),
                child: CruIcon(
                  action.icon,
                  size: side * 0.4,
                  strokeWidth: 1.8,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: CruSpace.s8),
              Text(
                action.label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: MobileType.subhead
                    .copyWith(fontSize: 15)
                    .tint(mobileInk(context)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Stock that needs a decision (low or expiring).
class _Attention extends StatelessWidget {
  const _Attention({required this.items});

  final List<AttentionItem> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MobileRowGroup(
          title: 'Needs attention',
          action: 'Inventory',
          onAction: () => openMobileDestination(context, DesktopTab.inventory),

          children: [
            for (final a in items.take(3))
              MobileRow(
                leading: MobileIconTile(
                  icon: a.kind == AttentionKind.lowStock
                      ? CruIcons.box
                      : CruIcons.clock,
                  tone: MobileTone.amber,
                ),
                title: a.title,
                subtitle: a.subtitle,
                chevron: true,
                onTap: () =>
                    openMobileDestination(context, DesktopTab.inventory),
              ),
          ],
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/presentation/suggestions_box.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/hero_stat_card.dart';
import 'package:doctor_management_app/core/services/ai_consent_prompt.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/home_visit_trip.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_map_backdrop.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_screen.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/morning_huddle_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart'
    show activityUnreadProvider;
import 'package:doctor_management_app/features/mobile/card_stack.dart';
import 'package:doctor_management_app/features/mobile/grow_card.dart';
import 'package:doctor_management_app/features/mobile/home_desk_scene.dart';
import 'package:doctor_management_app/features/mobile/home_quick_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_entrance.dart';
import 'package:doctor_management_app/features/mobile/mobile_huddle.dart';
import 'package:doctor_management_app/features/mobile/mobile_ink.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_notifications.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart'
    show openApptSession, showApptMenu, urgentAction;
import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/morph_tag.dart';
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
        if (ref.watch(
          morningHuddleProvider.select((h) => h?.patients.isNotEmpty ?? false),
        )) ...[
          const SizedBox(height: CruSpace.s16),
          const MobileEntranceItem(order: 5, child: MobileHuddleRow()),
        ],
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

/// The home visit the doctor is driving to.
ScheduleItem? _onTheWay(DashboardData data) =>
    (data.schedule ?? const <ScheduleItem>[])
        .where((s) => s.travelStartedAt != null && s.homeVisit != null)
        .firstOrNull;

/// How long after their time a patient not checked in is still the one
/// expected next. After that they are at the back of the stack.
const _kLateShown = Duration(minutes: 30);

/// The visit expected next, with its row: the last one just gone past its
/// time without the patient, else `nextBooking` (the earliest still to
/// come). A checked-in visit is in the queue instead, so no one shows twice.
ScheduleItem? _nextBooked(DashboardData data) {
  final going = _onTheWay(data);
  if (going != null) return going;
  final late = (data.schedule ?? const <ScheduleItem>[])
      .where((s) => s.late && data.now.difference(s.time) <= _kLateShown)
      .lastOrNull;
  if (late != null) return late;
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

/// Today's visits not checked in yet: [_nextBooked], then the others by
/// time, those long overdue last.
List<ScheduleItem> _toCome(DashboardData data) {
  final next = _nextBooked(data);
  final inLine = {for (final u in data.line) u.entryId};
  final rest = [
    for (final s in data.schedule ?? const <ScheduleItem>[])
      if (s.status == ScheduleStatus.booked &&
          s.visitId != null &&
          s.id != next?.id &&
          !inLine.contains(s.queueEntryId) &&
          !s.members.any((m) => inLine.contains(m.queueEntryId)))
        s,
  ];
  bool overdue(ScheduleItem s) =>
      s.late && data.now.difference(s.time) > _kLateShown;
  return [?next, ...rest.where((s) => !overdue(s)), ...rest.where(overdue)];
}

/// Today's appointment of the visit [visitId], alone or seen with others.
ApptItem? _apptOf(WidgetRef ref, DateTime now, String? visitId) {
  if (visitId == null) return null;
  final day = DateTime(now.year, now.month, now.day);
  for (final a
      in ref.read(apptDayItemsProvider(day)).value ?? const <ApptItem>[]) {
    if (a.id == visitId || a.members.any((m) => m.id == visitId)) return a;
  }
  return null;
}

/// A tap anywhere on a card but its buttons.
Widget _tappable(VoidCallback onTap, Widget card) => GestureDetector(
  behavior: HitTestBehavior.opaque,
  onTap: () {
    MobileHaptics.tap();
    onTap();
  },
  child: card,
);

/// The hero: everyone still to be seen today as one stack. In front is the
/// next patient on the ink card with one big Start, or a quiet card when no
/// one is waiting; behind it who comes after, each with their own next step.
class _NowCard extends ConsumerWidget {
  const _NowCard({required this.data});

  final DashboardData data;

  Future<bool> _finishAndStart(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem serving,
    UpNextData? next,
  ) async {
    final repo = ref.read(queueRepositoryProvider);
    final concurrent = ref.read(isPhysiotherapyProvider);
    final done = serving.queueEntryId;
    return mobileQueueAction(
      context,
      repo,
      () async {
        if (done != null) await repo.complete(done);
        if (next == null) return;
        await repo.callAndStart(
          entryId: next.entryId,
          allowConcurrent: concurrent,
        );
      },
      next == null
          ? '${serving.firstName} done.'
          : '${serving.firstName} done. Started with ${next.name}.',
      entryIds: [?done, ?next?.entryId],
    );
  }

  /// Starts with [up]: the card grows into the consultation. [serving] is
  /// finished first. Without a patient's record, or for someone who may not
  /// write one, the token is only called in.
  void _start(
    BuildContext context,
    WidgetRef ref,
    UpNextData up,
    ScheduleItem? serving, {
    String? card,
  }) {
    // Further down the line, they were chosen by name.
    final outOfTurn = !up.isNextInCallOrder;
    void go(int tab) => _navigateDesktopTab(ref, tab);
    Future<bool> start() => serving != null
        ? _finishAndStart(context, ref, serving, up)
        : DashboardActions.startConsultation(
            context,
            ref,
            up,
            navigate: go,
            outOfTurn: outOfTurn,
          );
    if (!canOpenConsult(ref, up.patient)) {
      start();
      return;
    }
    if (serving == null &&
        !DashboardActions.mayStart(
          context,
          ref,
          up,
          navigate: go,
          outOfTurn: outOfTurn,
        )) {
      return;
    }
    openConsult(
      context,
      entryId: up.entryId,
      name: up.name,
      patient: up.patient!,
      reason: up.reason,
      token: up.tokenNumber,
      homeVisit: up.homeVisit,
      card: card,
      start: start,
    );
  }

  /// Everyone in a consultation now that can be gone back to: a
  /// physiotherapist can have several.
  List<ScheduleItem> _withYou(WidgetRef ref) => [
    for (final s in data.schedule ?? const <ScheduleItem>[])
      if (s.status == ScheduleStatus.inConsultation &&
          s.queueEntryId != null &&
          canOpenConsult(ref, s.patient))
        s,
  ];

  void _back(BuildContext context, ScheduleItem s) => openConsult(
    context,
    entryId: s.queueEntryId!,
    name: s.name,
    patient: s.patient!,
    reason: s.reason,
    token: s.tokenNumber,
    homeVisit: s.homeVisit,
    // The card the button is on can be someone else's home visit.
    card: data.upNext?.homeVisit?.id,
  );

  /// The appointment behind a token; none for a walk-in.
  ApptItem? _booking(WidgetRef ref, UpNextData u) => _apptOf(
    ref,
    data.now,
    (ref.read(todaysQueueProvider).value ?? const [])
        .where((e) => e.id == u.entryId)
        .firstOrNull
        ?.linkedVisitId,
  );

  /// The card opens the session to read or change; only its button starts
  /// it. A walk-in has no session before that, so their record opens.
  void _open(BuildContext context, WidgetRef ref, UpNextData u, String? card) {
    final appt = _booking(ref, u);
    if (appt != null) {
      openApptSession(
        context,
        ref,
        appt,
        card: card ?? u.homeVisit?.id ?? kUpNextCard,
      );
    } else if (u.patient case final p?) {
      openMobilePatient(context, p);
    } else {
      _more(context, ref, u);
    }
  }

  void _more(BuildContext context, WidgetRef ref, UpNextData u) {
    final appt = _booking(ref, u);
    if (appt != null) {
      showApptMenu(context, ref, appt, visitOnly: true);
      return;
    }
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
            onTap: () => openMobilePatient(context, p),
          ),
        if (p != null && p.phone.trim().isNotEmpty)
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            onTap: () => PatientActions.call(context, p),
          ),
        ?urgentAction(context, ref, name: u.name, entryId: u.entryId),
        MobileSheetAction(
          label: 'Not here yet',
          detail: 'Moves them out of the line; bring them back from Schedule',
          icon: CruIcons.clock,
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
    // Kept loaded for a tap on a card, which reads them.
    ref.watch(isQueueFeatureEnabledProvider);
    ref.watch(
      apptDayItemsProvider(
        DateTime(data.now.year, data.now.month, data.now.day),
      ),
    );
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
    final serving = _serving(data);
    final toCome = _toCome(data);
    final going = _onTheWay(data);

    // The first card that is not a home visit's (those grow by themselves)
    // is the one the consultation goes back into.
    var main = true;
    String growId(String id) {
      if (!main) return id;
      main = false;
      return kUpNextCard;
    }

    final cards = <StackCard>[];
    void addBooked(ScheduleItem s) {
      final lead = cards.isEmpty;
      final grow = s.homeVisit == null ? growId(s.id) : null;
      final card = _BookedCard(
        item: s,
        now: data.now,
        lead: lead,
        card: grow ?? s.homeVisit!.id,
      );
      cards.add(
        StackCard(
          id: s.id,
          slab: _VisitCard(
            home: s.homeVisit != null,
            child: const SizedBox(width: double.infinity),
          ),
          builder: (_) =>
              grow == null ? card : GrowCard(id: grow, face: (_) => card),
        ),
      );
    }

    // On the way to a home, that comes first, whoever waits at the clinic.
    if (going != null) addBooked(going);
    for (final (i, up) in data.line.indexed) {
      final grow = up.homeVisit == null ? growId('q_${up.entryId}') : null;
      cards.add(
        StackCard(
          id: 'q_${up.entryId}',
          slab: _VisitCard(
            home: up.isHomeVisit,
            child: const SizedBox(width: double.infinity),
          ),
          builder: (context) => _lineCard(context, ref, up, i, grow),
        ),
      );
    }
    if (data.line.isEmpty && (serving != null || toCome.isEmpty)) {
      final grow = growId('');
      cards.add(
        StackCard(
          id: 'quiet',
          slab: const SizedBox.shrink(),
          builder: (context) => GrowCard(
            id: grow,
            face: (context) =>
                _quietCard(context, ref, serving, toCome.firstOrNull),
          ),
        ),
      );
    }
    for (final s in toCome) {
      if (s.id != going?.id) addBooked(s);
    }
    return CardStack(cards: cards);
  }

  /// No one is waiting: who is with the doctor, or that the day is done.
  Widget _quietCard(
    BuildContext context,
    WidgetRef ref,
    ScheduleItem? serving,
    ScheduleItem? booked,
  ) {
    final c = context.cru;
    final withYou = _withYou(ref);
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
            for (final s in withYou) ...[
              CruButton(
                kind: CruButtonKind.inset,
                large: true,
                expand: true,
                label: 'Back to ${s.firstName}',
                onPressed: () => _back(context, s),
              ),
              const SizedBox(height: CruSpace.s8),
            ],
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

  /// [place]th in the line of those waiting, 0 being up next: the ink card
  /// with white text. [grow] is the id it grows by, null for a home visit.
  Widget _lineCard(
    BuildContext context,
    WidgetRef ref,
    UpNextData up,
    int place,
    String? grow,
  ) {
    final onInk = context.cru.onInk();
    final first = place == 0;
    final serving = _serving(data);
    // Once in the stack is enough.
    final withYou = first ? _withYou(ref) : const <ScheduleItem>[];
    // A home visit: the green card with the address.
    final home = up.isHomeVisit;
    final tag = up.homeVisit?.id ?? up.entryId;
    final physio = ref.watch(isPhysiotherapyProvider);
    final soft = home ? VisitInk.accent : onInk.label2;
    final address = up.homeVisit == null
        ? null
        : visitAddressText(up.homeVisit!);
    Widget face(BuildContext context, Widget? map) => _Glow(
      child: _VisitCard(
        home: home,
        map: map,
        child: _InkSplit(
          top: [
            Row(
              children: [
                if (home) ...[
                  CruIcon(CruIcons.home, size: 15, color: soft),
                  const SizedBox(width: CruSpace.s6),
                ],
                Expanded(
                  child: Text(
                    home
                        ? 'Home visit'
                        : first && serving != null
                        ? 'Next, after ${serving.firstName}'
                        : '${first ? 'Up next' : '${_ordinal(place + 1)} in line'}'
                              ' · ${up.bookedFor != null ? 'Appointment' : 'Walk-in'}',
                    style: MobileType.subhead.tint(soft),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (up.tokenNumber != null)
                  MobileInkPill('Token ${up.tokenNumber}', color: onInk.label),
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
                  MorphTag.text(
                    id: 'name:$tag',
                    text: up.name,
                    style: MobileType.title.tint(onInk.label),
                  ),
                  const SizedBox(height: CruSpace.s4),
                  Text(
                    up.details,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.subhead.tint(soft),
                  ),
                  if (address != null) ...[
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
                            address,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MobileType.subhead.tint(onInk.label),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: CruSpace.s12),
                  MobileInkPill(
                    home
                        ? 'Arrived ${DashFormat.minutes(up.waitMinutes)} ago'
                        : 'Waiting ${DashFormat.minutes(up.waitMinutes)}',
                    color: onInk.amberText,
                    icon: CruIcons.clock,
                  ),
                ],
              ),
            ),
          ],
          bottom: [
            MorphTag(
              id: 'button:$tag',
              child: MobileInkButton(
                label: serving != null
                    ? 'Finish & start ${_first(up.name)}'
                    : home
                    ? 'Start session'
                    : 'Start consultation',
                icon: CruIcons.play,
                onPressed: () => _start(context, ref, up, serving, card: grow),
              ),
            ),
            for (final s in withYou) ...[
              const SizedBox(height: CruSpace.s8),
              MorphTag(
                id: 'button:${s.homeVisit?.id ?? s.queueEntryId}',
                child: MobileInkButton(
                  label: 'Back to ${s.firstName}',
                  icon: CruIcons.user,
                  quiet: true,
                  onPressed: () => _back(context, s),
                ),
              ),
            ],
            // Someone was called but never started, so Start can't
            // work: the way out is right here.
            if (first &&
                serving == null &&
                up.servingName != null &&
                !physio) ...[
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
                      onTap: () => _navigateDesktopTab(ref, DesktopTab.queue),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Expanded(
                    child: _InkMini(
                      label: 'Finish',
                      onTap: () =>
                          DashboardActions.finishServing(context, ref, up),
                    ),
                  ),
                  if (up.servingCalledOnly) ...[
                    const SizedBox(width: CruSpace.s8),
                    Expanded(
                      child: _InkMini(
                        label: 'Not started',
                        onTap: () =>
                            DashboardActions.releaseServing(context, ref, up),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
    return _tappable(
      () => _open(context, ref, up, grow),
      grow != null
          ? GrowCard(id: grow, face: (context) => face(context, null))
          : HomeVisitCard(visit: up.homeVisit!, face: face),
    );
  }

  static String _ordinal(int n) => switch (n % 100) {
    11 || 12 || 13 => '${n}th',
    _ =>
      '$n${switch (n % 10) {
        1 => 'st',
        2 => 'nd',
        3 => 'rd',
        _ => 'th',
      }}',
  };

  static String _first(String name) => name.trim().split(RegExp(r'\s+')).first;
}

/// A booked arrival on the ink card (green for a home visit), with Check in.
/// [lead]: it is the front of the stack, so the one up next.
class _BookedCard extends ConsumerStatefulWidget {
  const _BookedCard({
    required this.item,
    required this.now,
    required this.lead,
    required this.card,
  });

  final ScheduleItem item;
  final DateTime now;
  final bool lead;

  /// The id it grows by.
  final String card;

  @override
  ConsumerState<_BookedCard> createState() => _BookedCardState();
}

class _BookedCardState extends ConsumerState<_BookedCard> {
  ScheduleItem get item => widget.item;
  DateTime get now => widget.now;

  Future<void> _checkIn(BuildContext context, WidgetRef ref) async {
    final appt = _apptOf(ref, now, item.visitId);
    if (appt == null) {
      mobileSay(context, 'Open Schedule to check ${item.firstName} in.');
      return;
    }
    final repo = ref.read(queueRepositoryProvider);
    final people = appt.members.isEmpty ? [appt] : appt.members;
    await mobileQueueAction(
      context,
      repo,
      () async {
        for (final m in people) {
          await repo.moveVisitToStage(m.visit, VisitStage.waiting);
        }
      },
      '${item.firstName} checked in.',
      visitIds: [for (final m in people) m.id],
    );
  }

  /// Start visit: the card grows into the way there, and the doctor is on
  /// the way. Tapped again on the way, it opens the map again.
  void _startVisit() => openHomeVisitTrip(
    context,
    visit: item.homeVisit!,
    name: item.name,
    patient: item.patient,
    mapsUrl: item.mapsUrl,
  );

  void _with(BuildContext context, void Function(ApptItem appt) then) {
    final appt = _apptOf(ref, now, item.visitId);
    if (appt == null) {
      mobileSay(context, "Open Schedule to see ${item.firstName}'s visit.");
      return;
    }
    then(appt);
  }

  void _open(BuildContext context) => _with(
    context,
    (appt) => openApptSession(context, ref, appt, card: widget.card),
  );

  void _more(BuildContext context) => _with(
    context,
    (appt) => showApptMenu(context, ref, appt, visitOnly: true),
  );

  @override
  Widget build(BuildContext context) {
    final visit = item.homeVisit;
    return visit == null
        ? _tappable(() => _open(context), _face(context, null))
        : _tappable(
            () => _open(context),
            HomeVisitCard(visit: visit, face: _face),
          );
  }

  Widget _face(BuildContext context, Widget? map) {
    final onInk = context.cru.onInk();
    final home = item.homeVisit != null;
    final going = item.travelStartedAt != null;
    final soft = home ? VisitInk.accent : onInk.label2;
    final late = item.time.isBefore(now);
    final details = [?item.ageSex, ?item.reason].join(' · ');
    return _Glow(
      child: _VisitCard(
        home: home,
        map: map,
        child: _InkSplit(
          top: [
            Row(
              children: [
                if (home) ...[
                  MorphTag(
                    id: 'icon',
                    child: CruIcon(CruIcons.home, size: 15, color: soft),
                  ),
                  const SizedBox(width: CruSpace.s6),
                ],
                Expanded(
                  child: MorphTag.text(
                    id: 'stage',
                    text: going
                        ? 'On the way · Home visit'
                        : '${widget.lead ? 'Up next · ' : ''}'
                              '${home ? 'Home visit' : 'Appointment'}',
                    style: MobileType.subhead.tint(soft),
                  ),
                ),
                CruIconButton(
                  icon: CruIcons.more,
                  size: 38,
                  iconSize: 18,
                  semanticLabel: 'More for ${item.name}',
                  onPressed: () => _more(context),
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s6),
            Padding(
              padding: const EdgeInsets.only(right: CruSpace.s10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MorphTag.text(
                    id: 'name:${item.visitId}',
                    text: item.name,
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
                  MobileInkPill(
                    going
                        ? 'Left at ${DashFormat.time(item.travelStartedAt!)}'
                        : late
                        ? 'Running late · was due ${DashFormat.time(item.time)}'
                        : 'At ${DashFormat.time(item.time)}',
                    color: late && !going ? onInk.amberText : onInk.label,
                    icon: CruIcons.clock,
                  ),
                ],
              ),
            ),
          ],
          bottom: [
            // Every booking gets a token by itself, so having one says
            // nothing about being here: only checking in does.
            MorphTag(
              id: 'button:${item.visitId}',
              child: MobileInkButton(
                label: going
                    ? 'Open the map'
                    : home
                    ? 'Start visit'
                    : 'Check in ${item.firstName}',
                icon: home ? CruIcons.play : CruIcons.userCheck,
                onPressed: () => home ? _startVisit() : _checkIn(context, ref),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An ink card's details above and its buttons below, apart when the card is
/// taller than both.
class _InkSplit extends StatelessWidget {
  const _InkSplit({required this.top, required this.bottom});

  final List<Widget> top, bottom;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: top),
      Padding(
        padding: const EdgeInsets.only(top: CruSpace.s16, right: CruSpace.s10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: bottom,
        ),
      ),
    ],
  );
}

/// The Up next card's ink. A home visit's is green, with the [map] of where
/// it is behind the text and fading into the green above the button.
class _VisitCard extends StatelessWidget {
  const _VisitCard({required this.home, required this.child, this.map});

  final bool home;
  final Widget? map;
  final Widget child;

  /// What stays plain green under the map: the button and its margins.
  static const _foot = 78.0;

  @override
  Widget build(BuildContext context) {
    const pad = EdgeInsets.fromLTRB(20, 14, 10, 18);
    final map = this.map;
    return CruInkCard(
      colors: home ? VisitInk.gradient : null,
      borderColor: home ? VisitInk.border : null,
      padding: map == null ? pad : EdgeInsets.zero,
      child: map == null
          ? child
          : Stack(
              children: [
                Positioned.fill(
                  bottom: _foot,
                  child: ClipPath(
                    clipper: ShapeBorderClipper(
                      shape: cruShape(CruRadius.card),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        map,
                        MapScrim(
                          start: VisitInk.gradient.first,
                          end: Color.lerp(
                            VisitInk.gradient.first,
                            VisitInk.gradient.last,
                            0.5,
                          )!,
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(padding: pad, child: child),
              ],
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
            onSnip: (vine, at) =>
                ref.read(moneyPlantProvider.notifier).snip(data.now, vine, at),
          ),
        ),
      ),
    );
  }
}

/// The everyday "make something" tasks: two rows of four big tiles within
/// thumb reach. Each one opens its form straight away.
class _QuickActions extends ConsumerWidget {
  const _QuickActions({required this.modules});

  final List<String> modules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = homeQuickActions(
      modules,
      billing: ref.watch(clinicCanProvider(ClinicPermission.billing)),
    );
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
                        child: _ActionTile(action: actions[i]),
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

/// One quick action: a tile in its own colour, its label underneath straight
/// on the background.
class _ActionTile extends ConsumerWidget {
  const _ActionTile({required this.action});

  final HomeAction action;

  /// Every tile the same deep blue, Day and Evening.
  static const _blue = [Color(0xFF2563EB), Color(0xFF1E3A8A)];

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
          return Column(
            children: [
              Container(
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: _blue,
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

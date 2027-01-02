part of 'mobile_schedule.dart';

/// Every other stage this patient can be moved to, forward or back.
void _showStageSheet(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  Visit? visit,
  QueueEntry? entry,
}) {
  final now = ref.read(dashboardNowProvider);
  final current = visitStageOf(visit, entry);
  final home = visit?.visitType == VisitType.home;
  showMobileActionSheet(
    context,
    title: name,
    subtitle: 'Now: ${current.labelFor(home: home)}',
    actions: [
      for (final s in visitStagesFor(
        visit?.scheduledStart,
        now,
        queueOn: ref.read(isQueueFeatureEnabledProvider),
        home: home,
      ))
        if (s != current)
          MobileSheetAction(
            label: s.labelFor(home: home),
            icon: switch (s) {
              VisitStage.booked => CruIcons.calendar,
              VisitStage.onTheWay => const CruIconData.glyph(
                PhosphorIconsRegular.car,
              ),
              VisitStage.waiting => home ? CruIcons.home : CruIcons.clock,
              VisitStage.inConsultation => CruIcons.userCheck,
              VisitStage.done => CruIcons.check,
              VisitStage.missed => CruIcons.warning,
              VisitStage.cancelled => CruIcons.close,
            },
            tone: switch (s) {
              VisitStage.onTheWay => MobileTone.sky,
              VisitStage.waiting => MobileTone.amber,
              VisitStage.inConsultation => MobileTone.blue,
              VisitStage.done => MobileTone.green,
              VisitStage.missed => MobileTone.indigo,
              _ => MobileTone.slate,
            },
            destructive: s == VisitStage.cancelled,
            onTap: () => changeVisitStage(
              context,
              ref,
              visit: visit,
              entry: entry,
              stage: s,
            ),
          ),
    ],
  );
}

/// "Urgent, see now" for someone not seen yet: an appointment ([item]) today
/// or later, or a walk-in's token. Null when it does not apply.
MobileSheetAction? urgentAction(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  ApptItem? item,
  String? entryId,
}) {
  if (!ref.read(isQueueFeatureEnabledProvider)) return null;
  if (item != null) {
    final open =
        item.status == ApptStatus.booked ||
        item.status == ApptStatus.waiting ||
        item.status == ApptStatus.missed;
    final today = ApptsBuilder.dateOnly(ref.read(apptsNowProvider));
    // A home is not a place in the line, and a past day cannot be now.
    if (!open || item.isHomeVisit || item.start.isBefore(today)) return null;
  }
  for (final e in ref.read(todaysQueueProvider).value ?? const <QueueEntry>[]) {
    final theirs = item == null ? e.id == entryId : e.linkedVisitId == item.id;
    if (theirs && e.priority == QueuePriority.urgent) return null;
  }
  return MobileSheetAction(
    label: 'Urgent, see now',
    icon: CruIcons.warning,
    tone: MobileTone.amber,
    onTap: () => urgentNow(
      mobileRoot(context),
      name: name,
      visits: item?.visits ?? const [],
      entryId: entryId,
    ),
  );
}

/// A walk-in on today's queue (a token with no booked visit). Swipe
/// right to call them in when they are next, or to finish with them.
class _WalkInRow extends ConsumerWidget {
  const _WalkInRow({
    required this.item,
    required this.first,
    required this.last,
    this.leave,
  });

  final ScheduleItem item;
  final _RowLeave? leave;
  final bool first;
  final bool last;

  MobileSwipeAction? _swipe(BuildContext context, WidgetRef ref) {
    final id = item.queueEntryId;
    if (id == null) return null;
    final first = item.firstName;
    switch (item.status) {
      case ScheduleStatus.waiting:
        final concurrent = ref.read(isPhysiotherapyProvider);
        final up = ref.read(dashboardDataProvider).upNext;
        if (up == null ||
            up.entryId != id ||
            !up.isNextInCallOrder ||
            (up.servingName != null && !concurrent)) {
          return null;
        }
        return MobileSwipeAction(
          label: 'Call in',
          icon: CruIcons.play,
          tone: MobileTone.blue,
          onCommit: () {
            final repo = ref.read(queueRepositoryProvider);
            return mobileQueueAction(
              context,
              repo,
              () => repo.callAndStart(entryId: id, allowConcurrent: concurrent),
              'Started with $first.',
              entryIds: [id],
            );
          },
        );
      case ScheduleStatus.inConsultation || ScheduleStatus.called:
        return MobileSwipeAction(
          label: 'Done',
          icon: CruIcons.check,
          tone: MobileTone.green,
          onCommit: () {
            final repo = ref.read(queueRepositoryProvider);
            return mobileQueueAction(
              context,
              repo,
              () => repo.complete(id),
              '$first is done.',
              entryIds: [id],
            );
          },
        );
      default:
        return null;
    }
  }

  void _sheet(BuildContext context, WidgetRef ref) {
    final p = item.patient;
    final id = item.queueEntryId;
    showMobileActionSheet(
      context,
      title: item.name,
      subtitle: [
        'Walk-in',
        if (item.tokenNumber != null) 'Token ${item.tokenNumber}',
        ?item.reason,
      ].join(' · '),
      leading: MobileAvatar(name: item.name, size: 34, patientId: p?.id),
      actions: [
        if (p != null)
          MobileSheetAction(
            label: 'Open patient',
            icon: CruIcons.user,
            onTap: () => openMobilePatient(context, p),
          ),
        if (p != null && p.phone.trim().isNotEmpty) ...[
          MobileSheetAction(
            label: 'Call',
            icon: CruIcons.phone,
            onTap: () => PatientActions.call(context, p),
          ),
          MobileSheetAction(
            label: 'WhatsApp',
            icon: CruIcons.whatsapp,
            onTap: () => PatientActions.whatsApp(context, p),
          ),
        ],
        if (id != null && item.status == ScheduleStatus.waiting)
          ?urgentAction(context, ref, name: item.name, entryId: id),
        if (id != null)
          MobileSheetAction(
            label: 'Change stage',
            icon: CruIcons.queue,
            onTap: () {
              for (final e
                  in ref.read(todaysQueueProvider).value ??
                      const <QueueEntry>[]) {
                if (e.id == id) {
                  _showStageSheet(context, ref, name: item.name, entry: e);
                }
              }
            },
          ),
        if (id != null && item.status.isOpen)
          MobileSheetAction(
            label: 'Cancel token',
            icon: CruIcons.close,
            destructive: true,
            onTap: () {
              final repo = ref.read(queueRepositoryProvider);
              mobileQueueAction(
                context,
                repo,
                () => repo.cancel(id),
                'Token cancelled for ${item.firstName}.',
                entryIds: [id],
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (dot, status) = switch (item.status) {
      ScheduleStatus.inConsultation => (CruDotKind.now, _Status.withYou),
      ScheduleStatus.called => (CruDotKind.now, _Status.called),
      ScheduleStatus.waiting => (CruDotKind.waiting, _Status.waiting),
      ScheduleStatus.booked => (CruDotKind.booked, _Status.booked),
      ScheduleStatus.done => (CruDotKind.done, _Status.done),
      ScheduleStatus.missed => (CruDotKind.inactive, _Status.missed),
      ScheduleStatus.skipped => (CruDotKind.inactive, _Status.notHere),
    };
    return _TimelineTile(
      time: item.time,
      leave: leave,
      dot: dot,
      title: item.name,
      status: _StatusMark(status, waitMinutes: item.waitMinutes),
      struck: item.status == ScheduleStatus.missed,
      detail: [
        'Walk-in',
        if (item.tokenNumber != null) 'Token ${item.tokenNumber}',
        ?item.reason,
      ].join(' · '),
      first: first,
      last: last,
      swipe: _swipe(context, ref),
      onTap: item.patient == null
          ? () => _sheet(context, ref)
          : () => openMobilePatient(context, item.patient!),
      onMore: () => _sheet(context, ref),
    );
  }
}

enum _Status {
  withYou,
  called,
  waiting,
  booked,
  late,
  onTheWay,
  arrived,
  homeVisit,
  done,
  missed,
  notHere,
}

/// A row's status on the right, as a round mark rather than a word: the
/// same glyphs and the same status colours the desktop uses, so a row
/// reads the same on both. Only waiting and late keep their text: the
/// minutes are the point of one, and no mark says the other. A screen reader still hears the word.
class _StatusMark extends StatelessWidget {
  const _StatusMark(this.status, {this.waitMinutes});

  final _Status status;
  final int? waitMinutes;

  static const double _size = 28;

  @override
  Widget build(BuildContext context) {
    if (status == _Status.waiting) {
      return MobilePill(
        waitMinutes == null ? 'Waiting' : DashFormat.minutes(waitMinutes!),
        tone: MobileTone.amber,
        icon: CruIcons.clock,
      );
    }
    if (status == _Status.late) {
      return const MobilePill('Late', tone: MobileTone.slate);
    }
    if (status == _Status.onTheWay) {
      return const MobilePill('On the way', tone: MobileTone.sky);
    }
    if (status == _Status.arrived) {
      return const MobilePill('Arrived', tone: MobileTone.sky);
    }
    final (label, icon, tone) = switch (status) {
      _Status.withYou => ('With you', CruIcons.userCheck, MobileTone.blue),
      _Status.called => ('Called', CruIcons.play, MobileTone.blue),
      _Status.done => ('Done', CruIcons.check, MobileTone.green),
      _Status.missed => ('Missed', CruIcons.warning, MobileTone.slate),
      _Status.notHere => ('Not here', CruIcons.close, MobileTone.slate),
      _Status.homeVisit => ('Home visit', CruIcons.home, MobileTone.green),
      _ => ('Booked', CruIcons.calendar, MobileTone.blue),
    };
    final (bg, fg) = mobileTone(context.cru, tone);
    return Semantics(
      label: label,
      child: Container(
        width: _size,
        height: _size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        child: CruIcon(icon, size: 15, strokeWidth: 2.2, color: fg),
      ),
    );
  }
}

/// Today's token of [item], once it has one.
QueueEntry? _entryOf(WidgetRef ref, ApptItem item) {
  for (final e in ref.read(todaysQueueProvider).value ?? const []) {
    if (e.linkedVisitId == item.id) return e;
  }
  return null;
}

/// The [card] grows into the visit's session: the consultation itself while
/// they are with the doctor, else the same page to read or change. Someone
/// who may not write clinical records gets the visit's details.
void openApptSession(
  BuildContext context,
  WidgetRef ref,
  ApptItem item, {
  required String card,
  bool today = true,
}) {
  // Seen together: the one who leads.
  final it = item.isGroup ? item.members.first : item;
  final patient = it.patient;
  if (patient == null || !canOpenConsult(ref, patient)) {
    ApptActions.openVisit(context, item);
    return;
  }
  final entry = today && it.status == ApptStatus.inConsultation
      ? _entryOf(ref, item)
      : null;
  if (entry != null) {
    openConsult(
      context,
      entryId: entry.id,
      name: it.name,
      patient: patient,
      reason: it.reason,
      token: it.tokenNumber,
      homeVisit: it.isHomeVisit ? it.visit : null,
      from: [card],
    );
    return;
  }
  openVisitSession(
    context,
    visit: it.visit,
    name: it.name,
    patient: patient,
    reason: it.reason,
    over:
        it.status == ApptStatus.done ||
        it.status == ApptStatus.missed ||
        ApptsBuilder.dateOnly(
          it.start,
        ).isBefore(ApptsBuilder.dateOnly(ref.read(apptsNowProvider))),
    card: card,
  );
}

/// What can be done with [item]. [visitOnly] leaves out what is about the
/// patient rather than the visit.
void showApptMenu(
  BuildContext context,
  WidgetRef ref,
  ApptItem item, {
  bool today = true,
  bool visitOnly = false,
}) {
  final p = item.patient;
  showMobileActionSheet(
    context,
    title: item.name,
    subtitle:
        '${DashFormat.time(item.start)} · ${DashFormat.minutes(item.durationMinutes)}'
        '${item.detailLine == null ? '' : ' · ${item.detailLine}'}',
    leading: MobileAvatar(name: item.name, size: 34, patientId: p?.id),
    actions: [
      MobileSheetAction(
        label: 'Visit details',
        icon: CruIcons.fileText,
        onTap: () => ApptActions.openVisit(context, item),
      ),
      ?urgentAction(context, ref, name: item.name, item: item),
      MobileSheetAction(
        label: 'Change stage',
        icon: CruIcons.queue,
        onTap: () => _showStageSheet(
          context,
          ref,
          name: item.name,
          visit: item.visit,
          entry: today ? _entryOf(ref, item) : null,
        ),
      ),
      if (!visitOnly && p != null)
        MobileSheetAction(
          label: 'Open patient',
          icon: CruIcons.user,
          onTap: () => openMobilePatient(context, p),
        ),
      if (!visitOnly && p != null && p.phone.trim().isNotEmpty) ...[
        MobileSheetAction(
          label: 'Call',
          icon: CruIcons.phone,
          onTap: () => PatientActions.call(context, p),
        ),
        MobileSheetAction(
          label: 'WhatsApp',
          icon: CruIcons.whatsapp,
          onTap: () => PatientActions.whatsApp(context, p),
        ),
      ],
      if (ApptActions.canReschedule(item))
        MobileSheetAction(
          label: 'Reschedule',
          icon: CruIcons.clock,
          onTap: () => ApptActions.reschedule(context, ref, item),
        ),
      if (ApptActions.canCancel(item))
        MobileSheetAction(
          label: 'Cancel appointment',
          icon: CruIcons.close,
          destructive: true,
          onTap: () => ApptActions.cancel(context, ref, item),
        ),
    ],
  );
}

/// One visit. Today's rows can be swiped right to take the next step.
class _ApptRow extends ConsumerWidget {
  const _ApptRow({
    required this.item,
    required this.time,
    required this.today,
    required this.first,
    required this.last,
    this.move,
    this.leave,
    this.next = false,
  });

  final bool next;
  final ApptItem item;

  /// Shown instead of the visit's own start until a change to it has played.
  final DateTime time;
  final _RowMove? move;
  final _RowLeave? leave;
  final bool today;
  final bool first;
  final bool last;

  String get _card => 'schedule:${item.id}';

  /// The next step for this row, if a swipe can take it.
  MobileSwipeAction? _swipe(BuildContext context, WidgetRef ref) {
    if (!today) return null;
    final first = item.firstName;
    switch (item.status) {
      case ApptStatus.booked:
        return MobileSwipeAction(
          label: item.isHomeVisit ? 'Arrived' : 'Check in',
          icon: CruIcons.userCheck,
          tone: MobileTone.amber,
          onCommit: () {
            final repo = ref.read(queueRepositoryProvider);
            return mobileQueueAction(
              context,
              repo,
              () => repo.moveVisitToStage(item.visit, VisitStage.waiting),
              item.isHomeVisit ? 'Arrived at $first.' : '$first is checked in.',
              visitIds: [item.id],
            );
          },
        );
      case ApptStatus.waiting:
        final concurrent = ref.read(isPhysiotherapyProvider);
        final up = ref.read(dashboardDataProvider).upNext;
        final entry = _entryOf(ref, item);
        if (up == null ||
            entry == null ||
            up.entryId != entry.id ||
            !up.isNextInCallOrder ||
            (up.servingName != null && !concurrent)) {
          return null;
        }
        return MobileSwipeAction(
          label: 'Call in',
          icon: CruIcons.play,
          tone: MobileTone.blue,
          onCommit: () {
            final repo = ref.read(queueRepositoryProvider);
            return mobileQueueAction(
              context,
              repo,
              () => repo.callAndStart(
                entryId: entry.id,
                allowConcurrent: concurrent,
              ),
              'Started with $first.',
              entryIds: [entry.id],
            );
          },
        );
      case ApptStatus.inConsultation:
        final entry = _entryOf(ref, item);
        if (entry == null) return null;
        return MobileSwipeAction(
          label: 'Done',
          icon: CruIcons.check,
          tone: MobileTone.green,
          onCommit: () {
            final repo = ref.read(queueRepositoryProvider);
            return mobileQueueAction(
              context,
              repo,
              () => repo.complete(entry.id),
              '$first is done.',
              entryIds: [entry.id],
            );
          },
        );
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (dot, status) = switch (item.status) {
      ApptStatus.inConsultation => (CruDotKind.now, _Status.withYou),
      ApptStatus.waiting => (
        CruDotKind.waiting,
        item.isHomeVisit ? _Status.arrived : _Status.waiting,
      ),
      ApptStatus.done => (CruDotKind.done, _Status.done),
      ApptStatus.missed => (CruDotKind.inactive, _Status.missed),
      ApptStatus.booked => (
        CruDotKind.booked,
        item.onTheWay
            ? _Status.onTheWay
            : item.late
            ? _Status.late
            : _Status.booked,
      ),
    };
    return _TimelineTile(
      time: time,
      move: move,
      leave: leave,
      dot: dot,
      next: next && item.status == ApptStatus.booked,
      title: item.name,
      status: item.isHomeVisit
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.status != ApptStatus.booked || item.onTheWay) ...[
                  const _StatusMark(_Status.homeVisit),
                  const SizedBox(width: CruSpace.s6),
                ],
                _StatusMark(
                  item.status == ApptStatus.booked && !item.onTheWay
                      ? _Status.homeVisit
                      : status,
                  waitMinutes: item.waitMinutes,
                ),
              ],
            )
          : _StatusMark(status, waitMinutes: item.waitMinutes),
      struck: item.status == ApptStatus.missed,
      map: item.isHomeVisit ? visitPlaceOf(item.visit) : null,
      more: _ApptMore(
        item: item,
        onOpen: () =>
            openApptSession(context, ref, item, card: _card, today: today),
      ),
      growId: _card,
      // Only a first visit is tagged; everyone else carries nothing.
      badge: item.isNewPatient ? const _NewPatientTag() : null,
      detail: [
        if (item.tokenNumber != null) 'Token ${item.tokenNumber}',
        if (item.durationMinutes > 0) DashFormat.minutes(item.durationMinutes),
        if (item.isHomeVisit) 'Home visit',
        ?item.reason,
        if (item.isHomeVisit) ?visitAddressText(item.visit),
      ].join(' · ').nullIfEmpty,
      first: first,
      last: last,
      swipe: _swipe(context, ref),
      onTap: () => ApptActions.openVisit(context, item),
      onMore: () => showApptMenu(context, ref, item, today: today),
    );
  }
}

/// What opens under a visit row when tapped: the time, the reason, the
/// phone, each on one line behind a small icon, and the way into the visit
/// (with a call button beside it when there is a number).
class _ApptMore extends StatelessWidget {
  const _ApptMore({required this.item, required this.onOpen});

  final ApptItem item;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final p = item.patient;
    final phone = p?.phone.trim() ?? '';
    final address = item.isHomeVisit ? visitAddressText(item.visit) : null;
    final lines = <(CruIconData, String)>[
      (
        CruIcons.clock,
        '${DashFormat.time(item.start)} – ${DashFormat.time(item.end)}',
      ),
      if (item.reason case final reason?) (CruIcons.fileText, reason),
      if (address != null) (CruIcons.home, address),
      if (phone.isNotEmpty) (CruIcons.phone, phone),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: CruIcon(
                      l.$1,
                      size: 14,
                      strokeWidth: 2,
                      color: c.label3,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  Expanded(
                    child: Text(
                      l.$2,
                      style: MobileType.caption.tabular.tint(c.label),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: CruSpace.s4),
          Row(
            children: [
              Expanded(
                child: CruCapsuleButton(
                  label: 'Open visit',
                  height: 34,
                  kind: CruCapsuleKind.tinted,
                  onPressed: onOpen,
                ),
              ),
              if (p != null && phone.isNotEmpty) ...[
                const SizedBox(width: CruSpace.s8),
                CruCapsuleButton(
                  label: 'Call',
                  icon: CruIcons.phone,
                  height: 34,
                  onPressed: () => PatientActions.call(context, p),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// The tag on a patient's first visit with this doctor.
class _NewPatientTag extends StatelessWidget {
  const _NewPatientTag();

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = mobileTone(context.cru, MobileTone.sky);
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s6),
      alignment: Alignment.center,
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Text('New patient', style: MobileType.tag.tint(fg)),
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

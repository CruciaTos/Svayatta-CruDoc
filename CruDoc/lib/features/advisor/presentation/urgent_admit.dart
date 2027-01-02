import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/data/delay_messages.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Urgent means "next in line". A just checked-in urgent [entry] is admitted
/// only when the doctor has nobody inside; someone inside is never taken
/// over. Booked patients not yet here slide back by the urgent patient's
/// time. Up to [kQuietDelayMinutes] nobody is messaged about it; beyond
/// that the server tells them, or a sheet comes up to choose who to tell
/// (see delay_messages.dart).
Future<void> admitUrgent(BuildContext root, QueueEntry entry) async {
  final container = ProviderScope.containerOf(root, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(root);
  void say(String text) => messenger?.showIsland(SnackBar(content: Text(text)));

  var admitted = false;
  try {
    admitted = await _admitIfFree(container, entry);
  } catch (e) {
    debugPrint('urgent admit failed: $e');
    final why = e is QueueException ? e.message : 'Try calling them in again.';
    say('Token #${entry.tokenNumber} issued, but not admitted. $why');
  }
  if (!root.mounted) return;
  await _slideOthers(
    root,
    container,
    entry,
    admitted: admitted,
    done: admitted
        ? 'Urgent patient admitted.'
        : 'Urgent patient is next.',
  );
}

/// Urgent for someone booked or already in line: the [visits] of one
/// appointment, or a walk-in's token ([entryId]). Their appointment moves to
/// now, they are marked as here, and they are admitted if their doctor is
/// free, else next in line. One Undo takes all of that back.
Future<void> urgentNow(
  BuildContext root, {
  required String name,
  List<Visit> visits = const [],
  String? entryId,
}) async {
  final container = ProviderScope.containerOf(root, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(root);
  void say(String text) => messenger?.showIsland(SnackBar(content: Text(text)));

  final repo = container.read(queueRepositoryProvider);
  final QueueEntry entry;
  final bool admitted;
  final RowUndo? undo;
  try {
    final ((QueueEntry, bool) done, RowUndo? undone) = await repo.undoable(
      () async {
        final token = await repo.makeUrgent(visits: visits, entryId: entryId);
        var inside = false;
        try {
          inside = await _admitIfFree(container, token);
        } catch (e) {
          // Still urgent and next: they can be called in from the card.
          debugPrint('urgent admit failed: $e');
        }
        return (token, inside);
      },
      entryIds: [?entryId],
      visitIds: [for (final v in visits) v.id],
    );
    (entry, admitted) = done;
    undo = undone;
    AppNotices.undo(
      admitted ? 'Started with $name.' : '$name is next in line.',
      undo?.apply,
      messenger: messenger,
    );
  } catch (e, st) {
    debugPrint('urgent failed: $e\n$st');
    say(switch (e) {
      QueueException(:final message) => message,
      VisitException(:final message) => message,
      _ => "Couldn't make $name urgent. Try again.",
    });
    return;
  }
  if (!root.mounted) return;
  await _slideOthers(
    root,
    container,
    entry,
    admitted: admitted,
    done: admitted ? 'Started with $name.' : '$name is next in line.',
    booked: visits.isNotEmpty,
    first: undo,
    quiet: true,
  );
}

/// Takes [entry] in when their doctor has nobody inside. Another doctor's
/// patient inside is no reason to hold them back.
Future<bool> _admitIfFree(ProviderContainer container, QueueEntry entry) async {
  final repo = container.read(queueRepositoryProvider);
  final doctor = advisorDoctorUid(entry.attendingDoctorUid);
  final busy = (await repo.getTodaysQueue()).any(
    (q) =>
        q.id != entry.id &&
        q.isActiveServing &&
        advisorDoctorUid(q.attendingDoctorUid) == doctor,
  );
  if (busy) return false;
  await repo.callAndStart(entryId: entry.id, allowConcurrent: true);
  return true;
}

/// One visit moved for an urgent patient, and how to take that back.
typedef UrgentMove = ({AdviceRow row, RowUndo? undo});

/// Booked patients not here yet slide back by the urgent patient's time. A
/// short wait is only mentioned, with Undo. In a longer one the server tells
/// the patient; a sheet lists whoever it can't reach, or everyone when the
/// clinic sends these by hand. [done] says what happened to the urgent patient
/// and [first] takes that back, so one Undo covers both.
Future<void> _slideOthers(
  BuildContext root,
  ProviderContainer container,
  QueueEntry entry, {
  required bool admitted,
  required String done,
  bool booked = false,
  RowUndo? first,
  bool quiet = false,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(root);
  void say(String text) => messenger?.showIsland(SnackBar(content: Text(text)));
  final doctor = advisorDoctorUid(entry.attendingDoctorUid);

  final snapshot = await _snapshotWith(
    container,
    entry,
    admitted: admitted,
    booked: booked,
  );
  if (snapshot == null) {
    say('$done Appointment times were not changed.');
    return;
  }
  final shift = urgentShift(snapshot, doctorUid: doctor, entryId: entry.id);
  final canMove = container.read(clinicCanProvider(ClinicPermission.schedule));

  bool long(AdviceRow r) => (r.minutes ?? kQuietDelayMinutes + 1) >
      kQuietDelayMinutes;
  final told = canMove && shift.moves.any(long)
      ? await _toldByServer(container, shift.moves.where(long))
      : const <String>{};

  final moved = <UrgentMove>[];
  var failed = 0;
  if (canMove) {
    final visits = container.read(visitRepositoryProvider);
    final queue = container.read(queueRepositoryProvider);
    for (final row in shift.moves) {
      try {
        final (_, undo) = await queue.undoable(
          () => visits.rescheduleVisit(
            row.visitId!,
            newStart: row.moveTo!,
            acknowledgeOverlap: true,
            quiet: !told.contains(row.visitId),
            tell: told.contains(row.visitId),
          ),
          visitIds: [row.visitId!],
        );
        moved.add((row: row, undo: undo));
      } catch (e) {
        debugPrint('urgent shift failed: $e');
        failed++;
      }
    }
  }

  final note = failed > 0
      ? "$failed ${failed == 1 ? 'time' : 'times'} couldn't be changed."
      : !canMove && shift.moves.isNotEmpty
      ? 'You can\'t change appointment times.'
      : null;
  final sent = moved.where((m) => told.contains(m.row.visitId)).length;
  bool byHand(AdviceRow r) => long(r) && !told.contains(r.visitId);
  // Someone already here hears it at the desk; they are listed only when the
  // sheet comes up anyway.
  final homes = {
    for (final v in snapshot.visits)
      if (v.visitType == VisitType.home) v.id,
  };
  final waiting = shift.waiting.where(long).toList();
  final needsSheet =
      moved.any((m) => byHand(m.row)) ||
      waiting.any(
        (r) => sent == 0 || r.minutes == null || homes.contains(r.visitId),
      );
  if (root.mounted && needsSheet) {
    await showAdvisorPanel(
      root,
      UrgentShiftPanel(
        title: done.substring(0, done.length - 1),
        moved: [
          for (final m in moved)
            if (byHand(m.row)) m,
        ],
        told: [
          for (final m in moved)
            if (told.contains(m.row.visitId)) m,
        ],
        short: [
          for (final m in moved)
            if (!long(m.row)) m,
        ],
        waiting: waiting,
        note: note,
      ),
    );
    return;
  }
  if (moved.isNotEmpty) {
    final most = moved.map((m) => m.row.minutes!).reduce(math.max);
    final n = moved.length;
    AppNotices.undo(
      '$done $n moved back, up to $most min.'
      '${sent == 0 ? '' : ' ${sent == n ? 'They' : '$sent of them'} will be messaged.'}'
      '${note == null ? '' : ' $note'}',
      moved.any((m) => m.undo == null)
          ? null
          : () async {
              // One changed since stays as it is; the rest still go back.
              Object? failure;
              for (final u in [
                for (final m in moved.reversed) m.undo!,
                ?first,
              ]) {
                try {
                  await u.apply();
                } catch (e) {
                  failure = e;
                }
              }
              if (failure != null) throw failure;
            },
      messenger: messenger,
    );
    return;
  }
  if (!quiet || note != null) {
    say('$done ${note ?? 'No one else is affected.'}');
  }
}

/// Which of [rows] the server will message: none when the clinic sends these
/// by hand, else everyone it has a way to reach.
Future<Set<String>> _toldByServer(
  ProviderContainer container,
  Iterable<AdviceRow> rows,
) async {
  final patients = container.listen(patientsStreamProvider, (_, _) {});
  final byHand = container.listen(delayMessagesByHandProvider, (_, _) {});
  final channels = container.listen(sendChannelsProvider, (_, _) {});
  try {
    const wait = Duration(seconds: 4);
    final hand = await container
        .read(delayMessagesByHandProvider.future)
        .timeout(wait);
    if (hand) return const {};
    final can = await container.read(sendChannelsProvider.future).timeout(wait);
    final byId = {
      for (final p
          in await container.read(patientsStreamProvider.future).timeout(wait))
        p.id: p,
    };
    // The server leaves out a visit that is about to start.
    final soonest = DateTime.now().add(const Duration(minutes: 12));
    return {
      for (final r in rows)
        if (r.moveTo!.isAfter(soonest) && canReach(can, byId[r.patientId]))
          r.visitId!,
    };
  } catch (e) {
    // Not known: the doctor is asked instead.
    debugPrint('delay messages: $e');
    return const {};
  } finally {
    patients.close();
    byHand.close();
    channels.close();
  }
}

/// The snapshot once its streams show the urgent token (admitted, if it was)
/// and, when [booked], their visit moved to now. Null when that does not
/// arrive in time.
Future<AdvisorSnapshot?> _snapshotWith(
  ProviderContainer container,
  QueueEntry entry, {
  required bool admitted,
  required bool booked,
}) async {
  final found = Completer<AdvisorSnapshot?>();
  final sub = container.listen(advisorSnapshotProvider, (_, next) {
    if (next == null || found.isCompleted) return;
    final there = next.queue.any(
      (q) =>
          q.id == entry.id &&
          (!admitted || q.status == QueueStatus.inConsultation),
    );
    final now = DateTime.now();
    final moved =
        !booked ||
        next.visits.any(
          (v) => v.id == entry.linkedVisitId && !v.scheduledStart.isAfter(now),
        );
    if (there && moved) found.complete(next);
  }, fireImmediately: true);
  final timeout = Timer(const Duration(seconds: 5), () {
    if (!found.isCompleted) found.complete(null);
  });
  try {
    return await found.future;
  } finally {
    timeout.cancel();
    sub.close();
  }
}

/// Who will be seen much later than they were told, after an urgent patient.
/// Everyone is ticked; WhatsApp opens for each in turn with the message
/// written, and the doctor presses send there.
class UrgentShiftPanel extends ConsumerStatefulWidget {
  const UrgentShiftPanel({
    super.key,
    required this.title,
    required this.moved,
    required this.waiting,
    this.short = const [],
    this.told = const [],
    this.note,
  });

  final String title;

  /// Already applied.
  final List<UrgentMove> moved;

  /// Also moved, too little to be worth a message.
  final List<UrgentMove> short;

  /// Also moved, and the server messages them.
  final List<UrgentMove> told;
  final List<AdviceRow> waiting;
  final String? note;

  @override
  ConsumerState<UrgentShiftPanel> createState() => _UrgentShiftPanelState();
}

class _UrgentShiftPanelState extends ConsumerState<UrgentShiftPanel> {
  late final List<AdviceRow> _rows = [
    for (final m in widget.moved) m.row,
    ...widget.waiting,
  ];

  /// By visit: who to message, and whose WhatsApp has been opened.
  late final Set<String> _ticked = {for (final r in _rows) r.visitId!};
  final Set<String> _opened = {};

  /// Moves still in place that can be taken back.
  late final Set<String> _undoable = {
    for (final m in [...widget.moved, ...widget.short, ...widget.told])
      if (m.undo != null) m.row.visitId!,
  };
  final Set<String> _undone = {};
  bool _busy = false;
  String? _error;

  Patient? _patient(AdviceRow row) {
    for (final p in ref.read(patientsStreamProvider).value ?? const []) {
      if (p.id == row.patientId) return p;
    }
    return null;
  }

  bool _hasPhone(AdviceRow row) =>
      WhatsAppTemplateService.buildDirectWhatsAppUrl(
        rawPhone: _patient(row)?.phone ?? '',
        message: '',
      ) !=
      null;

  bool _canTell(AdviceRow row) =>
      !_undone.contains(row.visitId) && _hasPhone(row);

  /// Ticked and not opened yet, in the order shown.
  List<AdviceRow> get _toTell => [
    for (final r in _rows)
      if (_ticked.contains(r.visitId) &&
          !_opened.contains(r.visitId) &&
          _canTell(r))
        r,
  ];

  /// Someone already messaged keeps the time they were told.
  Set<String> get _canUndo => _undoable.difference(_opened);

  Future<void> _undo() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ids = _canUndo;
    for (final m in [
      ...widget.told,
      ...widget.short,
      ...widget.moved,
    ].reversed) {
      final id = m.row.visitId!;
      if (!ids.contains(id)) continue;
      try {
        await m.undo!.apply();
        _undoable.remove(id);
        _undone.add(id);
      } catch (e) {
        debugPrint('urgent undo failed: $e');
        _error = "Couldn't undo every time. Change the rest in Schedule.";
      }
      if (!mounted) return;
    }
    setState(() => _busy = false);
  }

  Future<void> _tellNext() async {
    final row = _toTell.first;
    setState(() {
      _busy = true;
      _error = null;
    });
    final opened = await PatientActions.whatsApp(
      context,
      _patient(row)!,
      message: row.message,
    );
    if (opened && row.moveTo != null) {
      try {
        await ref.read(visitRepositoryProvider).markPatientTold(row.visitId!);
      } catch (e) {
        debugPrint('mark told failed: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (opened) {
        _opened.add(row.visitId!);
      } else {
        _error = "Couldn't open WhatsApp.";
      }
    });
  }

  String _line(AdviceRow row) => _undone.contains(row.visitId)
      ? 'Time restored'
      : _opened.contains(row.visitId)
      ? '${row.subtitle} · WhatsApp opened'
      : !_hasPhone(row)
      ? '${row.subtitle} · No WhatsApp number'
      : row.subtitle;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Keeps the lookup for sending alive while open.
    ref.watch(patientsStreamProvider);
    final left = _toTell;
    int still(List<UrgentMove> moves) =>
        moves.where((m) => !_undone.contains(m.row.visitId)).length;
    final short = still(widget.short), told = still(widget.told);
    final notes = [
      if (told > 0) '$told more will be messaged automatically.',
      if (short > 0)
        '$short more moved by $kQuietDelayMinutes min or less, '
            'no message needed.',
      ?widget.note,
    ];
    return Padding(
      padding: const EdgeInsets.all(CruSpace.s20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: CruType.title2.tint(c.label)),
          const SizedBox(height: CruSpace.s4),
          Text(
            'Over $kQuietDelayMinutes min late. Who should know?',
            style: CruType.subhead.tabular.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s8),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _rows.length,
              separatorBuilder: (_, _) => const CruSeparator(),
              itemBuilder: (context, i) {
                final row = _rows[i];
                final id = row.visitId!;
                final can = _canTell(row) && !_opened.contains(id);
                void toggle() => setState(
                  () => _ticked.contains(id)
                      ? _ticked.remove(id)
                      : _ticked.add(id),
                );
                return MergeSemantics(
                  child: InkWell(
                    onTap: can && !_busy ? toggle : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: CruSpace.s8,
                      ),
                      child: Row(
                        children: [
                          Checkbox(
                            value:
                                _opened.contains(id) ||
                                (can && _ticked.contains(id)),
                            activeColor: c.accent,
                            onChanged: can && !_busy ? (_) => toggle() : null,
                          ),
                          const SizedBox(width: CruSpace.s4),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  row.title,
                                  style: CruType.callout.tint(c.label),
                                ),
                                const SizedBox(height: CruSpace.s2),
                                Text(
                                  _line(row),
                                  style: CruType.caption.tabular.tint(
                                    c.label2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          for (final text in notes) ...[
            const SizedBox(height: CruSpace.s8),
            Text(text, style: CruType.subhead.tabular.tint(c.label2)),
          ],
          if (_error case final text?) ...[
            const SizedBox(height: CruSpace.s8),
            Text(text, style: CruType.subhead.tint(c.amberText)),
          ],
          const SizedBox(height: CruSpace.s16),
          if (left.isNotEmpty) ...[
            CruButton(
              label: _opened.isEmpty
                  ? 'WhatsApp ${left.length} '
                        '${left.length == 1 ? 'patient' : 'patients'}'
                  : 'Next: ${left.first.title}',
              large: true,
              expand: true,
              onPressed: _busy ? null : _tellNext,
            ),
            const SizedBox(height: CruSpace.s8),
          ],
          Row(
            children: [
              if (_canUndo.isNotEmpty) ...[
                Expanded(
                  child: CruButton(
                    label: 'Undo times',
                    kind: CruButtonKind.inset,
                    large: true,
                    expand: true,
                    onPressed: _busy ? null : _undo,
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
              ],
              Expanded(
                child: CruButton(
                  label: left.isEmpty ? 'Done' : 'Close',
                  kind: left.isEmpty
                      ? CruButtonKind.primary
                      : CruButtonKind.inset,
                  large: true,
                  expand: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

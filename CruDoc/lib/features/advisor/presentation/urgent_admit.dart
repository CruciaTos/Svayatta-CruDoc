import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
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
/// time, and a sheet offers to tell people. No message goes without a tap.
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
  await _slideOthers(root, container, entry, admitted: admitted, say: say);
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
  try {
    final (done, undo) = await repo.undoable(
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
    say: say,
    // The Undo is on show: nothing to add when nobody is affected.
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

/// Booked patients not here yet slide back by the urgent patient's time, and
/// a sheet offers to tell people.
Future<void> _slideOthers(
  BuildContext root,
  ProviderContainer container,
  QueueEntry entry, {
  required bool admitted,
  required void Function(String text) say,
  bool quiet = false,
}) async {
  final doctor = advisorDoctorUid(entry.attendingDoctorUid);
  final title = admitted ? 'Urgent patient admitted' : 'Urgent patient is next';

  final snapshot = await _snapshotWith(container, entry.id, admitted);
  if (snapshot == null) {
    say('$title. Appointment times were not changed.');
    return;
  }
  final shift = urgentShift(snapshot, doctorUid: doctor, entryId: entry.id);
  final canMove = container.read(clinicCanProvider(ClinicPermission.schedule));

  // Kept before applying, for Undo.
  final oldStarts = {for (final v in snapshot.visits) v.id: v.scheduledStart};
  final moved = <({AdviceRow row, DateTime from})>[];
  var failed = 0;
  if (canMove) {
    final visits = container.read(visitRepositoryProvider);
    for (final row in shift.moves) {
      final from = oldStarts[row.visitId];
      final to = row.moveTo;
      if (from == null || to == null) continue;
      try {
        await visits.rescheduleVisit(
          row.visitId!,
          newStart: to,
          acknowledgeOverlap: true,
        );
        moved.add((row: row, from: from));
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
  if ((moved.isEmpty && shift.waiting.isEmpty) || !root.mounted) {
    if (!quiet || note != null) {
      say('$title. ${note ?? 'No one else is affected.'}');
    }
    return;
  }
  await showAdvisorPanel(
    root,
    UrgentShiftPanel(
      title: title,
      moved: moved,
      waiting: shift.waiting,
      note: note,
    ),
  );
}

/// The snapshot once the queue stream shows the urgent token (admitted, if
/// it was). Null when it does not arrive in time.
Future<AdvisorSnapshot?> _snapshotWith(
  ProviderContainer container,
  String entryId,
  bool admitted,
) async {
  final found = Completer<AdvisorSnapshot?>();
  final sub = container.listen(advisorSnapshotProvider, (_, next) {
    final there = next?.queue.any(
      (q) =>
          q.id == entryId &&
          (!admitted || q.status == QueueStatus.inConsultation),
    );
    if (there == true && !found.isCompleted) found.complete(next);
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

/// Who was shifted and who is waiting, after an urgent patient.
class UrgentShiftPanel extends ConsumerStatefulWidget {
  const UrgentShiftPanel({
    super.key,
    required this.title,
    required this.moved,
    required this.waiting,
    this.note,
  });

  final String title;

  /// Already applied; [from] is where each visit was.
  final List<({AdviceRow row, DateTime from})> moved;
  final List<AdviceRow> waiting;
  final String? note;

  @override
  ConsumerState<UrgentShiftPanel> createState() => _UrgentShiftPanelState();
}

class _UrgentShiftPanelState extends ConsumerState<UrgentShiftPanel> {
  /// Visits still at their new time.
  late final Set<String> _shifted = {
    for (final m in widget.moved) m.row.visitId!,
  };
  bool _busy = false;
  String? _error;

  Future<void> _undo() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final visits = ref.read(visitRepositoryProvider);
    for (final m in widget.moved) {
      final id = m.row.visitId!;
      if (!_shifted.contains(id)) continue;
      try {
        await visits.rescheduleVisit(
          id,
          newStart: m.from,
          acknowledgeOverlap: true,
        );
        _shifted.remove(id);
      } catch (e) {
        debugPrint('urgent undo failed: $e');
        _error = "Couldn't undo every time. Try again.";
      }
      if (!mounted) return;
    }
    setState(() => _busy = false);
  }

  Future<void> _send(AdviceRow row) async {
    for (final p in ref.read(patientsStreamProvider).value ?? const []) {
      if (p.id == row.patientId) {
        await PatientActions.whatsApp(context, p, message: row.message);
        return;
      }
    }
    setState(() => _error = "Couldn't find this patient.");
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Keeps the lookup for sending alive while open.
    ref.listen(patientsStreamProvider, (_, _) {});
    final rows = [
      for (final m in widget.moved) (row: m.row, moved: true),
      for (final row in widget.waiting) (row: row, moved: false),
    ];
    return Padding(
      padding: const EdgeInsets.all(CruSpace.s20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: CruType.title2.tint(c.label)),
          const SizedBox(height: CruSpace.s8),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: rows.length,
              separatorBuilder: (_, _) => const CruSeparator(),
              itemBuilder: (context, i) {
                final (:row, :moved) = rows[i];
                final undone = moved && !_shifted.contains(row.visitId);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
                  child: Row(
                    children: [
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
                              undone ? 'Time restored' : row.subtitle,
                              style: CruType.caption.tabular.tint(c.label2),
                            ),
                          ],
                        ),
                      ),
                      // The message would be wrong once undone.
                      if (!undone) ...[
                        const SizedBox(width: CruSpace.s12),
                        CruCapsuleButton(
                          label: 'Send WhatsApp',
                          onPressed: () => _send(row),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
          if (_error ?? widget.note case final String text) ...[
            const SizedBox(height: CruSpace.s8),
            Text(text, style: CruType.subhead.tabular.tint(c.amberText)),
          ],
          const SizedBox(height: CruSpace.s16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (_shifted.isNotEmpty) ...[
                CruButton(
                  label: _busy ? 'Undoing…' : 'Undo times',
                  kind: CruButtonKind.secondary,
                  onPressed: _busy ? null : _undo,
                ),
                const SizedBox(width: CruSpace.s10),
              ],
              CruButton(
                label: 'Done',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

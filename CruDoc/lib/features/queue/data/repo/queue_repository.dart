import 'dart:async';
import 'dart:developer' as developer;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/appointments/data/services/visits_local_service.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/domain/call_order.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';
import 'package:doctor_management_app/features/queue/data/services/queue_local_service.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// Clean API the presentation layer talks to for anything walk-in-queue
/// related.
///
/// Reads and writes go through SQLite; writes are marked pending
/// locally and the sync engine is triggered in the background — same
/// shape as `VisitRepository`. This is also where every queue business
/// rule lives: exactly-one-of-patient-or-walk-in on check-in, atomic
/// daily token numbering, and the waiting -> called -> inConsultation ->
/// completed state machine (with skip/requeue/cancel side paths).
class QueueRepository {
  QueueRepository({
    QueueLocalService? localService,
    FirestoreSyncService? syncService,
    PatientRepository? patientRepository,
    VisitLocalService? visitLocalService,
    VisitRepository? visitRepository,
  }) : _localService = localService ?? QueueLocalService(),
       _syncService = syncService ?? FirestoreSyncService.instance,
       _patientRepository = patientRepository ?? PatientRepository(),
       _visitLocalService = visitLocalService ?? VisitLocalService(),
       _visitRepositoryOverride = visitRepository;

  final QueueLocalService _localService;
  final FirestoreSyncService _syncService;
  final PatientRepository _patientRepository;
  final VisitLocalService _visitLocalService;
  final VisitRepository? _visitRepositoryOverride;
  VisitRepository? _visitRepositoryLazy;

  /// Built on first use, so a queue that never completes a booked visit
  /// never builds the billing repositories.
  VisitRepository get _visitRepository =>
      _visitRepositoryOverride ?? (_visitRepositoryLazy ??= VisitRepository());

  static final StreamController<QueueEntry> _consultationStarts =
      StreamController<QueueEntry>.broadcast();

  /// Consultations started on this device, as they start — never ones
  /// started elsewhere and synced in. The AI scribe listens to this to open
  /// as soon as the doctor begins seeing a patient.
  static Stream<QueueEntry> get consultationStarts =>
      _consultationStarts.stream;

  static final StreamController<String> _consultationUndone =
      StreamController<String>.broadcast();

  /// Token ids whose consultation start was just undone: the scribe it
  /// opened closes again.
  static Stream<String> get consultationUndone => _consultationUndone.stream;

  /// Runs [action] and returns its result with how to take it back exactly:
  /// the tokens, the visits behind them, and any payment finishing them
  /// recorded. The undo is null on the web, or when nothing changed.
  ///
  /// [entryIds] and [visitIds] name what the action is about (a token the
  /// action returns counts too). People sharing a token come along.
  /// [deletes]: the visits are deleted, so their cloud copy is kept until
  /// the time to undo has passed.
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async {
    if (kIsWeb) return (await action(), null);
    final entries = {...entryIds};
    final visits = {...visitIds};
    final since = DateTime.now();

    Future<RowSnapshot?> read() async {
      try {
        return await _undoSnapshot(entries, visits, since);
      } catch (e) {
        // Only the Undo button is lost, never the action.
        debugPrint('Undo not available: $e');
        return null;
      }
    }

    final before = await read();
    void each(void Function(String table, String id) f) {
      if (!deletes) return;
      for (final id in visitIds) {
        f('visits', id);
      }
    }

    each(FirestoreSyncService.holdDelete);
    final T result;
    try {
      result = await action();
    } catch (_) {
      each(FirestoreSyncService.releaseDelete);
      rethrow;
    }
    if (result is QueueEntry) entries.add(result.id);
    final after = before == null ? null : await read();
    if (before == null || after == null) return (result, null);

    // Widen to everyone on the same tokens, and to the visits behind them.
    final tokens = after['walk_in_queue']!.values;
    final groups = <String>{};
    for (var grew = true; grew;) {
      final size = entries.length + visits.length + groups.length;
      for (final t in tokens) {
        final visit = t['linkedVisitId'] as String? ?? '';
        if (!entries.contains(t['id']) &&
            !visits.contains(visit) &&
            !groups.contains(t['groupId'])) {
          continue;
        }
        entries.add(t['id']! as String);
        if (visit.isNotEmpty) visits.add(visit);
        for (final row in [t, before['walk_in_queue']![t['id']]]) {
          final group = row?['groupId'] as String? ?? '';
          if (group.isNotEmpty) groups.add(group);
        }
      }
      grew = entries.length + visits.length + groups.length > size;
    }
    return (
      result,
      RowUndo.between(
        before,
        after,
        since: since,
        mine: (table, row) => switch (table) {
          'walk_in_queue' => entries.contains(row['id']),
          'visits' => visits.contains(row['id']),
          _ => visits.contains(row['visitId']),
        },
        onApplied: (undo) => undo
            .leaving(
              'walk_in_queue',
              'status',
              QueueStatus.inConsultation.value,
            )
            .forEach(_consultationUndone.add),
      ),
    );
  }

  /// Every row an action on [day]'s queue may touch, the deleted included.
  Future<RowSnapshot> _undoSnapshot(
    Set<String> entries,
    Set<String> visits,
    DateTime day,
  ) async {
    String marks(Iterable<Object?> list) => List.filled(list.length, '?').join(',');
    final tokens = await RowUndo.snapshot({
      'walk_in_queue': (
        'doctorId = ? AND (queueDate = ? OR id IN (${marks(entries)}) '
            'OR linkedVisitId IN (${marks(visits)}))',
        [_currentDoctorId, queueDateKeyFor(day), ...entries, ...visits],
      ),
    });
    final ids = {
      ...visits,
      for (final t in tokens['walk_in_queue']!.values)
        if ((t['linkedVisitId'] as String? ?? '').isNotEmpty)
          t['linkedVisitId']! as String,
    }.toList();
    return {
      ...tokens,
      ...await RowUndo.snapshot({
        'visits': ('id IN (${marks(ids)})', ids),
        'revenue_entries': ('visitId IN (${marks(ids)})', ids),
        'pending_payments': ('visitId IN (${marks(ids)})', ids),
      }),
    };
  }

  /// The signed-in doctor's UID — see PatientRepository for why this
  /// matters and what it guards against.
  String get _currentDoctorId {
    final uid = ClinicSession.instance.tenantId;
    if (uid == null || uid.isEmpty) {
      throw StateError('No signed-in doctor — cannot access queue data.');
    }
    return uid;
  }

  /// Checks a patient into today's walk-in queue and assigns the next
  /// token number for today, atomically.
  ///
  /// A patient booked for today, or already in line, keeps the token they
  /// have and is marked as here, so nobody is ever in line twice. Asked for
  /// a different doctor than the booking's ([attendingDoctorUid]), it is a
  /// separate visit and gets its own token.
  ///
  /// Pass exactly one of [patientId] (an existing, registered patient)
  /// or [walkInName] (captured on the spot for someone not yet
  /// registered) — never both, never neither.
  ///
  /// Throws:
  /// - [QueueValidationException] if that exactly-one rule is violated.
  /// - [QueuePatientArchivedException] if [patientId] resolves to an
  ///   archived patient.
  ///
  /// The archived-patient check is best-effort: a lookup failure (e.g.
  /// offline) never blocks the check-in, only a *confirmed* archived
  /// patient does — the same "never let a side read block the write"
  /// lesson `VisitRepository.createVisit` already learned the hard way
  /// (see its TEMPORARY note about `_checkPatient`).
  Future<QueueEntry> checkIn({
    String? patientId,
    String? walkInName,
    String? walkInPhone,
    String? reason,
    QueuePriority priority = QueuePriority.normal,
    String? attendingDoctorUid,
    String? createdByUid,
  }) async {
    final trimmedPatientId = patientId?.trim() ?? '';
    final trimmedWalkInName = walkInName?.trim() ?? '';
    final hasPatient = trimmedPatientId.isNotEmpty;
    final hasWalkIn = trimmedWalkInName.isNotEmpty;

    if (hasPatient == hasWalkIn) {
      throw const QueueValidationException(
        'Check in either an existing patient or a walk-in name — '
        'not both, and not neither.',
      );
    }

    if (hasPatient) {
      try {
        final patient = await _patientRepository.getPatient(trimmedPatientId);
        if (patient != null && patient.isArchived) {
          throw QueuePatientArchivedException(trimmedPatientId);
        }
      } on QueuePatientArchivedException {
        rethrow;
      } catch (_) {
        // Lookup failed (offline, a Web/Firestore hiccup, etc.) —
        // proceed. The token is still useful even if the patient link
        // can't be verified right now.
      }
    }

    final trimmedPhone = walkInPhone?.trim() ?? '';
    final trimmedReason = reason?.trim() ?? '';
    final now = DateTime.now();
    final currentAuthUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final isDoctor = ClinicSession.instance.access?.kind == MemberKind.doctor;
    final attending =
        (attendingDoctorUid != null && attendingDoctorUid.trim().isNotEmpty)
        ? attendingDoctorUid.trim()
        : (isDoctor ? currentAuthUid : '');
    final creator = (createdByUid != null && createdByUid.trim().isNotEmpty)
        ? createdByUid.trim()
        : currentAuthUid;

    if (hasPatient) {
      final own = await _tokenOfToday(trimmedPatientId, attendingDoctorUid);
      if (own != null) {
        await _localService.updateEntry(own.id, {
          'updatedAt': now,
          if (priority == QueuePriority.urgent) 'priority': priority.value,
          if (trimmedReason.isNotEmpty) 'reason': trimmedReason,
        });
        // Marked "not here yet" earlier: back in line.
        if (own.status == QueueStatus.skipped) await requeue(own.id);
        if (own.status == QueueStatus.waiting) await markArrived(own.id);
        unawaited(_syncService.triggerPostWriteSync());
        return _requireEntry(own.id);
      }
    }

    final draft = QueueEntry(
      id: const Uuid().v4(),
      doctorId: _currentDoctorId,
      patientId: hasPatient ? trimmedPatientId : null,
      walkInName: hasPatient ? null : trimmedWalkInName,
      walkInPhone: trimmedPhone.isEmpty ? null : trimmedPhone,
      tokenNumber: 0, // assigned atomically by QueueLocalService.checkIn
      queueDate: queueDateKeyFor(now),
      status: QueueStatus.waiting,
      priority: priority,
      reason: trimmedReason.isEmpty ? null : trimmedReason,
      attendingDoctorUid: attending,
      createdByUid: creator,
      checkedInAt: now,
      arrivedAt: now,
      createdAt: now,
      updatedAt: now,
    );

    final created = await _localService.checkIn(draft);
    unawaited(_syncService.triggerPostWriteSync());
    return created;
  }

  /// The token [patientId] already has a right to today: one still open, or
  /// the one of a booking for today (made now if it has none yet). Null when
  /// they are a walk-in, or were booked with another doctor than [doctorUid].
  Future<QueueEntry?> _tokenOfToday(String patientId, String? doctorUid) async {
    final tenant = _currentDoctorId;
    String doctor(String? uid) => (uid ?? '').isEmpty ? tenant : uid!;
    final asked = doctorUid?.trim() ?? '';
    bool same(String uid) => asked.isEmpty || doctor(uid) == doctor(asked);

    final today = await _localService.getTodaysQueue();
    for (final e in today) {
      if (e.patientId == patientId &&
          same(e.attendingDoctorUid) &&
          (e.status == QueueStatus.waiting || e.isActiveServing)) {
        return e;
      }
    }
    final todayKey = queueDateKeyFor(DateTime.now());
    for (final v in await _visitLocalService.getAllVisits()) {
      if (v.patientId == patientId &&
          v.visitType == VisitType.clinic &&
          v.status == VisitStatus.scheduled &&
          same(v.attendingDoctorUid) &&
          queueDateKeyFor(v.scheduledStart) == todayKey) {
        final token = await checkInVisit(v);
        // Finished or cancelled at the desk: this is a new visit.
        if (token.status == QueueStatus.waiting ||
            token.status == QueueStatus.skipped) {
          return token;
        }
      }
    }
    return null;
  }

  /// What being here adds to a token not checked in yet: the wait starts now.
  /// Nothing for one already here.
  static Map<String, dynamic> _arrival(QueueEntry e, DateTime now) =>
      !e.isPrebooked || e.arrivedAt != null
      ? const {}
      : {
          'arrivedAt': now,
          // A token of another day keeps its place in that day's list.
          if (e.queueDate == queueDateKeyFor(now)) 'checkedInAt': now,
        };

  /// Calls the next waiting token — the first of [callOrder], the same one
  /// the Up next card shows: urgent first, then the lowest
  /// [QueueEntry.tokenNumber], and only tokens that have arrived.
  /// Marks it [QueueStatus.called] and stamps [QueueEntry.calledAt].
  ///
  /// Throws [QueueAlreadyServingException] if another token is already
  /// [QueueStatus.called] or [QueueStatus.inConsultation] — resolve
  /// that one first via [complete], [skip], [cancel] or [releaseCalled].
  /// Throws [QueueEmptyException] if nobody is waiting.
  Future<QueueEntry> callNext({bool allowConcurrent = false}) async {
    final next = await _nextToCall(allowConcurrent: allowConcurrent);
    final calledAt = DateTime.now();
    await _updateStatus(
      next,
      QueueStatus.called,
      extra: {'calledAt': calledAt},
    );
    unawaited(_syncService.triggerPostWriteSync());
    return next.copyWith(status: QueueStatus.called, calledAt: calledAt);
  }

  /// The token [callNext] would call, after the one-at-a-time check.
  Future<QueueEntry> _nextToCall({required bool allowConcurrent}) async {
    final today = await _localService.getTodaysQueue();

    // One patient at a time, unless the practice runs sessions in
    // parallel (physiotherapy).
    final active = today.where((e) => e.isActiveServing);
    if (active.isNotEmpty && !allowConcurrent) {
      throw QueueAlreadyServingException(active.first);
    }

    // Booked patients who have not been checked in aren't here and can't be
    // called.
    final waiting = callOrder(
      today,
      visitStatuses: await _visitStatusesOf(today),
    );
    if (waiting.isEmpty) {
      throw const QueueEmptyException();
    }
    return waiting.first;
  }

  /// The status of each booked visit behind [entries], so a token whose visit
  /// was finished, cancelled or missed is not called (the same input the Up
  /// next card gives [callOrder]).
  Future<Map<String, VisitStatus>> _visitStatusesOf(
    Iterable<QueueEntry> entries,
  ) async {
    final out = <String, VisitStatus>{};
    for (final e in entries) {
      final id = e.linkedVisitId;
      if (id == null || id.isEmpty || e.status != QueueStatus.waiting) continue;
      try {
        final v = await _visitLocalService.getVisit(id);
        if (v != null) out[id] = v.status;
      } catch (_) {
        // No visit to read: the token alone decides.
      }
    }
    return out;
  }

  /// Calls a waiting token and starts its consultation in one write, so a
  /// failure can never leave it called-but-not-started (which would block
  /// every later call). With no [entryId] it takes the next in call order,
  /// like [callNext]; with one, exactly that token (the Up next card passes
  /// the patient it shows).
  ///
  /// Throws [QueueAlreadyServingException], [QueueEmptyException] and
  /// [QueueInvalidTransitionException] like [callNext] / [callEntry].
  Future<QueueEntry> callAndStart({
    String? entryId,
    bool allowConcurrent = false,
    bool announce = true,
  }) async {
    final QueueEntry entry;
    if (entryId == null) {
      entry = await _nextToCall(allowConcurrent: allowConcurrent);
    } else {
      entry = await _requireEntry(entryId);
      if (entry.status != QueueStatus.waiting) {
        throw QueueInvalidTransitionException(entry, QueueStatus.inConsultation);
      }
      if (!allowConcurrent) {
        final today = await _localService.getTodaysQueue();
        final active = today.where(
          (e) => e.isActiveServing && e.id != entryId,
        );
        if (active.isNotEmpty) {
          throw QueueAlreadyServingException(active.first);
        }
      }
    }
    final now = DateTime.now();
    await _updateStatus(
      entry,
      QueueStatus.inConsultation,
      extra: {
        'calledAt': now,
        'consultationStartedAt': now,
      },
    );
    final seen = await _ensureWalkInVisits(entry, now);
    unawaited(_syncService.triggerPostWriteSync());
    final started = seen.copyWith(
      status: QueueStatus.inConsultation,
      calledAt: now,
      consultationStartedAt: now,
    );
    if (announce) _consultationStarts.add(started);
    return started;
  }

  /// Puts a [QueueStatus.called] token back to [QueueStatus.waiting] —
  /// called by mistake, or the consultation never started. It keeps its
  /// token number and check-in time, so it returns to its place in line;
  /// only [QueueEntry.calledAt] is cleared.
  ///
  /// Throws [QueueInvalidTransitionException] if [entryId] isn't
  /// currently [QueueStatus.called].
  Future<void> releaseCalled(String entryId) async {
    final entry = await _requireEntry(entryId);
    if (entry.status != QueueStatus.called) {
      throw QueueInvalidTransitionException(entry, QueueStatus.waiting);
    }
    await _updateStatus(entry, QueueStatus.waiting, extra: {'calledAt': null});
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Calls one particular waiting token, out of call order — the doctor
  /// asked for this patient by name. A booked patient not checked in yet
  /// counts as arrived.
  ///
  /// Throws [QueueAlreadyServingException] like [callNext], and
  /// [QueueInvalidTransitionException] if [entryId] isn't waiting.
  Future<QueueEntry> callEntry(
    String entryId, {
    bool allowConcurrent = false,
  }) async {
    final entry = await _requireEntry(entryId);
    if (entry.status != QueueStatus.waiting) {
      throw QueueInvalidTransitionException(entry, QueueStatus.called);
    }
    if (!allowConcurrent) {
      final today = await _localService.getTodaysQueue();
      final active = today.where((e) => e.isActiveServing && e.id != entryId);
      if (active.isNotEmpty) throw QueueAlreadyServingException(active.first);
    }
    final now = DateTime.now();
    await _updateStatus(
      entry,
      QueueStatus.called,
      extra: {'calledAt': now},
    );
    unawaited(_syncService.triggerPostWriteSync());
    return entry.copyWith(status: QueueStatus.called, calledAt: now);
  }

  /// Today's tokens, every status.
  Future<List<QueueEntry>> getTodaysQueue() => _localService.getTodaysQueue();

  /// Announces a consultation that is already under way on
  /// [consultationStarts] again, so the scribe opens for it — "start the
  /// session" said after it was started by hand.
  static void reannounceConsultation(QueueEntry entry) {
    if (entry.status == QueueStatus.inConsultation) {
      _consultationStarts.add(entry);
    }
  }

  /// Marks a pre-booked token as arrived, early or late: the patient joins
  /// the waiting line (and can be called), and their wait counts from now.
  /// Does nothing for someone already here.
  ///
  /// Throws [QueueInvalidTransitionException] if [entryId] isn't
  /// [QueueStatus.waiting].
  Future<void> markArrived(String entryId) async {
    final entry = await _requireEntry(entryId);
    if (entry.status != QueueStatus.waiting) {
      throw QueueInvalidTransitionException(entry, QueueStatus.waiting);
    }
    final arrival = _arrival(entry, DateTime.now());
    if (arrival.isEmpty) return;
    await _localService.updateEntry(entryId, arrival);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Moves a [QueueStatus.called] token into [QueueStatus.inConsultation]
  /// — the doctor has actually started seeing this patient.
  ///
  /// Throws [QueueInvalidTransitionException] if [entryId] isn't
  /// currently [QueueStatus.called].
  ///
  /// Announced on [consultationStarts] unless [announce] is false (seeding
  /// demo data, where nobody is actually being seen).
  Future<QueueEntry> startConsultation(
    String entryId, {
    bool announce = true,
  }) async {
    final entry = await _requireEntry(entryId);
    if (entry.status != QueueStatus.called) {
      throw QueueInvalidTransitionException(entry, QueueStatus.inConsultation);
    }
    final startedAt = DateTime.now();
    await _updateStatus(
      entry,
      QueueStatus.inConsultation,
      extra: {'consultationStartedAt': startedAt},
    );
    final seen = await _ensureWalkInVisits(entry, startedAt);
    unawaited(_syncService.triggerPostWriteSync());
    final started = seen.copyWith(
      status: QueueStatus.inConsultation,
      consultationStartedAt: startedAt,
    );
    if (announce) _consultationStarts.add(started);
    return started;
  }

  /// Marks a token [QueueStatus.completed] — the visit is done.
  /// Callable from [QueueStatus.called] directly too, for a quick
  /// consult that doesn't need a separate [startConsultation] step.
  ///
  /// Throws [QueueInvalidTransitionException] if [entryId] is in any
  /// other state. Finishing a token that is already completed (the Schedule
  /// finished its visit first, or a second device did) changes nothing but
  /// makes sure its visits are completed too, so it never fails or pays twice.
  Future<QueueEntry> complete(String entryId) async {
    final entry = await _requireEntry(entryId);
    final already = entry.status == QueueStatus.completed;
    if (!already &&
        entry.status != QueueStatus.inConsultation &&
        entry.status != QueueStatus.called) {
      throw QueueInvalidTransitionException(entry, QueueStatus.completed);
    }
    final completedAt = already
        ? (entry.completedAt ?? DateTime.now())
        : DateTime.now();
    // Who this finishes, read before the write: the mates still open (they
    // follow the token). A mate who was skipped or cancelled was not seen,
    // so their visit is neither completed nor paid.
    final finishing = [
      entry,
      for (final m in await _groupMates(entry))
        if (already ? m.status == QueueStatus.completed : !_isClosed(m.status))
          m,
    ];
    if (!already) {
      await _updateStatus(
        entry,
        QueueStatus.completed,
        extra: {'completedAt': completedAt},
      );
    }

    // Pre-booked appointments (everyone on a shared token): mark each
    // patient's own visit completed.
    // Through VisitRepository.updateStatus, so finishing here stamps
    // payment and revenue exactly like completing from the Schedule. A
    // failure never blocks the queue write above, but it is recorded.
    for (final f in finishing) {
      final e = await _ensureWalkInVisit(
        f,
        f.consultationStartedAt ?? completedAt,
      );
      final visitId = e.linkedVisitId;
      if (visitId == null || visitId.isEmpty) continue;
      try {
        await _visitRepository.updateStatus(visitId, VisitStatus.completed);
      } catch (error, stack) {
        _logVisitFailure('complete', visitId, error, stack);
      }
    }

    unawaited(_syncService.triggerPostWriteSync());
    return entry.copyWith(
      status: QueueStatus.completed,
      completedAt: completedAt,
    );
  }

  /// Marks a called-but-absent token [QueueStatus.skipped] — called,
  /// but the patient wasn't there. A skipped token can be brought back
  /// with [requeue]. Callable from [QueueStatus.waiting] too, for
  /// removing someone from the line before they were ever called.
  ///
  /// Throws [QueueInvalidTransitionException] if [entryId] is
  /// [QueueStatus.inConsultation] or already resolved — pull them out
  /// of consultation with [complete] or [cancel] instead.
  Future<void> skip(String entryId) async {
    final entry = await _requireEntry(entryId);
    if (entry.status != QueueStatus.called &&
        entry.status != QueueStatus.waiting) {
      throw QueueInvalidTransitionException(entry, QueueStatus.skipped);
    }
    await _updateStatus(entry, QueueStatus.skipped);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Sends a [QueueStatus.skipped] token back to [QueueStatus.waiting],
  /// keeping its original [QueueEntry.tokenNumber] — it re-enters the
  /// queue in its original numeric position, not at the back of the
  /// line. Call [checkIn] again instead for a fresh token at the back.
  ///
  /// Throws [QueueInvalidTransitionException] if [entryId] isn't
  /// currently [QueueStatus.skipped].
  Future<void> requeue(String entryId) async {
    final entry = await _requireEntry(entryId);
    if (entry.status != QueueStatus.skipped) {
      throw QueueInvalidTransitionException(entry, QueueStatus.waiting);
    }
    // Back in line means not missed after all: while the visit still says
    // missed, the token would keep reading as skipped.
    for (final e in [entry, ...await _groupMates(entry)]) {
      final id = e.linkedVisitId;
      if (e.status != QueueStatus.skipped || id == null || id.isEmpty) continue;
      final visit = await _visitLocalService.getVisit(id);
      if (visit?.status == VisitStatus.missed) {
        await _visitRepository.updateStatus(id, VisitStatus.scheduled);
      }
    }
    await _updateStatus(entry, QueueStatus.waiting);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Moves a token, and the visit behind it, to any [stage] from any other:
  /// forward, or back when a tap was a mistake. Unlike [callEntry],
  /// [complete], [skip] and the rest, which each allow only the next step,
  /// nothing is out of reach here.
  ///
  /// Mates on a shared token who are at the same stage move along; missing or
  /// cancelling is about this one patient. Money already recorded stays
  /// recorded: undoing a stage never undoes a payment.
  ///
  /// Throws [QueueAlreadyServingException] when someone else is being seen
  /// and [allowConcurrent] is off.
  Future<void> moveToStage(
    String entryId,
    VisitStage stage, {
    bool allowConcurrent = false,
  }) async {
    final entry = await _requireEntry(entryId);
    final alone = stage == VisitStage.missed || stage == VisitStage.cancelled;
    final moving = [
      entry,
      if (!alone)
        for (final m in await _groupMates(entry))
          if (m.status == entry.status) m,
    ];
    if (stage == VisitStage.inConsultation && !allowConcurrent) {
      final ids = {for (final e in moving) e.id};
      final active = (await _localService.getTodaysQueue()).where(
        (e) => e.isActiveServing && !ids.contains(e.id),
      );
      if (active.isNotEmpty) throw QueueAlreadyServingException(active.first);
    }

    final now = DateTime.now();
    for (final m in moving) {
      final seen =
          stage == VisitStage.inConsultation || stage == VisitStage.done;
      final e = seen
          ? await _ensureWalkInVisit(m, m.consultationStartedAt ?? now)
          : m;
      final visitId = e.linkedVisitId;
      final visit = visitId == null || visitId.isEmpty
          ? null
          : await _visitLocalService.getVisit(visitId);
      // The visit first: its own follow-up on the token is then replaced by
      // the exact stage asked for.
      if (visit != null && visit.status != stage.visitStatus) {
        await _visitRepository.updateStatus(visit.id, stage.visitStatus);
      }
      await _localService.updateEntry(e.id, _tokenAt(stage, e, visit, now));
    }
    unawaited(_syncService.triggerPostWriteSync());

    // Only a first start opens the scribe, not reopening a finished visit.
    if (stage == VisitStage.inConsultation &&
        entry.consultationStartedAt == null) {
      _consultationStarts.add(await _requireEntry(entry.id));
    }
  }

  /// [moveToStage] for a visit, checking it into the queue first when the
  /// stage needs a token.
  Future<void> moveVisitToStage(
    Visit visit,
    VisitStage stage, {
    bool allowConcurrent = false,
  }) async {
    final current = await _visitLocalService.getVisit(visit.id) ?? visit;
    var entry = await _localService.getEntryByLinkedVisitId(visit.id);
    final today =
        queueDateKeyFor(current.scheduledStart) ==
        queueDateKeyFor(DateTime.now());
    final needsToken =
        stage == VisitStage.onTheWay ||
        stage == VisitStage.waiting ||
        stage == VisitStage.inConsultation;
    if (needsToken && !today) {
      throw const QueueValidationException(
        "This visit isn't today. Reschedule it to today first.",
      );
    }
    if (!today || (entry == null && !needsToken)) {
      if (current.status != stage.visitStatus) {
        await _visitRepository.updateStatus(visit.id, stage.visitStatus);
      }
      return;
    }
    entry ??= await checkInVisit(current);
    await moveToStage(entry.id, stage, allowConcurrent: allowConcurrent);
  }

  /// Someone who cannot wait: they are here, next in line, and an appointment
  /// still ahead moves to now. Give the [visits] of one appointment, or the
  /// token of a walk-in ([entryId]). Returns their token.
  ///
  /// Nobody being seen is touched; admitting them is the caller's.
  Future<QueueEntry> makeUrgent({
    List<Visit> visits = const [],
    String? entryId,
  }) async {
    final clock = DateTime.now();
    final now = DateTime(
      clock.year,
      clock.month,
      clock.day,
      clock.hour,
      clock.minute,
    );
    for (final v in visits) {
      final current = await _visitLocalService.getVisit(v.id) ?? v;
      if (current.scheduledStart.isAfter(now)) {
        await _visitRepository.rescheduleVisit(
          v.id,
          newStart: now,
          acknowledgeOverlap: true,
        );
      }
    }
    final ids = <String>[?entryId];
    for (final v in visits) {
      await moveVisitToStage(v, VisitStage.waiting);
      final token = await _localService.getEntryByLinkedVisitId(v.id);
      if (token != null) ids.add(token.id);
    }
    if (ids.isEmpty) {
      throw const QueueValidationException('No queue entry found.');
    }
    for (final id in ids) {
      await _localService.updateEntry(id, {
        'priority': QueuePriority.urgent.value,
        'updatedAt': DateTime.now(),
      });
    }
    unawaited(_syncService.triggerPostWriteSync());
    return _requireEntry(ids.first);
  }

  /// The token fields for [stage]. Going back clears the times of the stages
  /// that are undone; reopening a finished visit keeps when it started.
  static Map<String, dynamic> _tokenAt(
    VisitStage stage,
    QueueEntry e,
    Visit? visit,
    DateTime now,
  ) {
    final slot = visit?.scheduledStart ?? e.checkedInAt;
    return {
      'updatedAt': now,
      ...switch (stage) {
        VisitStage.booked => {
          'status': QueueStatus.waiting.value,
          'checkedInAt': slot,
          'travelStartedAt': null,
          'arrivedAt': null,
          'calledAt': null,
          'consultationStartedAt': null,
          'completedAt': null,
        },
        VisitStage.onTheWay => {
          'status': QueueStatus.waiting.value,
          'checkedInAt': slot,
          'travelStartedAt': e.travelStartedAt ?? now,
          'arrivedAt': null,
          'calledAt': null,
          'consultationStartedAt': null,
          'completedAt': null,
        },
        VisitStage.waiting => {
          'status': QueueStatus.waiting.value,
          ..._arrival(e, now),
          'calledAt': null,
          'consultationStartedAt': null,
          'completedAt': null,
        },
        VisitStage.inConsultation => {
          'status': QueueStatus.inConsultation.value,
          ..._arrival(e, now),
          'calledAt': e.calledAt ?? now,
          'consultationStartedAt': e.consultationStartedAt ?? now,
          'completedAt': null,
        },
        VisitStage.done => {
          'status': QueueStatus.completed.value,
          ..._arrival(e, now),
          'completedAt': e.completedAt ?? now,
        },
        VisitStage.missed => {
          'status': QueueStatus.skipped.value,
          'completedAt': null,
        },
        VisitStage.cancelled => {
          'status': QueueStatus.cancelled.value,
          'completedAt': null,
        },
      },
    };
  }

  /// [_ensureWalkInVisit] for [entry] and the mates being seen with it.
  /// Returns [entry] as it is afterwards.
  Future<QueueEntry> _ensureWalkInVisits(QueueEntry entry, DateTime at) async {
    for (final m in await _groupMates(entry)) {
      if (m.status == QueueStatus.inConsultation) {
        await _ensureWalkInVisit(m, at);
      }
    }
    return _ensureWalkInVisit(entry, at);
  }

  /// A registered walk-in being seen gets a visit, so the session's notes,
  /// files and payment land in their history like a booked one's. Someone
  /// with no patient record has nowhere to put it until they are registered.
  ///
  /// Never blocks the queue: a failure is logged and the token carries on.
  Future<QueueEntry> _ensureWalkInVisit(QueueEntry entry, DateTime at) async {
    final patientId = entry.patientId ?? '';
    if (patientId.isEmpty || (entry.linkedVisitId ?? '').isNotEmpty) {
      return entry;
    }
    try {
      await _visitRepository.recordWalkInVisit(
        id: entry.walkInVisitId,
        patientId: patientId,
        start: at,
        reason: entry.reason,
        groupId: entry.groupId,
        attendingDoctorUid: entry.attendingDoctorUid,
      );
      await _localService.updateEntry(entry.id, {
        'linkedVisitId': entry.walkInVisitId,
        'updatedAt': DateTime.now(),
      });
      return entry.copyWith(linkedVisitId: entry.walkInVisitId);
    } catch (error, stack) {
      _logVisitFailure('walk-in visit', entry.walkInVisitId, error, stack);
      return entry;
    }
  }

  /// Cancels a token entirely — the patient left, or it was checked in
  /// by mistake. Distinct from [skip]: a cancelled token is done for
  /// the day and [requeue] won't bring it back (only [moveToStage] does).
  ///
  /// Throws [QueueInvalidTransitionException] for a completed token: that
  /// visit happened and was paid, so it cannot be turned into a cancelled
  /// one. Cancelling an already cancelled token does nothing.
  Future<void> cancel(String entryId) async {
    final entry = await _requireEntry(entryId);
    if (entry.status == QueueStatus.completed) {
      throw QueueInvalidTransitionException(entry, QueueStatus.cancelled);
    }
    if (entry.status == QueueStatus.cancelled) return;
    // Mates already finished, skipped or cancelled keep their own visit.
    for (final e in [
      entry,
      for (final m in await _groupMates(entry))
        if (!_isClosed(m.status)) m,
    ]) {
      final visitId = e.linkedVisitId;
      if (visitId == null || visitId.isEmpty) continue;
      try {
        await _visitLocalService.updateVisit(visitId, {
          'status': VisitStatus.cancelled.value,
          'updatedAt': DateTime.now(),
        });
      } catch (error, stack) {
        _logVisitFailure('cancel', visitId, error, stack);
      }
    }
    await _updateStatus(entry, QueueStatus.cancelled);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Checks a pre-booked clinic appointment into the queue if not already
  /// queued, or returns the existing linked token.
  Future<QueueEntry> checkInVisit(
    Visit visit, {
    QueuePriority priority = QueuePriority.normal,
  }) async {
    final created = await _localService.ensureVisitInQueue(
      visitId: visit.id,
      patientId: visit.patientId,
      scheduledStart: visit.scheduledStart,
      reason: visit.treatmentType ?? visit.therapistNotes,
      priority: priority,
      status: tokenStatusForVisit(visit.status),
      groupId: visit.groupId,
      attendingDoctorUid: visit.attendingDoctorUid,
    );
    unawaited(_syncService.triggerPostWriteSync());
    return created;
  }

  /// Soft-deletes a queue entry (e.g. a mis-entered check-in). Hidden
  /// from every default query but never removed from Firestore/SQLite —
  /// matches Visit's soft-delete convention.
  Future<void> softDeleteEntry(String entryId) async {
    await _localService.updateEntry(entryId, {
      'isDeleted': true,
      'updatedAt': DateTime.now(),
    });
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Streams today's queue — every non-deleted token whose
  /// [QueueEntry.queueDate] is today, in every status.
  Stream<List<QueueEntry>> watchTodaysQueue() =>
      _localService.watchTodaysQueue();

  /// Streams all non-deleted queue tokens across all dates in real-time.
  Stream<List<QueueEntry>> watchAllQueue() => _localService.watchAllQueue();

  /// Queries non-deleted queue tokens within a date range (inclusive).
  Future<List<QueueEntry>> getQueueForDateRange(DateTime start, DateTime end) =>
      _localService.getQueueForDateRange(start, end);

  Future<QueueEntry?> getEntry(String entryId) =>
      _localService.getEntry(entryId);

  Future<QueueEntry> _requireEntry(String entryId) async {
    final entry = await _localService.getEntry(entryId);
    if (entry == null) {
      throw const QueueValidationException('No queue entry found.');
    }
    return entry;
  }

  /// Moves [entry], and everyone sharing its token, to [status]: patients
  /// seen together are called, seen and finished together. Calling and
  /// starting move only mates at the same stage as [entry]; finishing,
  /// cancelling or skipping take every mate not already finished.
  Future<void> _updateStatus(
    QueueEntry entry,
    QueueStatus status, {
    Map<String, dynamic> extra = const {},
  }) async {
    final now = DateTime.now();
    final data = {'status': status.value, 'updatedAt': now, ...extra};
    final closing =
        status == QueueStatus.completed ||
        status == QueueStatus.cancelled ||
        status == QueueStatus.skipped;
    // Called, seen or back in line: they are here.
    Map<String, dynamic> dataFor(QueueEntry e) =>
        closing ? data : {...data, ..._arrival(e, now)};
    await _localService.updateEntry(entry.id, dataFor(entry));
    for (final mate in await _groupMates(entry)) {
      final follows = closing
          ? !_isClosed(mate.status)
          : mate.status == entry.status;
      if (follows) {
        await _localService.updateEntry(mate.id, dataFor(mate));
      }
    }
  }

  static bool _isClosed(QueueStatus s) =>
      s == QueueStatus.completed ||
      s == QueueStatus.cancelled ||
      s == QueueStatus.skipped;

  /// Everyone else on [entry]'s shared token that day.
  Future<List<QueueEntry>> _groupMates(QueueEntry entry) async {
    final groupId = entry.groupId;
    if (groupId == null || groupId.isEmpty) return const [];
    final all = await _localService.getGroupEntries(groupId, entry.queueDate);
    return [
      for (final e in all)
        if (e.id != entry.id) e,
    ];
  }

  /// Adds [patient] to [entryId]'s token (patients seen together): same
  /// token number and stage. The token joins a new group if it was one
  /// patient.
  Future<QueueEntry> addToToken(
    String entryId, {
    required String patientId,
    String? reason,
  }) async {
    final lead = await _requireEntry(entryId);
    final mates = await _groupMates(lead);
    if (mates.length + 1 >= kMaxGroupPatients) {
      throw const QueueValidationException(
        'One token can hold at most $kMaxGroupPatients patients.',
      );
    }
    var groupId = lead.groupId;
    if (groupId == null || groupId.isEmpty) {
      groupId = const Uuid().v4();
      await _localService.updateEntry(lead.id, {
        'groupId': groupId,
        'updatedAt': DateTime.now(),
      });
    }
    final now = DateTime.now();
    final joined = await _localService.joinToken(
      QueueEntry(
        id: const Uuid().v4(),
        doctorId: lead.doctorId,
        patientId: patientId,
        tokenNumber: lead.tokenNumber,
        queueDate: lead.queueDate,
        status: lead.status,
        priority: lead.priority,
        reason: reason?.trim().isEmpty ?? true ? null : reason!.trim(),
        checkedInAt: lead.checkedInAt,
        arrivedAt: lead.arrivedAt,
        calledAt: lead.calledAt,
        consultationStartedAt: lead.consultationStartedAt,
        groupId: groupId,
        createdAt: now,
        updatedAt: now,
      ),
    );
    unawaited(_syncService.triggerPostWriteSync());
    return joined;
  }

  /// Visits just grouped (a patient added, or bookings combined): their
  /// tokens join the group and share the lowest number among them.
  Future<void> adoptVisitGroup(List<String> visitIds, String groupId) async {
    final entries = <QueueEntry>[
      for (final id in visitIds)
        ?await _localService.getEntryByLinkedVisitId(id),
    ];
    if (entries.isEmpty) return;
    entries.sort((a, b) => a.tokenNumber.compareTo(b.tokenNumber));
    final token = entries.first.tokenNumber;
    for (final e in entries) {
      await _localService.updateEntry(e.id, {
        'groupId': groupId,
        'tokenNumber': token,
        'updatedAt': DateTime.now(),
      });
    }
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// [leaveToken] for the token of an appointment's [visitId], if it is
  /// in the queue.
  Future<void> leaveTokenForVisit(String visitId) async {
    final entry = await _localService.getEntryByLinkedVisitId(visitId);
    if (entry != null) await leaveToken(entry.id);
  }

  /// Takes one patient off a shared token: their entry is cancelled and
  /// leaves the group; the others carry on.
  Future<void> leaveToken(String entryId) async {
    final entry = await _requireEntry(entryId);
    final mates = await _groupMates(entry);
    await _localService.updateEntry(entry.id, {
      'status': QueueStatus.cancelled.value,
      'groupId': null,
      'updatedAt': DateTime.now(),
    });
    if (mates.length == 1) {
      await _localService.updateEntry(mates.first.id, {
        'groupId': null,
        'updatedAt': DateTime.now(),
      });
    }
    final visitId = entry.linkedVisitId;
    if (visitId != null && visitId.isNotEmpty) {
      try {
        await _visitLocalService.updateVisit(visitId, {
          'status': VisitStatus.cancelled.value,
          'groupId': null,
          'updatedAt': DateTime.now(),
        });
      } catch (error, stack) {
        _logVisitFailure('leaveToken', visitId, error, stack);
      }
    }
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// The linked visit could not follow the queue token. Not fatal for the
  /// queue write, but never silent either.
  void _logVisitFailure(
    String action,
    String visitId,
    Object error,
    StackTrace stack,
  ) {
    developer.log(
      'Queue $action: could not update linked visit $visitId',
      name: 'queue',
      level: 900,
      error: error,
      stackTrace: stack,
    );
  }

  /// A walk-in token gets a patient record; the token keeps its number.
  Future<void> linkWalkInToPatient(String entryId, String patientId) async {
    await _localService.updateEntry(entryId, {
      'patientId': patientId,
      'walkInName': null,
      'walkInPhone': null,
      'updatedAt': DateTime.now(),
    });
    // Registered while being seen, or after: the visit they had is theirs.
    final entry = await _requireEntry(entryId);
    if (entry.status == QueueStatus.inConsultation ||
        entry.status == QueueStatus.completed) {
      final linked = await _ensureWalkInVisit(
        entry,
        entry.consultationStartedAt ?? entry.completedAt ?? DateTime.now(),
      );
      if (entry.status == QueueStatus.completed &&
          linked.linkedVisitId != null) {
        await _visitRepository.updateStatus(
          linked.linkedVisitId!,
          VisitStatus.completed,
        );
      }
    }
    unawaited(_syncService.triggerPostWriteSync());
  }
}

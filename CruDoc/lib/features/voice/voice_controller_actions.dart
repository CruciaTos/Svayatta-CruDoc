part of 'voice_controller.dart';

final _changeCue = RegExp(
  r'\b(nah|no|nope|actually|instead|rather|change|make it|move|shift|'
  r'switch|one thing|wait|sorry|update|put it|keep it)\b',
);
final _bookingRef = RegExp(
  r'\b(his|her|their|that|the|this|same) (appointment|booking|visit|slot)\b',
);
final _another = RegExp(
  r'\b(another|one more|also|second|additional|extra|as well|too|new appointment)\b',
);

extension _VoiceControllerActions on VoiceController {
  // ── Start a consultation ─────────────────────────────────────────────

  /// "Start the session", "start consultation with Rahul", "consulting
  /// with the patient". Runs the same queue steps as the Start consult
  /// button, so the scribe opens just as it does from there.
  Future<void> _startConsultationVoice(
    VoiceCommand cmd,
    VoiceTranscript t,
  ) async {
    // It calls a patient in: only on the final words.
    if (!t.isFinal) {
      understood.value = cmd.name.isEmpty
          ? 'Start consultation…'
          : 'Start consultation · ${cmd.name}';
      return;
    }
    _acted = true;
    if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (m.isSure) return _beginConsultation(m.best!);
      if (m.runnerUp != null) {
        _askPatient(m.tied.take(4).toList(), _beginConsultation);
      } else {
        understood.value = 'No patient called "${cmd.name}"';
      }
      return;
    }
    // "Start his session": whoever voice was just dealing with.
    final focus = _focus;
    if (focus != null && _refersBack(t.text, VoiceIntent.startConsultation)) {
      return _beginConsultation(focus);
    }
    // "Consulting with the patient", "start this session": the patient
    // open on screen, if one is.
    final s = t.text.toLowerCase();
    final detailsId = _ref.read(patientsListControllerProvider).detailsId;
    final onScreen = detailsId == null ? null : _byId(detailsId);
    if (onScreen != null &&
        RegExp(r'\b(the|this|current) patient\b').hasMatch(s)) {
      return _beginConsultation(onScreen);
    }
    // No one named: whoever the queue says is next.
    await _beginConsultation(null);
  }

  /// Calls [p]'s token in (checking them in first if they have none today)
  /// and starts the consultation. With no patient, starts whoever has been
  /// called in, or calls the next in line.
  Future<void> _beginConsultation(Patient? p) async {
    final repo = _ref.read(queueRepositoryProvider);
    // Physiotherapists run several sessions side by side.
    final concurrent = _ref.read(isPhysiotherapyProvider);
    String who(QueueEntry e) =>
        _byId(e.patientId ?? '')?.fullName ?? e.walkInName ?? 'the patient';
    try {
      final today = (await repo.getTodaysQueue())
          .where((e) => !e.isDeleted)
          .toList();

      if (p == null) {
        final called = today
            .where((e) => e.status == QueueStatus.called)
            .firstOrNull;
        if (called != null) {
          await repo.startConsultation(called.id);
          _said('Started consultation · ${who(called)}', called);
          return;
        }
        final inSession = today
            .where((e) => e.status == QueueStatus.inConsultation)
            .toList();
        if (inSession.isNotEmpty && !concurrent) {
          QueueRepository.reannounceConsultation(inSession.first);
          understood.value = 'In consultation · ${who(inSession.first)}';
          return;
        }
        final next = await repo.callNext(allowConcurrent: concurrent);
        await repo.startConsultation(next.id);
        _said('Started consultation · ${who(next)}', next);
        return;
      }

      _focus = p;
      var entry = today
          .where(
            (e) =>
                e.patientId == p.id &&
                (e.status == QueueStatus.waiting || e.isActiveServing),
          )
          .firstOrNull;
      if (entry == null) {
        // Booked for today but not in the queue yet: their visit's token.
        final visits = await _ref.read(todaysVisitsProvider.future);
        final booked = visits
            .where(
              (v) =>
                  v.patientId == p.id &&
                  v.visitType == VisitType.clinic &&
                  v.status == VisitStatus.scheduled,
            )
            .firstOrNull;
        entry = booked != null
            ? await repo.checkInVisit(booked)
            : await repo.checkIn(patientId: p.id);
      }
      switch (entry.status) {
        case QueueStatus.inConsultation:
          QueueRepository.reannounceConsultation(entry);
          understood.value = 'In consultation · ${p.fullName}';
          return;
        case QueueStatus.called:
          break;
        default:
          entry = await repo.callEntry(entry.id, allowConcurrent: concurrent);
      }
      await repo.startConsultation(entry.id);
      _said('Started consultation · ${p.fullName}', entry);
    } on QueueAlreadyServingException catch (e) {
      understood.value =
          'Finish the consultation with ${who(e.activeEntry)} first';
    } on QueueEmptyException {
      understood.value = 'Nobody is waiting in the queue';
    } on QueueException catch (e) {
      understood.value = e.message;
    } catch (e) {
      understood.value = "Couldn't start the consultation: $e";
    }
  }

  void _said(String message, QueueEntry entry) {
    understood.value = message;
    final p = _byId(entry.patientId ?? '');
    if (p != null) _focus = p;
  }

  // ── Quick actions: status, payment, note ─────────────────────────────

  Future<void> _setStatus(Patient p, VisitStatus status) async {
    final today = await _ref.read(todaysVisitsProvider.future);
    final visit = today
        .where((v) => v.patientId == p.id && v.status != VisitStatus.cancelled)
        .firstOrNull;
    if (visit == null) {
      understood.value = 'No visit today for ${p.fullName}';
      return;
    }
    final old = visit.status;
    try {
      await _ref.read(visitRepositoryProvider).updateStatus(visit.id, status);
    } catch (e) {
      understood.value = "Couldn't update: $e";
      return;
    }
    _undoText = old.name;
    _lastAction = (
      kind: 'status',
      who: p.fullName,
      visitId: visit.id,
      patientId: p.id,
      oldStart: null,
    );
    understood.value = status == VisitStatus.completed
        ? 'Marked done · ${p.fullName}'
        : 'Marked no-show · ${p.fullName}';
  }

  /// "Rahul paid 500": asks first, then records it on today's visit (or
  /// the last unpaid one).
  Future<void> _askPayment(Patient p, double amount) async {
    if (amount <= 0) {
      understood.value = 'How much did ${p.fullName} pay?';
      return;
    }
    final today = await _ref.read(todaysVisitsProvider.future);
    Visit? visit = today
        .where(
          (v) =>
              v.patientId == p.id &&
              !v.isPaid &&
              v.status != VisitStatus.cancelled,
        )
        .firstOrNull;
    if (visit == null) {
      final last = await _ref.read(lastVisitPerPatientProvider.future);
      final v = last[p.id];
      if (v != null && !v.isPaid) visit = v;
    }
    if (visit == null) {
      understood.value = 'No unpaid visit for ${p.fullName}';
      return;
    }
    final v = visit;
    final money =
        '₹${NumberFormat.decimalPattern('en_IN').format(amount.round())}';
    try {
      await _ref
          .read(visitRepositoryProvider)
          .recordPayment(v.id, amount: amount);
      understood.value = '$money recorded · ${p.fullName}';
    } catch (e) {
      understood.value = "Couldn't record: $e";
    }
  }

  /// "Add a note to his file: allergic to penicillin".
  Future<void> _addNote(Patient p, String note) async {
    if (note.trim().isEmpty) {
      understood.value = 'What should the note say?';
      return;
    }
    final old = (_byId(p.id) ?? p).notes;
    final text = [
      old.trim(),
      note.trim(),
    ].where((s) => s.isNotEmpty).join('\n');
    try {
      await _ref.read(patientRepositoryProvider).updateDoctorsNote(p.id, text);
    } catch (e) {
      understood.value = "Couldn't add the note: $e";
      return;
    }
    _undoText = old;
    _lastAction = (
      kind: 'note',
      who: p.fullName,
      visitId: null,
      patientId: p.id,
      oldStart: null,
    );
    understood.value = 'Note added · ${p.fullName}';
  }

  // ── Cancel, delete & undo ────────────────────────────────────────────

  /// Is [text] changing the booking just made, rather than a new one?
  bool _changesRecent(
    VoiceCommand cmd,
    VoiceIntent intent,
    String text,
    ({Patient patient, String visitId, DateTime at}) r,
  ) {
    if (DateTime.now().difference(r.at) > const Duration(minutes: 15)) {
      return false;
    }
    final s = text.toLowerCase();
    if (_another.hasMatch(s)) return false;
    final changing = _changeCue.hasMatch(s) || _bookingRef.hasMatch(s);
    final timed =
        cmd.date != null ||
        cmd.time != null ||
        cmd.shiftMinutes != null ||
        cmd.slot != null;
    final fits = switch (intent) {
      VoiceIntent.addAppointment => changing,
      VoiceIntent.reschedule => true,
      VoiceIntent.none => changing && timed,
      _ => false,
    };
    if (!fits) return false;
    if (cmd.name.isEmpty) return true;
    final m = matchPatient(cmd.name, _patients);
    return (m.isSure && m.best!.id == r.patient.id) ||
        (m.score >= 0.7 && m.tied.any((p) => p.id == r.patient.id));
  }

  /// "Cancel Rahul's appointment", "nah, cancel it": asks first.
  Future<void> _askCancel(
    VoiceCommand cmd,
    VoiceTranscript t, {
    Patient? chosen,
  }) async {
    if (!t.isFinal) {
      understood.value = 'Cancel appointment…';
      return;
    }
    Patient? p;
    String? visitId;
    final recent = _recent;
    if (chosen != null) {
      p = chosen;
      if (recent != null && recent.patient.id == p.id) {
        visitId = recent.visitId;
      }
    } else if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) {
        if (m.runnerUp == null) {
          understood.value = 'No patient called "${cmd.name}"';
          return;
        }
        final tied = m.tied.take(4).toList();
        final pick =
            _pickDetail(cmd, t.text, tied, inline: true) ??
            tied.where((c) => c.id == recent?.patient.id).firstOrNull ??
            tied.where((c) => c.id == _focus?.id).firstOrNull;
        if (pick == null) {
          _askPatient(tied, (c) => _askCancel(cmd, t, chosen: c));
          return;
        }
        p = pick;
      } else {
        p = m.best;
      }
      if (recent != null && recent.patient.id == p!.id) {
        visitId = recent.visitId;
      }
    } else if (recent != null) {
      p = recent.patient;
      visitId = recent.visitId;
    } else {
      p = _focus;
    }
    if (p == null) {
      understood.value = 'Whose appointment?';
      return;
    }
    final visits = await _ref.read(upcomingVisitsProvider.future);
    final mine = visits.where((v) => v.patientId == p!.id);
    final visit =
        (visitId == null
            ? null
            : mine.where((v) => v.id == visitId).firstOrNull) ??
        mine.firstOrNull;
    if (visit == null) {
      understood.value = '${p.fullName} has no upcoming appointment';
      return;
    }
    _acted = true;
    _focus = p;
    final who = p;
    _ask(
      'Cancel ${who.fullName}, ${_when(visit.scheduledStart)}?',
      const [
        VoiceChoice(
          'Yes, cancel it',
          words: [
            'yes',
            'yeah',
            'confirm',
            'sure',
            'do it',
            'go ahead',
            'cancel it',
          ],
        ),
        VoiceChoice(
          'No, keep it',
          words: [
            'no',
            'nope',
            'nah',
            'keep',
            'dont',
            'leave',
            'never',
            'cancel',
          ],
        ),
      ],
      (i) async {
        if (i == 1) {
          understood.value = 'Kept the appointment';
          return;
        }
        await _ref.read(visitRepositoryProvider).cancelVisit(visit.id);
        if (_recent?.visitId == visit.id) _recent = null;
        _lastAction = (
          kind: 'cancelled',
          who: who.fullName,
          visitId: visit.id,
          patientId: who.id,
          oldStart: visit.scheduledStart,
        );
        understood.value =
            'Cancelled · ${who.fullName}, ${_when(visit.scheduledStart)}';
      },
    );
  }

  /// Voice command to delete a patient record (guarded with confirmation).
  Future<void> _deletePatientVoice(VoiceCommand cmd, VoiceTranscript t) async {
    if (!t.isFinal) {
      understood.value = 'Delete patient…';
      return;
    }
    Patient? p;
    if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) {
        if (m.runnerUp == null) {
          understood.value = 'No patient called "${cmd.name}"';
          return;
        }
        final tied = m.tied.take(4).toList();
        final pick =
            _pickDetail(cmd, t.text, tied, inline: true) ??
            tied.where((c) => c.id == _focus?.id).firstOrNull;
        if (pick == null) {
          _askPatient(tied, (c) => _confirmDeletePatient(c));
          return;
        }
        p = pick;
      } else {
        p = m.best;
      }
    } else {
      p = _focus ?? _recent?.patient;
    }
    if (p == null) {
      understood.value = 'Which patient to delete?';
      return;
    }
    await _confirmDeletePatient(p);
  }

  Future<void> _confirmDeletePatient(Patient p) async {
    _acted = true;
    _focus = p;
    _ask(
      'Delete ${p.fullName}? Their record and visits will be removed.',
      const [
        VoiceChoice(
          'Yes, delete patient',
          words: [
            'yes',
            'yeah',
            'confirm',
            'sure',
            'delete',
            'remove',
            'do it',
            'delete patient',
          ],
        ),
        VoiceChoice(
          'No, keep patient',
          words: [
            'no',
            'nope',
            'nah',
            'keep',
            'dont',
            'leave',
            'cancel',
            'never mind',
          ],
        ),
      ],
      (i) async {
        if (i == 1) {
          understood.value = 'Kept ${p.fullName}';
          return;
        }
        try {
          await _ref.read(patientRepositoryProvider).deletePatient(p.id);
          if (_focus?.id == p.id) _focus = null;
          understood.value = 'Deleted ${p.fullName}';
        } catch (e) {
          understood.value = "Couldn't delete ${p.fullName}: $e";
        }
      },
    );
  }

  /// Voice command to delete a medical document / file (guarded with confirmation).
  Future<void> _deleteFileVoice(VoiceCommand cmd, VoiceTranscript t) async {
    if (!t.isFinal) {
      understood.value = 'Delete file…';
      return;
    }
    final p = _focus ?? _recent?.patient;
    if (p == null) {
      understood.value = 'Open a patient to delete their file';
      return;
    }
    // Only files this person may delete (their own, or in their folders).
    final repo = FilesRepository.instance;
    final folders = await repo.folders();
    final docs = [
      for (final d in await repo.files(patientId: p.id))
        if (repo.canManage(d.ownerUid, d.rootId, folders)) d,
    ];
    if (docs.isEmpty) {
      understood.value = 'No files found for ${p.fullName}';
      return;
    }
    PatientFile? target;
    if (cmd.name.isNotEmpty) {
      final q = cmd.name.toLowerCase();
      target = docs.where((d) => d.name.toLowerCase().contains(q)).firstOrNull;
    }
    target ??= docs.first;
    final file = target;
    _acted = true;
    _ask(
      'Delete "${file.name}" for ${p.fullName}?',
      const [
        VoiceChoice(
          'Yes, delete file',
          words: [
            'yes',
            'yeah',
            'confirm',
            'sure',
            'delete',
            'remove',
            'do it',
            'delete file',
          ],
        ),
        VoiceChoice(
          'No, keep file',
          words: [
            'no',
            'nope',
            'nah',
            'keep',
            'dont',
            'leave',
            'cancel',
            'never mind',
          ],
        ),
      ],
      (i) async {
        if (i == 1) {
          understood.value = 'Kept "${file.name}"';
          return;
        }
        try {
          await repo.deleteFile(file.id);
          understood.value = 'Deleted "${file.name}"';
        } catch (e) {
          understood.value = "Couldn't delete file: $e";
        }
      },
    );
  }

  /// Reverses the last change voice made.
  Future<void> _undo() async {
    final a = _lastAction;
    if (a == null) {
      understood.value = 'Nothing to undo';
      return;
    }
    _lastAction = null;
    late final visits = _ref.read(visitRepositoryProvider);
    try {
      switch (a.kind) {
        case 'booked':
          await visits.cancelVisit(a.visitId!);
          _recent = null;
          understood.value = 'Undone · ${a.who}\'s booking removed';
        case 'moved':
          await visits.rescheduleVisit(
            a.visitId!,
            newStart: a.oldStart!,
            acknowledgeOverlap: true,
          );
          understood.value = 'Undone · ${a.who} back to ${_when(a.oldStart!)}';
        case 'cancelled':
          await visits.updateStatus(a.visitId!, VisitStatus.scheduled);
          understood.value = 'Undone · ${a.who}\'s appointment restored';
        case 'status':
          await visits.updateStatus(
            a.visitId!,
            VisitStatus.values.byName(_undoText ?? 'scheduled'),
          );
          understood.value = 'Undone · ${a.who}\'s visit status restored';
        case 'note':
          await _ref
              .read(patientRepositoryProvider)
              .updateDoctorsNote(a.patientId!, _undoText ?? '');
          understood.value = 'Undone · ${a.who}\'s note removed';
        case 'task':
          await _undoTask?.call();
        case 'supplies':
          final undo = _undoSupplies;
          _undoSupplies = null;
          await undo?.call();
          understood.value = 'Undone · ${a.who}\'s supplies';
        case 'added':
          await _ref
              .read(patientRepositoryProvider)
              .deletePatient(a.patientId!);
          if (_focus?.id == a.patientId) _focus = null;
          understood.value = 'Undone · ${a.who} removed';
      }
    } catch (e) {
      understood.value = "Couldn't undo: $e";
    }
  }
}

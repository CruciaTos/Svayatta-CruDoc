part of 'voice_controller.dart';

final _pronoun = RegExp(
  r'\b(him|her|his|them|their|this patient|that patient|same patient)\b',
);

extension _VoiceControllerPatient on VoiceController {
  /// Returns whether a form was opened.
  Future<bool> _withPatient(
    VoiceCommand cmd,
    VoiceIntent intent,
    bool isFinal,
    String text,
  ) async {
    final label = VoiceController._label(intent);
    if (cmd.name.isEmpty) {
      // "The last patient", "the next patient", "the newest patient".
      final kind = VoiceController._patientRef(text);
      if (kind != null) {
        _acted = true;
        final p = await _resolveRef(kind);
        if (p != null) return _actOn(cmd, intent, p, isFinal);
        _acted = false;
        if (isFinal) {
          understood.value = switch (kind) {
            'next' => 'Nobody is booked next',
            'newest' => 'No patients yet',
            _ => 'No patient seen yet',
          };
        }
        return false;
      }
      // "Book him tomorrow", "move her appointment to Friday".
      final focus = _focus;
      if (focus != null && _refersBack(text, intent)) {
        return _actOn(cmd, intent, focus, isFinal);
      }
      // "The patient ending 3210", "number 98765 43210" (not a number
      // being put into their record).
      final ending =
          cmd.phoneEnding ??
          (intent == VoiceIntent.editPatient ? null : cmd.phone);
      if (ending != null) {
        String digits(String s) => s.replaceAll(RegExp(r'\D'), '');
        final hits = _patients
            .where((p) => digits(p.phone).endsWith(ending))
            .toList();
        if (hits.length == 1) return _actOn(cmd, intent, hits.first, isFinal);
        if (isFinal) {
          if (hits.isEmpty) {
            understood.value = 'No patient with a number ending $ending';
          } else {
            _askPatient(hits.take(4).toList(), (p) async {
              await _actOn(cmd, intent, p, true);
            }, early: EarlyActionPolicy.reversible.contains(intent));
          }
        }
        return false;
      }
      // "Mark as done", "paid 500": about whoever was just dealt with.
      const quick = {
        VoiceIntent.markDone,
        VoiceIntent.markMissed,
        VoiceIntent.recordPayment,
        VoiceIntent.addNote,
      };
      if (focus != null && quick.contains(intent)) {
        return _actOn(cmd, intent, focus, isFinal);
      }
      // "New appointment", "book an appointment" with nobody named: the
      // same booking as the New appointment button, starting with who.
      if (intent == VoiceIntent.addAppointment && isFinal) {
        _acted = true;
        understood.value = 'New appointment';
        unawaited(ApptActions.newAppointment(_context(), _ref, day: cmd.date));
        return false;
      }
      understood.value = !isFinal
          ? '$label…'
          : intent == VoiceIntent.openPatient
          ? VoiceAiBridge.notUnderstood
          : '$label · say it again with the patient\'s name';
      return false;
    }
    final match = matchPatient(cmd.name, _patients);
    if (!match.isSure && match.runnerUp != null) {
      // Several fit. Said which ("the 34-year-old", "ending 3210"), or one
      // of them is who the doctor was just dealing with: go ahead.
      final tied = match.tied.take(4).toList();
      final chosen =
          _pickDetail(cmd, text, tied, inline: true) ??
          tied.where((p) => p.id == _focus?.id).firstOrNull;
      if (chosen != null) return _actOn(cmd, intent, chosen, isFinal);
    }
    if (!match.isSure) {
      // Keep listening; only ask once the doctor has finished.
      final q = cmd.name.toLowerCase();
      final hits = _patients
          .where((p) => p.fullName.toLowerCase().contains(q))
          .length;
      if (!isFinal) {
        understood.value = '$label…';
      } else if (intent == VoiceIntent.openPatient && hits > 2) {
        await _showPatientSearch(q, hits);
      } else if (match.runnerUp != null) {
        final tied = match.tied.take(4).toList();
        _askPatient(
          tied,
          (p) async {
            final opened = await _actOn(cmd, intent, p, true);
            if (opened &&
                intent != VoiceIntent.openPatient &&
                cmd.confirmAtEnd) {
              unawaited(_confirmWhenReady());
            }
          },
          // Picking only opens a form; a save after it waits for the final.
          early:
              EarlyActionPolicy.reversible.contains(intent) &&
              !cmd.confirmAtEnd,
        );
      } else if (intent == VoiceIntent.openPatient &&
          await _semanticNavigate(text)) {
        // "Show me who owes me money": a place, not a patient.
      } else {
        understood.value = 'No patient called "${cmd.name}"';
      }
      return false;
    }
    return _actOn(cmd, intent, match.best!, isFinal);
  }

  Patient? _byId(String id) => _patients.where((p) => p.id == id).firstOrNull;

  /// The patient seen most recently, with when; falls back to the one
  /// added or updated most recently when nobody has been seen yet.
  Future<({Patient patient, DateTime? seen})?> _lastSeen() async {
    try {
      final last = await _ref.read(lastVisitPerPatientProvider.future);
      final seen = last.entries
          .where((e) => _byId(e.key) != null)
          .fold<MapEntry<String, Visit>?>(
            null,
            (best, e) =>
                best == null ||
                    e.value.scheduledStart.isAfter(best.value.scheduledStart)
                ? e
                : best,
          );
      if (seen != null) {
        return (patient: _byId(seen.key)!, seen: seen.value.scheduledStart);
      }
    } catch (_) {}
    if (_patients.isEmpty) return null;
    final p = _patients.reduce(
      (a, b) => a.updatedAt.isAfter(b.updatedAt) ? a : b,
    );
    return (patient: p, seen: null);
  }

  Future<Patient?> _resolveRef(String kind) async {
    switch (kind) {
      case 'newest':
        return _patients.isEmpty
            ? null
            : _patients.reduce(
                (a, b) => a.createdAt.isAfter(b.createdAt) ? a : b,
              );
      case 'next':
        final now = DateTime.now();
        final v = _upcoming
            .where(
              (v) =>
                  v.status == VisitStatus.scheduled &&
                  v.scheduledStart.isAfter(now),
            )
            .firstOrNull;
        return v == null ? null : _byId(v.patientId);
      default:
        return (await _lastSeen())?.patient;
    }
  }

  bool _refersBack(String text, VoiceIntent intent) {
    final s = text.toLowerCase();
    return _pronoun.hasMatch(s) ||
        (intent == VoiceIntent.reschedule && RegExp(r'\bit\b').hasMatch(s));
  }

  /// "Shah", "Rahul Shah", "the first one", "the other one".
  /// Puts a question on the pill; it expands with [options].
  void _ask(
    String prompt,
    List<VoiceChoice> options,
    Future<void> Function(int index) onPick, {
    int? Function(VoiceCommand cmd, String text)? match,
    bool early = false,
  }) {
    hint.value = null;
    ready.value = false;
    understood.value = prompt;
    asking.value = VoiceAsk(
      prompt: prompt,
      options: options,
      onPick: onPick,
      match: match,
      early: early,
    );
  }

  int? _matchChoice(VoiceAsk q, VoiceCommand cmd, String text) {
    final custom = q.match?.call(cmd, text);
    if (custom != null) return custom;
    // The words as said, plus the parsed name, so a spelled-out answer
    // ("S A M E E R") matches "Sameer".
    final s =
        ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ' ')} ${cmd.name} ';
    for (var i = 0; i < q.options.length; i++) {
      final o = q.options[i];
      for (final w in [o.label.toLowerCase(), ...o.words]) {
        if (s.contains(' $w ')) return i;
      }
    }
    const ordinals = [
      ['first', '1st'],
      ['second', '2nd'],
      ['third', '3rd'],
      ['fourth', '4th'],
    ];
    for (var i = 0; i < q.options.length && i < ordinals.length; i++) {
      if (ordinals[i].any((o) => s.contains(' $o '))) return i;
    }
    return null;
  }

  /// "Which Rahul Patel?" with what tells them apart; [then] runs for the
  /// one said or tapped.
  void _askPatient(
    List<Patient> tied,
    Future<void> Function(Patient) then, {
    bool early = false,
  }) {
    final sameName =
        tied.map((p) => p.fullName.trim().toLowerCase()).toSet().length == 1;
    _ask(
      sameName ? 'Which ${tied.first.fullName}?' : 'Which patient?',
      [for (final p in tied) VoiceChoice(p.fullName, detail: _describe(p))],
      (i) => then(tied[i]),
      match: (cmd, text) {
        final p = _pickDetail(cmd, text, tied);
        return p == null ? null : tied.indexOf(p);
      },
      early: early,
    );
  }

  /// Which of [choices] was meant: "the first one", "the 34-year-old",
  /// "ending 3210", "the older one", "the female one", "the one coming
  /// Friday", or the rest of the name. [inline] is the original command
  /// ("book Rahul Patel, the 34-year-old, …"): only details said on
  /// purpose count there, not stray numbers or dates.
  Patient? _pickDetail(
    VoiceCommand cmd,
    String text,
    List<Patient> choices, {
    bool inline = false,
  }) {
    if (choices.isEmpty) return null;
    Patient? only(Iterable<Patient> it) => it.length == 1 ? it.first : null;
    String digits(String s) => s.replaceAll(RegExp(r'\D'), '');
    final s = ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ' ')} ';

    if (!inline) {
      if (choices.length > 2 && RegExp(r' (third|3rd) ').hasMatch(s)) {
        return choices[2];
      }
      if (RegExp(r' (second|2nd|latter) ').hasMatch(s)) return choices[1];
      if (RegExp(r' (first|1st|former|top) ').hasMatch(s)) return choices.first;
      if (RegExp(r' (last|bottom) ').hasMatch(s)) return choices.last;
      if (choices.length == 2 && RegExp(r' other ').hasMatch(s)) {
        return choices.last;
      }
    }
    final ending =
        cmd.phoneEnding ??
        (inline ? null : RegExp(r' (\d{3,}) ').firstMatch(s)?.group(1));
    if (ending != null) {
      final p = only(choices.where((c) => digits(c.phone).endsWith(ending)));
      if (p != null) return p;
    }
    final age =
        cmd.age ??
        (inline
            ? null
            : int.tryParse(
                RegExp(r' (\d{1,3}) ').firstMatch(s)?.group(1) ?? '',
              ));
    if (age != null) {
      final p = only(choices.where((c) => c.age == age));
      if (p != null) return p;
    }
    // Only patients whose age is known can be compared.
    final aged = [
      for (final c in choices)
        if (c.age != null) c,
    ];
    if (aged.length == choices.length) {
      if (RegExp(r' (older|elder|oldest|senior) ').hasMatch(s)) {
        return aged.reduce((a, b) => a.age! >= b.age! ? a : b);
      }
      if (RegExp(r' (younger|youngest|junior) ').hasMatch(s)) {
        return aged.reduce((a, b) => a.age! <= b.age! ? a : b);
      }
    }
    final gender = cmd.gender;
    if (gender != null) {
      final p = only(
        choices.where((c) => c.gender.toLowerCase() == gender.toLowerCase()),
      );
      if (p != null) return p;
    }
    if (inline) return null;
    final day = cmd.date;
    if (day != null) {
      final p = only(
        choices.where(
          (c) => _upcoming.any(
            (v) =>
                v.patientId == c.id &&
                ApptsBuilder.sameDay(v.scheduledStart, day),
          ),
        ),
      );
      if (p != null) return p;
    }
    if (cmd.name.isEmpty) return null;
    final m = matchPatient(cmd.name, choices);
    return m.best != null && m.score >= 0.5 && m.runnerUp == null
        ? m.best
        : null;
  }

  /// "34 M · ···3210 · next Fri 2 Oct": what tells same-named patients
  /// apart.
  String _describe(Patient p) {
    final phone = p.phone.replaceAll(RegExp(r'\D'), '');
    final next = _upcoming
        .where((v) => v.patientId == p.id && v.status == VisitStatus.scheduled)
        .firstOrNull;
    return [
      [
        if (p.age != null) '${p.age}',
        if (p.gender.isNotEmpty) p.gender[0].toUpperCase(),
      ].join(' '),
      if (phone.length >= 4) '···${phone.substring(phone.length - 4)}',
      if (next != null)
        'next ${DateFormat('EEE d MMM').format(next.scheduledStart)}',
    ].join(' · ');
  }

  /// Does [intent] for patient [p]. Returns whether a form was opened.
  Future<bool> _actOn(
    VoiceCommand cmd,
    VoiceIntent intent,
    Patient p,
    bool isFinal,
  ) async {
    _acted = true;
    _focus = p;
    switch (intent) {
      case VoiceIntent.openPatient:
        understood.value = isFinal
            ? 'Opened ${p.fullName}'
            : 'Opening ${p.fullName}…';
        _openedNow = p;
        _history.add(_ref.read(shellCurrentTabProvider));
        DashboardActions.openPatient(_context(), p);
        return false;
      case VoiceIntent.addAppointment:
        _formOpenedNow = true;
        _start(VoiceIntent.addAppointment, p);
        _fill(cmd, isFinal: isFinal);
        _openAppointment(p);
        return true;
      case VoiceIntent.reschedule:
        _formOpenedNow = true;
        _start(VoiceIntent.reschedule, p);
        return _openReschedule(p, cmd: cmd);
      case VoiceIntent.editPatient:
        _formOpenedNow = true;
        _start(VoiceIntent.editPatient, p);
        _fill(cmd, isFinal: isFinal);
        _track(
          showDesktopAddEditPatientDialog(
            _context(),
            patient: p,
            repository: _ref.read(patientRepositoryProvider),
          ).then((saved) => saved == true),
        );
        return true;
      case VoiceIntent.markDone:
      case VoiceIntent.markMissed:
      case VoiceIntent.recordPayment:
      case VoiceIntent.addNote:
        // These change records: act on the final words only.
        if (!isFinal) {
          _acted = false;
          understood.value =
              '${VoiceController._label(intent)} · ${p.fullName}';
          return false;
        }
        switch (intent) {
          case VoiceIntent.markDone:
            await _setStatus(p, VisitStatus.completed);
          case VoiceIntent.markMissed:
            await _setStatus(p, VisitStatus.missed);
          case VoiceIntent.recordPayment:
            await _askPayment(p, cmd.payment ?? 0);
          default:
            await _addNote(p, cmd.notes ?? '');
        }
        return false;
      default:
        return false;
    }
  }

  /// Remembers the visit a voice booking just created (the newest one).
  Future<void> _rememberBooking(Patient p) async {
    final visits = await _ref
        .read(visitRepositoryProvider)
        .watchUpcomingVisits()
        .first;
    final mine = visits.where((v) => v.patientId == p.id).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (mine.isEmpty) return;
    _recent = (patient: p, visitId: mine.first.id, at: DateTime.now());
    _lastAction = (
      kind: 'booked',
      who: p.fullName,
      visitId: mine.first.id,
      patientId: p.id,
      oldStart: null,
    );
  }

  String _when(DateTime start) {
    final now = DateTime.now();
    final day = ApptsBuilder.sameDay(start, now)
        ? 'today'
        : ApptsBuilder.sameDay(start, now.add(const Duration(days: 1)))
        ? 'tomorrow'
        : DateFormat('EEE d MMM').format(start);
    return '$day ${VoiceController._fmtTime(TimeOfDay.fromDateTime(start))}';
  }

  void _openAppointment(Patient p) {
    _track(
      showDesktopScheduleVisitDialog(
        _context(),
        patient: p,
        visitRepository: _ref.read(visitRepositoryProvider),
        initialStart: _startTime,
      ),
    );
  }

  Future<bool> _openReschedule(
    Patient p, {
    String? visitId,
    VoiceCommand? cmd,
  }) async {
    final visits = await _ref.read(upcomingVisitsProvider.future);
    final mine = visits.where((v) => v.patientId == p.id);
    final visit =
        (visitId == null
            ? null
            : mine.where((v) => v.id == visitId).firstOrNull) ??
        mine.firstOrNull;
    if (visit == null) {
      understood.value = '${p.fullName} has no upcoming appointment';
      _open = null;
      _patient = null;
      return false;
    }
    _openVisitId = visit.id;
    _openVisitStart = visit.scheduledStart;
    if (cmd != null) _fill(cmd);
    final item = ApptsBuilder.items(
      visits: [visit],
      patients: [p],
      todaysQueue: const [],
      now: DateTime.now(),
    ).first;
    final ctx = _context();
    if (!ctx.mounted) return false;
    _track(
      showRescheduleVisitDialog(
        ctx,
        item: item,
        initialStart: _startTime,
      ).then((moved) => moved != null),
    );
    return true;
  }
}

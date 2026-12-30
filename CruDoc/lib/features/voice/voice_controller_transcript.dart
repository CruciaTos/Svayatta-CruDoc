part of 'voice_controller.dart';

extension _VoiceControllerTranscript on VoiceController {
  /// FAST STREAM (base.en, ~60ms):
  /// High-speed intent detection, navigation, and immediate form opening.
  Future<void> _onFastTranscript(VoiceTranscript t) async {
    final cmd = VoiceCommand.parse(t.text, DateTime.now());

    // A voice-ready form the doctor opened by hand: adopt it.
    final kind = VoiceBus.openKind.value;
    if (_open == null && kind != null) _adopt(kind);

    if (_tryTask(t) || _trySupplies(t)) return;

    // With a form open, a question on the pill (a spelling) is answered first.
    final pendingAsk = asking.value;
    if (_open != null && pendingAsk != null) {
      final i = _matchChoice(pendingAsk, cmd, t.text);
      if (i != null) return;
    }

    if (_open != null) {
      if (_switchTo != null) return;
      if (!_switchedPatient(cmd, false)) {
        // Fast stream only signals live speech / field mentions for UI dissolution.
        // Field values (names, phones, etc.) are populated by the accurate stream.
        VoiceBus.emit(VoiceFill(isFinal: false, rawText: t.text));
      }
      return;
    }

    // Any other dialog or sheet with inputs: what's said goes into it once
    // the accurate pass is final, so nothing opens behind it meanwhile.
    if (_otherForm()?.inPopup ?? false) return;

    if (_acted) return;

    // An answer to the question on the pill ("this month", "the second one", "yes").
    final question = asking.value;
    if (question != null) {
      const newCommand = {
        VoiceIntent.addPatient,
        VoiceIntent.addAppointment,
        VoiceIntent.reschedule,
        VoiceIntent.editPatient,
        VoiceIntent.openPatient,
      };
      final i = newCommand.contains(cmd.intent)
          ? null
          : _matchChoice(question, cmd, t.text);
      if (i != null) return;
    }

    if (_tryNavigate(t, cmd)) return;

    // The phone's quick model is weaker: a patient only opens from a sure
    // name said on two partials in a row; anything else waits for Sarvam's
    // words (see [EarlyActionPolicy]).
    if (SpeechEngine.onPhone && !_decide(t).acts) return;

    // "Rahul Patel tomorrow at 5" with no verb is a booking.
    var intent = cmd.intent;
    if (intent == VoiceIntent.none &&
        cmd.name.isNotEmpty &&
        (cmd.date != null || cmd.time != null) &&
        EarlyActionPolicy.nameStartsUtterance(t.text, cmd.name)) {
      intent = VoiceIntent.addAppointment;
    }
    // "The last patient", "the next patient" on their own: open them.
    if (intent == VoiceIntent.none &&
        VoiceController._patientRef(t.text) != null) {
      intent = (cmd.date != null || cmd.time != null)
          ? VoiceIntent.addAppointment
          : VoiceIntent.openPatient;
    }

    // "Nah, make it today 6 pm", "book his appointment to Friday" right after a booking.
    final recent = _recent;
    if (recent != null && _changesRecent(cmd, intent, t.text, recent)) {
      _acted = true;
      _focus = recent.patient;
      _formOpenedNow = true;
      _start(VoiceIntent.reschedule, recent.patient);
      await _openReschedule(recent.patient, visitId: recent.visitId, cmd: cmd);
      return;
    }

    // "His email is …", "her phone number is …" about the patient in focus.
    if (intent == VoiceIntent.none &&
        cmd.name.isEmpty &&
        _focus != null &&
        _refersBack(t.text, VoiceIntent.editPatient) &&
        (cmd.phone != null ||
            cmd.email != null ||
            cmd.dateOfBirth != null ||
            cmd.age != null ||
            cmd.notes != null ||
            cmd.conditions.isNotEmpty)) {
      intent = VoiceIntent.editPatient;
    }

    switch (intent) {
      case VoiceIntent.none:
      case VoiceIntent.confirm:
      case VoiceIntent.cancel:
        return;
      case VoiceIntent.cancelAppointment:
        await _askCancel(cmd, t);
      case VoiceIntent.markDone:
      case VoiceIntent.markMissed:
      case VoiceIntent.recordPayment:
      case VoiceIntent.addNote:
        await _withPatient(cmd, intent, false, t.text);
      case VoiceIntent.deletePatient:
      case VoiceIntent.deleteFile:
        return;
      case VoiceIntent.startConsultation:
        await _startConsultationVoice(cmd, t);
      case VoiceIntent.editPatient:
        await _withPatient(cmd, intent, false, t.text);
      case VoiceIntent.addPatient:
        _acted = true;
        _start(VoiceIntent.addPatient, null);
        _fill(cmd, isFinal: false, rawText: t.text);
        _track(
          showDesktopAddEditPatientDialog(
            _context(),
            repository: _ref.read(patientRepositoryProvider),
          ).then((saved) => saved == true),
        );
      case VoiceIntent.openPatient:
        await _withPatient(cmd, intent, false, t.text);
      case VoiceIntent.addAppointment:
      case VoiceIntent.reschedule:
        await _withPatient(cmd, intent, false, t.text);
    }
  }

  /// ACCURATE STREAM (large-v3-turbo, ~260ms partials + final pass):
  /// High-precision field values (name, phone, date, time, reason) and final saving.
  Future<void> _onAccurateTranscript(VoiceTranscript t) async {
    final cmd = VoiceCommand.parse(t.text, DateTime.now());
    _finalText = t.isFinal ? t.text : null;

    // "Stop listening" turns hands-free off.
    if (RegExp(
      r'\b(stop listening|turn off hands ?free|hands ?free off|go to sleep|stop hands ?free)\b',
    ).hasMatch(t.text.toLowerCase())) {
      if (t.isFinal) {
        await SpeechEngine.instance.setHandsFree(false);
        understood.value = 'Hands-free off';
      }
      return;
    }

    // A voice-ready form the doctor opened by hand: adopt it.
    final kind = VoiceBus.openKind.value;
    if (_open == null && kind != null) _adopt(kind);

    if (_tryTask(t) || _trySupplies(t)) return;

    // With a question or ask-card showing on the pill:
    final pendingAsk = asking.value;
    if (pendingAsk != null) {
      // If the ask-card was for a name disambiguation tie, check if the cleaner
      // accurate transcription resolves it automatically without requiring tap:
      if (cmd.name.isNotEmpty) {
        final match = matchPatient(cmd.name, _patients);
        if (match.isSure) {
          asking.value = null;
          if (_open != null) {
            if (_patient?.id != match.best!.id) {
              _patient = match.best;
              _focus = match.best;
              understood.value =
                  '${VoiceController._label(_open!)} · ${match.best!.fullName}';
            }
          } else {
            var intent = cmd.intent;
            if (intent == VoiceIntent.none &&
                (cmd.date != null || cmd.time != null)) {
              intent = VoiceIntent.addAppointment;
            } else if (intent == VoiceIntent.none) {
              intent = VoiceIntent.openPatient;
            }
            final opened = await _actOn(cmd, intent, match.best!, t.isFinal);
            if (opened &&
                t.isFinal &&
                intent != VoiceIntent.openPatient &&
                cmd.confirmAtEnd) {
              unawaited(_confirmWhenReady());
            }
            return;
          }
        }
      }

      // Check if user answered the question ("the second one", "yes", etc.)
      final i = _matchChoice(pendingAsk, cmd, t.text);
      if (i != null) {
        if (t.isFinal ||
            (pendingAsk.early && _pickStable.confirm('pick|$i', fast: false))) {
          await pickChoice(i);
        }
        return;
      }
      if (t.isFinal) asking.value = null;
    }

    if (_open != null) {
      if (_switchTo != null) return;
      final early = _decide(t, formOpen: true);
      if (t.isFinal && cmd.intent == VoiceIntent.confirm) {
        _confirm();
      } else if (t.isFinal && cmd.intent == VoiceIntent.cancel) {
        VoiceBus.emit(const VoiceCancel());
      } else if (!_switchedPatient(
        cmd,
        t.isFinal,
        to: early.kind == EarlyKind.switchPatient ? early.patient : null,
      )) {
        // High accuracy progressive field fill
        _fill(
          cmd,
          isFinal: t.isFinal,
          rawText: t.text,
          settled: t.settled,
        );
        if (t.isFinal) {
          if (cmd.confirmAtEnd) {
            unawaited(_confirmWhenReady());
          }
          _askSpelling();
        }
      }
      return;
    }

    // Fields tucked behind "+" aren't built, so voice couldn't fill them.
    if (t.isFinal && !_acted && CruMoreFields.openAll()) {
      await WidgetsBinding.instance.endOfFrame;
    }
    final form = _otherForm();
    if (form != null &&
        (form.inPopup ||
            (VoiceController._isUndo(t.text) && _forms.canUndo) ||
            form.fields.any(
              (f) => VoiceFormFiller.mentions(t.text, f.label),
            ))) {
      if (t.isFinal && !_acted) {
        _acted = true;
        await _fillOtherForm(form, t.text, cmd);
      }
      return;
    }

    if (!_acted && VoiceController._isUndo(t.text)) {
      if (t.isFinal) {
        _acted = true;
        await _undo();
      }
      return;
    }

    if (_acted) {
      // The accurate final pass heard a different patient than the quick
      // live pass that opened this one: open the right one.
      // Later words (a partial heard twice on the phone, or the final)
      // resolved to someone else: open them instead. The final wins.
      final opened = _openedNow;
      final early = _decide(t);
      var to = early.kind == EarlyKind.switchPatient ? early.patient : null;
      if (to == null && t.isFinal && cmd.name.isNotEmpty) {
        final m = matchPatient(cmd.name, _patients);
        if (m.isSure) to = m.best;
      }
      if (opened != null && to != null && to.id != opened.id) {
        _openedNow = to;
        _focus = to;
        understood.value = t.isFinal
            ? 'Opened ${to.fullName}'
            : 'Opening ${to.fullName}…';
        DashboardActions.openPatient(_context(), to);
      }
      return;
    }

    // Fast stream didn't act: fall back to executing from accurate stream
    final question = asking.value;
    if (question != null) {
      const newCommand = {
        VoiceIntent.addPatient,
        VoiceIntent.addAppointment,
        VoiceIntent.reschedule,
        VoiceIntent.editPatient,
        VoiceIntent.openPatient,
      };
      final i = newCommand.contains(cmd.intent)
          ? null
          : _matchChoice(question, cmd, t.text);
      if (i != null) {
        if (t.isFinal ||
            (question.early && _pickStable.confirm('pick|$i', fast: false))) {
          await pickChoice(i);
        }
        return;
      }
      if (t.isFinal) asking.value = null;
    }

    if (_tryNavigate(t, cmd)) return;

    var intent = cmd.intent;
    if (intent == VoiceIntent.none &&
        cmd.name.isNotEmpty &&
        (cmd.date != null || cmd.time != null) &&
        EarlyActionPolicy.nameStartsUtterance(t.text, cmd.name)) {
      intent = VoiceIntent.addAppointment;
    }
    if (intent == VoiceIntent.none &&
        VoiceController._patientRef(t.text) != null) {
      intent = (cmd.date != null || cmd.time != null)
          ? VoiceIntent.addAppointment
          : VoiceIntent.openPatient;
    }

    final recent = _recent;
    if (recent != null && _changesRecent(cmd, intent, t.text, recent)) {
      _acted = true;
      _focus = recent.patient;
      _formOpenedNow = true;
      _start(VoiceIntent.reschedule, recent.patient);
      final opened = await _openReschedule(
        recent.patient,
        visitId: recent.visitId,
        cmd: cmd,
      );
      if (opened && t.isFinal && cmd.confirmAtEnd) {
        unawaited(_confirmWhenReady());
      }
      return;
    }

    if (intent == VoiceIntent.none &&
        cmd.name.isEmpty &&
        _focus != null &&
        _refersBack(t.text, VoiceIntent.editPatient) &&
        (cmd.phone != null ||
            cmd.email != null ||
            cmd.dateOfBirth != null ||
            cmd.age != null ||
            cmd.notes != null ||
            cmd.conditions.isNotEmpty)) {
      intent = VoiceIntent.editPatient;
    }

    switch (intent) {
      case VoiceIntent.none:
        if (!t.isFinal) return;
        if (t.text.trim().isEmpty) {
          _nothingHeard(t);
          return;
        }
        _acted = true;
        final named = cmd.name.isEmpty
            ? null
            : matchPatient(cmd.name, _patients);
        if (named != null && named.score >= 0.6) {
          // Someone's name, and nothing to do with them.
          understood.value = named.isSure
              ? 'What about ${named.best!.fullName}? '
                    'Say "open", "book" or "edit" first'
              : VoiceAiBridge.notUnderstood;
          return;
        }
        // Hands-free also hears the room: a stray "oh" gets no answer.
        if (SpeechEngine.instance.handsFree &&
            t.text.trim().split(RegExp(r'\s+')).length < 3) {
          return;
        }
        if (!await _semanticNavigate(t.text)) {
          unawaited(_aiAgent.handle(t.text));
        }
        return;
      case VoiceIntent.confirm:
      case VoiceIntent.cancel:
        return;
      case VoiceIntent.cancelAppointment:
        await _askCancel(cmd, t);
      case VoiceIntent.markDone:
      case VoiceIntent.markMissed:
      case VoiceIntent.recordPayment:
      case VoiceIntent.addNote:
        await _withPatient(cmd, intent, t.isFinal, t.text);
      case VoiceIntent.deletePatient:
        await _deletePatientVoice(cmd, t);
      case VoiceIntent.deleteFile:
        await _deleteFileVoice(cmd, t);
      case VoiceIntent.startConsultation:
        await _startConsultationVoice(cmd, t);
      case VoiceIntent.editPatient:
        final opened = await _withPatient(cmd, intent, t.isFinal, t.text);
        if (opened && t.isFinal && cmd.confirmAtEnd) {
          unawaited(_confirmWhenReady());
        }
      case VoiceIntent.addPatient:
        _acted = true;
        _start(VoiceIntent.addPatient, null);
        _fill(cmd, isFinal: t.isFinal, rawText: t.text);
        _track(
          showDesktopAddEditPatientDialog(
            _context(),
            repository: _ref.read(patientRepositoryProvider),
          ).then((saved) => saved == true),
        );
        if (t.isFinal) {
          if (cmd.confirmAtEnd) {
            unawaited(_confirmWhenReady());
          }
          _askSpelling();
        }
      case VoiceIntent.openPatient:
        await _withPatient(cmd, intent, t.isFinal, t.text);
      case VoiceIntent.addAppointment:
      case VoiceIntent.reschedule:
        final opened = await _withPatient(cmd, intent, t.isFinal, t.text);
        if (opened && t.isFinal && cmd.confirmAtEnd) {
          unawaited(_confirmWhenReady());
        }
    }
  }

  /// Talked, but no words came of it. Not for a tap on the talk key (never
  /// sent off, so it has no timing) or a noise while hands-free.
  void _nothingHeard(VoiceTranscript t) {
    if (t.latencyMs == null || SpeechEngine.instance.handsFree) return;
    understood.value = "Didn't catch that. Try again";
  }

  /// [to]: [EarlyActionPolicy] saw later words resolve to someone else than
  /// the patient this form was opened for (also for Edit patient).
  bool _switchedPatient(VoiceCommand cmd, bool isFinal, {Patient? to}) {
    final booking =
        _open == VoiceIntent.addAppointment || _open == VoiceIntent.reschedule;
    if (!booking && !(to != null && _open == VoiceIntent.editPatient)) {
      return false;
    }
    var next = to;
    if (next == null) {
      final selfCorrect = isFinal && _formOpenedNow;
      if (!(cmd.corrected || selfCorrect) || cmd.name.isEmpty) return false;
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) return false;
      next = m.best;
    }
    if (next == null || next.id == _patient?.id) return false;
    _date = cmd.date ?? _date;
    _time = cmd.time ?? _time;
    _switchTo = next;
    _focus = next;
    understood.value = '${VoiceController._label(_open!)} · ${next.fullName}';
    VoiceBus.emit(const VoiceCancel());
    return true;
  }

  /// Saves once the form is on screen and has taken what was said.
  Future<void> _confirmWhenReady() async {
    for (var i = 0; i < 60 && !VoiceBus.formReady.value; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_open != null) _confirm();
  }
}

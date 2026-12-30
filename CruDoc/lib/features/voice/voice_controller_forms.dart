part of 'voice_controller.dart';

const _fieldsKinds = {'item', 'transaction', 'invoice'};
const _moneyKeys = {'amount', 'unitPrice', 'discount'};

extension _VoiceControllerForms on VoiceController {
  // ── Careful reading ──────────────────────────────────────────────────

  /// Reads [text] for the open patient or appointment form and sends the
  /// result as a corrected fill. [rule] is what the keyword rules made of
  /// it; the model's values win, the rules' fill the gaps, and if the model
  /// can't answer the rules' fill is re-sent as final.
  void _readCarefully(VoiceCommand rule, String text) {
    final open = _open;
    final form = switch (open) {
      VoiceIntent.addPatient || VoiceIntent.editPatient => VoiceForm.patient,
      VoiceIntent.addAppointment ||
      VoiceIntent.reschedule => VoiceForm.appointment,
      _ => null,
    };
    if (open == null || form == null || text.trim().isEmpty) return;
    final id = ++_readingId;
    final run = () async {
      final ai = await _ai.read(
        form,
        text,
        now: DateTime.now(),
        current: VoiceBus.formValues?.call() ?? const {},
      );
      if (id != _readingId || _open != open) return;
      final cmd = ai == null ? rule : _withAi(rule, ai, form);
      _fill(cmd, isFinal: true, rawText: text, corrected: true);
    }();
    _reading = run.whenComplete(() {
      if (id == _readingId) _reading = null;
    });
  }

  /// [rule] with the model's reading laid over it.
  VoiceCommand _withAi(
    VoiceCommand rule,
    Map<String, dynamic> ai,
    VoiceForm form,
  ) {
    final patient = form == VoiceForm.patient;
    final time = AiValue.time(ai['time']);
    final first = AiValue.str(ai['firstName']);
    final last = AiValue.str(ai['lastName']);
    return VoiceCommand(
      intent: rule.intent,
      // Left-over words are only a name when the model found none: "her
      // phone is…" mustn't rename anyone.
      name: patient ? '' : rule.name,
      corrected: rule.corrected,
      confirmAtEnd: rule.confirmAtEnd,
      otherNames: rule.otherNames,
      firstName: patient ? first : rule.firstName,
      lastName: patient ? last : rule.lastName,
      // Days are worked out on the phone; the model only fills a gap.
      date: rule.date ?? AiValue.date(ai['date']),
      time: time == null
          ? rule.time
          : TimeOfDay(hour: time.$1, minute: time.$2),
      age: AiValue.integer(ai['age']) ?? rule.age,
      dateOfBirth: AiValue.date(ai['dateOfBirth']) ?? rule.dateOfBirth,
      gender: AiValue.str(ai['gender']) ?? rule.gender,
      phone: VoiceController._digits(AiValue.str(ai['phone'])) ?? rule.phone,
      email: AiValue.str(ai['email']) ?? rule.email,
      conditions: patient ? AiValue.strings(ai['conditions']) : const [],
      notes: switch (AiValue.str(ai['notes'])) {
        final n? => n.startsWith('•') ? n : '• $n',
        null => rule.notes,
      },
      balance: AiValue.number(ai['balance']) ?? rule.balance,
      reason:
          AiValue.str(ai['reason']) ??
          rule.reason ??
          (patient || rule.conditions.isEmpty
              ? null
              : rule.conditions.join(', ')),
      durationMinutes:
          AiValue.integer(ai['durationMinutes']) ?? rule.durationMinutes,
      homeVisit: AiValue.boolean(ai['homeVisit']) ?? rule.homeVisit,
      address: AiValue.str(ai['address']) ?? rule.address,
      sendWhatsApp: AiValue.boolean(ai['sendWhatsApp']) ?? rule.sendWhatsApp,
      addToQueue: AiValue.boolean(ai['addToQueue']) ?? rule.addToQueue,
      slot: time != null ? null : AiValue.str(ai['slot']) ?? rule.slot,
      phoneEnding: rule.phoneEnding,
      shiftMinutes: AiValue.integer(ai['shiftMinutes']) ?? rule.shiftMinutes,
      payment: rule.payment,
    );
  }

  // ── Forms filled by reading: inventory item, payment, invoice ─────────

  VoiceForm? get _fieldsForm {
    final kind = VoiceBus.openKind.value;
    return _fieldsKinds.contains(kind) ? VoiceForm.ofKind(kind) : null;
  }

  Future<void> _onFieldsTranscript(VoiceForm form, VoiceTranscript t) async {
    if (t.source == 'fast') return;
    // What is said with its own cue fills in while it is being said; the
    // final words are read again below.
    if (!t.isFinal) {
      if (_utteranceDone) return;
      _armSettle(t);
      _fillFromRules(form, t.text, live: !t.settled);
      return;
    }
    _utteranceDone = true;
    _settle?.cancel();
    final s = t.text.toLowerCase();
    if (RegExp(
      r'\b(stop listening|turn off hands ?free|hands ?free off|go to sleep|stop hands ?free)\b',
    ).hasMatch(s)) {
      await SpeechEngine.instance.setHandsFree(false);
      understood.value = 'Hands-free off';
      return;
    }
    final cmd = VoiceCommand.parse(t.text, DateTime.now());
    switch (cmd.intent) {
      case VoiceIntent.confirm:
        _confirmFields();
      case VoiceIntent.cancel:
        VoiceBus.emit(const VoiceCancel());
        understood.value = null;
      default:
        // The words that opened the form, and nothing for it yet.
        if (form == VoiceForm.item &&
            !EarlyActionPolicy.hasDetails(t.text, 'action.addItem')) {
          return;
        }
        _fillFields(form, t.text, thenSave: cmd.confirmAtEnd);
    }
  }

  /// Sends the open [form] what the on-device rules read in [text], if that is
  /// more than they had already read. Returns what they read.
  Map<String, dynamic> _fillFromRules(
    VoiceForm form,
    String text, {
    bool live = false,
  }) {
    final before = _fieldsBefore ??= VoiceBus.formValues?.call() ?? const {};
    final values = switch (form) {
      VoiceForm.item => readItemFields(text, current: before, live: live),
      VoiceForm.transaction => readPaymentFields(
        text,
        now: DateTime.now(),
        current: before,
        choices: VoiceBus.formChoices?.call() ?? const {},
        live: live,
      ),
      // An invoice adds lines rather than replacing them: read once, whole.
      _ => const <String, dynamic>{},
    };
    if (values.isEmpty) return values;
    final key = jsonEncode(values);
    if (key != _fieldsSent) {
      _fieldsSent = key;
      VoiceBus.emit(VoiceFields(values));
      understood.value = [_formLabel(form), ..._summary(values)].join(' · ');
    }
    return values;
  }

  /// Reads [text] into the [form] on screen (or about to open).
  void _fillFields(VoiceForm form, String text, {bool thenSave = false}) {
    final id = ++_readingId;
    final label = _formLabel(form);
    understood.value = '$label · reading…';
    final run = () async {
      // Opened by this utterance: let it come up, so its lists and
      // values go along with the words.
      for (var i = 0; i < 40 && _fieldsForm != form; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      // On the form at once; the model's reading corrects it when it comes.
      final rules = _fieldsForm == form
          ? _fillFromRules(form, text)
          : const <String, dynamic>{};
      final ai = await _ai.read(
        form,
        text,
        now: DateTime.now(),
        current: VoiceBus.formValues?.call() ?? const {},
        choices: VoiceBus.formChoices?.call() ?? const {},
      );
      if (id != _readingId) return;
      if (ai == null) {
        // Only the rules' reading: never saved without a look.
        understood.value = rules.isEmpty
            ? "$label · couldn't read that, try again or type it"
            : [
                label,
                ..._summary(rules),
                if (thenSave) 'check it, then say confirm',
              ].join(' · ');
        return;
      }
      final values = {
        for (final e in ai.entries)
          if (_isSaid(e.value)) e.key: e.value,
        // Heard with its own cue: the phone's reading stands.
        for (final key in const ['unit', 'expiryDate', 'date'])
          if (rules.containsKey(key)) key: rules[key],
      };
      if (values.isEmpty && rules.isNotEmpty) {
        understood.value = [label, ..._summary(rules)].join(' · ');
        return;
      }
      if (values.isEmpty) {
        understood.value = '$label · no details heard';
        return;
      }
      VoiceBus.emit(VoiceFields(values));
      understood.value = [
        label,
        ..._summary({...rules, ...values}),
      ].join(' · ');
      if (thenSave) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        _reading = null;
        _confirmFields();
      }
    }();
    _reading = run.whenComplete(() {
      if (id == _readingId) _reading = null;
    });
  }

  static bool _isSaid(Object? v) => switch (v) {
    null => false,
    String() => v.trim().isNotEmpty && v.trim().toLowerCase() != 'null',
    List() => v.isNotEmpty,
    _ => true,
  };

  void _confirmFields() {
    final reading = _reading;
    if (reading != null) {
      understood.value = 'Saving after reading…';
      unawaited(reading.then((_) => _confirmFields()));
      return;
    }
    if (_fieldsForm == null) return;
    if (VoiceBus.missing.value.isNotEmpty) {
      understood.value =
          "Can't save yet · say the ${VoiceBus.missing.value.join(', ')}";
      return;
    }
    understood.value = 'Saving…';
    VoiceBus.emit(const VoiceConfirm());
  }

  static String _formLabel(VoiceForm form) => switch (form) {
    VoiceForm.item => 'Add item',
    VoiceForm.transaction => 'Payment',
    VoiceForm.invoice => 'Invoice',
    VoiceForm.patient => 'Patient',
    VoiceForm.appointment => 'Appointment',
  };

  /// "Paracetamol 500mg · 100 · ₹2", for the strip.
  static List<String> _summary(Map<String, dynamic> values) => [
    for (final MapEntry(:key, :value) in values.entries)
      switch (value) {
        List() => '${value.length} $key',
        num() when _moneyKeys.contains(key) =>
          '₹${value % 1 == 0 ? value.toInt() : value}',
        num() => key == 'stock' ? '$value in stock' : '$key $value',
        _ => '$value',
      },
  ];

  // ── Spelling of a new patient's name ─────────────────────────────────

  /// Ways [word] could be written: as heard, as another patient writes a
  /// name that sounds the same, and the common Indian variants (Samir /
  /// Sameer, Puja / Pooja, Preeti / Priti). Heard first; at most three.
  List<String> _spellings(String word) {
    final w = word.toLowerCase();
    final out = <String>[w];
    void add(String v) {
      if (v != w && v.length > 2 && !out.contains(v)) out.add(v);
    }

    for (final p in _patients) {
      for (final part in p.fullName.toLowerCase().split(' ')) {
        if (soundsAlike(part, w) && part != w) add(part);
      }
    }
    if (w.contains('ee')) add(w.replaceFirst('ee', 'i'));
    if (w.contains('oo')) add(w.replaceFirst('oo', 'u'));
    if (w.contains('aa')) add(w.replaceFirst('aa', 'a'));
    // Preethi / Preeti; not Smith / Smit.
    if (RegExp('th[aeiou]').hasMatch(w)) add(w.replaceFirst('th', 't'));
    // "samir" → "sameer", "sunil" → "suneel": an i before the last
    // consonant; "puja" → "pooja": a u before the last syllable.
    final i = RegExp(r'[^aeiou]i[^aeiou]$').firstMatch(w);
    if (i != null) {
      add('${w.substring(0, i.start + 1)}ee${w.substring(i.start + 2)}');
    }
    final u = RegExp(r'[^aeiou]u[^aeiou]a$').firstMatch(w);
    if (u != null) {
      add('${w.substring(0, u.start + 1)}oo${w.substring(u.start + 2)}');
    }
    return out.take(3).toList();
  }

  /// After a new patient's name is heard, asks how an ambiguous part is
  /// spelled: first name, then surname.
  void _askSpelling() {
    final name = _newName;
    if (_open != VoiceIntent.addPatient || name == null) return;
    if (asking.value != null) return;
    final parts = name.split(' ');
    for (var k = 0; k < parts.length && k < 2; k++) {
      final part = k == 0 ? parts.first : parts.sublist(1).join(' ');
      if (part.contains(' ') || _spellAsked.contains(part.toLowerCase())) {
        continue;
      }
      final options = _spellings(part);
      _spellAsked.add(part.toLowerCase());
      if (options.length < 2) continue;
      final taken = {
        for (final p in _patients)
          for (final w in p.fullName.toLowerCase().split(' ')) w,
      };
      _ask(
        'How is "${VoiceController._title(part)}" spelled?',
        [
          for (var i = 0; i < options.length; i++)
            VoiceChoice(
              VoiceController._title(options[i]),
              detail: i == 0
                  ? 'as heard'
                  : taken.contains(options[i])
                  ? 'as another patient writes it'
                  : null,
              words: [options[i]],
            ),
        ],
        (i) async {
          final chosen = VoiceController._title(options[i]);
          final now = (_newName ?? name).split(' ');
          if (k == 0) {
            now[0] = chosen;
          } else {
            now
              ..removeRange(1, now.length)
              ..add(chosen);
          }
          _newName = now.join(' ');
          VoiceBus.emit(
            VoiceFill(
              firstName: k == 0 ? chosen : null,
              lastName: k == 0 ? null : chosen,
            ),
          );
          understood.value = 'Add patient · $_newName';
          _askSpelling();
        },
      );
      return;
    }
  }

  // ── Forms opened by hand & other forms ───────────────────────────────

  void _adopt(String kind) {
    final intent = switch (kind) {
      'addPatient' => VoiceIntent.addPatient,
      'editPatient' => VoiceIntent.editPatient,
      'reschedule' => VoiceIntent.reschedule,
      'appointment' => VoiceIntent.addAppointment,
      // The scribe isn't a form voice fills: it writes down the
      // consultation itself.
      _ => null,
    };
    if (intent == null) return;
    _start(intent, null);
    _adopted = true;
  }

  /// The form on screen that isn't one of voice's own (patient,
  /// appointment) forms, if it has inputs voice can fill — or one voice
  /// won't fill, so it can say why.
  VoiceFormScan? _otherForm() {
    if (_open != null || VoiceBus.openKind.value != null) return null;
    try {
      final scan = VoiceFormScan.of(_context());
      return scan.isEmpty ? null : scan;
    } catch (e) {
      debugPrint('[Voice] Form scan failed: $e');
      return null;
    }
  }

  Future<void> _fillOtherForm(
    VoiceFormScan form,
    String text,
    VoiceCommand cmd,
  ) async {
    if (VoiceController._isUndo(text)) {
      final n = _forms.undo();
      understood.value = n == 0
          ? 'Nothing to undo'
          : 'Put back ${n == 1 ? '1 field' : '$n fields'}';
      return;
    }
    final words = text.trim().split(RegExp(r'\s+')).length;
    if (form.inPopup && cmd.intent == VoiceIntent.cancel && words <= 4) {
      // The form's own close: it still asks before discarding edits.
      await form.route?.navigator?.maybePop();
      understood.value = 'Closed';
      return;
    }
    if (cmd.intent == VoiceIntent.confirm && words <= 4) {
      understood.value =
          "Voice doesn't save this form · check it, then tap Save";
      return;
    }
    if (form.blockedReason != null) {
      understood.value = form.blockedReason;
      return;
    }
    understood.value = 'Filling the form…';
    final result = await _forms.fill(text, form);
    understood.value = result.summary;
  }

  void _start(VoiceIntent intent, Patient? p) {
    _open = intent;
    _patient = p;
    _date = null;
    _time = null;
    _newName = null;
    _spellAsked.clear();
    _notesBefore = '';
    _notesNow = null;
    VoiceBus.last = null;
    VoiceBus.missing.value = const [];
  }

  /// Sends what was heard to the open form and updates the strip.
  void _fill(
    VoiceCommand cmd, {
    bool isFinal = false,
    String? rawText,
    bool corrected = false,
    bool settled = false,
  }) {
    final open = _open!;
    var date = cmd.date;
    var time = cmd.time;
    String? slotNote;
    final booking =
        open == VoiceIntent.addAppointment || open == VoiceIntent.reschedule;
    final shift = cmd.shiftMinutes;
    final base = _shiftBase ?? _openVisitStart;
    if (open == VoiceIntent.reschedule &&
        shift != null &&
        time == null &&
        base != null) {
      final moved = base.add(Duration(minutes: shift));
      date = ApptsBuilder.dateOnly(moved);
      time = TimeOfDay.fromDateTime(moved);
      slotNote = '${shift > 0 ? '+' : '−'}${shift.abs()} min';
    }
    if (booking && time == null && cmd.slot != null) {
      final found = _findSlot(
        date ?? _date,
        cmd.slot!,
        excludeVisitId: open == VoiceIntent.reschedule ? _openVisitId : null,
      );
      if (found != null) {
        date = ApptsBuilder.dateOnly(found);
        time = TimeOfDay.fromDateTime(found);
        slotNote = 'first free slot';
      }
    }
    _date = date ?? _date;
    _time = time ?? _time;

    // New patient's name: said explicitly ("surname Shah"), or the
    // left-over words of the utterance that asked to add them. Left-over
    // words later on ("…born in 1990") must not overwrite the name.
    String? first = cmd.firstName, last = cmd.lastName;
    if (open == VoiceIntent.addPatient &&
        first == null &&
        last == null &&
        cmd.name.isNotEmpty &&
        (cmd.intent == VoiceIntent.addPatient ||
            cmd.corrected ||
            _newName == null)) {
      final words = cmd.name.split(' ').map(VoiceController._title).toList();
      first = words.first;
      last = words.length > 1 ? words.sublist(1).join(' ') : null;
    }
    // A later "S A M I R" (or a re-said "Sameer") fixes the part of the
    // name it sounds like, instead of being ignored or added.
    final said = cmd.name.trim();
    if (open == VoiceIntent.addPatient &&
        first == null &&
        last == null &&
        _newName != null &&
        said.isNotEmpty &&
        !said.contains(' ')) {
      final parts = _newName!.split(' ');
      final lastPart = parts.length > 1 ? parts.sublist(1).join(' ') : '';
      if (soundsAlike(parts.first.toLowerCase(), said)) {
        first = VoiceController._title(said);
      } else if (lastPart.isNotEmpty &&
          soundsAlike(lastPart.toLowerCase(), said)) {
        last = VoiceController._title(said);
      }
    }
    if (open == VoiceIntent.addPatient && (first != null || last != null)) {
      final parts = (_newName ?? '').split(' ');
      final f = first ?? (parts.first.isEmpty ? null : parts.first);
      final l = last ?? (parts.length > 1 ? parts.sublist(1).join(' ') : null);
      _newName = [f, l].whereType<String>().join(' ');
    }

    if (cmd.notes != null) _notesNow = cmd.notes;
    final notes = _notesNow == null
        ? null
        : VoiceController._joinNotes(_notesBefore, _notesNow!);

    // Other patients booked together, for a new appointment.
    final others = <Patient>[];
    if (open == VoiceIntent.addAppointment) {
      for (final n in [cmd.name, ...cmd.otherNames]) {
        if (n.length < 3) continue;
        final m = matchPatient(n, _patients);
        if (m.isSure && m.best!.id != _patient?.id) others.add(m.best!);
      }
    }
    // "Suffering from tooth pain" is the visit reason on an appointment.
    final reason =
        cmd.reason ??
        (open != VoiceIntent.addPatient && cmd.conditions.isNotEmpty
            ? cmd.conditions.join(', ')
            : null);

    VoiceBus.emit(
      VoiceFill(
        rawText: rawText,
        isFinal: isFinal,
        settled: settled,
        date: date,
        time: time,
        firstName: first,
        lastName: last,
        age: cmd.age,
        dateOfBirth: cmd.dateOfBirth,
        gender: cmd.gender,
        phone: cmd.phone,
        email: cmd.email,
        conditions: cmd.conditions,
        notes: notes,
        balance: cmd.balance,
        reason: reason,
        durationMinutes: cmd.durationMinutes,
        homeVisit: cmd.homeVisit,
        address: cmd.address,
        sendWhatsApp: cmd.sendWhatsApp,
        addToQueue: cmd.addToQueue,
        others: others,
        corrected: corrected,
      ),
    );
    // Once the doctor stops, read the whole sentence again, carefully.
    final words = rawText ?? _finalText;
    if (isFinal && !corrected && words != null) _readCarefully(cmd, words);

    // The strip: who, when, then what this utterance just added.
    final dupes = open == VoiceIntent.addPatient && _newName != null
        ? _patients
              .where(
                (p) =>
                    p.fullName.trim().toLowerCase() ==
                    _newName!.trim().toLowerCase(),
              )
              .toList()
        : const <Patient>[];
    final heard = <String>[
      if (dupes.isNotEmpty)
        'already have ${dupes.length == 1 ? 'a' : dupes.length} $_newName '
            '(${_describe(dupes.first)})',
      ?slotNote,
      if (cmd.dateOfBirth != null)
        'born ${DateFormat('d MMM y').format(cmd.dateOfBirth!)}'
      else if (cmd.age != null)
        '${cmd.age} yrs',
      ?cmd.gender,
      ?cmd.phone,
      ?cmd.email,
      ...cmd.conditions,
      if (cmd.notes != null) 'note added',
      if (cmd.balance != null) '₹${cmd.balance!.toStringAsFixed(0)}',
      if (cmd.durationMinutes != null) '${cmd.durationMinutes} min',
      ?reason,
      if (cmd.homeVisit != null) cmd.homeVisit! ? 'home visit' : 'in clinic',
      if (cmd.address != null) 'address set',
      if (cmd.sendWhatsApp != null)
        cmd.sendWhatsApp! ? 'WhatsApp on' : 'no WhatsApp',
      if (cmd.addToQueue != null) cmd.addToQueue! ? 'add to queue' : 'no queue',
      for (final o in others) '+ ${o.fullName}',
    ];
    understood.value = [
      VoiceController._label(open),
      if (_patient != null) _patient!.fullName,
      ?_newName,
      if (_date != null) DateFormat('EEE d MMM').format(_date!),
      if (_time != null) VoiceController._fmtTime(_time!),
      ...heard,
    ].join(' · ');
    _updateReady();
  }

  void _confirm() {
    final reading = _reading;
    if (reading != null) {
      understood.value = 'Checking what was said…';
      unawaited(
        reading.then((_) {
          if (_open != null) _confirm();
        }),
      );
      return;
    }
    if (VoiceBus.missing.value.isNotEmpty) {
      _onRefused();
      return;
    }
    understood.value = 'Saving…';
    VoiceBus.emit(const VoiceConfirm());
    // Still open a moment later: a field failed the form's own checks.
    _saveCheck?.cancel();
    _saveCheck = Timer(const Duration(milliseconds: 2500), () {
      if (_open != null && understood.value == 'Saving…') {
        understood.value = "Couldn't save yet · check the highlighted field";
      }
    });
  }

  /// Clears voice state once the form closes, however it closed.
  void _track(Future<bool> closed) {
    final who = _patient?.fullName ?? _newName;
    closed
        .then((saved) {
          if (_switchTo != null) return;
          if (saved && _open == VoiceIntent.addPatient) _focusName = _newName;
          final booked = _patient;
          if (saved && booked != null) {
            if (_open == VoiceIntent.addAppointment) {
              unawaited(_rememberBooking(booked));
            } else if (_open == VoiceIntent.reschedule &&
                _openVisitId != null) {
              _recent = (
                patient: booked,
                visitId: _openVisitId!,
                at: DateTime.now(),
              );
              _lastAction = (
                kind: 'moved',
                who: booked.fullName,
                visitId: _openVisitId,
                patientId: booked.id,
                oldStart: _openVisitStart,
              );
            }
          }
          understood.value = saved ? ['Saved', ?who].join(' · ') : 'Cancelled';
        })
        .whenComplete(() {
          final next = _switchTo;
          if (next != null) {
            _switchTo = null;
            _patient = next;
            if (_open == VoiceIntent.reschedule) {
              unawaited(_openReschedule(next));
            } else if (_open == VoiceIntent.editPatient) {
              _track(
                showDesktopAddEditPatientDialog(
                  _context(),
                  patient: next,
                  repository: _ref.read(patientRepositoryProvider),
                ).then((saved) => saved == true),
              );
            } else {
              _openAppointment(next);
            }
            return;
          }
          _saveCheck?.cancel();
          ready.value = false;
          hint.value = null;
          _open = null;
          _patient = null;
          _notesBefore = '';
          _notesNow = null;
          VoiceBus.last = null;
        });
  }
}

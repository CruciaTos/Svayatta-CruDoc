part of 'voice_controller.dart';

/// "3 needles and 2 wipes used for Smit": written into the patient's session
/// and taken off the stock. It waits for the final words, and can be undone.
extension _VoiceControllerSupplies on VoiceController {
  SuppliesUsed get _supplies => SuppliesUsed(_ref.read, _ref.invalidate);

  /// Names the clinic uses, ready before the words arrive.
  Future<void> _prepareSupplies() async {
    if (!_ref.read(clinicCanProvider(ClinicPermission.clinicalEdit))) {
      _catalog = null;
      return;
    }
    try {
      final c = _catalog = await _supplies.catalog();
      SpeechEngine.instance.hints = [
        for (final p in _patients) p.fullName.trim(),
        ...c.names.take(40),
      ];
    } catch (e) {
      debugPrint('[Voice] Supplies not ready: $e');
    }
  }

  SpokenSupplies? _heardSupplies(VoiceTranscript t) {
    final c = _catalog;
    if (c == null || _open != null) return null;
    final s = readSupplies(t.text, c);
    if (s == null) return null;
    final stranger =
        s.who.isNotEmpty && matchPatient(s.who, _patients).score < 0.7;
    // Never said to be used, and on nobody known: some other command.
    if (!s.said && stranger) return null;
    // In a pop-up the words may be a note being dictated: only a plain
    // "3 needles used" is taken from it.
    if (_otherForm()?.inPopup ?? false) {
      final known = s.items.every((i) => i.matches.isNotEmpty);
      if (!known || stranger) {
        return null;
      }
    }
    return s;
  }

  /// True when [t] was about supplies, and is dealt with.
  bool _trySupplies(VoiceTranscript t) {
    final s = _heardSupplies(t);
    if (s == null) return false;
    if (!t.isFinal || t.source == 'fast') {
      understood.value = [
        for (final i in s.items)
          '${i.supply.name}${i.qty == null ? '' : ' ${i.qty}'}',
      ].join(' · ');
      return true;
    }
    _acted = true;
    asking.value = null;
    unawaited(_suppliesFor(s));
    return true;
  }

  Future<void> _suppliesFor(SpokenSupplies s) async {
    final open = s.items.where((i) => i.needsNumber).firstOrNull;
    if (open != null) {
      final name = open.supply.name.toLowerCase();
      understood.value = open.pack.isEmpty
          ? 'How many $name? Say it again with the number'
          : 'How many $name in all? Say the pieces, not the ${open.pack}';
      return;
    }
    if (s.who.isNotEmpty) {
      final m = matchPatient(s.who, _patients);
      if (m.isSure) return _chooseSupplies(m.best!, s);
      if (m.best != null && m.score >= 0.7) {
        final tied = m.tied.take(4).toList();
        final now = tied.where((p) => p.id == _focus?.id).firstOrNull;
        if (now != null) return _chooseSupplies(now, s);
        return _askPatient(tied, (p) => _chooseSupplies(p, s));
      }
      understood.value = 'No patient called "${s.who}"';
      return;
    }
    // Nobody named: whoever is on the screen, else was just dealt with.
    final id = _ref.read(patientsListControllerProvider).detailsId;
    final p = (id == null ? null : _byId(id)) ?? _focus;
    if (p != null) return _chooseSupplies(p, s);
    final today = await _ref.read(todaysVisitsProvider.future);
    final ids = {
      for (final v in today)
        if (v.status != VisitStatus.cancelled) v.patientId,
    };
    final here = [for (final id in ids) ?_byId(id)];
    if (here.isEmpty) {
      understood.value = 'Who for? Say it again with the name';
    } else {
      _askPatient(here.take(4).toList(), (p) => _chooseSupplies(p, s));
    }
  }

  /// Asks which one was meant, one at a time, then writes them down.
  Future<void> _chooseSupplies(Patient p, SpokenSupplies s) async {
    final at = s.items.indexWhere((i) => i.matches.length > 1);
    if (at < 0) return _writeSupplies(p, s);
    final item = s.items[at], c = _catalog!;
    final options = item.matches.take(4).toList();
    _ask(
      'Which ${item.said.toLowerCase()}?',
      [
        for (final o in options)
          VoiceChoice(
            c.stockName(o.itemId).isEmpty ? o.name : c.stockName(o.itemId),
            detail: switch (c.stock
                .where((m) => m.id == o.itemId)
                .firstOrNull) {
              final m? => '${m.currentStock} in stock',
              _ => null,
            },
          ),
      ],
      (i) async {
        await _chooseSupplies(
          p,
          SpokenSupplies(
            [...s.items]..[at] = item.as(options[i]),
            s.who,
            yesterday: s.yesterday,
          ),
        );
      },
    );
  }

  Future<void> _writeSupplies(Patient p, SpokenSupplies s) async {
    _focus = p;
    try {
      final r = await _supplies.record(p.id, s.items, yesterday: s.yesterday);
      if (r == null) {
        understood.value = 'No session yesterday for ${p.fullName}';
        return;
      }
      _undoSupplies = r.undo;
      _lastAction = (
        kind: 'supplies',
        who: p.fullName,
        visitId: null,
        patientId: p.id,
        oldStart: null,
      );
      final text = '${p.fullName} · ${r.text}';
      understood.value = text;
      if (AppNotices.hosted) {
        AppNotices.show(
          AppNotice(
            text: text,
            actionLabel: 'Undo',
            onAction: () => unawaited(_undoUse(r.undo, p)),
            duration: AppNotices.undoTime,
          countdown: true,
          ),
        );
      }
    } catch (e) {
      debugPrint('[Voice] Supplies not saved: $e');
      understood.value = "Couldn't save what was used. Try again";
    }
  }

  Future<void> _undoUse(Future<void> Function() undo, Patient p) async {
    // Said and tapped: only once.
    if (_undoSupplies != undo) return;
    _undoSupplies = null;
    if (_lastAction?.kind == 'supplies') _lastAction = null;
    try {
      await undo();
      understood.value = 'Undone · ${p.fullName}';
    } catch (e) {
      understood.value = "Couldn't undo: $e";
    }
  }
}
